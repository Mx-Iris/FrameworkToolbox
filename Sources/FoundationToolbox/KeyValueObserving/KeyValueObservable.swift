import Foundation
import Observation
import SwiftStdlibToolbox

/// Lets SwiftUI and `withObservationTracking` follow an object that only
/// supports key-value observing.
///
/// Wrap the object, keep the wrapper, and read the object's own properties
/// through it. A property read this way is tracked like one of an
/// `@Observable` class, and a writable one can be bound:
///
/// ```swift
/// struct PlayerControls: View {
///     @State private var player = KeyValueObservable(AVPlayer())
///
///     var body: some View {
///         @Bindable var player = player
///         Text(player.timeControlStatus == .playing ? "Playing" : "Paused")
///         Slider(value: $player.volume)
///         Button("Play") { player.object.play() }
///     }
/// }
/// ```
///
/// Four things the signatures do not say:
///
/// - **Keep the wrapper for as long as the changes matter.** Releasing it ends
///   the observation, so one made inside `body` never reports anything.
/// - **The property has to support key-value observing.** Many UIKit properties
///   do not: they compile and read correctly, and never report a change.
/// - **One member access tracks one level.** `player.currentItem?.status`
///   follows `currentItem` only; ``value(for:)`` follows a whole key path.
/// - **The wrapper keeps the object alive.** An object that owns its own
///   wrapper, however indirectly, is never released.
///
/// A change is reported on the thread that made it, once the new value is in
/// place. The wrapper can be shared between threads when `Object` is
/// `Sendable`.
@available(SwiftStdlib 5.9, *)
@dynamicMemberLookup
public final class KeyValueObservable<Object: NSObject>: Observable {
    /// The wrapped object, for calling its methods. Reading a property through
    /// it tracks nothing.
    public let object: Object

    /// Keyed by the Objective-C key path, since different Swift key paths can
    /// name the same property.
    private let trackedKeys = Mutex<[String: TrackedKey]>([:])

    /// Wraps `object`, which is not observed until one of its properties is
    /// read through the wrapper.
    public init(_ object: Object) {
        self.object = object
    }

    deinit {
        // Before the stored properties go: `object` would be released first, and
        // the observations after it. `NSKeyValueObservation` holds an object that
        // keeps its own `observationInfo`, such as an `Operation`, by an unretained
        // pointer and would then use freed memory; for any other object it does
        // nothing, which leaves the rest of a key path observed.
        trackedKeys.withLock { $0.removeAll() }
    }

    /// Reads a property of the object and tracks it.
    public subscript<Value>(dynamicMember keyPath: KeyPath<Object, Value>) -> Value {
        value(for: keyPath)
    }

    /// Reads a property of the object and tracks it, or writes it. A write goes
    /// straight to the object, whose own notification reports the change.
    public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<Object, Value>) -> Value {
        get { value(for: keyPath) }
        set { object[keyPath: keyPath] = newValue }
    }

    /// Reads the value at `keyPath` and tracks every property along it.
    ///
    /// `player.value(for: \.currentItem?.status)` reports both a new
    /// `currentItem` and a new `status` of the current one. It is also how to
    /// read a property the object itself calls `object` or `value`, which the
    /// wrapper's own members hide.
    ///
    /// Every property before the last has to support key-value observing. When
    /// one is replaced without a notification, Foundation later looks for its
    /// observation on the new object, does not find it, and raises.
    ///
    /// - Precondition: Every property along `keyPath` is visible to
    ///   Objective-C.
    public func value<Value>(for keyPath: KeyPath<Object, Value>) -> Value {
        // Observed first, read last, so that a change after the read always
        // reaches the registrar.
        changes(for: keyPath).access()
        return object[keyPath: keyPath]
    }

    /// The signal for `keyPath`, observing the object on the first call.
    private func changes<Value>(for keyPath: KeyPath<Object, Value>) -> ChangeSignal {
        guard let key = keyPath._kvcKeyPathString else {
            // As Foundation's `observe(_:)` does. `preconditionFailure` would drop
            // the message in an optimized build.
            fatalError("\(keyPath) is not visible to Objective-C, so key-value observing cannot follow it")
        }
        if let changes = trackedKeys.withLock({ $0[key]?.changes }) { return changes }

        // Observing calls the object's own getters, so the lock is not held
        // here: a getter waiting for a thread that reads this wrapper would
        // deadlock. Two threads can therefore both get this far; the later one
        // drops its observation and uses the one already registered.
        let changes = ChangeSignal()
        // Not `.prior`: a reader told before the new value is in place can read
        // the old one again, and nothing would tell it a second time.
        let observation = object.observe(keyPath) { _, _ in changes.send() }
        let candidate = TrackedKey(changes: changes, observation: observation)
        return trackedKeys.withLock { trackedKeys in
            if let registered = trackedKeys[key] { return registered.changes }
            trackedKeys[key] = candidate
            return candidate.changes
        }
    }

    private struct TrackedKey {
        let changes: ChangeSignal
        /// Stops observing when released, along with the wrapper.
        let observation: NSKeyValueObservation
    }
}

/// `trackedKeys` is behind a lock and nothing else is mutable, so the wrapper is
/// as safe to share as the object itself.
@available(SwiftStdlib 5.9, *)
extension KeyValueObservable: @unchecked Sendable where Object: Sendable {}

/// What one observed key path reports its changes through.
///
/// Separate from the wrapper so that the observation does not reference the
/// wrapper that owns it.
@available(SwiftStdlib 5.9, *)
private final class ChangeSignal: Observable, Sendable {
    private let registrar = ObservationRegistrar()

    /// Never read: it only gives the registrar a key path to file readers under.
    private var change: Void { () }

    func access() {
        registrar.access(self, keyPath: \.change)
    }

    func send() {
        registrar.withMutation(of: self, keyPath: \.change) {}
    }
}
