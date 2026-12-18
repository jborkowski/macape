import ApplicationServices
import Foundation

public struct Mapping: Sendable, Equatable {
    public let keyCode: CGKeyCode
    public let modifier: Modifier
    public let holdTimeoutMs: Int?

    public init(keyCode: CGKeyCode, modifier: Modifier, holdTimeoutMs: Int? = nil) {
        self.keyCode = keyCode
        self.modifier = modifier
        self.holdTimeoutMs = holdTimeoutMs
    }
}

public struct SwapConfig: Sendable, Equatable {
    public var mappings: [CGKeyCode: CGKeyCode]

    public static let empty = SwapConfig(mappings: [:])

    public init(mappings: [CGKeyCode: CGKeyCode]) {
        self.mappings = mappings
    }

    public var enabled: Bool { !mappings.isEmpty }
}

public struct LayerConfig: Sendable, Equatable {
    public var holdKeyCode: CGKeyCode
    public var mappings: [CGKeyCode: CGKeyCode]

    public static let `default` = LayerConfig(
        holdKeyCode: 49,
        mappings: [
            38: 123, // j -> left
            40: 125, // k -> down
            37: 126, // l -> up
            41: 124, // ; -> right
        ]
    )

    public init(holdKeyCode: CGKeyCode, mappings: [CGKeyCode: CGKeyCode]) {
        self.holdKeyCode = holdKeyCode
        self.mappings = mappings
    }

    public var enabled: Bool { !mappings.isEmpty }
}

public struct Config: Sendable, Equatable {
    public var holdTimeoutMs: Int
    public var priorIdleMs: Int
    public var quickTapMs: Int
    public var chordalHold: Bool
    public var maxModifierHoldMs: Int
    public var mappings: [Mapping]
    public var layer: LayerConfig
    public var swaps: SwapConfig

    public static let defaults = Config(
        holdTimeoutMs: 220,
        priorIdleMs: 150,
        quickTapMs: 150,
        chordalHold: true,
        maxModifierHoldMs: 10000,
        mappings: [
            Mapping(keyCode: 0x00, modifier: .leftCommand),
            Mapping(keyCode: 0x01, modifier: .leftOption),
            Mapping(keyCode: 0x02, modifier: .leftControl),
            Mapping(keyCode: 0x03, modifier: .leftShift),
            Mapping(keyCode: 0x26, modifier: .rightShift),
            Mapping(keyCode: 0x28, modifier: .rightControl),
            Mapping(keyCode: 0x25, modifier: .rightOption),
            Mapping(keyCode: 0x29, modifier: .rightCommand),
        ],
        layer: .default,
        swaps: .empty
    )

    public init(
        holdTimeoutMs: Int = 220,
        priorIdleMs: Int = 150,
        quickTapMs: Int = 150,
        chordalHold: Bool = true,
        maxModifierHoldMs: Int = 10000,
        mappings: [Mapping],
        layer: LayerConfig = .default,
        swaps: SwapConfig = .empty
    ) {
        self.holdTimeoutMs = holdTimeoutMs
        self.priorIdleMs = priorIdleMs
        self.quickTapMs = quickTapMs
        self.chordalHold = chordalHold
        self.maxModifierHoldMs = maxModifierHoldMs
        self.mappings = mappings
        self.layer = layer
        self.swaps = swaps
    }

    public func holdTimeout(for mapping: Mapping) -> Int {
        mapping.holdTimeoutMs ?? holdTimeoutMs
    }

    public var resolverConfig: ResolverConfig {
        ResolverConfig(
            priorIdleMs: priorIdleMs,
            quickTapMs: quickTapMs,
            chordalHold: chordalHold,
            maxModifierHoldMs: maxModifierHoldMs
        )
    }

    private static let keycaps: [String: CGKeyCode] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C,
        "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "o": 0x1F,
        "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28,
        "n": 0x2D, "m": 0x2E, "space": 49,
        ";": 0x29, "'": 0x27, ",": 0x2B, ".": 0x2F, "/": 0x2C,
        "[": 0x21, "]": 0x1E, "\\": 0x2A, "-": 0x1B, "=": 0x18, "`": 0x32,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "escape": 53, "esc": 53,
        "caps_lock": 57, "capslock": 57,
        "tab": 48, "return": 36, "enter": 36, "delete": 51, "backspace": 51,
        "left_command": 55, "right_command": 54,
        "left_control": 59, "right_control": 62,
        "left_option": 58, "right_option": 61,
        "left_shift": 56, "right_shift": 60,
        "fn": 63,
    ]

    private static let modifiers: [String: Modifier] = [
        "lcmd": .leftCommand, "cmd": .leftCommand, "command": .leftCommand, "lmet": .leftCommand,
        "rcmd": .rightCommand, "rmet": .rightCommand,
        "lalt": .leftOption, "alt": .leftOption, "option": .leftOption, "opt": .leftOption,
        "ralt": .rightOption,
        "lctl": .leftControl, "ctl": .leftControl, "ctrl": .leftControl, "control": .leftControl,
        "rctl": .rightControl,
        "lsft": .leftShift, "sft": .leftShift, "shift": .leftShift,
        "rsft": .rightShift,
    ]

    private struct Builder {
        var config = Config.defaults
        var mappings: [Mapping] = []
        var layerHold: CGKeyCode = LayerConfig.default.holdKeyCode
        var layerMappings: [CGKeyCode: CGKeyCode] = LayerConfig.default.mappings
        var swapMappings: [CGKeyCode: CGKeyCode] = [:]
        var errors: [String] = []
        let path: String

        mutating func warn(_ lineNo: Int, _ detail: String) {
            let msg = "\(path):\(lineNo): \(detail)"
            errors.append(msg)
            MacapeLog.err("macape: \(msg)")
        }

        mutating func parseLayer(key: String, val: String, lineNo: Int) {
            if key == "hold" {
                if let kc = Config.keycaps[val] { layerHold = kc } else { warn(lineNo, "unknown layer hold key '\(val)'") }
                return
            }
            guard let src = Config.keycaps[key], let dst = Config.keycaps[val] else {
                warn(lineNo, "unknown layer mapping '\(key) = \(val)'")
                return
            }
            layerMappings[src] = dst
        }

        mutating func parseSwap(key: String, val: String, lineNo: Int) {
            guard let src = Config.keycaps[key], let dst = Config.keycaps[val] else {
                warn(lineNo, "unknown swap mapping '\(key) = \(val)'")
                return
            }
            swapMappings[src] = dst
        }

        mutating func parseRoot(key: String, val: String, lineNo: Int) {
            switch key {
            case "hold_timeout_ms":
                if let value = Int(val), value > 0 { config.holdTimeoutMs = value }
            case "prior_idle_ms":
                if let value = Int(val), value >= 0 { config.priorIdleMs = value }
            case "quick_tap_ms":
                if let value = Int(val), value >= 0 { config.quickTapMs = value }
            case "chordal_hold":
                if let flag = Config.parseBool(val) { config.chordalHold = flag }
            case "max_modifier_hold_ms":
                if let value = Int(val), value > 0 { config.maxModifierHoldMs = value }
            case "tap_timeout_ms", "tcp_port":
                warn(lineNo, "\(key) is deprecated and ignored")
            default:
                parseMapping(key: key, val: val, lineNo: lineNo)
            }
        }

        private mutating func parseMapping(key: String, val: String, lineNo: Int) {
            guard let keyCode = Config.keycaps[key] else { warn(lineNo, "unknown key '\(key)'"); return }
            let parts = val.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let modName = parts.first, let mod = Config.modifiers[modName] else {
                warn(lineNo, "unknown modifier '\(val)'")
                return
            }
            let perHold = parts.count > 1 ? Int(parts[1]).flatMap { $0 > 0 ? $0 : nil } : nil
            if parts.count > 2 { warn(lineNo, "per-key tap timeout is deprecated and ignored") }
            mappings.append(Mapping(keyCode: keyCode, modifier: mod, holdTimeoutMs: perHold))
        }

        func build() -> (Config, Bool, [String]) {
            var final = config
            final.mappings = mappings.isEmpty ? Config.defaults.mappings : mappings
            final.layer = LayerConfig(holdKeyCode: layerHold, mappings: layerMappings)
            final.swaps = SwapConfig(mappings: swapMappings)
            return (final, true, errors)
        }
    }

    public static func load(from path: String) -> (Config, Bool, [String]) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return (.defaults, false, [])
        }
        var builder = Builder(path: path)
        var section: String?

        for (offset, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let lineNo = offset + 1
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                section = trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }
            guard let eqIdx = trimmed.firstIndex(of: "=") else {
                builder.warn(lineNo, "missing '='")
                continue
            }
            let key = trimmed[..<eqIdx].trimmingCharacters(in: .whitespaces).lowercased()
            let val = trimmed[trimmed.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces).lowercased()

            if section == "layer space" || section == "layer" {
                builder.parseLayer(key: key, val: val, lineNo: lineNo)
            } else if section == "swap" || section == "swaps" {
                builder.parseSwap(key: key, val: val, lineNo: lineNo)
            } else {
                builder.parseRoot(key: key, val: val, lineNo: lineNo)
            }
        }
        return builder.build()
    }

    private static func parseBool(_ value: String) -> Bool? {
        switch value {
        case "true", "1", "yes": true
        case "false", "0", "no": false
        default: nil
        }
    }

    public static func keyName(for keyCode: CGKeyCode) -> String {
        for (name, code) in keycaps where code == keyCode {
            return name
        }
        return "0x\(String(keyCode, radix: 16))"
    }
}
