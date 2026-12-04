import Foundation
import Combine
import Testing

@testable import FoundationToolbox

@Suite
struct UserDefaultStorageTests {

    // MARK: - Helpers

    /// Creates a storage instance backed by a freshly-generated suite name so
    /// tests stay isolated from one another and from `UserDefaults.standard`.
    /// Returns a cleanup closure that wipes the suite when the test ends.
    private func makeStorage<Value: UserDefaultStorable>(
        key: String = "value",
        defaultValue: Value
    ) -> (UserDefaultStorage<Value>, () -> Void) {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        let storage = UserDefaultStorage<Value>(
            key: key,
            suite: suiteName,
            defaultValue: defaultValue
        )
        let cleanup = {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        return (storage, cleanup)
    }

    // MARK: - Basic round trips

    @Test func defaultIsReturnedWhenKeyAbsent() {
        let (storage, cleanup) = makeStorage(defaultValue: "default")
        defer { cleanup() }
        #expect(storage.get() == "default")
    }

    @Test func stringRoundTrip() {
        let (storage, cleanup) = makeStorage(defaultValue: "default")
        defer { cleanup() }

        storage.set("hello")
        #expect(storage.get() == "hello")

        storage.set("world")
        #expect(storage.get() == "world")
    }

    @Test func intRoundTrip() {
        let (storage, cleanup) = makeStorage(defaultValue: 0)
        defer { cleanup() }

        storage.set(42)
        #expect(storage.get() == 42)
    }

    @Test func boolRoundTrip() {
        let (storage, cleanup) = makeStorage(defaultValue: false)
        defer { cleanup() }

        storage.set(true)
        #expect(storage.get() == true)
        storage.set(false)
        #expect(storage.get() == false)
    }

    @Test func dateRoundTrip() {
        let value = Date(timeIntervalSinceReferenceDate: 1_234_567.89)
        let (storage, cleanup) = makeStorage(defaultValue: Date(timeIntervalSinceReferenceDate: 0))
        defer { cleanup() }

        storage.set(value)
        #expect(storage.get() == value)
    }

    @Test func urlRoundTrip() {
        let value = URL(string: "https://example.com/path?q=1")!
        let fallback = URL(string: "https://default.example.com")!
        let (storage, cleanup) = makeStorage(defaultValue: fallback)
        defer { cleanup() }

        storage.set(value)
        #expect(storage.get() == value)
        // The underlying store sees the absolute string so plist editors stay
        // useful.
        #expect(storage.underlyingStore.string(forKey: "value") == value.absoluteString)
    }

    // MARK: - Optional / removal

    @Test func optionalNilRemovesKey() {
        let (storage, cleanup) = makeStorage(defaultValue: Optional<String>.some("initial"))
        defer { cleanup() }

        storage.set("active")
        #expect(storage.get() == "active")

        storage.set(nil)
        #expect(storage.get() == nil)
        #expect(storage.underlyingStore.object(forKey: "value") == nil)
    }

    // MARK: - Publisher

    @Test func publisherEmitsExactlyOnceOnLocalSet() async throws {
        let (storage, cleanup) = makeStorage(defaultValue: 0)
        defer { cleanup() }

        let received = ReceivedValues<Int>()
        let cancellable = storage.publisher.sink { received.append($0) }

        storage.set(1)
        storage.set(2)
        storage.set(3)

        // didChangeNotification is delivered synchronously inside set(); the
        // suppression flag should prevent any duplicate sends. Give the
        // runloop a tick in case anything is queued.
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(received.values == [1, 2, 3])
        cancellable.cancel()
    }

    @Test func publisherEmitsOnExternalWrite() async throws {
        let (storage, cleanup) = makeStorage(defaultValue: 0)
        defer { cleanup() }

        let received = ReceivedValues<Int>()
        let cancellable = storage.publisher.sink { received.append($0) }

        storage.underlyingStore.set(100, forKey: "value")
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(received.values == [100])
        // The cache picked up the external value too.
        #expect(storage.get() == 100)
        cancellable.cancel()
    }

    @Test func publisherEmitsDefaultOnExternalRemove() async throws {
        let (storage, cleanup) = makeStorage(defaultValue: "default")
        defer { cleanup() }

        storage.set("active")
        let received = ReceivedValues<String>()
        let cancellable = storage.publisher.sink { received.append($0) }

        storage.underlyingStore.removeObject(forKey: "value")
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(received.values == ["default"])
        #expect(storage.get() == "default")
        cancellable.cancel()
    }

    // MARK: - Two storages on one suite

    /// Two storages over the same suite and key — two properties declaring the
    /// same setting, or a property and a direct write through
    /// `UserDefaults.scoped` — must see each other's writes. The reader's cache
    /// is only refreshed by `didChangeNotification`, and the storage observes
    /// the notification from its own `UserDefaults` instance only.
    @Test func storageSeesAWriteMadeByAnotherStorageOnTheSameSuite() async throws {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let reader = UserDefaultStorage<String>(key: "value", suite: suiteName, defaultValue: "default")
        let writer = UserDefaultStorage<String>(key: "value", suite: suiteName, defaultValue: "default")

        writer.set("first")
        // A successful read fills the reader's cache.
        #expect(reader.get() == "first")

        let received = ReceivedValues<String>()
        let cancellable = reader.publisher.sink { received.append($0) }
        writer.set("second")
        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(reader.get() == "second")
        #expect(received.values == ["second"])
        cancellable.cancel()
    }

    /// `didChangeNotification` says that something in the suite changed, not
    /// what. Storages on one suite share one `UserDefaults`, so each of them
    /// hears every write to the suite; one whose own key did not change must
    /// not publish its unchanged value again.
    @Test func storageDoesNotPublishWhenAnotherKeyOnTheSuiteChanges() async throws {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let watched = UserDefaultStorage<String>(key: "watched", suite: suiteName, defaultValue: "default")
        let other = UserDefaultStorage<String>(key: "other", suite: suiteName, defaultValue: "default")
        watched.set("kept")

        let received = ReceivedValues<String>()
        let cancellable = watched.publisher.sink { received.append($0) }
        other.set("changed")
        other.set("changed again")
        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(received.values.isEmpty)
        #expect(watched.get() == "kept")
        cancellable.cancel()
    }

    /// A write posts `didChangeNotification` synchronously, and every storage
    /// on the suite handles it on the writing thread. A storage that held its
    /// own lock while writing would then wait for another storage's lock while
    /// that one, writing on another thread, waited for its own.
    ///
    /// The writers run on a thread of their own so that a deadlock fails the
    /// test after the timeout instead of hanging the run.
    @Test func concurrentWritersOnOneSuiteDoNotDeadlock() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let first = UserDefaultStorage<Int>(key: "first", suite: suiteName, defaultValue: 0)
        let second = UserDefaultStorage<Int>(key: "second", suite: suiteName, defaultValue: 0)

        let writersFinished = DispatchSemaphore(value: 0)
        Thread {
            DispatchQueue.concurrentPerform(iterations: 2_000) { iteration in
                if iteration.isMultiple(of: 2) {
                    first.set(iteration)
                } else {
                    second.set(iteration)
                }
            }
            writersFinished.signal()
        }.start()

        #expect(writersFinished.wait(timeout: .now() + 20) == .success, "the writers deadlocked")
    }

    // MARK: - Error reporting

    @Test func errorHandlerCapturesDecodeFailure() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }

        let store = UserDefaults(suiteName: suiteName)!
        // Pre-seed an incompatible value so the first read mis-decodes.
        store.set("not-an-int", forKey: "value")

        let storage = UserDefaultStorage<Int>(key: "value", suite: suiteName, defaultValue: -1)

        let captured = ReceivedValues<UserDefaultError>()
        storage.errorHandler = { error in
            if let casted = error as? UserDefaultError {
                captured.append(casted)
            }
        }

        #expect(storage.get() == -1)
        #expect(captured.values.contains(.decodingFailed))
    }

    // MARK: - Concurrency

    /// Spins up two writers and a third agent that pokes the underlying
    /// store directly. The test passes if the run does not deadlock and the
    /// final cached value matches the final stored value, and the publisher
    /// never emits a value outside the union of writers' value spaces.
    @Test func concurrentSetIsConsistent() async throws {
        let (storage, cleanup) = makeStorage(defaultValue: -1)
        defer { cleanup() }

        let writerASpace = 0..<200
        let writerBSpace = 1000..<1200
        let externalSpace = 5000..<5050
        let allValues = Set(writerASpace)
            .union(Set(writerBSpace))
            .union(Set(externalSpace))
            .union(Set([-1]))

        let received = ReceivedValues<Int>()
        let cancellable = storage.publisher.sink { received.append($0) }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for value in writerASpace {
                    storage.set(value)
                }
            }
            group.addTask {
                for value in writerBSpace {
                    storage.set(value)
                }
            }
            group.addTask {
                for value in externalSpace {
                    storage.underlyingStore.set(value, forKey: "value")
                }
            }
        }

        try await Task.sleep(nanoseconds: 100_000_000)
        cancellable.cancel()

        let finalCached = storage.get()
        let finalStored = storage.underlyingStore.integer(forKey: "value")
        #expect(finalCached == finalStored)

        for value in received.values {
            #expect(allValues.contains(value), "Publisher emitted unexpected value \(value)")
        }
    }

    // MARK: - Initialization-time errors

    @Test func suiteResolutionErrorFlowsToInitHandler() {
        let captured = ReceivedValues<UserDefaultError>()
        // "NSGlobalDomain" is a reserved name that UserDefaults(suiteName:)
        // refuses; the storage falls back to .standard and reports via the
        // init-supplied handler.
        let storage = UserDefaultStorage<String>(
            key: "value",
            suite: "NSGlobalDomain",
            defaultValue: "default",
            errorHandler: { error in
                if let casted = error as? UserDefaultError {
                    captured.append(casted)
                }
            }
        )
        #expect(storage.underlyingStore === UserDefaults.standard)
        #expect(captured.values.contains { error in
            if case .unresolvedSuite("NSGlobalDomain") = error { return true }
            return false
        })
    }

    // MARK: - Codable

    struct UserPreferences: PlistCodableStorable, Equatable {
        var theme: String
        var notificationsEnabled: Bool
    }

    @Test func codableRoundTrip() {
        let initial = UserPreferences(theme: "system", notificationsEnabled: false)
        let (storage, cleanup) = makeStorage(defaultValue: initial)
        defer { cleanup() }

        let updated = UserPreferences(theme: "dark", notificationsEnabled: true)
        storage.set(updated)
        #expect(storage.get() == updated)
    }

    // MARK: - Values that cannot be encoded

    struct Ratio: PlistCodableStorable, Equatable {
        var value: Double
    }

    @Test("A value JSON cannot encode leaves the stored value as it was")
    func unencodableValueKeepsTheStoredValue() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let storage = UserDefaultStorage<Ratio>(key: "ratio", suite: suiteName, defaultValue: Ratio(value: 0))
        storage.set(Ratio(value: 0.5))

        storage.set(Ratio(value: .nan))

        let reader = UserDefaultStorage<Ratio>(key: "ratio", suite: suiteName, defaultValue: Ratio(value: 0))
        #expect(reader.get() == Ratio(value: 0.5))
        #expect(storage.get() == Ratio(value: 0.5))
    }

    @Test("A value JSON cannot encode is reported and not published")
    func unencodableValueIsReportedAndNotPublished() {
        let reportedErrors = ReceivedValues<any Error>()
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let storage = UserDefaultStorage<Ratio>(
            key: "ratio",
            suite: suiteName,
            defaultValue: Ratio(value: 0),
            errorHandler: { reportedErrors.append($0) }
        )
        let published = ReceivedValues<Ratio>()
        let cancellable = storage.publisher.sink { published.append($0) }

        storage.set(Ratio(value: -.infinity))

        #expect(reportedErrors.values.count == 1)
        #expect(reportedErrors.values.first is EncodingError)
        #expect(published.values.isEmpty)
        cancellable.cancel()
    }

    @Test("A value JSON cannot encode, written through UserDefaults.scoped, leaves the stored value as it was")
    func unencodableScopedValueKeepsTheStoredValue() {
        defer { UserDefaults().removePersistentDomain(forName: RatioScope.suiteName) }
        UserDefaults.scoped.storageRegressionRatios.ratio = Ratio(value: 0.5)

        UserDefaults.scoped.storageRegressionRatios.ratio = Ratio(value: .nan)

        #expect(UserDefaults.scoped.storageRegressionRatios.ratio == Ratio(value: 0.5))
    }

    // MARK: - A write made while another storage is handling the change

    @Test("A storage that corrects a value while another storage writes it leaves both reading the correction")
    func correctionMadeDuringAWriteIsNotLost() {
        let suiteName = "com.frameworktoolbox.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let writer = UserDefaultStorage<String>(key: "value", suite: suiteName, defaultValue: "")
        let corrector = UserDefaultStorage<String>(key: "value", suite: suiteName, defaultValue: "")
        let correction = corrector.publisher.sink { value in
            if value == "rejected" {
                corrector.set("corrected")
            }
        }
        let writerPublished = ReceivedValues<String>()
        let writerSubscription = writer.publisher.sink { writerPublished.append($0) }

        writer.set("rejected")

        #expect(writer.get() == "corrected")
        #expect(corrector.get() == "corrected")
        #expect(writerPublished.values.last == "corrected")
        correction.cancel()
        writerSubscription.cancel()
    }
}

// MARK: - Scope for the encoding test

private struct RatioScope: UserDefaultScope {
    static let suiteName = "com.frameworktoolbox.test.UserDefaultStorageTests.ratios"
    static let suite: String? = suiteName

    let ratio = UserDefaultKey("ratio", defaultValue: UserDefaultStorageTests.Ratio(value: 0))
}

extension UserDefaultScopes {
    fileprivate var storageRegressionRatios: RatioScope.Type { RatioScope.self }
}

// MARK: - Test helper

private final class ReceivedValues<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element] = []

    var values: [Element] {
        lock.withLock { storage }
    }

    func append(_ value: Element) {
        lock.withLock { storage.append(value) }
    }
}
