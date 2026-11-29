import FoundationToolbox

// Scoped `@UserDefault` and `UserDefaults.scoped` in a module whose default
// isolation is the main actor. Two things are measured here, each watched
// failing before it was fixed:
//
// - **The registration on `UserDefaultScopes` has to be `nonisolated`.** A
//   property in a plain extension is main-actor isolated like everything else,
//   and `UserDefaults.scoped.isolationGuard` in a `nonisolated` function then
//   fails with `cannot form key path to main actor-isolated property`. It only
//   returns a metatype, so `nonisolated` costs nothing.
// - **A scope with a written-out `init()` needs nothing**, because
//   `UserDefaultScope` refines `SendableMetatype`. Without that, the `init()`
//   is main-actor isolated, the conformance with it, and every use from
//   `nonisolated` code fails with `main actor-isolated conformance of
//   'ExplicitInitializerDefaults' to 'UserDefaultScope' cannot be used in
//   nonisolated context`. A scope whose `init()` is implicit compiled either
//   way. A public scope must write its `init()`, so this is the common case.
//
// This is a file of its own rather than part of `main.swift`, whose top-level
// declarations behave differently (see `UploadLogging.swift`).

struct IsolationGuardDefaults: UserDefaultScope {
    let launchCount = UserDefaultKey("default-isolation-guard.scopedLaunchCount", defaultValue: 0)
}

struct ExplicitInitializerDefaults: UserDefaultScope {
    init() {}

    let theme = UserDefaultKey("default-isolation-guard.theme", defaultValue: "system")
}

nonisolated extension UserDefaultScopes {
    var isolationGuard: IsolationGuardDefaults.Type { IsolationGuardDefaults.self }
    var explicitInitializer: ExplicitInitializerDefaults.Type { ExplicitInitializerDefaults.self }
}

nonisolated final class ScopedPreferences: Sendable {
    @UserDefault(\.isolationGuard, key: \.launchCount)
    var launchCount: Int

    @UserDefault(\.explicitInitializer, key: \.theme)
    var theme: String
}

nonisolated func readScopedPreferences(_ preferences: ScopedPreferences) -> Int {
    UserDefaults.scoped.isolationGuard.launchCount = preferences.launchCount + 1
    UserDefaults.scoped.explicitInitializer.theme = preferences.theme
    return UserDefaults.scoped.isolationGuard.launchCount
}
