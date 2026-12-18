import ApplicationServices
import Foundation

public enum Modifier: UInt8, CaseIterable, Codable, Sendable, Hashable, Comparable {
    case leftCommand
    case rightCommand
    case leftOption
    case rightOption
    case leftControl
    case rightControl
    case leftShift
    case rightShift

    public static let nonCoalescedMask: UInt64 = 0x0000_0100
    public static let passthroughFlagMask = CGEventFlags([.maskAlphaShift, .maskSecondaryFn, .maskNumericPad])

    public static func < (lhs: Modifier, rhs: Modifier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var keyCode: CGKeyCode {
        switch self {
        case .leftCommand: 55
        case .rightCommand: 54
        case .leftShift: 56
        case .rightShift: 60
        case .leftOption: 58
        case .rightOption: 61
        case .leftControl: 59
        case .rightControl: 62
        }
    }

    public var genericMask: UInt64 {
        switch self {
        case .leftCommand, .rightCommand: 0x0010_0000
        case .leftShift, .rightShift: 0x0002_0000
        case .leftOption, .rightOption: 0x0008_0000
        case .leftControl, .rightControl: 0x0004_0000
        }
    }

    public var deviceMask: UInt64 {
        switch self {
        case .leftControl: 0x0000_0001
        case .leftShift: 0x0000_0002
        case .rightShift: 0x0000_0004
        case .leftCommand: 0x0000_0008
        case .rightCommand: 0x0000_0010
        case .leftOption: 0x0000_0020
        case .rightOption: 0x0000_0040
        case .rightControl: 0x0000_2000
        }
    }

    public var isShift: Bool {
        self == .leftShift || self == .rightShift
    }

    var isTextModifier: Bool {
        isShift || self == .leftOption || self == .rightOption
    }

    public static func from(keyCode: CGKeyCode) -> Modifier? {
        switch keyCode {
        case 55: .leftCommand
        case 54: .rightCommand
        case 56: .leftShift
        case 60: .rightShift
        case 58: .leftOption
        case 61: .rightOption
        case 59: .leftControl
        case 62: .rightControl
        default: nil
        }
    }
}

public enum Hand: Sendable, Equatable {
    case left
    case right
    case thumb

    public func isSameHand(as other: Hand) -> Bool {
        switch (self, other) {
        case (.left, .left), (.right, .right): true
        default: false
        }
    }
}

public enum HoldAction: Equatable, Sendable {
    case modifier(Modifier)
    case layer(Int)
}

public enum Binding: Equatable, Sendable {
    case key(CGKeyCode)
    case modifier(Modifier)
    case tapHold(tap: CGKeyCode, hold: HoldAction, holdMs: Int)

    public var isTapHold: Bool {
        if case .tapHold = self { return true }
        return false
    }
}

public struct Keymap: Equatable, Sendable {
    public var base: [CGKeyCode: Binding]
    public var layers: [Int: [CGKeyCode: Binding]]

    public init(base: [CGKeyCode: Binding] = [:], layers: [Int: [CGKeyCode: Binding]] = [:]) {
        self.base = base
        self.layers = layers
    }

    public init(config: Config) {
        var base: [CGKeyCode: Binding] = [:]

        for mapping in config.mappings {
            base[mapping.keyCode] = .tapHold(
                tap: mapping.keyCode,
                hold: .modifier(mapping.modifier),
                holdMs: config.holdTimeout(for: mapping)
            )
        }

        if config.layer.enabled {
            base[config.layer.holdKeyCode] = .tapHold(
                tap: config.layer.holdKeyCode,
                hold: .layer(1),
                holdMs: config.holdTimeoutMs
            )
        }

        for (src, dst) in config.swaps.mappings {
            base[src] = Self.directBinding(for: dst)
        }

        var layers: [Int: [CGKeyCode: Binding]] = [:]
        if config.layer.enabled {
            var layerOne: [CGKeyCode: Binding] = [:]
            for (src, dst) in config.layer.mappings {
                layerOne[src] = Self.directBinding(for: dst)
            }
            layers[1] = layerOne
        }

        self.base = base
        self.layers = layers
    }

    private static func directBinding(for keyCode: CGKeyCode) -> Binding {
        if let mod = Modifier.from(keyCode: keyCode) {
            return .modifier(mod)
        }
        return .key(keyCode)
    }

    public func binding(for keyCode: CGKeyCode, activeLayers: [Int]) -> Binding {
        for layerId in activeLayers.reversed() {
            if let bound = layers[layerId]?[keyCode] {
                return bound
            }
        }
        return base[keyCode] ?? .key(keyCode)
    }

    public static func hand(for keyCode: CGKeyCode) -> Hand {
        if leftHandKeys.contains(keyCode) { return .left }
        if rightHandKeys.contains(keyCode) { return .right }
        return .thumb
    }

    public static func isTypingKey(_ keyCode: CGKeyCode) -> Bool {
        typingKeys.contains(keyCode)
    }

    private static let leftHandKeys: Set<CGKeyCode> = [
        50, 18, 19, 20, 21, 23,
        48, 12, 13, 14, 15, 17,
        57, 0, 1, 2, 3, 5,
        6, 7, 8, 9, 11,
        53, 55, 56, 58, 59,
    ]

    private static let rightHandKeys: Set<CGKeyCode> = [
        22, 26, 28, 25, 29, 27, 24, 51,
        16, 32, 34, 31, 35, 33, 30, 42,
        4, 38, 40, 37, 41, 39, 36,
        45, 46, 43, 47, 44,
        123, 124, 125, 126,
        54, 60, 61, 62,
    ]

    private static let typingKeys: Set<CGKeyCode> = [
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x0C, 0x0D,
        0x0E, 0x0F, 0x10, 0x11, 0x1F, 0x20, 0x22, 0x23, 0x25, 0x26, 0x28, 0x2D, 0x2E,
        0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x19, 0x1A, 0x1C, 0x1D,
        0x18, 0x1B, 0x1E, 0x21, 0x27, 0x29, 0x2A, 0x2B, 0x2C, 0x2F, 0x32,
        49,
    ]
}
