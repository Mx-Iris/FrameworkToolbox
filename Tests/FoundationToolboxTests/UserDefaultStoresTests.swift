import Foundation
import Testing

@testable import FoundationToolbox

@Suite
struct UserDefaultStoresTests {
    @Test func storesForTheSameSuiteAreTheSameInstance() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }

        let first = UserDefaultStores.store(forSuite: suiteName)
        let second = UserDefaultStores.store(forSuite: suiteName)

        #expect(first.store === second.store)
        #expect(first.writeLock === second.writeLock)
        #expect(first.store !== UserDefaults.standard)
        #expect(first.error == nil)
        #expect(second.error == nil)
    }

    @Test func standardIsReturnedForNilSuite() {
        let resolved = UserDefaultStores.store(forSuite: nil)

        #expect(resolved.store === UserDefaults.standard)
        #expect(resolved.error == nil)
        #expect(resolved.writeLock === UserDefaultStores.store(forSuite: nil).writeLock)
    }

    /// A rejected name is not cached, so every storage or direct access that
    /// names it gets the error to report, not only the first one.
    @Test func rejectedSuiteFallsBackToStandardAndReportsEveryTime() {
        for _ in 0..<2 {
            let resolved = UserDefaultStores.store(forSuite: "NSGlobalDomain")
            #expect(resolved.store === UserDefaults.standard)
            #expect(resolved.error == .unresolvedSuite("NSGlobalDomain"))
        }
    }

    @Test func storagesOnTheSameSuiteShareTheirUserDefaults() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }

        let first = UserDefaultStorage<Int>(key: "first", suite: suiteName, defaultValue: 0)
        let second = UserDefaultStorage<Int>(key: "second", suite: suiteName, defaultValue: 0)

        #expect(first.underlyingStore === second.underlyingStore)
    }
}
