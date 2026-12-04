import Foundation

extension UserDefaults {
    /// Reads and writes the settings registered on ``UserDefaultScopes``
    /// without declaring a property:
    ///
    /// ```swift
    /// UserDefaults.scoped.general.automaticallyUpdate = false
    /// let lastCheckDate = UserDefaults.scoped.general.lastCheckDate
    /// ```
    ///
    /// Every access goes straight to `UserDefaults`, with no cache of its own
    /// and nothing to observe; declare a property with
    /// ``UserDefault(_:key:)`` to get a publisher. A write reaches every such
    /// property on the same scope, which refreshes its cache and publishes the
    /// new value. A stored object that does not decode reads as the key's
    /// default value, without being reported. A value that cannot be encoded
    /// (a `Codable` value holding `Double.nan`, say) is not written: the
    /// stored value stays as it was and the failure is logged under the
    /// `FoundationToolbox` subsystem.
    public static var scoped: UserDefaultScopeAccess {
        UserDefaultScopeAccess()
    }
}

/// The first step of ``Foundation/UserDefaults/scoped``: picks a scope
/// registered on ``UserDefaultScopes``.
@dynamicMemberLookup
public struct UserDefaultScopeAccess: Sendable {
    public subscript<Scope: UserDefaultScope>(
        dynamicMember scope: KeyPath<UserDefaultScopes, Scope.Type>
    ) -> UserDefaultScopeValues<Scope> {
        UserDefaultScopeValues()
    }
}

/// The settings of one ``UserDefaultScope``, read and written by key path.
@dynamicMemberLookup
public struct UserDefaultScopeValues<Scope: UserDefaultScope>: Sendable {
    public subscript<Value>(
        dynamicMember keyPath: KeyPath<Scope, UserDefaultKey<Value>>
    ) -> Value {
        get {
            let key = Scope()[keyPath: keyPath]
            let store = UserDefaultStores.store(forSuite: Scope.suite).store
            switch UserDefaultValueAccess.read(Value.self, forKey: key.name, from: store) {
            case .decoded(let storedValue):
                return storedValue
            case .absent, .undecodable:
                return key.defaultValue
            }
        }
        // `UserDefaults.scoped.general.automaticallyUpdate = false` assigns
        // through temporaries, which only a nonmutating setter allows.
        nonmutating set {
            let key = Scope()[keyPath: keyPath]
            let encodedObject: Any?
            do {
                encodedObject = try UserDefaultValueAccess.encodedObject(for: newValue)
            } catch {
                // A setter cannot throw, and there is no handler to call: the
                // stored value stays as it was and the failure is logged.
                StorageDiagnostics.reportUnhandledError(error, operation: "Writing", itemName: key.name)
                return
            }
            let store = UserDefaultStores.store(forSuite: Scope.suite).store
            UserDefaultValueAccess.write(encodedObject: encodedObject, forKey: key.name, to: store)
        }
    }
}
