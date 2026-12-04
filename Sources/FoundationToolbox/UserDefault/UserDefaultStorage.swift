import Foundation
import Combine

/// Reference-typed runtime backing for the ``UserDefault(key:suite:)`` macro.
///
/// `UserDefaultStorage` owns the `UserDefaults.set/object` calls, an
/// in-memory cache guarded by a recursive lock, and a `PassthroughSubject`
/// that publishes every committed write — including writes that originate
/// from within the same process (system Settings.app via a Settings bundle,
/// another piece of code in the process, another `UserDefaultStorage` over
/// the same suite/key). It is `@unchecked Sendable` because all mutable
/// state is funneled through the lock.
///
/// > Important: `UserDefaults.didChangeNotification` is an **in-process**
/// > notification. Writes made by *another process* to the same app-group
/// > suite are NOT guaranteed to fire this notification, so `publisher` will
/// > not surface them. The Settings.app case works because the Settings
/// > bundle writes through the same per-app `UserDefaults` plist that the
/// > host process re-reads on launch.
///
/// You normally don't instantiate this directly — apply
/// ``UserDefault(key:suite:)`` to a stored property and the macro will emit a
/// `private let _<name> = UserDefaultStorage(...)` for you. The class is
/// public so the macro expansion remains buildable from any module and so
/// power users can compose it manually when they need to.
///
/// ### Semantics
/// - **First read** loads from `UserDefaults`. Missing keys and decoding
///   failures return ``defaultValue``; decoding failures additionally flow
///   through ``errorHandler``.
/// - **Cache** is populated on a successful read or write. Subsequent reads
///   skip `UserDefaults` until the cache is invalidated by an external
///   removal.
/// - **Writes** call `set(_:forKey:)` (or `removeObject(forKey:)` for `nil`
///   on `Optional` values), update the cache up front, and publish the new
///   value through ``publisher`` *after* the lock is released, so a
///   subscriber that re-enters the storage on a different thread won't
///   deadlock. A value that cannot be encoded is not written at all: the
///   stored value and the cache stay as they were, nothing is published, and
///   the encoding error flows through ``errorHandler``. When another storage
///   on the same key overwrites the value while this write's notification is
///   being delivered, this storage takes the stored value as well and
///   publishes it after its own.
/// - **External changes** are picked up via `UserDefaults.didChangeNotification`
///   and re-published on ``publisher`` so observers stay in sync with
///   writes from outside this instance — only when the object stored under
///   this storage's key actually changed, since the notification fires for a
///   write to any key of the suite.
public final class UserDefaultStorage<Value: UserDefaultStorable>: @unchecked Sendable {
    private let store: UserDefaults
    /// The suite's lock, taken around ``lock`` in ``set(_:)``; see
    /// `UserDefaultStores.Resolution.writeLock`.
    private let suiteWriteLock: NSRecursiveLock
    private let key: String
    private let defaultValue: Value
    private let lock = NSRecursiveLock()
    private var cachedValue: Value?
    private var hasLoadedCache = false
    private let subject = PassthroughSubject<Value, Never>()
    private var _errorHandler: (@Sendable (Error) -> Void)?
    private var observerToken: NSObjectProtocol?
    /// Incremented inside ``set(_:)`` so the synchronously-delivered
    /// `didChangeNotification` callback recognizes its own write and skips
    /// re-publishing. Using a counter (instead of a Bool flag) preserves
    /// correctness if multiple `set(_:)` calls overlap or if a notification
    /// is ever delivered after the writer's lock has been released.
    private var pendingLocalWrites: Int = 0
    /// The object stored under ``key`` as of the last write or change this
    /// storage saw. `didChangeNotification` says that something in the suite
    /// changed, not what, and every storage on a suite shares one
    /// `UserDefaults` and so hears every write to it; comparing against this
    /// keeps a storage whose key did not change from publishing again.
    private var lastSeenObject: NSObject?

    public init(
        key: String,
        suite: String? = nil,
        defaultValue: Value,
        errorHandler: (@Sendable (Error) -> Void)? = nil
    ) {
        self._errorHandler = errorHandler

        // Every storage on a suite shares one instance, or a write through one
        // of them would never reach the others' caches (see UserDefaultStores).
        let resolution = UserDefaultStores.store(forSuite: suite)
        let resolvedStore = resolution.store
        let initializationError = resolution.error
        self.store = resolvedStore
        self.suiteWriteLock = resolution.writeLock
        self.key = key
        self.defaultValue = defaultValue
        self.lastSeenObject = resolvedStore.object(forKey: key) as? NSObject
        self.observerToken = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: resolvedStore,
            queue: nil
        ) { [weak self] _ in
            self?.handleExternalChange()
        }

        if let error = initializationError {
            reportError(error, operation: "Resolving the suite")
        }
    }

    deinit {
        if let observerToken {
            NotificationCenter.default.removeObserver(observerToken)
        }
    }

    /// Reads the current value, consulting the in-memory cache first.
    ///
    /// Returns ``defaultValue`` when the `UserDefaults` key is absent or the
    /// stored object fails to decode into `Value`.
    public func get() -> Value {
        lock.withLock {
            if hasLoadedCache, let cached = cachedValue {
                return cached
            }

            switch UserDefaultValueAccess.read(Value.self, forKey: key, from: store) {
            case .absent:
                return defaultValue
            case .undecodable:
                reportError(UserDefaultError.decodingFailed, operation: "Reading")
                return defaultValue
            case .decoded(let decoded):
                cachedValue = decoded
                hasLoadedCache = true
                return decoded
            }
        }
    }

    /// Writes a new value to `UserDefaults` and publishes it.
    ///
    /// When `Value` is `Optional` and the new value is `nil` (at any level
    /// of nesting), the underlying key is deleted via
    /// `removeObject(forKey:)`.
    public func set(_ newValue: Value) {
        // Update cache + dispatch UserDefaults mutation inside the lock. The
        // synchronously-delivered didChangeNotification fires while we still
        // hold the lock; the recursive lock lets the handler reenter and
        // observe pendingLocalWrites > 0, so it skips its own publish.
        //
        // The same notification reaches every other storage on the suite,
        // which takes its own lock on this thread while this one is held. The
        // suite's write lock, always taken first, keeps two storages writing
        // on two threads from each waiting for the other's lock.
        let publication: (writtenValue: Value, laterValue: Value?)? = suiteWriteLock.withLock {
            lock.withLock {
                // Encode before touching anything: a value that cannot be
                // encoded must leave the stored value, and the cache, as they
                // were.
                let encodedObject: Any?
                do {
                    encodedObject = try UserDefaultValueAccess.encodedObject(for: newValue)
                } catch {
                    reportError(error, operation: "Writing")
                    return nil
                }

                cachedValue = newValue
                hasLoadedCache = true

                do {
                    pendingLocalWrites += 1
                    defer { pendingLocalWrites -= 1 }
                    UserDefaultValueAccess.write(encodedObject: encodedObject, forKey: key, to: store)
                }

                let storedObject = store.object(forKey: key) as? NSObject
                lastSeenObject = storedObject
                if Self.isSameStoredObject(storedObject, encodedObject as? NSObject) {
                    return (newValue, nil)
                }
                // Another storage on this key wrote while this write's
                // notification was being delivered — a subscriber correcting
                // the value, say. This storage skipped that notification as
                // its own write, so it takes the stored value now; otherwise
                // its cache would keep the overwritten value for good.
                return (newValue, refreshCacheFromStore())
            }
        }

        // Publish AFTER releasing the lock so a subscriber that hops to a
        // different thread and re-enters the storage doesn't deadlock.
        guard let publication else { return }
        subject.send(publication.writtenValue)
        if let laterValue = publication.laterValue {
            subject.send(laterValue)
        }
    }

    /// Publishes every committed write — both writes made through ``set(_:)``
    /// and writes made externally to the same `UserDefaults` suite/key.
    ///
    /// Reading the value via ``get()`` does **not** emit; only successful
    /// writes do.
    ///
    /// The opaque return type intentionally hides the underlying
    /// `PassthroughSubject` so callers can't side-channel `.send(_:)` writes
    /// that bypass `UserDefaults`.
    public var publisher: some Publisher<Value, Never> {
        subject
    }

    /// Optional sink for decoding failures encountered during reads and
    /// encoding failures encountered during writes.
    ///
    /// Without a handler, errors are logged under the `FoundationToolbox`
    /// subsystem, category `Storage`.
    ///
    /// > Note: Suite-resolution failures happen inside ``init(key:suite:defaultValue:errorHandler:)``
    /// > and are routed through whatever handler was supplied to `init`
    /// > (falling back to the log). Setting this property afterward will
    /// > NOT replay an initialization-time error.
    public var errorHandler: (@Sendable (Error) -> Void)? {
        get { lock.withLock { _errorHandler } }
        set { lock.withLock { _errorHandler = newValue } }
    }

    /// The underlying `UserDefaults` instance backing this storage. Exposed
    /// for diagnostic and testing purposes.
    ///
    /// Every storage on the same suite returns the same instance, which is what
    /// lets a write through one of them reach the others.
    public var underlyingStore: UserDefaults { store }

    private func handleExternalChange() {
        // Snapshot the value to publish (if any) inside the lock, then send
        // outside the lock — symmetric to set() so subscribers on other
        // threads can re-enter without deadlocking.
        let valueToPublish: Value? = lock.withLock { () -> Value? in
            if pendingLocalWrites > 0 {
                // This notification was triggered by our own set(), which
                // will publish after releasing the lock. Skip.
                return nil
            }

            // A write to another key of the suite, or one that stored what
            // was already there, leaves this storage's value as it was.
            let currentObject = store.object(forKey: key) as? NSObject
            if Self.isSameStoredObject(currentObject, lastSeenObject) {
                return nil
            }
            lastSeenObject = currentObject

            switch UserDefaultValueAccess.read(Value.self, forKey: key, from: store) {
            case .absent:
                // The key was removed by an external writer. Drop the cache
                // so the next get() reflects the new "absent" state, and
                // publish the default value as the observable state.
                cachedValue = nil
                hasLoadedCache = false
                return defaultValue
            case .undecodable:
                reportError(UserDefaultError.decodingFailed, operation: "Reading")
                return nil
            case .decoded(let decoded):
                cachedValue = decoded
                hasLoadedCache = true
                return decoded
            }
        }

        if let valueToPublish {
            subject.send(valueToPublish)
        }
    }

    /// Re-reads the object under ``key`` into the cache, and returns the value
    /// the storage now holds — the default value when the key is absent — or
    /// `nil` when the stored object does not decode, which is reported.
    ///
    /// Must be called with ``lock`` held.
    private func refreshCacheFromStore() -> Value? {
        switch UserDefaultValueAccess.read(Value.self, forKey: key, from: store) {
        case .absent:
            cachedValue = nil
            hasLoadedCache = false
            return defaultValue
        case .undecodable:
            cachedValue = nil
            hasLoadedCache = false
            reportError(UserDefaultError.decodingFailed, operation: "Reading")
            return nil
        case .decoded(let decoded):
            cachedValue = decoded
            hasLoadedCache = true
            return decoded
        }
    }

    private static func isSameStoredObject(_ lhs: NSObject?, _ rhs: NSObject?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return lhs.isEqual(rhs)
        default:
            return false
        }
    }

    private func reportError(_ error: any Error, operation: String) {
        if let handler = _errorHandler {
            handler(error)
        } else {
            StorageDiagnostics.reportUnhandledError(error, operation: operation, itemName: "user default \(key)")
        }
    }
}

extension UserDefaultStorage {
    /// Creates a storage for a key declared on a ``UserDefaultScope``, named by
    /// the scope's registration on ``UserDefaultScopes`` and the key's property:
    ///
    /// ```swift
    /// let storage = UserDefaultStorage(\.general, key: \.automaticallyUpdate)
    /// ```
    ///
    /// The key supplies the name and the default value, the scope the suite.
    /// This is what ``UserDefault(_:key:)`` expands to.
    ///
    /// - Parameters:
    ///   - scope: The scope's registration. Only its type is used; the key
    ///     path is never applied.
    ///   - keyPath: The key's property on the scope.
    ///   - errorHandler: Receives decode failures and a rejected suite name,
    ///     as in ``init(key:suite:defaultValue:errorHandler:)``.
    public convenience init<Scope: UserDefaultScope>(
        _ scope: KeyPath<UserDefaultScopes, Scope.Type>,
        key keyPath: KeyPath<Scope, UserDefaultKey<Value>>,
        errorHandler: (@Sendable (Error) -> Void)? = nil
    ) {
        let key = Scope()[keyPath: keyPath]
        self.init(key: key.name, suite: Scope.suite, defaultValue: key.defaultValue, errorHandler: errorHandler)
    }
}
