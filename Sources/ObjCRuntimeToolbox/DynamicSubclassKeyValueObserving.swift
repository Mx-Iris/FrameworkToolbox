#if canImport(ObjectiveC)
import Foundation
import ObjectiveC
import os

// MARK: - Key-Value Observation Across a Change of Isa
//
// Foundation files an observation under an `NSKeyValueProperty` looked up by
// the pair (class, key path), the class being the isa at the moment the
// observation is added — seeing through only its own `NSKVONotifying_`
// subclass. A removal looks the property up again by the isa at the moment of
// removal and matches the stored observation by that pointer. A dynamic
// subclass going on or coming off in between therefore leaves an observation
// that did not replace the isa — a key the class notifies by hand, such as
// `NSView`'s `hidden` — impossible to remove: `NSRangeException`, "because it
// is not registered as an observer".
//
// Every dynamic subclass therefore overrides the private primitive every
// removal reaches, `-_removeObserver:forProperty:`, and hands Foundation the
// property the observation was really filed under when it differs from the one
// Foundation looked up. That is decided by reading Foundation's own record of
// the observations, under Foundation's registration lock, which every caller of
// the primitive holds. The same override keeps the isa in step with the
// observations once Foundation has removed one (see
// `DynamicSubclass.restoreIsaAfterObservationRemoval(of:classBeforeRemoval:)`).
//
// Read from the disassembly of Foundation on macOS 12.0.1 and 27.2 by
// AppKitPlus (`AppKitPlus/SPI/NSKeyValueObservingSPI.h`, proposal 0115), whose
// `_NSDynamicSubclass` this ports; the instance variables were re-measured on
// macOS 27.2 for the `dynamic-subclass-key-value-observing` proposal:
//
// - `-removeObserver:forKeyPath:` takes the registration lock, resolves the
//   property from `object_getClass(self)`, and *sends*
//   `-_removeObserver:forProperty:`. `-removeObserver:forKeyPath:context:`
//   stores the context in thread-specific data and sends the former;
//   `NSArray`'s batch removals and a key path running through an object reach
//   the primitive too.
// - `-_removeObserver:forProperty:` matches from the most recent observation
//   backwards on property pointer, observer and — when one was given — context,
//   and throws when nothing matches. Removing the last observation while the
//   isa is not the class the property was filed under, it sets the isa to that
//   class.
//
// Where any of the record cannot be found by name and type, the redirection is
// not installed and `DynamicSubclass.retain` refuses an object that is being
// observed instead: the hook does not go on, but nothing throws.
// `KeyValueObservationLayoutGuardTests` fails on a system where that happens.

/// Where Foundation's record of observations keeps what the removal override
/// reads, found once by name and type encoding.
struct KeyValueObservationLayout {
    /// `NSKeyValueObservance` — an observation, and the observer Foundation
    /// registers on an intermediate object for a key path running through it.
    let observanceClass: AnyClass
    /// `NSKeyValueObservationInfo._observances`, `@"NSArray"`, oldest first.
    let observancesOffset: Int
    /// `NSKeyValueObservance._observer`, `@`. On systems with an unowned slot,
    /// only an observer that is itself an `NSKeyValueObservance` is compared
    /// here.
    let observerOffset: Int
    /// `NSKeyValueObservance._originalObservableOrUnownedObserver`, a union;
    /// any other observer, unretained. `nil` where the observance has no such
    /// slot (macOS 12), and every observer is compared in `observerOffset`.
    let unownedObserverOffset: Int?
    /// `NSKeyValueObservance._property`, `@`.
    let propertyOffset: Int
    /// `NSKeyValueObservance._context`, `^v`.
    let contextOffset: Int
    /// `NSKeyValueProperty._containerClass`, `@`.
    let containerClassOffset: Int
    /// `NSKeyValueProperty._keyPath`, `@"NSString"`.
    let keyPathOffset: Int
    /// `NSKeyValueContainerClass._originalClass`, `#` — the class the property
    /// was filed under.
    let filedClassOffset: Int

    /// `nil` when any member is missing or has another type, or `NSObject` no
    /// longer implements `-_removeObserver:forProperty:`.
    static let current: KeyValueObservationLayout? = makeCurrent()

    private static func makeCurrent() -> KeyValueObservationLayout? {
        guard NSObject.instancesRespond(to: KeyValueObservationRemoval.removeObserverForPropertySelector),
              let observationInfoClass = NSClassFromString("NSKeyValueObservationInfo"),
              let observanceClass = NSClassFromString("NSKeyValueObservance"),
              let propertyClass = NSClassFromString("NSKeyValueProperty"),
              let containerClass = NSClassFromString("NSKeyValueContainerClass"),
              let observancesOffset = instanceVariableOffset("_observances", of: observationInfoClass, typeEncodingPrefix: "@\"NSArray\""),
              let observerOffset = instanceVariableOffset("_observer", of: observanceClass, typeEncodingPrefix: "@"),
              let propertyOffset = instanceVariableOffset("_property", of: observanceClass, typeEncodingPrefix: "@"),
              let contextOffset = instanceVariableOffset("_context", of: observanceClass, typeEncodingPrefix: "^v"),
              let containerClassOffset = instanceVariableOffset("_containerClass", of: propertyClass, typeEncodingPrefix: "@"),
              let keyPathOffset = instanceVariableOffset("_keyPath", of: propertyClass, typeEncodingPrefix: "@\"NSString\""),
              let filedClassOffset = instanceVariableOffset("_originalClass", of: containerClass, typeEncodingPrefix: "#")
        else {
            return nil
        }
        return KeyValueObservationLayout(
            observanceClass: observanceClass,
            observancesOffset: observancesOffset,
            observerOffset: observerOffset,
            unownedObserverOffset: instanceVariableOffset("_originalObservableOrUnownedObserver", of: observanceClass, typeEncodingPrefix: "("),
            propertyOffset: propertyOffset,
            contextOffset: contextOffset,
            containerClassOffset: containerClassOffset,
            keyPathOffset: keyPathOffset,
            filedClassOffset: filedClassOffset
        )
    }

    private static func instanceVariableOffset(_ name: String, of ownerClass: AnyClass, typeEncodingPrefix: String) -> Int? {
        guard let instanceVariable = class_getInstanceVariable(ownerClass, name),
              let typeEncoding = ivar_getTypeEncoding(instanceVariable),
              String(cString: typeEncoding).hasPrefix(typeEncodingPrefix)
        else {
            return nil
        }
        return ivar_getOffset(instanceVariable)
    }
}

/// A removal by `-removeObserver:forKeyPath:context:` in progress on this
/// thread. Foundation keeps the same in its own thread-specific data to compare
/// contexts; the redirection needs it for the same reason — with two
/// observations differing only in context, the one asked for may be filed
/// under the other class.
struct KeyValueContextRemoval {
    var object: UnsafeRawPointer
    var observer: UnsafeRawPointer?
    var keyPath: UnsafeRawPointer?
    var context: UnsafeMutableRawPointer?
}

/// The thread-specific slot holding the ``KeyValueContextRemoval`` in
/// progress.
///
/// Set by the `-removeObserver:forKeyPath:context:` override and consumed by
/// the `-_removeObserver:forProperty:` override, which runs once per such
/// removal. Consuming it keeps an Objective-C exception thrown by Foundation —
/// which unwinds through Swift frames without running `defer` — from leaving a
/// stale context behind for a later removal.
enum KeyValueContextRemovalSlot {
    private static let key: pthread_key_t = {
        var key = pthread_key_t()
        let status = pthread_key_create(&key) { storage in
            free(storage)
        }
        precondition(status == 0, "KeyValueContextRemovalSlot: pthread_key_create failed with \(status)")
        return key
    }()

    static var current: KeyValueContextRemoval? {
        get {
            guard let storage = pthread_getspecific(key) else { return nil }
            return storage.assumingMemoryBound(to: KeyValueContextRemoval?.self).pointee
        }
        set {
            var storage = pthread_getspecific(key)
            if storage == nil {
                guard newValue != nil else { return }
                guard let allocated = malloc(MemoryLayout<KeyValueContextRemoval?>.size) else { return }
                allocated.initializeMemory(as: KeyValueContextRemoval?.self, repeating: nil, count: 1)
                pthread_setspecific(key, allocated)
                storage = allocated
            }
            storage?.assumingMemoryBound(to: KeyValueContextRemoval?.self).pointee = newValue
        }
    }

    /// Returns the removal in progress and clears the slot.
    static func take() -> KeyValueContextRemoval? {
        let removal = current
        if removal != nil {
            current = nil
        }
        return removal
    }
}

/// The two overrides every dynamic subclass carries to keep observations
/// removable across a change of isa.
enum KeyValueObservationRemoval {
    static let removeObserverForPropertySelector = NSSelectorFromString("_removeObserver:forProperty:")
    static let removeObserverForKeyPathContextSelector = NSSelectorFromString("removeObserver:forKeyPath:context:")
    static let addObserverForKeyPathOptionsContextSelector = NSSelectorFromString("addObserver:forKeyPath:options:context:")

    private static let runtimeLog = OSLog(subsystem: "ObjCRuntimeToolbox", category: "DynamicSubclass")

    /// The two overrides, or as many of them as this system supports: none
    /// when `NSObject` does not implement `-_removeObserver:forProperty:`;
    /// only that one — keeping the isa in step, without redirecting — when
    /// Foundation's record cannot be read.
    static func overrides() -> [DynamicSubclass.Override] {
        guard NSObject.instancesRespond(to: removeObserverForPropertySelector) else { return [] }

        let removeObserverForProperty: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { instance, observer, requestedProperty in
            removeObserver(observer, forProperty: requestedProperty, from: instance)
        }
        // Counts the addition, so that an uninstall racing it leaves the isa
        // Foundation looks the property up from in place.
        let addObserverForKeyPathOptionsContext: @convention(block) (AnyObject, AnyObject?, NSString?, UInt, UnsafeMutableRawPointer?) -> Void = { instance, observer, keyPath, options, context in
            addObserver(observer, forKeyPath: keyPath, options: options, context: context, to: instance)
        }
        var overrides = [
            DynamicSubclass.Override(
                selector: removeObserverForPropertySelector,
                typeEncoding: typeEncoding(of: removeObserverForPropertySelector, fallback: "v32@0:8@16@24"),
                block: removeObserverForProperty as AnyObject
            ),
            DynamicSubclass.Override(
                selector: addObserverForKeyPathOptionsContextSelector,
                typeEncoding: typeEncoding(of: addObserverForKeyPathOptionsContextSelector, fallback: "v48@0:8@16@24Q32^v40"),
                block: addObserverForKeyPathOptionsContext as AnyObject
            ),
        ]

        if KeyValueObservationLayout.current != nil {
            let removeObserverForKeyPathContext: @convention(block) (AnyObject, AnyObject?, NSString?, UnsafeMutableRawPointer?) -> Void = { instance, observer, keyPath, context in
                removeObserver(observer, forKeyPath: keyPath, context: context, from: instance)
            }
            overrides.append(
                DynamicSubclass.Override(
                    selector: removeObserverForKeyPathContextSelector,
                    typeEncoding: typeEncoding(of: removeObserverForKeyPathContextSelector, fallback: "v40@0:8@16@24^v32"),
                    block: removeObserverForKeyPathContext as AnyObject
                )
            )
        }
        return overrides
    }

    private static func typeEncoding(of selector: Selector, fallback: String) -> String {
        guard let method = class_getInstanceMethod(NSObject.self, selector),
              let encoding = method_getTypeEncoding(method)
        else {
            return fallback
        }
        return String(cString: encoding)
    }

    // MARK: Overrides

    private static func removeObserver(_ observer: AnyObject?, forProperty requestedProperty: AnyObject?, from object: AnyObject) {
        let contextRemoval = KeyValueContextRemovalSlot.take()
        let propertyToRemove = KeyValueObservationLayout.current.flatMap {
            filedProperty(for: object, observer: observer, requestedProperty: requestedProperty, contextRemoval: contextRemoval, layout: $0)
        } ?? requestedProperty
        let classBeforeRemoval: AnyClass? = object_getClass(object)

        let originalClassValue: AnyClass = DynamicSubclass.originalClass(of: object)
        if let method = class_getInstanceMethod(originalClassValue, removeObserverForPropertySelector) {
            let originalImplementation = unsafeBitCast(
                method_getImplementation(method),
                to: (@convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void).self
            )
            originalImplementation(object, removeObserverForPropertySelector, observer, propertyToRemove)
        }

        if propertyToRemove !== requestedProperty {
            os_log(
                .debug,
                log: runtimeLog,
                "Removed an observation of %{public}@ filed under another class than its isa %{public}@.",
                String(cString: class_getName(originalClassValue)),
                classBeforeRemoval.map { String(cString: class_getName($0)) } ?? "nil"
            )
        }
        DynamicSubclass.restoreIsaAfterObservationRemoval(of: object, classBeforeRemoval: classBeforeRemoval)
    }

    /// Brackets Foundation's `-addObserver:forKeyPath:options:context:` with
    /// ``DynamicSubclass/beginObservationAddition(on:)`` and
    /// ``DynamicSubclass/endObservationAddition(on:countedAgainstGeneration:)``.
    ///
    /// An Objective-C exception thrown by Foundation (an options value that
    /// reads an undefined key, say) skips the end, so the count stays up and
    /// the uninstall that follows leaves an orphan, which stays on the dynamic
    /// subclass until an observation is added and removed again or the hook is
    /// installed again. Observations Foundation adds
    /// on the object's behalf for a key path through another object do not
    /// come through here at all.
    private static func addObserver(
        _ observer: AnyObject?,
        forKeyPath keyPath: NSString?,
        options: UInt,
        context: UnsafeMutableRawPointer?,
        to object: AnyObject
    ) {
        let countedGeneration = DynamicSubclass.beginObservationAddition(on: object)
        let originalClassValue: AnyClass = DynamicSubclass.originalClass(of: object)
        if let method = class_getInstanceMethod(originalClassValue, addObserverForKeyPathOptionsContextSelector) {
            let originalImplementation = unsafeBitCast(
                method_getImplementation(method),
                to: (@convention(c) (AnyObject, Selector, AnyObject?, NSString?, UInt, UnsafeMutableRawPointer?) -> Void).self
            )
            originalImplementation(object, addObserverForKeyPathOptionsContextSelector, observer, keyPath, options, context)
        }
        DynamicSubclass.endObservationAddition(on: object, countedAgainstGeneration: countedGeneration)
    }

    private static func removeObserver(_ observer: AnyObject?, forKeyPath keyPath: NSString?, context: UnsafeMutableRawPointer?, from object: AnyObject) {
        let previousRemoval = KeyValueContextRemovalSlot.current
        KeyValueContextRemovalSlot.current = KeyValueContextRemoval(
            object: rawPointer(of: object),
            observer: observer.map(rawPointer(of:)),
            keyPath: keyPath.map(rawPointer(of:)),
            context: context
        )
        defer { KeyValueContextRemovalSlot.current = previousRemoval }

        let originalClassValue: AnyClass = DynamicSubclass.originalClass(of: object)
        guard let method = class_getInstanceMethod(originalClassValue, removeObserverForKeyPathContextSelector) else { return }
        let originalImplementation = unsafeBitCast(
            method_getImplementation(method),
            to: (@convention(c) (AnyObject, Selector, AnyObject?, NSString?, UnsafeMutableRawPointer?) -> Void).self
        )
        originalImplementation(object, removeObserverForKeyPathContextSelector, observer, keyPath, context)
    }

    // MARK: Finding the Filed Property

    /// The property to hand Foundation for removing `observer`'s observation of
    /// `requestedProperty`'s key path, or `nil` to hand it `requestedProperty`.
    ///
    /// `nil` when Foundation will find the observation with the requested
    /// property — the case unless the isa has changed since — or when nothing
    /// matches at all, so that Foundation reports the removal exactly as it
    /// would have. Otherwise the property of the most recent matching
    /// observation filed under a class in the object's own chain: the one
    /// Foundation would have removed had the isa not changed.
    private static func filedProperty(
        for object: AnyObject,
        observer: AnyObject?,
        requestedProperty: AnyObject?,
        contextRemoval: KeyValueContextRemoval?,
        layout: KeyValueObservationLayout
    ) -> AnyObject? {
        guard let requestedProperty,
              let observationInfo = (object as? NSObject)?.observationInfo,
              let observancesPointer = load(observationInfo, at: layout.observancesOffset)
        else {
            return nil
        }
        let observances = Unmanaged<CFArray>.fromOpaque(observancesPointer).takeUnretainedValue()
        let observancesCount = CFArrayGetCount(observances)
        guard observancesCount > 0 else { return nil }

        let observerPointer = observer.map(rawPointer(of:))
        let requestedPropertyPointer = rawPointer(of: requestedProperty)
        let requestedKeyPath = load(requestedPropertyPointer, at: layout.keyPathOffset)
        let observerIsObservance = observer.map { isClass(object_getClass($0), descendantOf: layout.observanceClass) } ?? false

        let comparesContext: Bool
        if let contextRemoval,
           contextRemoval.object == rawPointer(of: object),
           contextRemoval.observer == observerPointer,
           let removalKeyPath = contextRemoval.keyPath,
           let requestedKeyPath,
           areEqual(removalKeyPath, requestedKeyPath) {
            comparesContext = true
        } else {
            comparesContext = false
        }
        let context = comparesContext ? contextRemoval?.context : nil

        func matches(_ observance: UnsafeRawPointer) -> Bool {
            // Foundation compares the slot it stored the observer in. With an
            // unowned slot, an ordinary observer is compared there — the strong
            // slot may already have been cleared for an observer that is
            // deallocating — and an observation acting for a key path through
            // the object in the strong slot. Without it, the strong slot holds
            // every observer.
            let observerSlotOffset = observerIsObservance
                ? layout.observerOffset
                : (layout.unownedObserverOffset ?? layout.observerOffset)
            guard load(observance, at: observerSlotOffset) == observerPointer else { return false }
            if comparesContext && UnsafeMutableRawPointer(mutating: load(observance, at: layout.contextOffset)) != context {
                return false
            }
            return true
        }

        var index = observancesCount - 1
        while index >= 0 {
            if let observance = CFArrayGetValueAtIndex(observances, index),
               load(observance, at: layout.propertyOffset) == requestedPropertyPointer,
               matches(observance) {
                return nil
            }
            index -= 1
        }

        guard let objectClass = object_getClass(object), let requestedKeyPath else { return nil }
        index = observancesCount - 1
        while index >= 0 {
            defer { index -= 1 }
            guard let observance = CFArrayGetValueAtIndex(observances, index),
                  let filedPropertyPointer = load(observance, at: layout.propertyOffset),
                  filedPropertyPointer != requestedPropertyPointer,
                  matches(observance),
                  let filedKeyPath = load(filedPropertyPointer, at: layout.keyPathOffset),
                  areEqual(filedKeyPath, requestedKeyPath),
                  let containerClassPointer = load(filedPropertyPointer, at: layout.containerClassOffset),
                  let filedClassPointer = load(containerClassPointer, at: layout.filedClassOffset)
            else {
                continue
            }
            let filedClass: AnyClass = unsafeBitCast(filedClassPointer, to: AnyClass.self)
            guard isClass(objectClass, descendantOf: filedClass) else { continue }
            return Unmanaged<AnyObject>.fromOpaque(filedPropertyPointer).takeUnretainedValue()
        }
        return nil
    }

    // MARK: Raw Access

    private static func rawPointer(of object: AnyObject) -> UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(object).toOpaque())
    }

    private static func load(_ base: UnsafeRawPointer, at offset: Int) -> UnsafeRawPointer? {
        base.load(fromByteOffset: offset, as: UnsafeRawPointer?.self)
    }

    private static func load(_ base: UnsafeMutableRawPointer, at offset: Int) -> UnsafeRawPointer? {
        UnsafeRawPointer(base).load(fromByteOffset: offset, as: UnsafeRawPointer?.self)
    }

    private static func areEqual(_ firstObject: UnsafeRawPointer, _ secondObject: UnsafeRawPointer) -> Bool {
        CFEqual(
            Unmanaged<AnyObject>.fromOpaque(firstObject).takeUnretainedValue(),
            Unmanaged<AnyObject>.fromOpaque(secondObject).takeUnretainedValue()
        )
    }

    private static func isClass(_ candidateClass: AnyClass?, descendantOf ancestorClass: AnyClass) -> Bool {
        var cursor: AnyClass? = candidateClass
        while let currentClass = cursor {
            if currentClass === ancestorClass { return true }
            cursor = class_getSuperclass(currentClass)
        }
        return false
    }
}
#endif
