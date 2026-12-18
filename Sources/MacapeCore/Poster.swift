import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os

public enum Poster {
    public static let syntheticMarker: Int64 = 0x6D61_6361_7065

    private struct LayoutSnapshot: Sendable {
        var data: Data
        var keyboardType: UInt32
    }

    private static let layoutLock = OSAllocatedUnfairLock<LayoutSnapshot?>(initialState: nil)

    public static func refreshLayout() {
        // TISCopyCurrentKeyboardLayoutInputSource requires the main thread.
        guard Thread.isMainThread else { return }
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawLayout = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData)
        else {
            layoutLock.withLock { $0 = nil }
            return
        }
        let data = Unmanaged<CFData>.fromOpaque(rawLayout).takeUnretainedValue() as Data
        let kbdType = UInt32(LMGetKbdType())
        layoutLock.withLock { $0 = LayoutSnapshot(data: data, keyboardType: kbdType) }
    }

    public static func translateUnicode(keyCode: CGKeyCode, flags: CGEventFlags) -> [UniChar]? {
        guard Keymap.isTypingKey(keyCode),
              flags.contains(.maskShift) || flags.contains(.maskAlternate),
              !flags.contains(.maskCommand),
              !flags.contains(.maskControl) else { return nil }

        var snapshot = layoutLock.withLock { $0 }
        if snapshot == nil, Thread.isMainThread {
            refreshLayout()
            snapshot = layoutLock.withLock { $0 }
        }
        guard let snapshot else { return nil }

        var modState: UInt32 = 0
        if flags.contains(.maskShift) { modState |= UInt32(shiftKey >> 8) }
        if flags.contains(.maskAlphaShift) { modState |= UInt32(alphaLock >> 8) }
        if flags.contains(.maskAlternate) { modState |= UInt32(optionKey >> 8) }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 8)
        var length = 0
        let status = snapshot.data.withUnsafeBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(
                base,
                UInt16(keyCode),
                UInt16(kUCKeyActionDown),
                modState,
                snapshot.keyboardType,
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return Array(chars.prefix(length))
    }

    public static func applyUnicodeString(to event: CGEvent, keyCode: CGKeyCode, flags: CGEventFlags) {
        guard var chars = translateUnicode(keyCode: keyCode, flags: flags) else { return }
        event.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
    }

    public static func makeSource() -> CGEventSource? {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        source.localEventsSuppressionInterval = 0.0
        return source
    }

    public static func buildEvent(_ out: OutEvent, source: CGEventSource) -> CGEvent? {
        switch out {
        case let .key(code, down, flags, machTime):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return nil }
            let nativeFlags = event.flags.intersection([.maskNumericPad, .maskSecondaryFn])
            let combinedFlags = flags.union(nativeFlags)
            event.flags = combinedFlags
            applyUnicodeString(to: event, keyCode: code, flags: combinedFlags)
            event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            if let machTime { event.timestamp = machTime }
            return event

        case let .flagsChanged(modifier, down, flags, machTime):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: modifier.keyCode, keyDown: down) else {
                return nil
            }
            event.type = .flagsChanged
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            if let machTime { event.timestamp = machTime }
            return event
        }
    }

    public static func post(_ out: OutEvent, source: CGEventSource, proxy: CGEventTapProxy?) {
        guard let event = buildEvent(out, source: source) else { return }
        // Replayed events leave in action order, never with raw tick timestamps.
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        if let proxy {
            event.tapPostEvent(proxy)
        } else {
            event.post(tap: .cghidEventTap)
        }
    }
}
