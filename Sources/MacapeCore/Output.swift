import ApplicationServices
import Foundation

public enum OutEvent: Equatable, Sendable {
    case key(code: CGKeyCode, down: Bool, flags: CGEventFlags, machTime: UInt64?)
    case flagsChanged(modifier: Modifier, down: Bool, flags: CGEventFlags, machTime: UInt64?)
}

public struct Output: Equatable, Sendable {
    public private(set) var physicalModifiers: Set<Modifier> = []
    public private(set) var virtualModifiers: Set<Modifier> = []
    public private(set) var pressedKeys: Set<CGKeyCode> = []
    public var passthroughFlags: CGEventFlags = []

    public init() {}

    public mutating func syncPhysicalModifiers(from flags: CGEventFlags, excluding excluded: Set<Modifier> = []) {
        passthroughFlags = flags.intersection(Modifier.passthroughFlagMask)
        if flags.rawValue & Self.modifierBits == 0 {
            physicalModifiers = []
            return
        }
        var next: Set<Modifier> = []
        let raw = flags.rawValue
        for mod in Modifier.allCases where !excluded.contains(mod) {
            if raw & mod.deviceMask != 0 {
                next.insert(mod)
            }
        }
        for pair in Self.genericPairs where !excluded.contains(pair.left) && !excluded.contains(pair.right) {
            if raw & pair.left.genericMask != 0, !next.contains(pair.left), !next.contains(pair.right) {
                next.insert(pair.left)
            }
        }
        physicalModifiers = next
    }

    public func effectiveFlags(including extra: CGEventFlags = []) -> CGEventFlags {
        var raw = Modifier.nonCoalescedMask
            | passthroughFlags.rawValue
            | extra.intersection(Modifier.passthroughFlagMask).rawValue
        for mod in physicalModifiers.union(virtualModifiers) {
            raw |= mod.genericMask | mod.deviceMask
        }
        return CGEventFlags(rawValue: raw)
    }

    public mutating func apply(_ actions: [ResolverAction], trackKeys: Bool = true) -> [OutEvent] {
        var events: [OutEvent] = []
        events.reserveCapacity(actions.count)
        for action in actions {
            switch action {
            case let .keyDown(code, machTime):
                if trackKeys { pressedKeys.insert(code) }
                events.append(.key(code: code, down: true, flags: effectiveFlags(), machTime: machTime))
            case let .keyUp(code, machTime):
                if trackKeys { pressedKeys.remove(code) }
                events.append(.key(code: code, down: false, flags: effectiveFlags(), machTime: machTime))
            case let .modifierDown(mod, machTime):
                if virtualModifiers.insert(mod).inserted {
                    events.append(.flagsChanged(modifier: mod, down: true, flags: effectiveFlags(), machTime: machTime))
                }
            case let .modifierUp(mod, machTime):
                if virtualModifiers.remove(mod) != nil {
                    events.append(.flagsChanged(modifier: mod, down: false, flags: effectiveFlags(), machTime: machTime))
                }
            }
        }
        return events
    }

    public mutating func removePressedKey(_ code: CGKeyCode) {
        pressedKeys.remove(code)
    }

    public mutating func releaseAll() -> [OutEvent] {
        var events: [OutEvent] = []
        let keys = pressedKeys.sorted()
        pressedKeys.removeAll()
        for code in keys {
            events.append(.key(code: code, down: false, flags: effectiveFlags(), machTime: nil))
        }
        let mods = virtualModifiers.sorted()
        for mod in mods {
            virtualModifiers.remove(mod)
            events.append(.flagsChanged(modifier: mod, down: false, flags: effectiveFlags(), machTime: nil))
        }
        physicalModifiers.removeAll()
        passthroughFlags = []
        return events
    }

    private static let modifierBits = Modifier.allCases.reduce(UInt64(0)) {
        $0 | $1.genericMask | $1.deviceMask
    }

    private static let genericPairs: [(left: Modifier, right: Modifier)] = [
        (.leftCommand, .rightCommand),
        (.leftOption, .rightOption),
        (.leftControl, .rightControl),
        (.leftShift, .rightShift),
    ]
}
