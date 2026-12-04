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

    /// The object to store for `value`, or `nil` when the key is to be removed
    /// because `value` is `nil` at some level of `Optional` nesting.
    ///
    /// Encoding is kept apart from writing so that a value that cannot be
    /// encoded throws before anything is written, and the stored value stays
    /// as it was.
    static func encodedObject<Value: UserDefaultStorable>(for value: Value) throws -> Any? {
        if let optionalValue = value as? _AnyOptionalStorableValue, optionalValue._isStorableNil {
            return nil
        }
        return try value._encodeStorablePlistThrowing()
    }

    /// Stores `encodedObject` under `key`, or removes the key when it is `nil`.
    static func write(encodedObject: Any?, forKey key: String, to store: UserDefaults) {
        if let encodedObject {
            store.set(encodedObject, forKey: key)
        } else {
            store.removeObject(forKey: key)
        }
    }
}
