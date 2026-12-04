import CoreFoundation
import Foundation
import Testing
import CoreFoundationToolbox

/// Regression tests for wrappers carried over from SwiftCF that called the wrong
/// CoreFoundation function or trusted a CoreFoundation result too far.
@Suite("CoreFoundation wrapper regressions")
struct CoreFoundationWrapperRegressionTests {

    // MARK: - CFDictionary

    @Test("contains(key:) finds a key that is present")
    func dictionaryContainsPresentKey() {
        let dictionary = ["presentKey": 1] as CFDictionary
        #expect(dictionary.box.contains(key: "presentKey" as CFString))
    }

    @Test("contains(key:) does not match a value that equals the key looked up")
    func dictionaryContainsKeyIgnoresValues() {
        let dictionary = ["someKey": "storedValue"] as CFDictionary
        #expect(!dictionary.box.contains(key: "storedValue" as CFString))
    }

    // MARK: - CFAttributedString

    @Test("Looking up an attribute that is not set does not crash")
    func attributeLookupOfAbsentAttributeDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            let attributedString = CFAttributedStringCreate(nil, "plain text" as CFString, [:] as CFDictionary)!
            _ = attributedString.box.attribute(at: 0, name: "AbsentAttribute")
        }
    }

    @Test("An attribute that is not set reads as nil")
    func absentAttributeIsNil() throws {
        let attributedString = try #require(CFAttributedStringCreate(nil, "plain text" as CFString, [:] as CFDictionary))
        #expect(attributedString.box.attribute(at: 0, name: "AbsentAttribute") == nil)
    }

    @Test("An attribute that is set reads back with its range")
    func presentAttributeIsReturned() throws {
        let attributes = ["MarkedAttribute": "marked"] as CFDictionary
        let attributedString = try #require(CFAttributedStringCreate(nil, "marked text" as CFString, attributes))
        let lookup = try #require(attributedString.box.attribute(at: 3, name: "MarkedAttribute"))
        #expect(lookup.attribute as? String == "marked")
        #expect(lookup.effectiveRange.location == 0)
        #expect(lookup.effectiveRange.length == 11)
    }

    // MARK: - CFRunLoop

    @Test("contains(timer:mode:) reports whether the timer was added")
    func runLoopContainsAddedTimer() throws {
        let runLoop = CFRunLoopGetCurrent()!
        let timer = try #require(CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 3600, 0, 0, 0) { _ in })
        let mode = CFRunLoopMode.defaultMode!
        #expect(!runLoop.box.contains(timer: timer, mode: mode))
        runLoop.box.add(timer: timer, mode: mode)
        defer { CFRunLoopTimerInvalidate(timer) }
        #expect(runLoop.box.contains(timer: timer, mode: mode))
    }

    // MARK: - Toll-free casting

    @Test("A number is not cast to CFBoolean")
    func numberIsNotCastToBoolean() {
        #expect(CFBoolean.box.cast(NSNumber(value: 42)) == nil)
    }

    @Test("A boolean is cast to CFBoolean")
    func booleanIsCastToBoolean() {
        #expect(CFBoolean.box.cast(kCFBooleanTrue as Any) != nil)
    }

    @Test("A Foundation object that is not toll-free bridged is not cast to a CoreFoundation type")
    func bundleIsNotCastToCFBundle() {
        #expect(CFBundle.box.cast(Bundle.main) == nil)
    }
}
