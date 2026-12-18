import ApplicationServices
import Foundation

public struct KeyEvent: Equatable, Sendable {
    public var machTime: UInt64
    public var keyCode: CGKeyCode
    public var down: Bool
    public var isRepeat: Bool
    public var physicalModifiers: Set<Modifier>

    public init(
        machTime: UInt64,
        keyCode: CGKeyCode,
        down: Bool,
        isRepeat: Bool = false,
        physicalModifiers: Set<Modifier> = []
    ) {
        self.machTime = machTime
        self.keyCode = keyCode
        self.down = down
        self.isRepeat = isRepeat
        self.physicalModifiers = physicalModifiers
    }
}

public enum ResolverAction: Equatable, Sendable {
    case keyDown(CGKeyCode, machTime: UInt64?)
    case keyUp(CGKeyCode, machTime: UInt64?)
    case modifierDown(Modifier, machTime: UInt64?)
    case modifierUp(Modifier, machTime: UInt64?)
}

public struct ResolverConfig: Equatable, Sendable {
    public var priorIdleMs: Int
    public var quickTapMs: Int
    public var chordalHold: Bool
    public var maxModifierHoldMs: Int

    public static let `default` = ResolverConfig()

    public init(
        priorIdleMs: Int = 150,
        quickTapMs: Int = 150,
        chordalHold: Bool = true,
        maxModifierHoldMs: Int = 10000
    ) {
        self.priorIdleMs = priorIdleMs
        self.quickTapMs = quickTapMs
        self.chordalHold = chordalHold
        self.maxModifierHoldMs = maxModifierHoldMs
    }
}

public struct Resolver: Sendable {
    private enum ActiveBinding: Equatable, Sendable {
        case key(CGKeyCode)
        case modifier(Modifier, sinceMach: UInt64)
        case layer(Int)
    }

    private struct Undecided: Equatable, Sendable {
        let code: CGKeyCode
        let tap: CGKeyCode
        let hold: HoldAction
        let downMach: UInt64
        let deadlineMach: UInt64
        let protectRoll: Bool
        let physicalModifiers: Set<Modifier>
    }

    public var keymap: Keymap
    public var config: ResolverConfig
    public var enabled = true

    private var activeBindings: [CGKeyCode: ActiveBinding] = [:]
    private var activeLayers: [Int] = []
    private var undecided: Undecided?
    private var queue: [KeyEvent] = []
    private var lastTypingMach: UInt64?
    private var lastTap: (code: CGKeyCode, machTime: UInt64)?

    public init(keymap: Keymap, config: ResolverConfig = .default, enabled: Bool = true) {
        self.keymap = keymap
        self.config = config
        self.enabled = enabled
    }

    public var hasUndecided: Bool { undecided != nil }
    var hasActiveLayer: Bool { !activeLayers.isEmpty }

    public var hasActiveState: Bool {
        undecided != nil || !activeBindings.isEmpty || !activeLayers.isEmpty
    }

    public var activeModifiers: Set<Modifier> {
        var result: Set<Modifier> = []
        for binding in activeBindings.values {
            if case let .modifier(mod, _) = binding {
                result.insert(mod)
            }
        }
        return result
    }

    public var nextDeadlineMach: UInt64? {
        var best = undecided?.deadlineMach
        if config.maxModifierHoldMs > 0 {
            let maxHoldMach = Clock.msToMach(UInt64(config.maxModifierHoldMs))
            for binding in activeBindings.values {
                if case let .modifier(_, since) = binding {
                    let deadline = since &+ maxHoldMach
                    best = best.map { min($0, deadline) } ?? deadline
                }
            }
        }
        return best
    }

    public mutating func process(_ event: KeyEvent) -> [ResolverAction] {
        guard enabled else { return [] }
        var actions: [ResolverAction] = []
        processEvent(event, actions: &actions)
        return actions
    }

    public mutating func handleMouseDown(at machTime: UInt64) -> [ResolverAction] {
        guard enabled, let pending = undecided else { return [] }
        var actions: [ResolverAction] = []
        settleAsHold(pending, at: machTime, actions: &actions)
        return actions
    }

    public mutating func tick(nowMach: UInt64) -> [ResolverAction] {
        var actions: [ResolverAction] = []
        while let pending = undecided, nowMach >= pending.deadlineMach {
            settleAsHold(pending, at: pending.deadlineMach, actions: &actions)
        }
        if config.maxModifierHoldMs > 0 {
            let maxHoldMach = Clock.msToMach(UInt64(config.maxModifierHoldMs))
            let expired = activeBindings.compactMap { code, binding -> (CGKeyCode, Modifier)? in
                guard case let .modifier(mod, since) = binding,
                      nowMach >= since,
                      nowMach &- since >= maxHoldMach else { return nil }
                return (code, mod)
            }.sorted { $0.0 < $1.0 }
            for (code, mod) in expired {
                activeBindings.removeValue(forKey: code)
                actions.append(.modifierUp(mod, machTime: nowMach))
            }
        }
        return actions
    }

    public mutating func resetAll() -> [ResolverAction] {
        var actions: [ResolverAction] = []
        undecided = nil
        queue.removeAll(keepingCapacity: true)
        activeLayers.removeAll()
        lastTap = nil
        lastTypingMach = nil

        for code in activeBindings.keys.sorted() {
            switch activeBindings[code]! {
            case let .key(dst):
                actions.append(.keyUp(dst, machTime: nil))
            case let .modifier(mod, _):
                actions.append(.modifierUp(mod, machTime: nil))
            case .layer:
                break
            }
        }
        activeBindings.removeAll()
        return actions
    }

    private mutating func processEvent(_ event: KeyEvent, actions: inout [ResolverAction]) {
        // Apply deadlines in the same order for live and queued key presses.
        while let pending = undecided, event.machTime >= pending.deadlineMach {
            settleAsHold(pending, at: pending.deadlineMach, actions: &actions)
        }
        if event.down, event.isRepeat {
            if case let .key(dst) = activeBindings[event.keyCode] {
                actions.append(.keyDown(dst, machTime: event.machTime))
            }
            return
        }
        guard let pending = undecided else {
            execute(event, actions: &actions)
            return
        }

        if event.keyCode == pending.code {
            if !event.down {
                settleAsTap(pending, releaseMach: event.machTime, keyStillDown: false, actions: &actions)
            }
            return
        }

        if !event.down, activeBindings[event.keyCode] != nil {
            // Keys pressed before the undecided key release straight through without affecting hold/tap.
            releaseActiveBinding(
                for: event.keyCode,
                at: event.machTime,
                physicalModifiers: event.physicalModifiers,
                actions: &actions
            )
            return
        }

        if event.down {
            guard activeBindings[event.keyCode] == nil,
                  !queue.contains(where: { $0.keyCode == event.keyCode }) else { return }
            let roll: Bool
            switch pending.hold {
            case let .layer(id):
                // Pressing a non-layer key cannot turn a space into navigation.
                roll = keymap.layers[id]?[event.keyCode] == nil
            case let .modifier(mod):
                // Preserve deliberate Shift chords, including Shift+1 and Shift+/.
                let sameHand = Keymap.hand(for: event.keyCode).isSameHand(as: Keymap.hand(for: pending.code))
                roll = !mod.isShift && config.chordalHold && sameHand
                    && !keymap.binding(for: event.keyCode, activeLayers: activeLayers).isTapHold
            }
            if roll && queue.isEmpty {
                settleAsTap(pending, releaseMach: event.machTime, keyStillDown: true, actions: &actions)
                processEvent(event, actions: &actions)
                return
            }
            queue.append(event)
            return
        }

        // Permissive Hold triggers ONLY when a queued key pressed after `pending` releases while `pending` stays down (avoids keyd#1190).
        if queue.contains(where: { $0.down && $0.keyCode == event.keyCode }) {
            queue.append(event)
            let sameHand = Keymap.hand(for: event.keyCode).isSameHand(as: Keymap.hand(for: pending.code))
            if enforcesChordalHold(pending.hold) && (pending.protectRoll || (config.chordalHold && sameHand)) {
                settleAsTap(pending, releaseMach: event.machTime, keyStillDown: true, actions: &actions)
            } else {
                settleAsHold(pending, at: event.machTime, actions: &actions)
            }
            return
        }

        actions.append(.keyUp(event.keyCode, machTime: event.machTime))
    }

    private mutating func execute(_ event: KeyEvent, actions: inout [ResolverAction]) {
        if !event.down {
            if activeBindings[event.keyCode] != nil {
                releaseActiveBinding(
                    for: event.keyCode,
                    at: event.machTime,
                    physicalModifiers: event.physicalModifiers,
                    actions: &actions
                )
            } else {
                actions.append(.keyUp(event.keyCode, machTime: event.machTime))
            }
            return
        }

        guard activeBindings[event.keyCode] == nil else { return }

        switch keymap.binding(for: event.keyCode, activeLayers: activeLayers) {
        case let .key(dst):
            activeBindings[event.keyCode] = .key(dst)
            actions.append(.keyDown(dst, machTime: event.machTime))
            recordTypingIfPlain(dst, at: event.machTime, physicalModifiers: event.physicalModifiers)

        case let .modifier(mod):
            activeBindings[event.keyCode] = .modifier(mod, sinceMach: event.machTime)
            actions.append(.modifierDown(mod, machTime: event.machTime))

        case let .tapHold(tap, hold, holdMs):
            if shouldBypassTapHold(hold: hold, event: event)
                || isWithinQuickTap(code: event.keyCode, at: event.machTime)
            {
                activeBindings[event.keyCode] = .key(tap)
                actions.append(.keyDown(tap, machTime: event.machTime))
                recordTypingIfPlain(tap, at: event.machTime, physicalModifiers: event.physicalModifiers)
                return
            }

            undecided = Undecided(
                code: event.keyCode,
                tap: tap,
                hold: hold,
                downMach: event.machTime,
                deadlineMach: event.machTime &+ Clock.msToMach(UInt64(holdMs)),
                protectRoll: isWithinFlowTap(hold: hold, at: event.machTime),
                physicalModifiers: event.physicalModifiers
            )
        }
    }

    private mutating func releaseActiveBinding(
        for code: CGKeyCode,
        at machTime: UInt64,
        physicalModifiers: Set<Modifier>,
        actions: inout [ResolverAction]
    ) {
        guard let binding = activeBindings.removeValue(forKey: code) else { return }
        switch binding {
        case let .key(dst):
            actions.append(.keyUp(dst, machTime: machTime))
            // An arrow, swap, or modified shortcut is not a repeated letter.
            lastTap = dst == code && activeModifiers.isEmpty && physicalModifiers.isEmpty
                ? (code: code, machTime: machTime) : nil
            recordTypingIfPlain(dst, at: machTime, physicalModifiers: physicalModifiers)
        case let .modifier(mod, _):
            if !activeModifiers.contains(mod) {
                actions.append(.modifierUp(mod, machTime: machTime))
            }
        case let .layer(id):
            removeLayer(id)
        }
    }

    private mutating func settleAsTap(
        _ pending: Undecided,
        releaseMach: UInt64,
        keyStillDown: Bool,
        actions: inout [ResolverAction]
    ) {
        undecided = nil
        if keyStillDown {
            activeBindings[pending.code] = .key(pending.tap)
            actions.append(.keyDown(pending.tap, machTime: pending.downMach))
        } else {
            actions.append(.keyDown(pending.tap, machTime: pending.downMach))
            actions.append(.keyUp(pending.tap, machTime: releaseMach))
            lastTap = activeModifiers.isEmpty ? (code: pending.code, machTime: releaseMach) : nil
        }
        recordTypingIfPlain(pending.tap, at: releaseMach, physicalModifiers: pending.physicalModifiers)
        replayQueue(actions: &actions)
    }

    private mutating func settleAsHold(
        _ pending: Undecided,
        at machTime: UInt64,
        actions: inout [ResolverAction]
    ) {
        undecided = nil
        switch pending.hold {
        case let .modifier(mod):
            activeBindings[pending.code] = .modifier(mod, sinceMach: machTime)
            actions.append(.modifierDown(mod, machTime: machTime))
        case let .layer(id):
            activeBindings[pending.code] = .layer(id)
            activeLayers.append(id)
        }
        replayQueue(actions: &actions)
    }

    private mutating func replayQueue(actions: inout [ResolverAction]) {
        guard !queue.isEmpty else { return }
        let pending = queue
        queue.removeAll(keepingCapacity: true)
        for queuedEvent in pending {
            processEvent(queuedEvent, actions: &actions)
        }
    }

    private func enforcesChordalHold(_ hold: HoldAction) -> Bool {
        if case let .modifier(mod) = hold, mod.isShift { return false }
        return true
    }

    private func shouldBypassTapHold(hold: HoldAction, event: KeyEvent) -> Bool {
        switch hold {
        case .modifier:
            // A letter under Shift or Option must stay a letter through repeats.
            return !event.physicalModifiers.isEmpty || activeModifiers.contains {
                $0.isShift || $0 == .leftOption || $0 == .rightOption
            }
        case .layer:
            return event.physicalModifiers.contains { !$0.isShift }
        }
    }

    private func isWithinQuickTap(code: CGKeyCode, at machTime: UInt64) -> Bool {
        guard config.quickTapMs > 0, let prev = lastTap, prev.code == code else { return false }
        return machTime <= prev.machTime || machTime &- prev.machTime < Clock.msToMach(UInt64(config.quickTapMs))
    }

    private func isWithinFlowTap(hold: HoldAction, at machTime: UInt64) -> Bool {
        guard config.priorIdleMs > 0, let last = lastTypingMach else { return false }
        if case .layer = hold, !activeModifiers.isEmpty { return false }
        return machTime <= last || machTime &- last < Clock.msToMach(UInt64(config.priorIdleMs))
    }

    private mutating func recordTypingIfPlain(
        _ keyCode: CGKeyCode,
        at machTime: UInt64,
        physicalModifiers: Set<Modifier>
    ) {
        guard Keymap.isTypingKey(keyCode) else { return }
        let hasNonShift = physicalModifiers.contains { !$0.isShift } || activeModifiers.contains { !$0.isShift }
        guard !hasNonShift else { return }
        lastTypingMach = max(lastTypingMach ?? 0, machTime)
    }

    private mutating func removeLayer(_ id: Int) {
        if let idx = activeLayers.lastIndex(of: id) {
            activeLayers.remove(at: idx)
        }
    }
}
