import Foundation

/// The one `UserDefaults` instance the process uses for each suite, and the
/// lock storages on that suite write under.
///
/// `UserDefaults(suiteName:)` returns a new object on every call, and a
/// ``UserDefaultStorage`` refreshes its cache only from the
/// `didChangeNotification` its own instance posts. Two storages over one
/// suite, each with an instance of its own, therefore never saw each other's
/// writes: the reader kept returning its cached value. Handing every storage —
/// and every direct access through ``UserDefaultScopeValues`` — the same
/// instance makes any write in the process reach every cache on the suite.
enum UserDefaultStores {
    /// What a suite name resolves to.
    struct Resolution {
        let store: UserDefaults

        /// Taken by ``UserDefaultStorage/set(_:)`` around its own lock.
        ///
        /// A write posts `didChangeNotification` synchronously, so every other
        /// storage on the suite takes its own lock on the writing thread while
        /// the writer still holds the writer's. Two storages writing on two
        /// threads would each wait for the other's lock. With every storage
        /// write taking this lock first, the locks are always taken in the same
        /// order. It is recursive because a subscriber, called while a write is
        /// still on the stack, may write to the suite again.
        let writeLock: NSRecursiveLock

        /// Set when the suite name was rejected and ``store`` is
        /// `UserDefaults.standard` instead.
        let error: UserDefaultError?
    }

    private final class SharedStore: @unchecked Sendable {
        let store: UserDefaults
        let writeLock = NSRecursiveLock()

        init(_ store: UserDefaults) {
            self.store = store
        }
    }

    private static let standard = SharedStore(.standard)

    /// `UserDefaults` is not `Sendable`, but Apple documents it as thread-safe,
    /// and the lock only guards the dictionary.
    private static let storesBySuiteName = Mutex<[String: SharedStore]>([:])

    /// The shared `UserDefaults` for `suite`, created on first use.
    ///
    /// `nil` is `UserDefaults.standard`. A name `UserDefaults(suiteName:)`
    /// rejects — an app group the process is not entitled to, or a reserved
    /// name such as `NSGlobalDomain` — falls back to `UserDefaults.standard`
    /// with an error. The rejection is not cached, so every caller that names
    /// it gets the error to report.
    static func store(forSuite suite: String?) -> Resolution {
        guard let suite else {
            return Resolution(store: standard.store, writeLock: standard.writeLock, error: nil)
        }
        return storesBySuiteName.withLockUnchecked { storesBySuiteName in
            if let existingStore = storesBySuiteName[suite] {
                return Resolution(store: existingStore.store, writeLock: existingStore.writeLock, error: nil)
            }
            guard let createdStore = UserDefaults(suiteName: suite) else {
                return Resolution(store: standard.store, writeLock: standard.writeLock, error: .unresolvedSuite(suite))
            }
            let sharedStore = SharedStore(createdStore)
            storesBySuiteName[suite] = sharedStore
            return Resolution(store: sharedStore.store, writeLock: sharedStore.writeLock, error: nil)
        }
    }
}
