@testable import MacapeCore
import XCTest

final class ConfigTests: XCTestCase {
    func testPerKeyHoldTimeoutAndLeftRightModifiers() throws {
        let path = NSTemporaryDirectory() + "macape-test.conf"
        let text = """
        hold_timeout_ms = 220
        A = lcmd 150
        S = lalt 180 160
        ; = rcmd
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let (config, loaded, errors) = Config.load(from: path)
        XCTAssertTrue(loaded)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors[0].contains("tap timeout is deprecated"))
        XCTAssertEqual(config.mappings[0].modifier, .leftCommand)
        XCTAssertEqual(config.holdTimeout(for: config.mappings[0]), 150)
        XCTAssertEqual(config.mappings[1].modifier, .leftOption)
        XCTAssertEqual(config.holdTimeout(for: config.mappings[1]), 180)
        XCTAssertEqual(config.mappings[2].modifier, .rightCommand)
    }

    func testQmkOptionsAndDeprecations() throws {
        let path = NSTemporaryDirectory() + "macape-qmk.conf"
        let text = """
        hold_timeout_ms = 240
        prior_idle_ms = 0
        quick_tap_ms = 120
        chordal_hold = false
        tcp_port = 9999
        tap_timeout_ms = 100
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let (config, loaded, errors) = Config.load(from: path)
        XCTAssertTrue(loaded)
        XCTAssertEqual(config.holdTimeoutMs, 240)
        XCTAssertEqual(config.priorIdleMs, 0)
        XCTAssertEqual(config.quickTapMs, 120)
        XCTAssertFalse(config.chordalHold)
        XCTAssertEqual(errors.count, 2)
        XCTAssertTrue(errors.contains { $0.contains("tcp_port") })
        XCTAssertTrue(errors.contains { $0.contains("tap_timeout_ms") })
    }

    func testLayerSection() throws {
        let path = NSTemporaryDirectory() + "macape-layer.conf"
        let text = """
        [layer space]
        hold = space
        j = left
        k = down
        l = up
        ; = right
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let (config, _, _) = Config.load(from: path)
        XCTAssertEqual(config.layer.holdKeyCode, 49)
        XCTAssertEqual(config.layer.mappings[38], 123)
        XCTAssertEqual(config.layer.mappings[40], 125)
    }

    func testSwapSection() throws {
        let path = NSTemporaryDirectory() + "macape-swap.conf"
        let text = """
        [swap]
        caps_lock = escape
        right_command = left_control
        """
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let (config, loaded, errors) = Config.load(from: path)
        XCTAssertTrue(loaded)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(config.swaps.mappings[57], 53)
        XCTAssertEqual(config.swaps.mappings[54], 59)
    }
}
