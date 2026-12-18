@testable import MacapeCore
import XCTest

final class ConfigTests: XCTestCase {
    func testPerKeyHoldTimeoutAndInlineComments() throws {
        let path = NSTemporaryDirectory() + "macape-test-\(UUID().uuidString).conf"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let text = """
        hold_timeout_ms = 220 # base hold
        A = lcmd 150 # left cmd
        S = lalt 180
        ; = rcmd
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let res = Config.load(from: path)
        XCTAssertTrue(res.loaded)
        XCTAssertTrue(res.errors.isEmpty)
        XCTAssertEqual(res.config.mappings[0].modifier, .leftCommand)
        XCTAssertEqual(res.config.holdTimeout(for: res.config.mappings[0]), 150)
        XCTAssertEqual(res.config.mappings[1].modifier, .leftOption)
        XCTAssertEqual(res.config.holdTimeout(for: res.config.mappings[1]), 180)
        XCTAssertEqual(res.config.mappings[2].modifier, .rightCommand)
    }

    func testOptionsAndInlineComments() throws {
        let path = NSTemporaryDirectory() + "macape-opts-\(UUID().uuidString).conf"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let text = """
        hold_timeout_ms = 240 # fast
        prior_idle_ms = 0
        quick_tap_ms = 120
        chordal_hold = false
        max_modifier_hold_ms = 5000
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let res = Config.load(from: path)
        XCTAssertTrue(res.loaded)
        XCTAssertTrue(res.errors.isEmpty)
        XCTAssertEqual(res.config.holdTimeoutMs, 240)
        XCTAssertEqual(res.config.priorIdleMs, 0)
        XCTAssertEqual(res.config.quickTapMs, 120)
        XCTAssertFalse(res.config.chordalHold)
        XCTAssertEqual(res.config.maxModifierHoldMs, 5000)
    }

    func testLayerSectionReplacesDefaultsAndEmptyDisables() throws {
        let customPath = NSTemporaryDirectory() + "macape-layer-\(UUID().uuidString).conf"
        let emptyPath = NSTemporaryDirectory() + "macape-nolayer-\(UUID().uuidString).conf"
        defer {
            try? FileManager.default.removeItem(atPath: customPath)
            try? FileManager.default.removeItem(atPath: emptyPath)
        }
        try """
        [layer space]
        hold = space
        h = left
        """.write(toFile: customPath, atomically: true, encoding: .utf8)
        let custom = Config.load(from: customPath).config
        XCTAssertTrue(custom.layer.enabled)
        XCTAssertEqual(custom.layer.holdKeyCode, 49)
        XCTAssertEqual(custom.layer.mappings, [0x04: 123])

        try "[layer]\n".write(toFile: emptyPath, atomically: true, encoding: .utf8)
        let disabled = Config.load(from: emptyPath).config
        XCTAssertFalse(disabled.layer.enabled)
        XCTAssertTrue(disabled.layer.mappings.isEmpty)
    }

    func testSwapSection() throws {
        let path = NSTemporaryDirectory() + "macape-swap-\(UUID().uuidString).conf"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try """
        [swap]
        caps_lock = escape
        right_command = left_control
        """.write(toFile: path, atomically: true, encoding: .utf8)
        let res = Config.load(from: path)
        XCTAssertTrue(res.loaded)
        XCTAssertTrue(res.errors.isEmpty)
        XCTAssertEqual(res.config.swaps.mappings[57], 53)
        XCTAssertEqual(res.config.swaps.mappings[54], 59)
    }

    func testDefaultsRenderRoundTripsAndEnsureFilePreservesExisting() throws {
        let dir = NSTemporaryDirectory() + "macape-ensure-\(UUID().uuidString)"
        let path = dir + "/macape.conf"
        defer { try? FileManager.default.removeItem(atPath: dir) }

        Config.ensureFile(at: path)
        let rendered = Config.load(from: path)
        XCTAssertTrue(rendered.loaded)
        XCTAssertTrue(rendered.errors.isEmpty)
        XCTAssertEqual(rendered.config, Config.defaults)

        try "hold_timeout_ms = 300\n".write(toFile: path, atomically: true, encoding: .utf8)
        Config.ensureFile(at: path)
        XCTAssertEqual(Config.load(from: path).config.holdTimeoutMs, 300)
    }
}
