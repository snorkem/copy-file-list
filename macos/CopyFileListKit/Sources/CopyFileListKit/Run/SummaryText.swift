import Foundation

/// The summary at the end of a run's log, in the wording of the Python tool's `_log_summary`.
///
/// Different from Python on purpose: the transfer speed is measured over the copying alone and is
/// left out of a dry run, the look-alike count always comes before the elapsed time, and files that
/// could not be copied, destinations that were skipped and a cancelled run are stated.
enum SummaryText {
    static let rule = "======================================================"

    /// The lines of the summary, starting with a blank line.
    ///
    /// - Parameter stamp: The date and time for the title, as `RunClock.stamp()` writes it.
    static func lines(for summary: RunSummary, input: RunInput, stamp: String) -> [String] {
        let would = summary.dryRun ? "that would be " : ""
        var lines = [
            "",
            rule,
            "\(summary.dryRun ? "Dry Run " : "")Summary - \(stamp)",
        ]
        if summary.cancelled {
            lines.append("The run was cancelled before it finished.")
        }
        lines += [
            "Source directories specified: \(summary.sourcesSpecified)",
            "Total directories searched: \(summary.directoriesSearched)",
            "Patterns processed: \(summary.namesProcessed)",
            "Files found : \(summary.filesFound)",
            "Files \(would)copied : \(summary.filesCopied)",
            "Files \(would)skipped : \(summary.filesSkipped)",
            "Files \(would)replaced (did not match source): \(summary.filesReplaced)",
        ]
        if summary.copyFailures > 0 {
            lines.append("Files that could not be copied: \(summary.copyFailures)")
        }
        if summary.destinationsSkipped > 0 {
            lines.append("Destinations skipped: \(summary.destinationsSkipped)")
        }
        if summary.foldersNotSearched > 0 {
            lines.append("Folders that could not be searched: \(summary.foldersNotSearched)")
        }
        lines += [
            "Duplicate filenames skipped: \(summary.duplicatesSkipped)",
            "Patterns with no matches: \(summary.namesMissing)",
            "Files excluded by pattern: \(summary.excludedByPattern)",
            "Files excluded by size: \(summary.excludedBySize)",
            "Total data \(would)copied: \(summary.bytesCopied / megabyte) MB",
        ]
        if summary.imageSequences > 0 {
            lines.append("Image sequences: \(summary.imageSequences) (\(summary.sequenceFrames) frames)")
        }
        if input.isBurnIn {
            lines.append("Burn-in names matched by look-alike characters: \(summary.lookAlikeMatches)")
        }
        lines.append("Total elapsed time: \(duration(summary.elapsed))")

        if !summary.dryRun, summary.bytesCopied > 0, summary.copySeconds > 0 {
            let speed = summary.averageBytesPerSecond / Double(megabyte)
            lines.append("Average Transfer Speed: \(String(format: "%.2f", speed)) MB/s")
        }
        switch input {
        case .edl(let file):
            lines.append("EDL file parsed: \(file.path)")
        case .burnInVideo(let video, _, _):
            lines.append("Burn-in video scanned: \(video.path)")
        case .fileList, .names, .burnInNames:
            break
        }
        lines.append(rule)
        return lines
    }

    /// A length of time as `1h 2m 5s`, `1m 15s` or `59s`. Part seconds are dropped.
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds))
        let (hours, minutes, rest) = (whole / 3600, whole % 3600 / 60, whole % 60)
        if hours > 0 { return "\(hours)h \(minutes)m \(rest)s" }
        if minutes > 0 { return "\(minutes)m \(rest)s" }
        return "\(rest)s"
    }

    private static let megabyte: Int64 = 1024 * 1024
}
