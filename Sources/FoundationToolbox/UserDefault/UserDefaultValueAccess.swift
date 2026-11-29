import Foundation

/// The reading and writing ``UserDefaultStorage`` and
/// ``UserDefaultScopeValues`` share, so that the two cannot drift apart on
/// what a missing key, an undecodable object or a `nil` write means.
enum UserDefaultValueAccess {
    /// What a key holds, as far as `Value` is concerned.
    enum StoredValue<Value> {
        /// Nothing is stored under the key.
        case absent
        case decoded(Value)
        /// An object is stored under the key but does not decode as `Value`.
        case undecodable
    }

    static func read<Value: UserDefaultStorable>(
        _ valueType: Value.Type = Value.self,
        forKey key: String,
        from store: UserDefaults
    ) -> StoredValue<Value> {
        guard let object = store.object(forKey: key) else {
            return .absent
        }
        guard let decodedValue = Value._decodeStorablePlist(object) else {
            return .undecodable
        }
        return .decoded(decodedValue)
    }

    /// Writes `value`, or removes the key when `value` is `nil` at any level
    /// of `Optional` nesting.
    static func write<Value: UserDefaultStorable>(
        _ value: Value,
        forKey key: String,
        to store: UserDefaults
    ) {
        if let optionalValue = value as? _AnyOptionalStorableValue, optionalValue._isStorableNil {
            store.removeObject(forKey: key)
        } else {
            store.set(value._encodeStorablePlist(), forKey: key)
        }
    }
}
