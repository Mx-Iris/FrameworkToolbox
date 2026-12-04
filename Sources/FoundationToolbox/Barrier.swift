import Foundation

@propertyWrapper
public struct MainBarrier<Value>: @unchecked Sendable {
    private var _wrappedValue: Value

    public var wrappedValue: Value {
        set {
            sync {
                _wrappedValue = newValue
            }
        }
        get {
            sync {
                _wrappedValue
            }
        }
    }

    public init(wrappedValue: Value) {
        self._wrappedValue = wrappedValue
    }

    private func sync<T>(_ perform: () -> T) -> T {
        if Thread.isMainThread {
            return perform()
        } else {
            return DispatchQueue.main.sync {
                return perform()
            }
        }
    }
}

extension MainBarrier: Equatable where Value: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.wrappedValue == rhs.wrappedValue
    }
}

extension MainBarrier: Hashable where Value: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(wrappedValue)
    }
}

extension MainBarrier: Codable where Value: Codable {
    public init(from decoder: any Decoder) throws {
        try self.init(wrappedValue: Value(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }
}

/// A value that many threads read at once and one thread at a time writes.
///
/// Reads share a reader-writer lock; writes, and every read-modify-write
/// through `wrappedValue` (`count += 1`, `array.append(_:)`), hold it
/// exclusively for the whole mutation. ``set(_:completion:)`` and
/// ``mutate(_:)`` return at once and apply the change in order on a private
/// serial queue; any read or write made afterwards first waits for the changes
/// already handed over, so a thread always sees its own earlier writes.
///
/// The completion of ``set(_:completion:)`` runs after the lock is released,
/// so it may read or write the barrier. A mutation closure runs with the lock
/// held and must not touch the barrier: that stops with a precondition failure
/// instead of deadlocking.
@propertyWrapper
public final class ConcurrentBarrier<Value>: @unchecked Sendable {
    private let readWriteLock: UnsafeMutablePointer<pthread_rwlock_t>

    /// Applies ``set(_:completion:)`` and ``mutate(_:)`` in the order they
    /// were called.
    private let asynchronousWriteQueue = DispatchQueue(label: "com.JH.BarrierPropertyWrapper")
    private let asynchronousWriteQueueKey = DispatchSpecificKey<Void>()

    private var _wrappedValue: Value

    public init(wrappedValue: Value) {
        self._wrappedValue = wrappedValue
        readWriteLock = .allocate(capacity: 1)
        readWriteLock.initialize(to: pthread_rwlock_t())
        pthread_rwlock_init(readWriteLock, nil)
        asynchronousWriteQueue.setSpecific(key: asynchronousWriteQueueKey, value: ())
    }

    deinit {
        pthread_rwlock_destroy(readWriteLock)
        readWriteLock.deinitialize(count: 1)
        readWriteLock.deallocate()
    }

    public var wrappedValue: Value {
        get {
            withReadLock { _wrappedValue }
        }
        set {
            withWriteLock { _wrappedValue = newValue }
        }
        _modify {
            waitForHandedOverWrites()
            lockForWriting()
            defer { unlock() }
            yield &_wrappedValue
        }
    }

    public var projectedValue: ConcurrentBarrier<Value> {
        return self
    }

    public func get() -> Value {
        withReadLock { _wrappedValue }
    }

    public func set(_ newValue: Value) {
        withWriteLock { _wrappedValue = newValue }
    }

    public func set(_ newValue: Value, completion: @escaping () -> Void) {
        asynchronousWriteQueue.async {
            self.withWriteLock { self._wrappedValue = newValue }
            completion()
        }
    }

    public func mutate(_ mutation: @escaping (inout Value) -> Void) {
        asynchronousWriteQueue.async {
            self.withWriteLock { mutation(&self._wrappedValue) }
        }
    }

    public func mutateAndReturn<MutationResult>(_ mutation: @escaping (inout Value) -> MutationResult) -> MutationResult {
        withWriteLock { mutation(&_wrappedValue) }
    }

    // MARK: Locking

    private func withReadLock<BodyResult>(_ body: () throws -> BodyResult) rethrows -> BodyResult {
        waitForHandedOverWrites()
        let lockResult = pthread_rwlock_rdlock(readWriteLock)
        precondition(lockResult == 0, "ConcurrentBarrier was read from inside one of its own mutations (pthread_rwlock_rdlock returned \(lockResult))")
        defer { unlock() }
        return try body()
    }

    private func withWriteLock<BodyResult>(_ body: () throws -> BodyResult) rethrows -> BodyResult {
        waitForHandedOverWrites()
        lockForWriting()
        defer { unlock() }
        return try body()
    }

    private func lockForWriting() {
        let lockResult = pthread_rwlock_wrlock(readWriteLock)
        precondition(lockResult == 0, "ConcurrentBarrier was accessed from inside one of its own mutations (pthread_rwlock_wrlock returned \(lockResult))")
    }

    private func unlock() {
        pthread_rwlock_unlock(readWriteLock)
    }

    /// Waits until every ``set(_:completion:)`` and ``mutate(_:)`` called
    /// before has been applied, so that a thread reads its own writes. On the
    /// write queue itself they already have been, and waiting would deadlock.
    private func waitForHandedOverWrites() {
        guard DispatchQueue.getSpecific(key: asynchronousWriteQueueKey) == nil else { return }
        asynchronousWriteQueue.sync {}
    }
}

extension ConcurrentBarrier: Equatable where Value: Equatable {
    public static func == (lhs: ConcurrentBarrier, rhs: ConcurrentBarrier) -> Bool {
        lhs.wrappedValue == rhs.wrappedValue
    }
}

extension ConcurrentBarrier: Hashable where Value: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(wrappedValue)
    }
}

extension ConcurrentBarrier: Codable where Value: Codable {
    public convenience init(from decoder: any Decoder) throws {
        try self.init(wrappedValue: Value(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }
}
