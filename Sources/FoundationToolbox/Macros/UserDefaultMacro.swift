/// A macro that stores a property's value in `UserDefaults`.
///
/// ```swift
/// @UserDefault(key: "username")
/// var username: String = ""
///
/// @UserDefault(key: "launchCount")
/// var launchCount: Int = 0
///
/// @UserDefault(key: "refreshToken", suite: "group.com.example.app")
/// var refreshToken: String? = nil
/// ```
///
/// The macro expands to:
///
/// - A `get` / `set` pair that delegates to a backing
///   ``UserDefaultStorage`` instance.
/// - A `private let _<name> = UserDefaultStorage<Value>(...)` peer that
///   owns the `UserDefaults` reference, an in-memory cache, and a
///   publisher.
/// - A `var $<name>: some Publisher<Value, Never>` peer that exposes that
///   publisher under the same access level as the wrapped property.
///
/// The type annotation is optional when the property has an initial value:
/// `@UserDefault(key: "launchCount") var launchCount = 0` infers `Int` for the
/// property and its storage alike. `$launchCount` is then an
/// `AnyPublisher<Int, Never>` — the compiler does not let a property take its
/// inferred type from another declaration's `some` result — which hides the
/// subject's `send` just the same.
///
/// Primitives (`String`, `Data`, `Bool`, the integer and floating-point
/// families, `Date`, `URL`) round-trip through plist-native types so
/// `defaults read` and plist editors stay useful; user-defined types opt
/// into JSON-backed storage by conforming to ``UserDefaultCodableStorable``.
///
/// `Optional<Wrapped>` is supported when `Wrapped: UserDefaultStorable`.
/// Writing `nil` calls `removeObject(forKey:)`.
///
/// The publisher also reflects **external** writes to the same key (system
/// Settings.app, and any other code in the process writing the same suite —
/// another `@UserDefault` property or ``Foundation/UserDefaults/scoped``).
/// Writes made by another process do not post
/// `UserDefaults.didChangeNotification` and are not published.
///
/// To declare a key once and name it by key path instead of a string, see
/// ``UserDefault(_:key:)``.
///
/// - Parameters:
///   - key: The `UserDefaults` key under which the value is stored.
///   - suite: The optional suite name (`UserDefaults(suiteName:)`). When
///     `nil` (the default) the value is stored in `UserDefaults.standard`.
@attached(accessor)
@attached(peer, names: arbitrary)
public macro UserDefault(
    key: String,
    suite: String? = nil
) = #externalMacro(module: "FoundationToolboxMacros", type: "UserDefaultMacro")

/// A macro that stores a property's value in `UserDefaults` under a key
/// declared on a ``UserDefaultScope``, named by two key paths:
///
/// ```swift
/// public struct GeneralDefaults: UserDefaultScope {
///     public init() {}
///     public let automaticallyUpdate = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)
/// }
///
/// extension UserDefaultScopes {
///     public var general: GeneralDefaults.Type { GeneralDefaults.self }
/// }
///
/// final class UpdateController {
///     @UserDefault(\.general, key: \.automaticallyUpdate)
///     var automaticallyUpdate: Bool
/// }
/// ```
///
/// The key supplies the name and the default value, the scope the suite, so
/// nothing about the setting is repeated at the property, and a misspelled
/// scope or key does not compile.
///
/// Two rules differ from ``UserDefault(key:suite:)``:
///
/// - **The property must spell its type.** It has no initial value to infer
///   one from. A type that differs from the key's is a compile error on the
///   property's line.
/// - **The property takes no initial value.** The default value is the key's;
///   writing one is an error with a fix-it that removes it.
///
/// The expansion is otherwise the same: a `get` / `set` pair over a
/// `private let _<name> = UserDefaultStorage<Value>(_:key:)`, and a
/// `var $<name>: some Publisher<Value, Never>` that also reflects writes made
/// through ``Foundation/UserDefaults/scoped`` or another property on the same
/// key.
///
/// - Parameters:
///   - scope: The scope's registration on ``UserDefaultScopes``, such as
///     `\.general`.
///   - key: The key's property on the scope, such as `\.automaticallyUpdate`.
@attached(accessor)
@attached(peer, names: arbitrary)
public macro UserDefault<Scope: UserDefaultScope, Value: UserDefaultStorable>(
    _ scope: KeyPath<UserDefaultScopes, Scope.Type>,
    key: KeyPath<Scope, UserDefaultKey<Value>>
) = #externalMacro(module: "FoundationToolboxMacros", type: "UserDefaultMacro")
