import FoundationToolbox

// `@UserDefault(_:key:)` expands to a closure that builds the storage and to a
// projection spelling `Combine.Publisher`, and `UserDefaults.scoped` is an
// extension of a Foundation type. All of it has to resolve from the single
// import of `FoundationToolbox`.

struct SoleImportDefaults: UserDefaultScope {
    static let suite: String? = "sole-import-guard.scoped"

    let launchCount = UserDefaultKey("LaunchCount", defaultValue: 0)
    let lastOpened = UserDefaultKey<Date?>("LastOpened")
}

extension UserDefaultScopes {
    var soleImport: SoleImportDefaults.Type { SoleImportDefaults.self }
}

final class SoleImportScopedSettings {
    @UserDefault(\.soleImport, key: \.launchCount)
    var launchCount: Int

    @UserDefault(\.soleImport, key: \.lastOpened)
    var lastOpened: Date?
}

func readSoleImportScopedSettings(_ settings: SoleImportScopedSettings) -> Int {
    UserDefaults.scoped.soleImport.launchCount = settings.launchCount + 1
    return UserDefaults.scoped.soleImport.launchCount
}
