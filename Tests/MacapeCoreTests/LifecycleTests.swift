import ApplicationServices
@testable import MacapeCore
import XCTest

final class LifecycleTests: XCTestCase {
    func testResetAllReleasesAllHeldModifiersAndKeysOnSleepOrLock() {
        var resolver = Resolver(keymap: Keymap(config: Config.defaults))
        var output = Output()

        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(100), keyCode: 0x00, down: true)))
        _ = output.apply(resolver.tick(nowMach: Clock.msToMach(320)))
        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(350), keyCode: 49, down: true)))
        _ = output.apply(resolver.process(KeyEvent(machTime: Clock.msToMach(380), keyCode: 0x26, down: true)))
        _ = output.apply(resolver.tick(nowMach: Clock.msToMach(600)))

        XCTAssertEqual(output.virtualModifiers, [.leftCommand])
        XCTAssertEqual(output.pressedKeys, [123])

        let actions = resolver.resetAll()
        let resetEvents = output.apply(actions) + output.releaseAll()
        XCTAssertTrue(resetEvents.contains {
            if case .key(code: 123, down: false, _, machTime: nil) = $0 { return true }
            return false
        })
        XCTAssertTrue(resetEvents.contains {
            if case .flagsChanged(modifier: .leftCommand, down: false, _, machTime: nil) = $0 { return true }
            return false
        })
        XCTAssertTrue(output.pressedKeys.isEmpty)
        XCTAssertTrue(output.virtualModifiers.isEmpty)
        XCTAssertFalse(resolver.hasActiveState)
    }

    func testSingleInstanceLockExclusivityAndRelease() {
        let path = NSTemporaryDirectory() + "macape-lock-\(UUID().uuidString).lock"
        defer { try? FileManager.default.removeItem(atPath: path) }

        let first = SingleInstanceLock(path: path)
        XCTAssertNotNil(first)
        XCTAssertNil(SingleInstanceLock(path: path))

        first?.release()
        let second = SingleInstanceLock(path: path)
        XCTAssertNotNil(second)
        second?.release()
    }

    func testMachAbsoluteTimeDomainMatchesEventTimestamp() throws {
        let src = CGEventSource(stateID: .hidSystemState)
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: src, virtualKey: 0x00, keyDown: true))
        let stamp = mach_absolute_time()
        event.timestamp = stamp
        XCTAssertEqual(event.timestamp, stamp)
    }
}
