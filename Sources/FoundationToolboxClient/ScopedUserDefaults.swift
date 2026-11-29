import FoundationToolbox

// MARK: - `@UserDefault(_:key:)` and `UserDefaults.scoped`

// A setting is declared once — its name, type and default value — as a key on
// a scope. Code names it by two key paths, so a misspelled scope or key, or a
// property whose type differs from the key's, does not compile.

/// The settings of one area of the app, all in `UserDefaults.standard`.
public struct GeneralDefaults: UserDefaultScope {
    public init() {}

    public let automaticallyUpdate = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)
    public let lastCheckDate = UserDefaultKey<Date?>("LastCheckDate")
}

/// A scope whose keys live in an app group's suite: the suite is declared on
/// the scope, not repeated on every key.
public struct SharedDefaults: UserDefaultScope {
    public static let suite: String? = "group.com.frameworktoolbox.example"

    public init() {}

    public let refreshToken = UserDefaultKey<String?>("RefreshToken")
}

extension UserDefaultScopes {
    public var general: GeneralDefaults.Type { GeneralDefaults.self }
    public var shared: SharedDefaults.Type { SharedDefaults.self }
}

public final class ScopedUpdateController {
    // The property spells its type and takes no initial value: both come from
    // the key. The projection is public along with the property.
    @UserDefault(\.general, key: \.automaticallyUpdate)
    public var automaticallyUpdate: Bool

    @UserDefault(\.general, key: \.lastCheckDate)
    var lastCheckDate: Date?

    @UserDefault(\.shared, key: \.refreshToken)
    static var refreshToken: String?
}

/// Reads and writes the same settings with and without a property. A direct
/// write reaches the property's cache and its publisher.
func exerciseScopedUserDefaults(_ controller: ScopedUpdateController) -> some Publisher<Bool, Never> {
    controller.lastCheckDate = Date()
    UserDefaults.scoped.general.automaticallyUpdate = false
    ScopedUpdateController.refreshToken = UserDefaults.scoped.shared.refreshToken
    return controller.$automaticallyUpdate
}
