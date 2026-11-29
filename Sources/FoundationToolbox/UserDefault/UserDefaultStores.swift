import Foundation

/// The one `UserDefaults` instance the process uses for each suite.
///
/// `UserDefaults(suiteName:)` returns a new object on every call, and a
/// ``UserDefaultStorage`` refreshes its cache only from the
/// `didChangeNotification` its own instance posts. Two storages over one
/// suite, each with an instance of its own, therefore never saw each other's
/// writes: the reader kept returning its cached value. Handing every storage —
/// and every direct access through ``UserDefaultScopeValues`` — the same
/// instance makes any write in the process reach every cache on the suite.
enum UserDefaultStores {
    /// `UserDefaults` is not `Sendable`, but Apple documents it as thread-safe,
    /// and the lock only guards the dictionary.
    private static let storesBySuiteName = Mutex<[String: UserDefaults]>([:])

    /// The shared `UserDefaults` for `suite`, created on first use.
    ///
    /// `nil` is `UserDefaults.standard`. A name `UserDefaults(suiteName:)`
    /// rejects — an app group the process is not entitled to, or a reserved
    /// name such as `NSGlobalDomain` — falls back to `UserDefaults.standard`
    /// with an error. The rejection is not cached, so every caller that names
    /// it gets the error to report.
    static func store(forSuite suite: String?) -> (store: UserDefaults, error: UserDefaultError?) {
        guard let suite else {
            return (.standard, nil)
        }
        return storesBySuiteName.withLockUnchecked { storesBySuiteName in
            if let existingStore = storesBySuiteName[suite] {
                return (existingStore, nil)
            }
            guard let createdStore = UserDefaults(suiteName: suite) else {
                return (.standard, .unresolvedSuite(suite))
            }
            storesBySuiteName[suite] = createdStore
            return (createdStore, nil)
        }
    }
}
