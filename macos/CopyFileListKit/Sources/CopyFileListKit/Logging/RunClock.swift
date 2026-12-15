import Foundation

/// The time as the log writes it. Tests pass a fixed time and time zone.
public struct RunClock: Sendable {
    public var now: @Sendable () -> Date
    public var timeZone: TimeZone

    public init(now: @escaping @Sendable () -> Date = { Date() }, timeZone: TimeZone = .current) {
        self.now = now
        self.timeZone = timeZone
    }

    /// `2026-12-15 10:42:07`, for the log's header and summary.
    public func stamp() -> String {
        let parts = self.parts()
        return "\(Self.date(parts)) \(Self.time(parts))"
    }

    /// `2026-12-15 10:42:07.250`, for lines of the debug log.
    public func preciseStamp() -> String {
        let parts = self.parts()
        let milliseconds = (parts.nanosecond ?? 0) / 1_000_000
        return "\(Self.date(parts)) \(Self.time(parts)).\(Self.padded(milliseconds, 3))"
    }

    /// `20261215_104207`, for the session lines of the missing and existing lists.
    public func compactStamp() -> String {
        let parts = self.parts()
        return [parts.year, parts.month, parts.day].enumerated()
            .map { Self.padded($1 ?? 0, $0 == 0 ? 4 : 2) }.joined()
            + "_"
            + [parts.hour, parts.minute, parts.second].map { Self.padded($0 ?? 0, 2) }.joined()
    }

    private func parts() -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: now())
    }

    private static func date(_ parts: DateComponents) -> String {
        "\(padded(parts.year ?? 0, 4))-\(padded(parts.month ?? 0, 2))-\(padded(parts.day ?? 0, 2))"
    }

    private static func time(_ parts: DateComponents) -> String {
        "\(padded(parts.hour ?? 0, 2)):\(padded(parts.minute ?? 0, 2)):\(padded(parts.second ?? 0, 2))"
    }

    private static func padded(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
