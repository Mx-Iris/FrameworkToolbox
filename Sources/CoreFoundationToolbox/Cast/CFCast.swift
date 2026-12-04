import CoreFoundation
import FrameworkToolbox

@inlinable public func cfCast<Source, Target: CFType>(_ source: Source, to type: Target.Type = Target.self) -> Target? {
    // TODO: Cast to _CFTollFreeBridgingMutableType
    // if let t = T.self as? _CFTollFreeBridgingNSType.Type {
    //     return type(of: v) as? t.bridgedNSType
    // }
    // if Target.self is _CFMutableType.Type {
    //     assertionFailure("Cast '\(v)' to CoreFoundation mutable type '\(type)' is not supported and will always produce nil.")
    //     return nil
    // }
    let ref = source as CFTypeRef
    if CFGetTypeID(ref) == type.typeID {
        return (ref as! Target)
    } else {
        return nil
    }
}

@inlinable public func cfCast<Source, Target: _CFTollFreeBridgeable>(_ source: Source, to type: Target.Type = Target.self) -> Target? {
    // The Foundation class alone does not settle it: `CFBoolean` and `CFNumber`
    // both bridge to `NSNumber`, and the cast below is unconditional — the
    // Swift runtime does not compare type IDs when casting to a CoreFoundation
    // type. A Foundation class that is not toll-free bridged at all (`Bundle`,
    // `DateFormatter`) reports a type ID of its own and is rejected here too.
    guard let nsValue = source as? Target.BridgedNSType,
          CFGetTypeID(nsValue as CFTypeRef) == type.typeID
    else {
        return nil
    }
    return (nsValue as! Target)
}

@inlinable public func cfUnwrap(_ value: CFTypeRef) -> CFTypeRef? {
    kCFNull.box.cfEqual(to: value) ? nil : value
}

// MARK: - Box namespace

extension FrameworkToolbox where Base: CFType {
    @inlinable
    public static func cast<Source>(_ source: Source) -> Base? {
        cfCast(source, to: Base.self)
    }
}

extension FrameworkToolbox where Base: _CFTollFreeBridgeable {
    @inlinable
    public static func cast<Source>(_ source: Source) -> Base? {
        cfCast(source, to: Base.self)
    }
}
