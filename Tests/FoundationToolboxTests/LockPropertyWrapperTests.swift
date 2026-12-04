import Foundation
import Testing

@testable import FoundationToolbox

/// A read-modify-write through a lock-backed property wrapper — `count += 1`,
/// `array.append(_:)` — has to happen under one acquisition of the lock, or two
/// threads read the same old value and one update is lost.
///
/// Counting increments alone does not show it reliably: a thread that releases
/// a lock after reading usually takes it straight back to write, before any
/// waiting thread wakes. So the mutation below stays inside the
/// read-modify-write for a while and counts how many threads are in there at
/// once; the lock must keep that at one.
@Suite("Lock property wrappers")
struct LockPropertyWrapperTests {
    private final class LockedValue: @unchecked Sendable {
        @Lock var value = LingeringMutationValue()
    }

    private final class RecursivelyLockedValue: @unchecked Sendable {
        @RecursiveLock var value = LingeringMutationValue()
    }

    private final class BarrierProtectedValue: @unchecked Sendable {
        @ConcurrentBarrier var value = LingeringMutationValue()
    }

    private final class BarrierProtectedCount: @unchecked Sendable {
        @ConcurrentBarrier var count = 0
    }

    @Test("@Lock runs a read-modify-write on one thread at a time")
    func lockSerializesMutations() {
        let tracker = ConcurrentMutationTracker()
        let lockedValue = LockedValue()
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            lockedValue.value.mutateLingering(tracker)
        }
        #expect(tracker.maximumConcurrentMutations == 1)
        #expect(lockedValue.value.mutationCount == 2)
    }

    @Test("@RecursiveLock runs a read-modify-write on one thread at a time")
    func recursiveLockSerializesMutations() {
        let tracker = ConcurrentMutationTracker()
        let lockedValue = RecursivelyLockedValue()
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            lockedValue.value.mutateLingering(tracker)
        }
        #expect(tracker.maximumConcurrentMutations == 1)
        #expect(lockedValue.value.mutationCount == 2)
    }

    @Test("@ConcurrentBarrier runs a read-modify-write on one thread at a time")
    func concurrentBarrierSerializesMutations() {
        let tracker = ConcurrentMutationTracker()
        let protectedValue = BarrierProtectedValue()
        DispatchQueue.concurrentPerform(iterations: 2) { _ in
            protectedValue.value.mutateLingering(tracker)
        }
        #expect(tracker.maximumConcurrentMutations == 1)
        #expect(protectedValue.value.mutationCount == 2)
    }

    @Test("@ConcurrentBarrier does not lose concurrent increments")
    func concurrentBarrierKeepsEveryIncrement() {
        let protectedCount = BarrierProtectedCount()
        DispatchQueue.concurrentPerform(iterations: 10_000) { _ in
            protectedCount.count += 1
        }
        #expect(protectedCount.count == 10_000)
    }

    @Test("A read made right after an asynchronous mutation sees it")
    func readAfterAsynchronousMutationSeesIt() {
        let barrier = ConcurrentBarrier(wrappedValue: 0)
        barrier.mutate { $0 += 1 }
        #expect(barrier.get() == 1)
    }

    @Test("The completion of an asynchronous write can read the barrier")
    func completionCanReadTheBarrier() async {
        await #expect(processExitsWith: .success) {
            if !completionOfAsynchronousWriteReadsTheBarrier() {
                exit(3)
            }
        }
    }
}

/// Writes through `set(_:completion:)` and reads the barrier from the
/// completion; `false` when the completion did not finish within ten seconds.
/// A function of its own because an exit test's body is asynchronous, where a
/// semaphore wait is not allowed.
private func completionOfAsynchronousWriteReadsTheBarrier() -> Bool {
    let barrier = ConcurrentBarrier(wrappedValue: 0)
    let completed = DispatchSemaphore(value: 0)
    barrier.set(1) {
        _ = barrier.get()
        completed.signal()
    }
    return completed.wait(timeout: .now() + 10) == .success
}

/// A value whose mutation lingers long enough for a racing thread to enter it
/// too, unless a lock keeps that thread out.
private struct LingeringMutationValue: Sendable {
    private(set) var mutationCount = 0

    mutating func mutateLingering(_ tracker: ConcurrentMutationTracker) {
        tracker.enter()
        Thread.sleep(forTimeInterval: 0.1)
        mutationCount += 1
        tracker.leave()
    }
}

private final class ConcurrentMutationTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var currentMutations = 0
    private var maximumMutations = 0

    var maximumConcurrentMutations: Int {
        lock.withLock { maximumMutations }
    }

    func enter() {
        lock.withLock {
            currentMutations += 1
            maximumMutations = max(maximumMutations, currentMutations)
        }
    }

    func leave() {
        lock.withLock { currentMutations -= 1 }
    }
}
