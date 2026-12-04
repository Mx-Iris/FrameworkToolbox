/// A macro that stores a property's value in the Keychain.
///
/// ```swift
/// @Keychain(key: "accessToken", service: "com.example.app")
/// var accessToken: String = ""
///
/// @Keychain(key: "launchCount", service: "com.example.app")
/// var launchCount: Int = 0
///
/// @Keychain(key: "userToken", service: "com.example.app")
/// var userToken: String? = nil
/// ```
///
/// The macro expands to:
///
/// - A `get`/`set` pair that delegates to a backing
///   ``KeychainStorage`` instance.
/// - A `private let _<name> = KeychainStorage<Value>(...)` peer that owns
///   the Keychain item, an in-memory cache, and a publisher.
/// - A `var $<name>: some Publisher<Value, Never>` peer that exposes that
///   publisher under the same access level as the wrapped property.
///
/// The type annotation is optional when the property has an initial value:
/// `@Keychain(key: "launchCount", service: "com.example.app") var launchCount = 0`
/// infers `Int` for the property and its storage alike. `$launchCount` is then an
/// `AnyPublisher<Int, Never>` — the compiler does not let a property take its
/// inferred type from another declaration's `some` result — which hides the
/// subject's `send` just the same.
///
/// Primitives (`String`, `Data`, `Bool`, the integer and floating-point
/// families, `Date`, `URL`) avoid JSON entirely; user-defined types opt into
/// `Codable` storage by conforming to ``KeychainCodableStorable``.
///
/// `Optional<Wrapped>` is supported when `Wrapped: KeychainStorable`. Writing
/// `nil` deletes the underlying Keychain item.
///
/// - Parameters:
///   - key: The account name (`kSecAttrAccount`) under which the value is
///     stored.
///   - service: The service identifier (`kSecAttrService`).
///   - synchronizable: When `true` (the default) the item participates in
///     iCloud Keychain sync. Incompatible with `*ThisDeviceOnly`
///     accessibility classes.
///   - accessible: The `kSecAttrAccessible` policy. Defaults to
///     ``KeychainAccessibility/whenUnlocked``.
///   - errorHandler: Receives every error the storage meets — a failed write
///     (`errSecInteractionNotAllowed` while the device is locked, a missing
///     entitlement), stored bytes that do not decode, a value that cannot be
///     encoded. A failed write leaves the property reading its previous value,
///     so this is the only way to find out. Without one, errors are logged
///     under the `FoundationToolbox` subsystem, category `Storage`. The
///     closure is evaluated where the property is declared, so it cannot
///     capture `self`.
@attached(accessor)
@attached(peer, names: arbitrary)
public macro Keychain(
    key: String,
    service: String,
    synchronizable: Bool = true,
    accessible: KeychainAccessibility = .whenUnlocked,
    errorHandler: (@Sendable (any Error) -> Void)? = nil
) = #externalMacro(module: "FoundationToolboxMacros", type: "KeychainMacro")
