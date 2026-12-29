import FoundationToolbox

// `KeyValueObservable` conforms to `Observable` and is only useful together with
// `withObservationTracking`, both from Observation. Foundation re-exports that
// module and `FoundationToolbox` re-exports Foundation, so the one import has to
// be enough here. See `main.swift` for why nothing else may be imported.

@available(SwiftStdlib 5.9, *)
internal func exerciseKeyValueObservables() {
    let progress = Progress(totalUnitCount: 2)
    let observable = KeyValueObservable(progress)
    withObservationTracking {
        print("completed:", observable.completedUnitCount)
    } onChange: {
        print("completed units changed")
    }
    observable.completedUnitCount = 1
}
