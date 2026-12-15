import Foundation

/// How sizes, speeds, times and counts are written in the window.
nonisolated public enum RunFormat {
    /// A size, such as "48.2 GB".
    public static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    /// A copying speed, such as "412 MB/s".
    public static func speed(_ bytesPerSecond: Double) -> String {
        "\(bytes(Int64(bytesPerSecond.rounded())))/s"
    }

    /// The time a copy still needs, rounded so it does not flicker: "about 3 min left".
    public static func timeLeft(seconds: Double) -> String {
        guard seconds >= 60 else { return "less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "about \(minutes) min left" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "about \(hours) hr left" : "about \(hours) hr \(rest) min left"
    }

    /// A number with its noun, in the plural unless the number is one: "1 file", "2 files".
    public static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
    }
}
