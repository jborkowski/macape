import Foundation
import ApplicationServices

/// The resolver and its timers use raw Mach ticks sampled on the tap thread.
/// Quartz event timestamps are nanoseconds, not raw ticks on Apple Silicon.
public enum Clock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Current monotonic time in milliseconds (mach-absolute domain).
    public static func nowMs() -> UInt64 {
        machToMs(mach_absolute_time())
    }

    /// High-resolution monotonic microseconds, used only to measure how long a
    /// callback took to *process* (a duration), not for hold/tap timing.
    public static func nowUs() -> UInt64 {
        let mach = mach_absolute_time()
        let ns = mach.multipliedReportingOverflow(by: UInt64(timebase.numer))
        guard !ns.overflow else { return 0 }
        return ns.partialValue / UInt64(timebase.denom) / 1_000
    }

    /// Convert a mach-absolute timestamp to whole
    /// milliseconds. Returns `UInt64.max` on overflow (defensive; unreachable
    /// in practice for real event timestamps).
    public static func machToMs(_ mach: UInt64) -> UInt64 {
        let ns = mach.multipliedReportingOverflow(by: UInt64(timebase.numer))
        guard !ns.overflow else { return UInt64.max }
        return ns.partialValue / UInt64(timebase.denom) / 1_000_000
    }

    /// Inverse of `machToMs`: convert milliseconds to a mach-absolute timestamp.
    public static func msToMach(_ ms: UInt64) -> UInt64 {
        let ns = ms.multipliedReportingOverflow(by: 1_000_000)
        guard !ns.overflow else { return UInt64.max }
        return ns.partialValue * UInt64(timebase.denom) / UInt64(timebase.numer)
    }

    /// Quartz time for display only. Not a resolver deadline.
    public static func eventMs(_ event: CGEvent) -> UInt64 {
        event.timestamp / 1_000_000
    }

    /// Nanoseconds between two mach-absolute timestamps (`end &- start`).
    public static func machDeltaToNanoseconds(_ deltaMach: UInt64) -> UInt64 {
        let ns = deltaMach.multipliedReportingOverflow(by: UInt64(timebase.numer))
        guard !ns.overflow else { return UInt64.max }
        return ns.partialValue / UInt64(timebase.denom)
    }
}
