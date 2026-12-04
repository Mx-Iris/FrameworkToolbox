/// Where a storage error goes when nobody asked to hear about it.
///
/// ``KeychainStorage`` and ``UserDefaultStorage`` hand errors to their
/// `errorHandler`; without one, and for writes through
/// ``Foundation/UserDefaults/scoped`` (which has no handler at all), the error
/// is logged here, so that a failed write still leaves a trace in
/// `log stream --predicate 'subsystem == "FoundationToolbox"'`.
@Loggable(.internal, subsystem: "FoundationToolbox", category: "Storage")
enum StorageDiagnostics {
    /// Logs `error`, raised while `operation` ran on the item named `itemName`.
    ///
    /// The item name and the operation are the program's own identifiers and
    /// are logged in the clear; the error's description can carry stored
    /// values and stays private.
    static func reportUnhandledError(_ error: any Error, operation: String, itemName: String) {
        #log(.error, "\(operation, privacy: .public) of \(itemName, privacy: .public) failed: \(String(describing: error))")
    }
}
