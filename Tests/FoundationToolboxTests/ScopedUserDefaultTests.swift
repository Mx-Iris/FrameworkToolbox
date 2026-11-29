import Foundation
import Combine
import Testing

@testable import FoundationToolbox

// Tests run in parallel and a scope's suite is fixed at compile time, so each
// test that writes gets a scope, and with it a suite, of its own: removing one
// test's domain cannot then wipe the keys another test is using, and a write
// in one test cannot reach the publisher another test is watching.

private func removeSuite<Scope: UserDefaultScope>(of scopeType: Scope.Type) {
    if let suite = Scope.suite {
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

struct StandardSuiteTestDefaults: UserDefaultScope {
    let untouched = UserDefaultKey("ScopedUserDefaultTests.untouched", defaultValue: 0)
}

struct StorageDefaultTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.storageDefault"
    let greeting = UserDefaultKey("Greeting", defaultValue: "hello")
}

struct StorageSuiteTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.storageSuite"
    let launchCount = UserDefaultKey("LaunchCount", defaultValue: 0)
}

struct StorageRoundTripTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.storageRoundTrip"
    let lastOpened = UserDefaultKey<Date?>("LastOpened")
}

extension UserDefaultScopes {
    var standardSuiteTest: StandardSuiteTestDefaults.Type { StandardSuiteTestDefaults.self }
    var storageDefaultTest: StorageDefaultTestDefaults.Type { StorageDefaultTestDefaults.self }
    var storageSuiteTest: StorageSuiteTestDefaults.Type { StorageSuiteTestDefaults.self }
    var storageRoundTripTest: StorageRoundTripTestDefaults.Type { StorageRoundTripTestDefaults.self }
}

@Suite
struct ScopedUserDefaultTests {
    // MARK: - Keys and scopes

    @Test func keyCarriesNameAndDefaultValue() {
        let key = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)

        #expect(key.name == "AutomaticallyUpdate")
        #expect(key.defaultValue == true)
    }

    @Test func optionalKeyDefaultsToNil() {
        let key = UserDefaultKey<Date?>("LastCheckDate")

        #expect(key.name == "LastCheckDate")
        #expect(key.defaultValue == nil)
    }

    @Test func scopeWithoutSuiteUsesStandard() {
        #expect(StandardSuiteTestDefaults.suite == nil)

        let storage = UserDefaultStorage(\.standardSuiteTest, key: \.untouched)
        #expect(storage.underlyingStore === UserDefaults.standard)
    }

    // MARK: - Storage from key paths

    @Test func storageFromKeyPathReadsTheKeysDefaultWhenAbsent() {
        removeSuite(of: StorageDefaultTestDefaults.self)
        defer { removeSuite(of: StorageDefaultTestDefaults.self) }

        let storage = UserDefaultStorage(\.storageDefaultTest, key: \.greeting)

        #expect(storage.get() == "hello")
    }

    @Test func storageFromKeyPathUsesTheScopesSuite() {
        removeSuite(of: StorageSuiteTestDefaults.self)
        defer { removeSuite(of: StorageSuiteTestDefaults.self) }

        let storage = UserDefaultStorage(\.storageSuiteTest, key: \.launchCount)
        storage.set(3)

        let suiteStore = UserDefaults(suiteName: StorageSuiteTestDefaults.suite)
        #expect(suiteStore?.integer(forKey: "LaunchCount") == 3)
        #expect(storage.underlyingStore === UserDefaultStores.store(forSuite: StorageSuiteTestDefaults.suite).store)
    }

    @Test func storageFromKeyPathRoundTripsAndRemovesOnNil() {
        removeSuite(of: StorageRoundTripTestDefaults.self)
        defer { removeSuite(of: StorageRoundTripTestDefaults.self) }

        let storage = UserDefaultStorage(\.storageRoundTripTest, key: \.lastOpened)
        let openedDate = Date(timeIntervalSince1970: 1_700_000_000)

        storage.set(openedDate)
        #expect(storage.get() == openedDate)

        storage.set(nil)
        #expect(storage.get() == nil)
        #expect(storage.underlyingStore.object(forKey: "LastOpened") == nil)
    }
}
