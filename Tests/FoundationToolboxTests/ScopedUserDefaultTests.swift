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

struct DirectReadTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.directRead"
    let greeting = UserDefaultKey("Greeting", defaultValue: "hello")
}

struct DirectWriteTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.directWrite"
    let launchCount = UserDefaultKey("LaunchCount", defaultValue: 0)
}

struct DirectRemoveTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.directRemove"
    let refreshToken = UserDefaultKey<String?>("RefreshToken")
}

struct DirectUndecodableTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.directUndecodable"
    let launchCount = UserDefaultKey("LaunchCount", defaultValue: 7)
}

struct DirectAndStorageTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.directAndStorage"
    let theme = UserDefaultKey("Theme", defaultValue: "system")
}

struct MacroPropertyTestDefaults: UserDefaultScope {
    static let suite: String? = "com.frameworktoolbox.test.ScopedUserDefaultTests.macroProperty"
    let counter = UserDefaultKey("Counter", defaultValue: 1)
}

final class MacroPropertyHolder {
    @UserDefault(\.macroPropertyTest, key: \.counter)
    var counter: Int
}

extension UserDefaultScopes {
    var standardSuiteTest: StandardSuiteTestDefaults.Type { StandardSuiteTestDefaults.self }
    var storageDefaultTest: StorageDefaultTestDefaults.Type { StorageDefaultTestDefaults.self }
    var storageSuiteTest: StorageSuiteTestDefaults.Type { StorageSuiteTestDefaults.self }
    var storageRoundTripTest: StorageRoundTripTestDefaults.Type { StorageRoundTripTestDefaults.self }
    var directReadTest: DirectReadTestDefaults.Type { DirectReadTestDefaults.self }
    var directWriteTest: DirectWriteTestDefaults.Type { DirectWriteTestDefaults.self }
    var directRemoveTest: DirectRemoveTestDefaults.Type { DirectRemoveTestDefaults.self }
    var directUndecodableTest: DirectUndecodableTestDefaults.Type { DirectUndecodableTestDefaults.self }
    var directAndStorageTest: DirectAndStorageTestDefaults.Type { DirectAndStorageTestDefaults.self }
    var macroPropertyTest: MacroPropertyTestDefaults.Type { MacroPropertyTestDefaults.self }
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

    // MARK: - Direct access

    @Test func scopedReadReturnsDefaultWhenAbsent() {
        removeSuite(of: DirectReadTestDefaults.self)
        defer { removeSuite(of: DirectReadTestDefaults.self) }

        #expect(UserDefaults.scoped.directReadTest.greeting == "hello")
    }

    @Test func scopedWriteIsVisibleToUserDefaults() {
        removeSuite(of: DirectWriteTestDefaults.self)
        defer { removeSuite(of: DirectWriteTestDefaults.self) }

        UserDefaults.scoped.directWriteTest.launchCount = 5

        #expect(UserDefaults.scoped.directWriteTest.launchCount == 5)
        let suiteStore = UserDefaults(suiteName: DirectWriteTestDefaults.suite)
        #expect(suiteStore?.integer(forKey: "LaunchCount") == 5)
    }

    @Test func scopedWriteOfNilRemovesTheKey() {
        removeSuite(of: DirectRemoveTestDefaults.self)
        defer { removeSuite(of: DirectRemoveTestDefaults.self) }

        UserDefaults.scoped.directRemoveTest.refreshToken = "token"
        #expect(UserDefaults.scoped.directRemoveTest.refreshToken == "token")

        UserDefaults.scoped.directRemoveTest.refreshToken = nil
        #expect(UserDefaults.scoped.directRemoveTest.refreshToken == nil)
        let store = UserDefaultStores.store(forSuite: DirectRemoveTestDefaults.suite).store
        #expect(store.object(forKey: "RefreshToken") == nil)
    }

    @Test func scopedReadFallsBackToDefaultOnUndecodableObject() {
        removeSuite(of: DirectUndecodableTestDefaults.self)
        defer { removeSuite(of: DirectUndecodableTestDefaults.self) }

        let store = UserDefaultStores.store(forSuite: DirectUndecodableTestDefaults.suite).store
        store.set("not a number", forKey: "LaunchCount")

        #expect(UserDefaults.scoped.directUndecodableTest.launchCount == 7)
    }

    /// A direct write goes through the instance the storage observes, so the
    /// storage's cache and publisher follow it.
    @Test func scopedWriteRefreshesAndPublishesThroughStorageOnTheSameScope() async throws {
        removeSuite(of: DirectAndStorageTestDefaults.self)
        defer { removeSuite(of: DirectAndStorageTestDefaults.self) }

        let storage = UserDefaultStorage(\.directAndStorageTest, key: \.theme)
        storage.set("light")
        #expect(storage.get() == "light")

        let received = PublishedValues<String>()
        let cancellable = storage.publisher.sink { received.append($0) }
        UserDefaults.scoped.directAndStorageTest.theme = "dark"
        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(storage.get() == "dark")
        #expect(received.values == ["dark"])
        cancellable.cancel()
    }

    // MARK: - The macro

    @Test func macroPropertyReadsAndWritesThroughScope() {
        removeSuite(of: MacroPropertyTestDefaults.self)
        defer { removeSuite(of: MacroPropertyTestDefaults.self) }

        let holder = MacroPropertyHolder()
        #expect(holder.counter == 1)

        holder.counter = 4
        #expect(UserDefaults.scoped.macroPropertyTest.counter == 4)

        UserDefaults.scoped.macroPropertyTest.counter = 9
        #expect(holder.counter == 9)
    }
}

private final class PublishedValues<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element] = []

    var values: [Element] {
        lock.withLock { storage }
    }

    func append(_ value: Element) {
        lock.withLock { storage.append(value) }
    }
}
