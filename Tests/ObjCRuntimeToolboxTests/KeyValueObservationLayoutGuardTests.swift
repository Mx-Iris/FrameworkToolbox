#if canImport(ObjectiveC) && os(macOS)
import Testing
@testable import ObjCRuntimeToolbox

/// `DynamicSubclass` keeps an observation removable across a change of isa by
/// reading Foundation's private record of observations. Where that record
/// cannot be read it falls back, silently and on purpose, to refusing a hook
/// on any observed object — so nothing else fails when a new system moves
/// the record. This does.
@Suite("Key-value observation layout guard")
struct KeyValueObservationLayoutGuardTests {

    @Test("removal redirection is available on this system")
    func observationRedirectionIsAvailableOnThisSystem() {
        #expect(
            KeyValueObservationLayout.current != nil,
            "Foundation's private key-value observation record moved; DynamicSubclass has fallen back to refusing hooks on observed objects. Re-read the layout described in DynamicSubclassKeyValueObserving.swift."
        )
    }
}
#endif
