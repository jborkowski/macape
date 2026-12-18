import ApplicationServices
@testable import MacapeCore
import XCTest

final class PosterTests: XCTestCase {
    func testMakeSourceDisablesSuppressionInterval() throws {
        let source = try XCTUnwrap(Poster.makeSource())
        XCTAssertEqual(source.localEventsSuppressionInterval, 0.0)
    }

    func testBuildFlagsChangedForAllModifiers() throws {
        let source = try XCTUnwrap(Poster.makeSource())
        for mod in Modifier.allCases {
            let expectedFlags = CGEventFlags(rawValue: mod.genericMask | mod.deviceMask | Modifier.nonCoalescedMask)
            let down = try XCTUnwrap(Poster.buildEvent(.flagsChanged(modifier: mod, down: true, flags: expectedFlags, machTime: 1234), source: source))
            XCTAssertEqual(down.type, .flagsChanged)
            XCTAssertEqual(down.getIntegerValueField(.keyboardEventKeycode), Int64(mod.keyCode))
            XCTAssertEqual(down.getIntegerValueField(.eventSourceUserData), Poster.syntheticMarker)
            XCTAssertEqual(down.timestamp, 1234)
            XCTAssertEqual(down.flags.rawValue & mod.deviceMask, mod.deviceMask)
            XCTAssertEqual(down.flags.rawValue & mod.genericMask, mod.genericMask)
            XCTAssertEqual(down.flags.rawValue & Modifier.nonCoalescedMask, Modifier.nonCoalescedMask)

            let upFlags = CGEventFlags(rawValue: Modifier.nonCoalescedMask)
            let up = try XCTUnwrap(Poster.buildEvent(.flagsChanged(modifier: mod, down: false, flags: upFlags, machTime: 5678), source: source))
            XCTAssertEqual(up.type, .flagsChanged)
            XCTAssertEqual(up.getIntegerValueField(.keyboardEventKeycode), Int64(mod.keyCode))
            XCTAssertEqual(up.flags.rawValue & mod.deviceMask, 0)
            XCTAssertEqual(up.flags.rawValue & mod.genericMask, 0)
        }
    }

    func testBuildKeyEventPreservesTimestampAndMarker() throws {
        let source = try XCTUnwrap(Poster.makeSource())
        let flags = CGEventFlags(rawValue: Modifier.leftCommand.genericMask | Modifier.leftCommand.deviceMask | Modifier.nonCoalescedMask)
        let down = try XCTUnwrap(Poster.buildEvent(.key(code: 0x08, down: true, flags: flags, machTime: 999), source: source))
        XCTAssertEqual(down.type, .keyDown)
        XCTAssertEqual(down.getIntegerValueField(.keyboardEventKeycode), 0x08)
        XCTAssertEqual(down.getIntegerValueField(.eventSourceUserData), Poster.syntheticMarker)
        XCTAssertEqual(down.timestamp, 999)
        XCTAssertTrue(down.flags.contains(.maskCommand))

        let up = try XCTUnwrap(Poster.buildEvent(.key(code: 0x08, down: false, flags: flags, machTime: 1005), source: source))
        XCTAssertEqual(up.type, .keyUp)
    }

    @MainActor
    func testBuildShiftedKeyEventSetsUppercaseUnicodeString() throws {
        Poster.refreshLayout()
        let source = try XCTUnwrap(Poster.makeSource())
        let flags = CGEventFlags(rawValue: Modifier.leftShift.genericMask | Modifier.leftShift.deviceMask | Modifier.nonCoalescedMask)
        let event = try XCTUnwrap(Poster.buildEvent(.key(code: 0x0B, down: true, flags: flags, machTime: 1), source: source))

        var len = 0
        var buf = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &buf)
        XCTAssertEqual(String(utf16CodeUnits: buf, count: len), "B")
    }

    func testBuildArrowKeyPreservesNumericPadAndFnFlags() throws {
        let source = try XCTUnwrap(Poster.makeSource())
        let flags = CGEventFlags(rawValue: Modifier.nonCoalescedMask)
        let event = try XCTUnwrap(Poster.buildEvent(.key(code: 123, down: true, flags: flags, machTime: 1), source: source))
        XCTAssertTrue(event.flags.contains(.maskNumericPad))
        XCTAssertTrue(event.flags.contains(.maskSecondaryFn))
    }
}
