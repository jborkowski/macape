import ApplicationServices
@testable import MacapeCore
import XCTest

final class ResolverScenarioTests: XCTestCase {
    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C,
        "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "o": 0x1F,
        "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28,
        "n": 0x2D, "m": 0x2E, ";": 0x29, "␣": 49, "space": 49,
        "←": 123, "left": 123, "→": 124, "right": 124,
        "↓": 125, "down": 125, "↑": 126, "up": 126,
        "esc": 53, "caps": 57, "bs": 51, "ret": 36,
    ]

    private static let keyNames: [CGKeyCode: String] = [
        0x00: "a", 0x01: "s", 0x02: "d", 0x03: "f", 0x04: "h", 0x05: "g",
        0x06: "z", 0x07: "x", 0x08: "c", 0x09: "v", 0x0B: "b", 0x0C: "q",
        0x0D: "w", 0x0E: "e", 0x0F: "r", 0x10: "y", 0x11: "t", 0x1F: "o",
        0x20: "u", 0x22: "i", 0x23: "p", 0x25: "l", 0x26: "j", 0x28: "k",
        0x2D: "n", 0x2E: "m", 0x29: ";", 49: "␣",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        53: "esc", 57: "caps", 51: "bs", 36: "ret",
    ]

    private static let modNames: [Modifier: String] = [
        .leftCommand: "lcmd", .rightCommand: "rcmd",
        .leftOption: "lalt", .rightOption: "ralt",
        .leftControl: "lctl", .rightControl: "rctl",
        .leftShift: "lsft", .rightShift: "rsft",
    ]

    private func defaultKeymap(holdMs: Int = 220) -> Keymap {
        var config = Config.defaults
        config.holdTimeoutMs = holdMs
        return Keymap(config: config)
    }

    private func format(_ events: [OutEvent]) -> String {
        events.map { event in
            switch event {
            case let .key(code, down, flags, _):
                let name = Self.keyNames[code] ?? "0x\(String(code, radix: 16))"
                let mods = activeModPrefix(flags)
                return "\(mods)\(name)\(down ? "↓" : "↑")"
            case let .flagsChanged(mod, down, _, _):
                let name = Self.modNames[mod] ?? "mod"
                return "\(name)\(down ? "↓" : "↑")"
            }
        }.joined(separator: " ")
    }

    private func activeModPrefix(_ flags: CGEventFlags) -> String {
        var parts: [String] = []
        if flags.contains(.maskCommand) { parts.append("cmd") }
        if flags.contains(.maskAlternate) { parts.append("alt") }
        if flags.contains(.maskControl) { parts.append("ctl") }
        if flags.contains(.maskShift) { parts.append("sft") }
        return parts.isEmpty ? "" : parts.joined(separator: "+") + "+"
    }

    private struct RunResult {
        let trace: String
        let events: [OutEvent]
        let resolver: Resolver
        let output: Output
    }

    private func run(
        _ script: String,
        keymap: Keymap? = nil,
        config: ResolverConfig = .default
    ) -> RunResult {
        var resolver = Resolver(keymap: keymap ?? defaultKeymap(), config: config)
        var output = Output()
        var allEvents: [OutEvent] = []

        for token in script.split(whereSeparator: \.isWhitespace).map(String.init) {
            if token == "reset" {
                let actions = resolver.resetAll()
                allEvents.append(contentsOf: output.apply(actions))
                allEvents.append(contentsOf: output.releaseAll())
            } else if token.hasPrefix("tick@"), let ms = UInt64(token.dropFirst(5)) {
                allEvents.append(contentsOf: output.apply(resolver.tick(nowMach: Clock.msToMach(ms))))
            } else if token.hasPrefix("click@"), let ms = UInt64(token.dropFirst(6)) {
                allEvents.append(contentsOf: output.apply(resolver.handleMouseDown(at: Clock.msToMach(ms))))
            } else if let event = parseKeyToken(token) {
                allEvents.append(contentsOf: output.apply(resolver.process(event)))
            } else {
                XCTFail("Invalid DSL token: \(token)")
                return RunResult(trace: "", events: [], resolver: resolver, output: output)
            }
        }

        return RunResult(trace: format(allEvents), events: allEvents, resolver: resolver, output: output)
    }

    private func parseKeyToken(_ token: String) -> KeyEvent? {
        let isRepeat = token.contains("(r)")
        let clean = token.replacingOccurrences(of: "(r)", with: "")
        let isDown = clean.contains("↓")
        let sep: Character = isDown ? "↓" : "↑"
        guard clean.contains(sep) else { return nil }
        let parts = clean.split(separator: sep, maxSplits: 1)
        guard let code = Self.keyCodes[String(parts[0])], let ms = UInt64(parts[1]) else { return nil }
        return KeyEvent(machTime: Clock.msToMach(ms), keyCode: code, down: isDown, isRepeat: isRepeat)
    }

    func testScenario01QuickTap() {
        let res = run("a↓0 a↑80")
        XCTAssertEqual(res.trace, "a↓ a↑")
    }

    func testScenario02HoldPastTimeout() {
        let res = run("a↓0 tick@220 a↑300")
        XCTAssertEqual(res.trace, "lcmd↓ lcmd↑")
    }

    func testScenario03FastOppositeHandPermissiveHold() {
        let res = run(";↓0 c↓40 c↑90 ;↑120")
        XCTAssertEqual(res.trace, "rcmd↓ cmd+c↓ cmd+c↑ rcmd↑")
    }

    func testScenario04OverlappingTapRoll() {
        let res = run("a↓0 s↓40 a↑70 s↑100")
        XCTAssertEqual(res.trace, "a↓ a↑ s↓ s↑")
    }

    func testScenario05ChordalHoldSameHandInstantTap() {
        var resolver = Resolver(keymap: defaultKeymap())
        var output = Output()

        let aDown = resolver.process(KeyEvent(machTime: Clock.msToMach(0), keyCode: 0x00, down: true))
        XCTAssertTrue(aDown.isEmpty)

        // Same-hand non-tap-hold key `e` settles non-shift `a` (Cmd) as tap immediately at t=40.
        let eDown = resolver.process(KeyEvent(machTime: Clock.msToMach(40), keyCode: 0x0E, down: true))
        XCTAssertEqual(format(output.apply(eDown)), "a↓ e↓")

        let eUp = resolver.process(KeyEvent(machTime: Clock.msToMach(80), keyCode: 0x0E, down: false))
        let aUp = resolver.process(KeyEvent(machTime: Clock.msToMach(110), keyCode: 0x00, down: false))
        XCTAssertEqual(format(output.apply(eUp + aUp)), "e↑ a↑")
    }

    func testScenario06FlowTapDuringTypingStreak() {
        var resolver = Resolver(keymap: defaultKeymap())
        var output = Output()

        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(0), keyCode: 0x11, down: true)))
        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(20), keyCode: 0x11, down: false)))

        // `a` pressed 60ms after `t↑` resolves immediately as tap with zero buffering.
        let aDown = resolver.process(KeyEvent(machTime: Clock.msToMach(80), keyCode: 0x00, down: true))
        XCTAssertEqual(format(output.apply(aDown)), "a↓")
        XCTAssertFalse(resolver.hasUndecided)
    }

    func testScenario07MultiModifierStackingWithOppositeHandTap() {
        let res = run("d↓0 f↓30 j↓60 j↑90 f↑120 d↑130")
        XCTAssertEqual(res.trace, "lctl↓ lsft↓ ctl+sft+j↓ ctl+sft+j↑ lsft↑ lctl↑")
    }

    func testScenario08SpaceArrowLayerAfterPause() {
        let res = run("␣↓0 j↓50 j↑90 ␣↑150")
        XCTAssertEqual(res.trace, "←↓ ←↑")
    }

    func testScenario09SpaceFlowTapTypingJust() {
        let res = run("e↓0 e↑20 ␣↓40 j↓70 ␣↑100 j↑120")
        XCTAssertEqual(res.trace, "e↓ e↑ ␣↓ j↓ ␣↑ j↑")
    }

    func testScenario10SpaceNoTranspositionOnThe() {
        let res = run("␣↓0 t↓40 ␣↑70 t↑100")
        XCTAssertEqual(res.trace, "␣↓ ␣↑ t↓ t↑")
    }

    func testScenario11LayerOutputCarriesVirtualShiftModifier() {
        let res = run("f↓0 tick@220 ␣↓250 j↓280 j↑310 ␣↑350 f↑380")
        XCTAssertEqual(res.trace, "lsft↓ sft+←↓ sft+←↑ lsft↑")
    }

    func testScenario12QuickTapRepeat() {
        let res = run("d↓0 d↑60 d↓120 d(r)↓400 d(r)↓430 d↑500")
        XCTAssertEqual(res.trace, "d↓ d↑ d↓ d↓ d↓ d↑")
    }

    func testScenario13MouseClickPromotesUndecidedModifier() {
        var resolver = Resolver(keymap: defaultKeymap())
        var output = Output()

        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(0), keyCode: 0x00, down: true)))
        let click = resolver.handleMouseDown(at: Clock.msToMach(50))
        let events = output.apply(click)
        XCTAssertEqual(format(events), "lcmd↓")
        XCTAssertTrue(output.effectiveFlags().contains(.maskCommand))
        XCTAssertEqual(output.effectiveFlags().rawValue & Modifier.leftCommand.deviceMask, Modifier.leftCommand.deviceMask)
    }

    func testScenario14IndependentSidesWithBindingCache() {
        let res = run(";↓0 tick@220 a↓250 tick@470 ;↑500 a↑550")
        XCTAssertEqual(res.trace, "rcmd↓ lcmd↓ rcmd↑ lcmd↑")
    }

    func testScenario15ResetReleasesAllVirtualState() {
        let res = run("a↓0 tick@220 ␣↓250 j↓280 tick@500 reset")
        XCTAssertTrue(res.events.contains {
            if case .key(code: 123, down: false, _, machTime: nil) = $0 { return true }
            return false
        })
        XCTAssertTrue(res.events.contains {
            if case .flagsChanged(modifier: .leftCommand, down: false, _, machTime: nil) = $0 { return true }
            return false
        })
        XCTAssertTrue(res.output.pressedKeys.isEmpty)
        XCTAssertTrue(res.output.virtualModifiers.isEmpty)
        XCTAssertFalse(res.resolver.hasActiveState)
    }

    func testSameHandNestedTapRollDoesNotTriggerModifier() {
        let res = run("a↓0 s↓40 s↑70 a↑100")
        XCTAssertEqual(res.trace, "a↓ s↓ s↑ a↑")
    }

    func testPreExistingKeyUpPassesThroughWithoutBreakingUndecided() {
        let res = run("e↓0 a↓200 e↑230 tick@420 a↑450")
        XCTAssertEqual(res.trace, "e↓ e↑ lcmd↓ lcmd↑")
    }

    func testSpaceArrowRepeatWhenHeld() {
        let res = run("␣↓0 tick@220 j↓250 j(r)↓400 j↑450 ␣↑500")
        XCTAssertEqual(res.trace, "←↓ ←↓ ←↑")
    }

    func testHeldShiftPersistsAcrossMultipleTicksAndKeys() {
        let res = run("f↓0 tick@220 l↓300 l↑340 tick@500 l↓550 l↑590 tick@750 e↓800 e↑840 tick@1000 l↓1050 l↑1090 f↑1200")
        XCTAssertEqual(res.trace, "lsft↓ sft+l↓ sft+l↑ sft+l↓ sft+l↑ sft+e↓ sft+e↑ sft+l↓ sft+l↑ lsft↑")
    }

    func testFastSameHandShiftChordWorks() {
        let res = run("f↓0 b↓40 b↑90 f↑120")
        XCTAssertEqual(res.trace, "lsft↓ sft+b↓ sft+b↑ lsft↑")
    }

    func testHeldShiftPlusHeldSameHandKeyRepeatsShifted() {
        let res = run("f↓0 b↓40 tick@220 b(r)↓400 b↑450 f↑500")
        XCTAssertEqual(res.trace, "lsft↓ sft+b↓ sft+b↓ sft+b↑ lsft↑")
    }

    func testShiftOverlapRollStillResolvesAsTap() {
        let res = run("f↓0 b↓40 f↑70 b↑100")
        XCTAssertEqual(res.trace, "f↓ f↑ b↓ b↑")
    }

    func testStaleNonQueuedKeyUpDoesNotTriggerPermissiveHold() {
        // Keyd#1190 regression guard: an orphan key-up while undecided passes through without triggering hold.
        let res = run("a↓0 c↑40 a↑80")
        XCTAssertEqual(res.trace, "c↑ a↓ a↑")
    }

    func testOutputLeftRightStepDownMasks() {
        var output = Output()
        let downLeft = output.apply([.modifierDown(.leftCommand, machTime: 1)])
        let downRight = output.apply([.modifierDown(.rightCommand, machTime: 2)])
        let upLeft = output.apply([.modifierUp(.leftCommand, machTime: 3)])
        let upRight = output.apply([.modifierUp(.rightCommand, machTime: 4)])

        guard case .flagsChanged(.leftCommand, true, let f1, _) = downLeft.first,
              case .flagsChanged(.rightCommand, true, let f2, _) = downRight.first,
              case .flagsChanged(.leftCommand, false, let f3, _) = upLeft.first,
              case .flagsChanged(.rightCommand, false, let f4, _) = upRight.first
        else {
            return XCTFail("Expected flagsChanged events")
        }

        XCTAssertEqual(f1.rawValue & Modifier.leftCommand.deviceMask, Modifier.leftCommand.deviceMask)
        XCTAssertEqual(f1.rawValue & Modifier.rightCommand.deviceMask, 0)

        XCTAssertEqual(f2.rawValue & Modifier.leftCommand.deviceMask, Modifier.leftCommand.deviceMask)
        XCTAssertEqual(f2.rawValue & Modifier.rightCommand.deviceMask, Modifier.rightCommand.deviceMask)

        XCTAssertEqual(f3.rawValue & Modifier.leftCommand.deviceMask, 0)
        XCTAssertEqual(f3.rawValue & Modifier.rightCommand.deviceMask, Modifier.rightCommand.deviceMask)
        XCTAssertTrue(f3.contains(.maskCommand))

        XCTAssertEqual(f4.rawValue & Modifier.rightCommand.deviceMask, 0)
        XCTAssertFalse(f4.contains(.maskCommand))
    }

    func testRandomPropertyAllDownsMatchUps() {
        let codes: [CGKeyCode] = [0x00, 0x01, 0x02, 0x03, 0x08, 0x0E, 0x26, 0x28, 0x29, 49, 57]
        var state: UInt64 = 0xDEAD_BEEF_CAFE_BABE
        func nextRand() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }

        var keymap = defaultKeymap()
        keymap.base[57] = .key(53) // swap caps -> esc

        for _ in 0 ..< 25 {
            var resolver = Resolver(keymap: keymap)
            var output = Output()
            var heldPhysical: [CGKeyCode] = []
            var nowMs: UInt64 = 100

            for _ in 0 ..< 40 {
                nowMs += 10 + (nextRand() % 90)
                if nextRand() % 7 == 0 {
                    let out = resolver.tick(nowMach: Clock.msToMach(nowMs))
                    _ = output.apply(out)
                }
                if !heldPhysical.isEmpty, nextRand() % 2 == 0 || heldPhysical.count >= 4 {
                    let idx = Int(nextRand() % UInt64(heldPhysical.count))
                    let code = heldPhysical.remove(at: idx)
                    let out = resolver.process(KeyEvent(machTime: Clock.msToMach(nowMs), keyCode: code, down: false))
                    _ = output.apply(out)
                } else {
                    let code = codes[Int(nextRand() % UInt64(codes.count))]
                    if !heldPhysical.contains(code) {
                        heldPhysical.append(code)
                        let out = resolver.process(KeyEvent(machTime: Clock.msToMach(nowMs), keyCode: code, down: true))
                        _ = output.apply(out)
                    }
                }
            }

            for code in heldPhysical {
                nowMs += 20
                let out = resolver.process(KeyEvent(machTime: Clock.msToMach(nowMs), keyCode: code, down: false))
                _ = output.apply(out)
            }
            if resolver.hasUndecided {
                nowMs += 300
                let out = resolver.tick(nowMach: Clock.msToMach(nowMs))
                _ = output.apply(out)
            }

            XCTAssertTrue(output.pressedKeys.isEmpty, "Unpaired keys left down: \(output.pressedKeys)")
            XCTAssertTrue(output.virtualModifiers.isEmpty, "Unpaired modifiers left down: \(output.virtualModifiers)")
            XCTAssertFalse(resolver.hasActiveState)
        }
    }
}
