import FoundationToolbox
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

// `KeyValueObservable` in a module whose default isolation is the main actor.
// Both directions have to compile: wrapping an object that belongs to the main
// actor, whose key paths can only be formed there, and following a `Sendable`
// one from `nonisolated` code, which takes the wrapper's conditional `Sendable`
// conformance — the closure `Observations` takes is `@Sendable`.
//
// A file of its own rather than part of `main.swift`, whose top-level
// declarations behave differently (see `UploadLogging.swift`).

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
@available(SwiftStdlib 5.9, *)
@Observable
final class SystemAppearance {
    private let application = KeyValueObservable(NSApplication.shared)

    var isDark: Bool {
        application.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

@available(SwiftStdlib 5.9, *)
func rename(_ window: KeyValueObservable<NSWindow>, to title: String) -> Bool? {
    window.title = title
    return window.value(for: \.contentView?.isHidden)
}
#endif

@available(SwiftStdlib 5.9, *)
nonisolated func isFinished(_ progress: KeyValueObservable<Progress>) -> Bool {
    withObservationTracking {
        progress.isFinished
    } onChange: {}
}

@available(SwiftStdlib 6.2, *)
nonisolated func fractionsCompleted(of progress: KeyValueObservable<Progress>) -> Observations<Double, Never> {
    Observations { progress.fractionCompleted }
}
