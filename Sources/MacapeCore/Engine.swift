import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os

public struct EngineStatus: Equatable, Sendable {
    public var enabled: Bool
    public var accessibilityTrusted: Bool
    public var secureInputActive: Bool
    public var tapAvailable = true
    public var starting = false
    public var pausedByPanic: Bool

    public init(
        enabled: Bool = true,
        accessibilityTrusted: Bool = true,
        secureInputActive: Bool = false,
        pausedByPanic: Bool = false
    ) {
        self.enabled = enabled
        self.accessibilityTrusted = accessibilityTrusted
        self.secureInputActive = secureInputActive
        self.pausedByPanic = pausedByPanic
    }
}

private let tapCallback: CGEventTapCallBack = { proxy, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return autoreleasepool {
        Unmanaged<Engine>.fromOpaque(refcon).takeUnretainedValue().handle(proxy: proxy, type: type, event: event)
    }
}

private final class TapPort {
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var isEnabled: Bool {
        tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    func enable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    func install(on runLoop: CFRunLoop, refcon: UnsafeMutableRawPointer) throws {
        self.runLoop = runLoop
        let bit: (CGEventType) -> CGEventMask = { CGEventMask(1) << CGEventMask($0.rawValue) }
        let mask = bit(.keyDown) | bit(.keyUp) | bit(.flagsChanged)
            | bit(.leftMouseDown) | bit(.rightMouseDown) | bit(.otherMouseDown)

        // The host and tap thread retry asynchronously. Never sleep on the input thread.
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: refcon
        ) else { throw Engine.StartError.tapCreate }

        let rls = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(runLoop, rls, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        tapSource = rls
    }

    /// Full teardown prevents WindowServer tap leaks on macOS 26.6+ (Karabiner #4498).
    func teardown() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop, let tapSource { CFRunLoopRemoveSource(runLoop, tapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tapSource = nil
        tap = nil
    }

    func ensureEnabled(refcon: UnsafeMutableRawPointer) {
        if isEnabled { return }
        enable()
        if isEnabled { return }
        guard let runLoop else { return }
        teardown()
        do {
            try install(on: runLoop, refcon: refcon)
            MacapeLog.engine.warning("reinstalled disabled event tap")
        } catch {
            MacapeLog.engine.error("failed to reinstall event tap: \(error.localizedDescription, privacy: .public)")
        }
    }
}

public final class Engine: @unchecked Sendable {
    public enum StartError: Error, LocalizedError {
        case sourceCreate
        case tapCreate

        public var errorDescription: String? {
            switch self {
            case .sourceCreate: "CGEventSource creation failed"
            case .tapCreate: "CGEventTapCreate failed"
            }
        }
    }

    private let onStatusChange: (@Sendable (EngineStatus) -> Void)?

    private var config: Config
    private var resolver: Resolver
    private var output = Output()
    private var swappedSourceModifiers: Set<Modifier>
    private let source: CGEventSource

    private let tapPort = TapPort()
    private var tapRunLoop: CFRunLoop?

    private let deadlineTimer: DispatchSourceTimer
    private var scheduledMach: UInt64?
    private var safetyCheckMach: UInt64?
    private var retryMach: UInt64?
    private var retryMs: UInt64 = 500
    private var suspended = false

    private let statusLock = OSAllocatedUnfairLock<EngineStatus>(
        initialState: EngineStatus(accessibilityTrusted: AXIsProcessTrusted())
    )

    private var panicDownCodes: Set<CGKeyCode> = []
    private static let panicChord: Set<CGKeyCode> = [51, 53, 36] // Backspace + Escape + Return
    private var secureInputActive = false
    private var stopped = false

    private init(config: Config, onStatusChange: (@Sendable (EngineStatus) -> Void)?) throws {
        self.onStatusChange = onStatusChange
        guard let src = Poster.makeSource() else { throw StartError.sourceCreate }
        deadlineTimer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        self.config = config
        resolver = Resolver(keymap: Keymap(config: config), config: config.resolverConfig)
        swappedSourceModifiers = Set(config.swaps.mappings.keys.compactMap(Modifier.from(keyCode:)))
        source = src
    }

    public static func start(config: Config, onStatusChange: (@Sendable (EngineStatus) -> Void)? = nil) throws -> Engine {
        let engine = try Engine(config: config, onStatusChange: onStatusChange)
        engine.deadlineTimer.setEventHandler { [weak engine] in
            engine?.performOnTapLoop { [weak engine] in engine?.fireDeadlineTimer() }
        }
        engine.deadlineTimer.activate()
        try engine.startTapThread()
        engine.refresh()
        return engine
    }

    public var status: EngineStatus { statusLock.withLock { $0 } }
    public var enabled: Bool { statusLock.withLock { $0.enabled } }

    public func applyConfig(_ config: Config) {
        performOnTapLoop { [self] in
            releaseAllState(proxy: nil)
            self.config = config
            resolver = Resolver(keymap: Keymap(config: config), config: config.resolverConfig, enabled: resolver.enabled)
            swappedSourceModifiers = Set(config.swaps.mappings.keys.compactMap(Modifier.from(keyCode:)))
            rescheduleDeadlineTimer()
        }
    }

    public func setEnabled(_ enabled: Bool) {
        performOnTapLoop { [self] in
            let wasPanic = statusLock.withLock { $0.pausedByPanic }
            guard resolver.enabled != enabled || (enabled && wasPanic) else { return }
            if !enabled { releaseAllState(proxy: nil) }
            resolver.enabled = enabled
            let updated = statusLock.withLock { state -> EngineStatus in
                state.enabled = enabled
                if enabled { state.pausedByPanic = false }
                return state
            }
            onStatusChange?(updated)
            refreshEnvironment()
        }
    }

    public func handleLifecyclePause() {
        performOnTapLoop { [self] in
            suspended = true
            releaseAllState(proxy: nil)
            tapPort.teardown()
            retryMach = nil
            rescheduleDeadlineTimer()
        }
    }

    public func handleLifecycleResume() {
        performOnTapLoop { [self] in
            suspended = false
            refreshEnvironment()
        }
    }

    public func refresh() {
        performOnTapLoop { [self] in refreshEnvironment() }
    }

    public func stop() {
        let done = DispatchSemaphore(value: 0)
        performOnTapLoop { [self] in
            stopped = true
            deadlineTimer.cancel()
            releaseAllState(proxy: nil)
            tapPort.teardown()
            if let runLoop = tapRunLoop { CFRunLoopStop(runLoop) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + .seconds(1))
    }

    private func performOnTapLoop(_ block: @escaping @Sendable () -> Void) {
        guard let tapRunLoop else { return }
        CFRunLoopPerformBlock(tapRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, !self.stopped else { return }
            block()
        }
        CFRunLoopWakeUp(tapRunLoop)
    }

    private func startTapThread() throws {
        let ready = DispatchSemaphore(value: 0)
        final class ResultBox: @unchecked Sendable { var error: Error? }
        let box = ResultBox()

        let thread = Thread { [self] in
            let runLoop = CFRunLoopGetCurrent()!
            tapRunLoop = runLoop
            do {
                try tapPort.install(on: runLoop, refcon: Unmanaged.passUnretained(self).toOpaque())
            } catch {
                box.error = error
                ready.signal()
                return
            }
            // Keep the run loop available for resume/stop even with the HID
            // tap removed. A port, unlike a repeating timer, never polls.
            let keepAlive = Port()
            RunLoop.current.add(keepAlive, forMode: .default)
            ready.signal()
            CFRunLoopRun()
            keepAlive.invalidate()
        }
        thread.name = "com.macape.tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        if let error = box.error { throw error }
    }

    // Called on launch recovery, foreground changes, menu open and wake, not
    // on a periodic timer. All tap state belongs to this thread.
    private func refreshEnvironment() {
        guard !suspended, !stopped else { return }
        let trusted = AXIsProcessTrusted()
        if !trusted || !resolver.enabled {
            releaseAllState(proxy: nil)
            tapPort.teardown()
            retryMach = nil
        } else if !tapPort.isEnabled {
            releaseAllState(proxy: nil)
            tapPort.ensureEnabled(refcon: Unmanaged.passUnretained(self).toOpaque())
        }
        let available = tapPort.isEnabled
        if resolver.enabled && !available {
            retryMach = mach_absolute_time() &+ Clock.msToMach(retryMs)
            retryMs = min(retryMs * 2, 60_000)
        } else {
            retryMach = nil
            retryMs = 500
        }
        let changed = statusLock.withLock { state in
            let changed = state.accessibilityTrusted != trusted || state.tapAvailable != available
            state.accessibilityTrusted = trusted
            state.tapAvailable = available
            return changed
        }
        if changed { onStatusChange?(status) }
        updateSecureInput()
        rescheduleDeadlineTimer()
    }

    // Secure Input has no reliable change notification. Recheck on transitions
    // and while a key may need releasing, never on a healthy idle timer.
    private func updateSecureInput() {
        let secure = IsSecureEventInputEnabled()
        guard secure != secureInputActive else { return }
        secureInputActive = secure
        if secure { releaseAllState(proxy: nil) }
        statusLock.withLock { $0.secureInputActive = secure }
        onStatusChange?(status)
    }
}

extension Engine {
    fileprivate func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == Poster.syntheticMarker {
            return Unmanaged.passUnretained(event)
        }
        guard !stopped, !suspended, resolver.enabled else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            releaseAllState(proxy: nil)
            rescheduleDeadlineTimer()
            tapPort.enable()
            // Never rebuild a port inside its own callback.
            refresh()
            return Unmanaged.passUnretained(event)
        }
        if secureInputActive {
            updateSecureInput()
            if secureInputActive { return Unmanaged.passUnretained(event) }
        }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            return handleMouseDown(proxy: proxy, event: event)
        }
        if type == .flagsChanged { return handleFlagsChanged(proxy: proxy, event: event) }
        if type == .keyDown || type == .keyUp {
            return handleKeyEvent(proxy: proxy, down: type == .keyDown, event: event)
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleMouseDown(proxy: CGEventTapProxy, event: CGEvent) -> Unmanaged<CGEvent>? {
        if resolver.hasUndecided {
            postActions(resolver.handleMouseDown(at: mach_absolute_time()), proxy: proxy)
            rescheduleDeadlineTimer()
        }
        if !output.virtualModifiers.isEmpty {
            event.flags = output.effectiveFlags(including: event.flags)
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleFlagsChanged(proxy: CGEventTapProxy, event: CGEvent) -> Unmanaged<CGEvent>? {
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let existing = event.flags
        if resolver.enabled, config.swaps.mappings[code] != nil, let mod = Modifier.from(keyCode: code) {
            let hasDeviceBits = (existing.rawValue & 0xFFFF) != 0
            let down = hasDeviceBits
                ? (existing.rawValue & mod.deviceMask) != 0
                : (existing.rawValue & mod.genericMask) != 0
            let keyEvent = KeyEvent(
                machTime: mach_absolute_time(),
                keyCode: code,
                down: down,
                physicalModifiers: output.physicalModifiers
            )
            postActions(resolver.process(keyEvent), proxy: proxy)
            rescheduleDeadlineTimer()
            return nil
        }
        output.syncPhysicalModifiers(from: existing, excluding: output.virtualModifiers.union(swappedSourceModifiers))
        if !output.virtualModifiers.isEmpty { event.flags = output.effectiveFlags(including: existing) }
        return Unmanaged.passUnretained(event)
    }

    private func handleKeyEvent(proxy: CGEventTapProxy, down: Bool, event: CGEvent) -> Unmanaged<CGEvent>? {
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let existing = event.flags
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if Self.panicChord.contains(code) {
            if down {
                panicDownCodes.insert(code)
                if panicDownCodes == Self.panicChord, resolver.enabled {
                    releaseAllState(proxy: proxy)
                    resolver.enabled = false
                    let updated = statusLock.withLock { state -> EngineStatus in
                        state.enabled = false
                        state.pausedByPanic = true
                        return state
                    }
                    onStatusChange?(updated)
                    refresh()
                    return nil
                }
            } else {
                panicDownCodes.remove(code)
            }
        }

        // A missing flagsChanged release must not bypass all future holds.
        output.syncPhysicalModifiers(from: existing, excluding: output.virtualModifiers.union(swappedSourceModifiers))
        let keyEvent = KeyEvent(
            machTime: mach_absolute_time(),
            keyCode: code,
            down: down,
            isRepeat: isRepeat,
            physicalModifiers: output.physicalModifiers
        )
        let actions = resolver.process(keyEvent)
        defer { rescheduleDeadlineTimer() }

        let expected: ResolverAction = down
            ? .keyDown(code, machTime: keyEvent.machTime)
            : .keyUp(code, machTime: keyEvent.machTime)
        if actions.count == 1, actions[0] == expected {
            if !down { output.removePressedKey(code) }
            if !output.virtualModifiers.isEmpty {
                let flags = output.effectiveFlags(including: existing)
                event.flags = flags
                Poster.applyUnicodeString(to: event, keyCode: code, flags: flags)
            }
            return Unmanaged.passUnretained(event)
        }

        postActions(actions, proxy: proxy)
        return nil
    }

    private func postActions(_ actions: [ResolverAction], proxy: CGEventTapProxy?) {
        for out in output.apply(actions) {
            Poster.post(out, source: source, proxy: proxy)
        }
    }

    private func releaseAllState(proxy: CGEventTapProxy?) {
        panicDownCodes.removeAll()
        postActions(resolver.resetAll(), proxy: proxy)
        for out in output.releaseAll() { Poster.post(out, source: source, proxy: proxy) }
    }

    private func fireDeadlineTimer() {
        guard !suspended, !stopped, scheduledMach != nil else { return }
        scheduledMach = nil
        let now = mach_absolute_time()
        if let retryMach, now >= retryMach {
            refreshEnvironment()
            return
        }
        if let safetyCheckMach, now >= safetyCheckMach { self.safetyCheckMach = nil }
        updateSecureInput()
        if !secureInputActive {
            let actions = resolver.tick(nowMach: now)
            if !actions.isEmpty { postActions(actions, proxy: nil) }
        }
        rescheduleDeadlineTimer()
    }

    private func rescheduleDeadlineTimer() {
        // Only a live binding needs a missed-release safety check.
        let needsRelease = resolver.hasActiveLayer || !output.virtualModifiers.isEmpty || !output.pressedKeys.isEmpty
        if needsRelease && !suspended && resolver.enabled {
            if safetyCheckMach == nil {
                safetyCheckMach = mach_absolute_time() &+ Clock.msToMach(250)
            }
        } else {
            safetyCheckMach = nil
        }
        var next = resolver.nextDeadlineMach
        if let safetyCheckMach { next = min(next ?? .max, safetyCheckMach) }
        if let retryMach { next = min(next ?? .max, retryMach) }
        guard next != scheduledMach else { return }
        scheduledMach = next
        guard let next else {
            deadlineTimer.schedule(deadline: .distantFuture)
            return
        }
        let now = mach_absolute_time()
        let ns = Clock.machDeltaToNanoseconds(next > now ? next - now : 0)
        let leeway = next == retryMach ? 100 : (next == safetyCheckMach ? 25 : 1)
        deadlineTimer.schedule(deadline: .now() + .nanoseconds(Int(clamping: ns)), leeway: .milliseconds(leeway))
    }
}
