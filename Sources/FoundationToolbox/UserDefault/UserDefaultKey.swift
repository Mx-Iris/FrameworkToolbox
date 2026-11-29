import Foundation

/// A setting stored in `UserDefaults`, declared once with its type and
/// default value.
///
/// Keys live as properties of a ``UserDefaultScope``, and the scope is
/// registered on ``UserDefaultScopes``; code then names a key by two key
/// paths instead of a string:
///
/// ```swift
/// public struct GeneralDefaults: UserDefaultScope {
///     public init() {}
///     public let automaticallyUpdate = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)
///     public let lastCheckDate = UserDefaultKey<Date?>("LastCheckDate")
/// }
///
/// extension UserDefaultScopes {
///     public var general: GeneralDefaults.Type { GeneralDefaults.self }
/// }
///
/// @UserDefault(\.general, key: \.automaticallyUpdate)
/// var automaticallyUpdate: Bool
///
/// UserDefaults.scoped.general.automaticallyUpdate = false
/// ```
public struct UserDefaultKey<Value: UserDefaultStorable>: Sendable {
    /// The key under which `UserDefaults` stores the value, written as is —
    /// the scope adds no prefix, so existing data and a Settings bundle keep
    /// matching it.
    public let name: String

    /// The value read when the key is absent or its stored object does not
    /// decode as `Value`.
    public let defaultValue: Value

    public init(_ name: String, defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

extension UserDefaultKey {
    /// An optional setting that reads as `nil` until it is written.
    public init<Wrapped>(_ name: String) where Value == Wrapped? {
        self.init(name, defaultValue: nil)
    }
}

/// A group of settings that share one `UserDefaults` suite.
///
/// Declare each key as a stored `let` of type ``UserDefaultKey``, then register
/// the scope on ``UserDefaultScopes`` as a property returning the scope's
/// metatype. The scope is instantiated only to read its keys, so it should hold
/// nothing else.
///
/// The protocol refines `SendableMetatype` so that a conformance is never
/// isolated: storages and ``Foundation/UserDefaults/scoped`` create the scope
/// from whatever thread they run on. In a module whose default isolation is the
/// main actor, that is what keeps a scope with a written-out `init()` usable
/// from `nonisolated` code; the registration on ``UserDefaultScopes`` still
/// has to be a `nonisolated extension` there.
public protocol UserDefaultScope: SendableMetatype {
    init()

    /// The suite the scope's keys live in, passed to `UserDefaults(suiteName:)`;
    /// `nil`, the default, is `UserDefaults.standard`.
    static var suite: String? { get }
}

extension UserDefaultScope {
    public static var suite: String? { nil }
}

/// The root scopes are registered on, so that code can name one with a key
/// path such as `\.general`.
///
/// Register a scope as a computed property returning its metatype:
///
/// ```swift
/// extension UserDefaultScopes {
///     public var general: GeneralDefaults.Type { GeneralDefaults.self }
/// }
/// ```
///
/// The type has no cases and is never instantiated; a key path rooted in it is
/// never applied either, and only carries the scope's type.
public enum UserDefaultScopes {}
