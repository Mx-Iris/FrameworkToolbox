import Foundation
import FoundationToolbox
import Testing

@Suite("KeyValueObservable")
struct KeyValueObservableTests {
    // MARK: - One property

    @available(SwiftStdlib 5.9, *)
    @Test func changingAReadPropertyIsReported() {
        let track = Track()
        let observable = KeyValueObservable(track)

        let reports = countReports(reading: { _ = observable.title }, during: { track.title = "Overture" })

        #expect(reports == 1)
        #expect(observable.title == "Overture")
    }

    /// Why the observation does not ask for `.prior`: a reader that reads again
    /// as soon as it is told must not get the old value back.
    @available(SwiftStdlib 5.9, *)
    @Test func theNewValueIsInPlaceWhenAChangeIsReported() {
        let track = Track()
        let observable = KeyValueObservable(track)
        let ratingsWhenReported = Mutex<[Int]>([])

        withObservationTracking {
            _ = observable.rating
        } onChange: {
            ratingsWhenReported.withLock { $0.append(track.rating) }
        }
        track.rating = 3

        #expect(ratingsWhenReported.withLock { $0 } == [3])
    }

    @available(SwiftStdlib 5.9, *)
    @Test func changingAPropertyThatWasNotReadIsNotReported() {
        let track = Track()
        let observable = KeyValueObservable(track)
        // Observed, but not read by the tracked closure below.
        _ = observable.rating

        let reports = countReports(reading: { _ = observable.title }, during: { track.rating = 3 })

        #expect(reports == 0)
    }

    @available(SwiftStdlib 5.9, *)
    @Test func writingThroughTheWrapperChangesTheObjectAndIsReported() {
        let track = Track()
        let observable = KeyValueObservable(track)

        let reports = countReports(reading: { _ = observable.title }, during: { observable.title = "Overture" })

        #expect(reports == 1)
        #expect(track.title == "Overture")
    }

    @available(SwiftStdlib 5.9, *)
    @Test func aPropertyDerivedFromAnotherKeyIsReportedWhenThatKeyChanges() {
        let track = Track()
        let observable = KeyValueObservable(track)

        let reports = countReports(reading: { _ = observable.isFavorite }, during: { track.rating = 5 })

        #expect(reports == 1)
        #expect(observable.isFavorite)
    }

    @available(SwiftStdlib 5.9, *)
    @Test func readingAPropertyObjectiveCCannotSeeStopsTheProcessAndSaysWhy() async throws {
        let result = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = KeyValueObservable(Track()).notes
        }

        // The message also has to survive an optimized build.
        let errorOutput = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(errorOutput.contains("is not visible to Objective-C"))
    }

    // MARK: - Several levels

    @available(SwiftStdlib 5.9, *)
    @Test func aKeyPathIsReportedWhenAnObjectAlongItIsReplaced() {
        let track = Track()
        track.album = Album(name: "First")
        let observable = KeyValueObservable(track)

        let reports = countReports(
            reading: { _ = observable.value(for: \.album?.name) },
            during: { track.album = Album(name: "Second") }
        )

        #expect(reports == 1)
        #expect(observable.value(for: \.album?.name) == "Second")
    }

    @available(SwiftStdlib 5.9, *)
    @Test func aKeyPathIsReportedWhenItsLastPropertyChanges() {
        let track = Track()
        let album = Album(name: "First")
        track.album = album
        let observable = KeyValueObservable(track)

        let reports = countReports(
            reading: { _ = observable.value(for: \.album?.name) },
            during: { album.name = "Renamed" }
        )

        #expect(reports == 1)
        #expect(observable.value(for: \.album?.name) == "Renamed")
    }

    @available(SwiftStdlib 5.9, *)
    @Test func memberAccessFollowsOnlyTheFirstLevel() {
        let track = Track()
        let album = Album(name: "First")
        track.album = album
        let observable = KeyValueObservable(track)

        let reports = countReports(reading: { _ = observable.album?.name }, during: { album.name = "Renamed" })

        #expect(reports == 0)
    }

    /// The contract `value(for:)` documents: unlike the last property of a key
    /// path, one before it cannot get away with never reporting a change.
    @available(SwiftStdlib 5.9, *)
    @Test func replacingAnObjectAlongAKeyPathWithoutANotificationStopsTheProcess() async throws {
        let result = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            autoreleasepool {
                let track = SilentTrack()
                let observable = KeyValueObservable(track)
                _ = observable.value(for: \.album?.name)
                // An optimized build would otherwise release the wrapper, and
                // end the observation, before the replacement.
                withExtendedLifetime(observable) {
                    track.album = Album(name: "Second")
                }
            }
        }

        // Foundation's own reason, so that no other crash passes for this one.
        let errorOutput = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(errorOutput.contains("Cannot remove an observer"))
    }

    /// Observing calls the object's getters, so it must not happen under the
    /// wrapper's lock.
    @available(SwiftStdlib 5.9, *)
    @Test func aGetterCanReadThroughTheWrapperThatIsStartingToObserveIt() async {
        await #expect(processExitsWith: .success) {
            autoreleasepool {
                let track = SelfReadingTrack()
                let observable = KeyValueObservable(track)
                track.observable = observable
                _ = observable.value(for: \.album?.name)
            }
        }
    }

    // MARK: - Lifetime

    @available(SwiftStdlib 5.9, *)
    @Test func aPropertyIsObservedOnceHoweverOftenItIsRead() {
        let track = Track()
        let observable = KeyValueObservable(track)

        for _ in 0 ..< 5 { _ = observable.title }
        _ = observable.value(for: \.title)

        #expect(track.observedKeyPaths == ["title"])
    }

    @available(SwiftStdlib 5.9, *)
    @Test func releasingTheWrapperEndsTheObservation() {
        let track = Track()
        autoreleasepool {
            let observable = KeyValueObservable(track)
            _ = observable.title
            withExtendedLifetime(observable) {
                #expect(track.observationInfo != nil)
            }
        }

        #expect(track.observationInfo == nil)
    }

    @available(SwiftStdlib 5.9, *)
    @Test func theWrapperAndTheObjectAreReleased() {
        weak var releasedTrack: Track?
        weak var releasedObservable: KeyValueObservable<Track>?
        autoreleasepool {
            let track = Track()
            let observable = KeyValueObservable(track)
            _ = observable.title
            releasedTrack = track
            releasedObservable = observable
        }

        #expect(releasedObservable == nil)
        #expect(releasedTrack == nil)
    }

    /// An `Operation` keeps its own `observationInfo`, and for such an object
    /// `NSKeyValueObservation` holds an unretained pointer: ending an observation
    /// after the object is gone uses freed memory, which rarely fails outright.
    /// So this checks the order itself, at the moment the object goes.
    @available(SwiftStdlib 5.9, *)
    @Test func theObservationEndsBeforeTheObjectIsReleased() {
        let wasObservedWhenReleased = Mutex<Bool?>(nil)
        autoreleasepool {
            let observable = KeyValueObservable(ExportOperation { isObserved in
                wasObservedWhenReleased.withLock { $0 = isObserved }
            })
            _ = observable.exportedFileCount
            // Drained here: a reference left in the outer pool would outlive the
            // wrapper, which then is not the last owner.
            let isObserved = autoreleasepool { observable.object.observationInfo != nil }
            #expect(isObserved)
        }

        #expect(wasObservedWhenReleased.withLock { $0 } == false)
    }

    @available(SwiftStdlib 5.9, *)
    @Test func releasingTheLastOwnerEndsTheObservationOfAnObjectAlongAKeyPath() {
        let album = Album(name: "First")
        autoreleasepool {
            let observable = KeyValueObservable(Track(album: album))
            _ = observable.value(for: \.album?.name)
            withExtendedLifetime(observable) {
                #expect(album.observationInfo != nil)
            }
        }

        #expect(album.observationInfo == nil)
    }

    // MARK: - Threads

    @available(SwiftStdlib 5.9, *)
    @Test func aChangeOnAnotherThreadIsReportedWithItsValueInPlace() async {
        let clock = PlaybackClock()
        let observable = KeyValueObservable(clock)
        let positionsWhenReported = Mutex<[Int]>([])

        withObservationTracking {
            _ = observable.position
        } onChange: {
            positionsWhenReported.withLock { $0.append(clock.position) }
        }
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                clock.position = 7
                continuation.resume()
            }
        }

        #expect(positionsWhenReported.withLock { $0 } == [7])
    }

    /// Threads racing to read a property for the first time each start an
    /// observation and only one is kept, so every reader has to end up on that
    /// one. Many rounds, because a single one rarely collides.
    @available(SwiftStdlib 5.9, *)
    @Test func everyThreadRacingOnTheFirstReadHearsTheChange() {
        let threadCount = 8
        for round in 0 ..< 500 {
            let clock = PlaybackClock()
            let observable = KeyValueObservable(clock)
            let reports = Mutex(0)

            DispatchQueue.concurrentPerform(iterations: threadCount) { _ in
                withObservationTracking {
                    _ = observable.position
                } onChange: {
                    reports.withLock { $0 += 1 }
                }
            }
            clock.position = 1

            let reportCount = reports.withLock { $0 }
            #expect(reportCount == threadCount, "round \(round)")
            guard reportCount == threadCount else { return }
        }
    }

    // MARK: - Observations

    @available(SwiftStdlib 6.2, *)
    @Test func observationsYieldsTheNewValues() async {
        let clock = PlaybackClock()
        let observable = KeyValueObservable(clock)
        var positions = Observations { observable.position }.makeAsyncIterator()

        #expect(await positions.next() == 0)
        clock.position = 1
        #expect(await positions.next() == 1)
        clock.position = 2
        #expect(await positions.next() == 2)
    }
}

// MARK: - Fixtures

/// Notified automatically: Foundation reports every call of a `dynamic` setter.
private final class Track: NSObject, @unchecked Sendable {
    @objc dynamic var title = "Untitled"
    @objc dynamic var rating = 0
    @objc dynamic var album: Album?

    /// Has no notification of its own and changes with `rating`.
    @objc var isFavorite: Bool { rating >= 4 }

    @objc class func keyPathsForValuesAffectingIsFavorite() -> Set<String> { ["rating"] }

    /// Not `@objc`, so key-value observing has no name for it.
    var notes = ""

    private(set) var observedKeyPaths: [String] = []

    init(album: Album? = nil) {
        self.album = album
    }

    override func addObserver(
        _ observer: NSObject,
        forKeyPath keyPath: String,
        options: NSKeyValueObservingOptions = [],
        context: UnsafeMutableRawPointer?
    ) {
        observedKeyPaths.append(keyPath)
        super.addObserver(observer, forKeyPath: keyPath, options: options, context: context)
    }
}

private final class Album: NSObject {
    @objc dynamic var name: String

    init(name: String) {
        self.name = name
    }
}

/// Its `album` is `@objc` but not `dynamic`, so replacing it notifies nobody.
private final class SilentTrack: NSObject {
    @objc var album: Album? = Album(name: "First")
}

@available(SwiftStdlib 5.9, *)
private final class SelfReadingTrack: NSObject {
    weak var observable: KeyValueObservable<SelfReadingTrack>?

    @objc dynamic var title = "Untitled"

    private let storedAlbum = Album(name: "First")

    @objc var album: Album? {
        _ = observable?.title
        return storedAlbum
    }
}

/// Reports, as it is released, whether something still observes it.
private final class ExportOperation: Operation, @unchecked Sendable {
    @objc dynamic var exportedFileCount = 0

    private let onRelease: (_ isObserved: Bool) -> Void

    init(onRelease: @escaping (_ isObserved: Bool) -> Void) {
        self.onRelease = onRelease
    }

    deinit {
        onRelease(observationInfo != nil)
    }
}

/// Safe to change on one thread while another reads it.
private final class PlaybackClock: NSObject, @unchecked Sendable {
    private let storedPosition = Mutex(0)

    @objc dynamic var position: Int {
        get { storedPosition.withLock { $0 } }
        set { storedPosition.withLock { $0 = newValue } }
    }
}

/// How often `change` is reported to a reader of `read`. Tracking ends with the
/// first report, so the answer is 0 or 1.
@available(SwiftStdlib 5.9, *)
private func countReports(reading read: () -> Void, during change: () -> Void) -> Int {
    let reports = Mutex(0)
    withObservationTracking(read) {
        reports.withLock { $0 += 1 }
    }
    change()
    return reports.withLock { $0 }
}
