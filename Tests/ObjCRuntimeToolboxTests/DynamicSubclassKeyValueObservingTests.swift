#if canImport(ObjectiveC) && os(macOS)
import Foundation
import ObjectiveC
import Testing
import ObjCRuntimeToolbox

// Key-value observing and `DynamicSubclass` both work by replacing an object's
// isa, so every scenario here stacks the two on one object in a particular
// order. Each one runs as an exit test: the failures they guard against are an
// unbounded recursion and an uncaught Objective-C exception, either of which
// would otherwise take the whole test process down with it.

// MARK: - Automatic notification

/// Observing `mood` makes Foundation layer its own `NSKVONotifying_` subclass
/// over whatever the isa is at that moment.
@objc(DynamicSubclassKeyValueObservedGreeter)
final class KeyValueObservedGreeter: NSObject {
    @objc dynamic var mood = "calm"
    @objc dynamic func greet() -> String { "Hello" }
}

@DynamicSubclassHook(of: KeyValueObservedGreeter.self, suffix: "KeyValueObservingLoud")
struct KeyValueObservedLoudGreeterHook {
    @DynamicSubclassOverride
    func greet() -> String {
        callSuper().uppercased() + "!"
    }
}

// MARK: - Manual notification

/// `mood` is notified by hand, as `NSView` does for `hidden`: observing it
/// registers the observation without replacing the isa, and Foundation files
/// it under the class the isa is when the observation is added.
@objc(DynamicSubclassManuallyNotifyingGreeter)
final class ManuallyNotifyingGreeter: NSObject {
    @objc dynamic var mood = "calm"
    @objc dynamic func greet() -> String { "Hello" }

    override class func automaticallyNotifiesObservers(forKey key: String) -> Bool {
        key == "mood" ? false : super.automaticallyNotifiesObservers(forKey: key)
    }
}

@DynamicSubclassHook(of: ManuallyNotifyingGreeter.self, suffix: "KeyValueObservingLoud")
struct ManuallyNotifyingLoudGreeterHook {
    @DynamicSubclassOverride
    func greet() -> String {
        callSuper().uppercased() + "!"
    }
}

final class KeyValueObservationSink: NSObject {
    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {}
}

// MARK: - Tests

@Suite("DynamicSubclass under key-value observing")
struct DynamicSubclassKeyValueObservingTests {

    // MARK: Reporting whether an install took

    @Test("installing on an object nothing observes reports that it installed")
    func installReturnsTrueOnAnUnobservedObject() {
        let greeter = KeyValueObservedGreeter()
        #expect(KeyValueObservedLoudGreeterHook.install(on: greeter))
        #expect(greeter.greet() == "HELLO!")
        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
    }

    /// Key-value observing finds its notifying class by the isa, so the hook
    /// cannot go on top of it. The refusal used to trap in a debug build; an exit
    /// test keeps a reintroduced trap from taking the other tests down with it.
    @Test("installing over key-value observing's own subclass is refused and reported")
    func installReturnsFalseWhenKeyValueObservingOwnsTheIsa() async {
        await #expect(processExitsWith: .success) {
            let greeter = KeyValueObservedGreeter()
            let observation = greeter.observe(\.mood) { _, _ in }
            #expect(!KeyValueObservedLoudGreeterHook.install(on: greeter))
            observation.invalidate()
        }
    }

    @Test("a refused install leaves the object as it found it")
    func refusedInstallLeavesTheObjectUntouched() {
        let greeter = KeyValueObservedGreeter()
        let observation = greeter.observe(\.mood) { _, _ in }
        let classBeforeInstall: AnyClass? = object_getClass(greeter)

        KeyValueObservedLoudGreeterHook.install(on: greeter)

        #expect(object_getClass(greeter) === classBeforeInstall)
        #expect(!DynamicSubclass.isInstalled(on: greeter))
        #expect(greeter.greet() == "Hello")
        observation.invalidate()
    }

    @Test("installing on an installed object adds a retain and reports that it installed")
    func installOnAnInstalledObjectReturnsTrueAndAddsARetain() {
        let greeter = KeyValueObservedGreeter()
        #expect(KeyValueObservedLoudGreeterHook.install(on: greeter))
        #expect(KeyValueObservedLoudGreeterHook.install(on: greeter))

        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
        #expect(greeter.greet() == "HELLO!", "one uninstall must leave the second install in place")

        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
        #expect(greeter.greet() == "Hello")
    }

    // MARK: Uninstalling under an observation

    /// Uninstalling leaves key-value observing's subclass in place and drops the
    /// side-table entry, so the hook's override is still inherited and its
    /// `callSuper()` must still find the original class's implementation.
    /// What the call returns is pinned by
    /// `uninstalledHookStillRunsUntilTheObservationEnds`.
    @Test("a hooked method stays callable after the hook is uninstalled under an observation")
    func hookedMethodStaysCallableAfterUninstallingUnderObservation() async {
        await #expect(processExitsWith: .success) {
            let greeter = KeyValueObservedGreeter()
            KeyValueObservedLoudGreeterHook.install(on: greeter)
            let observation = greeter.observe(\.mood) { _, _ in }
            let observedClassName = String(cString: class_getName(object_getClass(greeter)))
            try #require(
                observedClassName.hasPrefix("NSKVONotifying_"),
                "key-value observing must layer its own subclass over the hook's, found \(observedClassName)"
            )

            KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
            _ = greeter.greet()

            observation.invalidate()
        }
    }

    /// The baseline `-respondsToSelector:` override is inherited the same way,
    /// and falls back to the original class's implementation for any selector
    /// the isa does not respond to.
    @Test("respondsToSelector: still answers after the hook is uninstalled under an observation")
    func respondsToSelectorAnswersAfterUninstallingUnderObservation() async {
        await #expect(processExitsWith: .success) {
            let greeter = KeyValueObservedGreeter()
            KeyValueObservedLoudGreeterHook.install(on: greeter)
            let observation = greeter.observe(\.mood) { _, _ in }

            KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
            #expect(!greeter.responds(to: NSSelectorFromString("selectorNothingImplements")))

            observation.invalidate()
        }
    }

    /// The isa cannot come back while key-value observing's subclass sits on
    /// top of the hook's, so the override keeps running until the observation
    /// ends — and its `callSuper()` reaches the original implementation.
    @Test("an uninstalled hook keeps running until the observation on top of it ends")
    func uninstalledHookStillRunsUntilTheObservationEnds() async {
        await #expect(processExitsWith: .success) {
            let greeter = KeyValueObservedGreeter()
            KeyValueObservedLoudGreeterHook.install(on: greeter)
            let observation = greeter.observe(\.mood) { _, _ in }

            KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
            #expect(greeter.greet() == "HELLO!")

            observation.invalidate()
        }
    }

    @Test("an object whose hook was uninstalled under an observation reports its original class")
    func orphanedObjectReportsItsOriginalClass() {
        let greeter = KeyValueObservedGreeter()
        KeyValueObservedLoudGreeterHook.install(on: greeter)
        let observation = greeter.observe(\.mood) { _, _ in }

        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
        #expect(DynamicSubclass.originalClass(of: greeter) === KeyValueObservedGreeter.self)

        observation.invalidate()
    }

    /// The dynamic subclass is still in the chain, under key-value observing's,
    /// so installing again only has to start recording it — the isa stays.
    @Test("installing again on an object whose hook was uninstalled under an observation adopts the subclass left behind")
    func reinstallingOnAnOrphanUnderObservationAdoptsIt() throws {
        let greeter = KeyValueObservedGreeter()
        KeyValueObservedLoudGreeterHook.install(on: greeter)
        let observation = greeter.observe(\.mood) { _, _ in }
        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
        let classBeforeReinstall: AnyClass? = object_getClass(greeter)

        try #require(KeyValueObservedLoudGreeterHook.install(on: greeter))

        #expect(DynamicSubclass.isInstalled(on: greeter))
        #expect(object_getClass(greeter) === classBeforeReinstall)
        #expect(greeter.greet() == "HELLO!")
        KeyValueObservedLoudGreeterHook.uninstall(from: greeter)
        observation.invalidate()
    }

    /// Filed under the original class, looked up under the dynamic subclass.
    @Test("an observation that left the isa alone can be removed after a hook is installed")
    func observationMadeBeforeInstallCanBeRemovedWhileInstalled() async {
        await #expect(processExitsWith: .success) {
            let greeter = ManuallyNotifyingGreeter()
            let sink = KeyValueObservationSink()
            greeter.addObserver(sink, forKeyPath: "mood", context: nil)
            try #require(
                object_getClass(greeter) === ManuallyNotifyingGreeter.self,
                "observing a manually notified key must leave the isa alone"
            )

            ManuallyNotifyingLoudGreeterHook.install(on: greeter)
            greeter.removeObserver(sink, forKeyPath: "mood")
        }
    }

    /// Filed under the dynamic subclass, looked up under the original class.
    @Test("an observation that left the isa alone can be removed after the hook is uninstalled")
    func observationMadeWhileInstalledCanBeRemovedAfterUninstall() async {
        await #expect(processExitsWith: .success) {
            let greeter = ManuallyNotifyingGreeter()
            let sink = KeyValueObservationSink()
            ManuallyNotifyingLoudGreeterHook.install(on: greeter)
            greeter.addObserver(sink, forKeyPath: "mood", context: nil)
            let observedClassName = String(cString: class_getName(object_getClass(greeter)))
            try #require(
                !observedClassName.hasPrefix("NSKVONotifying_"),
                "observing a manually notified key must leave the isa alone, found \(observedClassName)"
            )

            ManuallyNotifyingLoudGreeterHook.uninstall(from: greeter)
            greeter.removeObserver(sink, forKeyPath: "mood")
        }
    }
}
#endif
