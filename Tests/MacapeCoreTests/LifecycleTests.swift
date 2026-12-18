import ApplicationServices
@testable import MacapeCore
import os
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

    @MainActor
    func testDaemonHostRejectsDuplicateLockAndFinishesStatusStream() async {
        let dir = NSTemporaryDirectory() + "macape-dup-\(UUID().uuidString)"
        let lockPath = dir + "/macape.lock"
        let configPath = dir + "/macape.conf"
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let held = SingleInstanceLock(path: lockPath)
        XCTAssertNotNil(held)
        defer { held?.release() }

        let host = DaemonHost(
            configPath: configPath,
            lockPath: lockPath,
            retryBaseDelay: .milliseconds(20),
            trustCheck: { false }
        )
        XCTAssertThrowsError(try host.start(waitForAccessibility: true)) { error in
            guard case let DaemonHostError.alreadyRunning(path) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, lockPath)
        }
        host.stop()

        var received = 0
        for await _ in host.statusUpdates { received += 1 }
        XCTAssertEqual(received, 0)
    }

    @MainActor
    func testDaemonHostStreamsInitialStatusRetriesAndCancelsOnStop() async throws {
        let dir = NSTemporaryDirectory() + "macape-retry-\(UUID().uuidString)"
        let lockPath = dir + "/macape.lock"
        let configPath = dir + "/macape.conf"
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let checks = OSAllocatedUnfairLock(initialState: 0)
        let host = DaemonHost(
            configPath: configPath,
            lockPath: lockPath,
            retryBaseDelay: .milliseconds(20),
            trustCheck: {
                checks.withLock { $0 += 1 }
                return false
            }
        )
        try host.start(waitForAccessibility: true)

        var iterator = host.statusUpdates.makeAsyncIterator()
        let firstStatus = await iterator.next()
        let initial = try XCTUnwrap(firstStatus)
        XCTAssertFalse(initial.accessibilityTrusted)
        XCTAssertTrue(initial.starting)
        XCTAssertFalse(initial.tapAvailable)

        let countAtStart = checks.withLock { $0 }
        try await Task.sleep(for: .milliseconds(100))
        let countBeforeStop = checks.withLock { $0 }
        XCTAssertGreaterThanOrEqual(countBeforeStop, countAtStart + 2)

        host.stop()
        let afterStop = await iterator.next()
        XCTAssertNil(afterStop)

        let countAtStop = checks.withLock { $0 }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(checks.withLock { $0 }, countAtStop)
    }

    @MainActor
    func testDaemonHostRestartReloadsAndKeepsStatusStreamAlive() async throws {
        let dir = NSTemporaryDirectory() + "macape-restart-\(UUID().uuidString)"
        let lockPath = dir + "/macape.lock"
        let configPath = dir + "/macape.conf"
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let host = DaemonHost(
            configPath: configPath,
            lockPath: lockPath,
            retryBaseDelay: .milliseconds(50),
            trustCheck: { false }
        )
        try host.start(waitForAccessibility: true)

        var iterator = host.statusUpdates.makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertNotNil(first)

        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "hold_timeout_ms = 300\n".write(toFile: configPath, atomically: true, encoding: .utf8)
        host.restart()
        XCTAssertTrue(host.configErrors.isEmpty)

        try "invalid_key = bogus\n".write(toFile: configPath, atomically: true, encoding: .utf8)
        host.restart()
        XCTAssertFalse(host.configErrors.isEmpty)

        try "hold_timeout_ms = 220\n".write(toFile: configPath, atomically: true, encoding: .utf8)
        host.restart()
        XCTAssertTrue(host.configErrors.isEmpty)

        let afterRestart = await iterator.next()
        let status = try XCTUnwrap(afterRestart)
        XCTAssertFalse(status.accessibilityTrusted)
        XCTAssertTrue(status.starting)
        XCTAssertFalse(status.tapAvailable)

        host.stop()
        let finished = await iterator.next()
        XCTAssertNil(finished)
    }

    @MainActor
    func testDaemonHostReloadsSymlinkedConfigOnTargetEdit() async throws {
        let root = NSTemporaryDirectory() + "macape-symlink-\(UUID().uuidString)"
        let linkDir = root + "/link"
        let targetDir = root + "/target"
        let linkPath = linkDir + "/macape.conf"
        let targetPath = targetDir + "/macape.conf"
        let lockPath = root + "/macape.lock"
        defer { try? FileManager.default.removeItem(atPath: root) }

        try FileManager.default.createDirectory(atPath: linkDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: targetDir, withIntermediateDirectories: true)
        try "hold_timeout_ms = 220\n".write(toFile: targetPath, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: targetPath)

        let host = DaemonHost(
            configPath: linkPath,
            lockPath: lockPath,
            retryBaseDelay: .seconds(60),
            trustCheck: { false }
        )
        try host.start(waitForAccessibility: true)
        defer { host.stop() }
        XCTAssertTrue(host.configErrors.isEmpty)

        try "bogus_key = bad\n".write(toFile: targetPath, atomically: true, encoding: .utf8)
        for _ in 0 ..< 25 where host.configErrors.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(host.configErrors.isEmpty)

        try "hold_timeout_ms = 250\n".write(toFile: targetPath, atomically: true, encoding: .utf8)
        for _ in 0 ..< 25 where !host.configErrors.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(host.configErrors.isEmpty)
    }
}
