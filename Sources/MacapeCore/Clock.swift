import Foundation

public enum Clock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    public static func msToMach(_ milliseconds: UInt64) -> UInt64 {
        let nanoseconds = milliseconds.multipliedReportingOverflow(by: 1_000_000)
        guard !nanoseconds.overflow else { return UInt64.max }
        return nanoseconds.partialValue * UInt64(timebase.denom) / UInt64(timebase.numer)
    }

    public static func machDeltaToNanoseconds(_ deltaMach: UInt64) -> UInt64 {
        let nanoseconds = deltaMach.multipliedReportingOverflow(by: UInt64(timebase.numer))
        guard !nanoseconds.overflow else { return UInt64.max }
        return nanoseconds.partialValue / UInt64(timebase.denom)
    }
}
