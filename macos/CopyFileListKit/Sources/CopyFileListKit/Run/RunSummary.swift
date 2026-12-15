import Foundation

/// The totals of a run, as written in the summary at the end of the log.
public struct RunSummary: Sendable, Equatable {
    public var dryRun = false

    /// The run was stopped before it finished.
    public var cancelled = false

    /// A burn-in scan that wrote its names and stopped, without searching or copying.
    public var scanOnly = false

    public var sourcesSpecified = 0
    public var directoriesSearched = 0

    /// Names or patterns searched for.
    public var namesProcessed = 0
    public var namesMissing = 0

    public var filesFound = 0

    /// Files copied, or in a dry run files that would be.
    public var filesCopied = 0

    /// Files left alone because the destination already had them.
    public var filesSkipped = 0

    /// Files at the destination that did not match their source and were copied again.
    public var filesReplaced = 0

    public var duplicatesSkipped = 0
    public var excludedByPattern = 0
    public var excludedBySize = 0
    public var bytesCopied: Int64 = 0

    public var imageSequences = 0
    public var sequenceFrames = 0

    /// Burn-in names that only matched a file once look-alike characters were ignored.
    public var lookAlikeMatches = 0

    /// Files that could not be copied, over every destination.
    public var copyFailures = 0

    /// Destinations skipped because they were short of space or could not be used.
    public var destinationsSkipped = 0

    /// Folders that could not be searched, in full or in part: one that went away or that macOS
    /// would not open. Names may be missing because of it.
    public var foldersNotSearched = 0

    public var elapsed: TimeInterval = 0

    /// Time spent copying, which the transfer speed is measured over.
    public var copySeconds: TimeInterval = 0

    /// The names written by a burn-in scan, when there was one.
    public var burnInNamesFile: URL?

    /// The report written by a burn-in scan, when there was one.
    public var burnInReportFile: URL?

    public init() {}

    /// Whether the run did everything it set out to do. Names that were not found do not count against it.
    public var succeeded: Bool {
        !cancelled && copyFailures == 0 && destinationsSkipped == 0 && foldersNotSearched == 0
    }

    public var averageBytesPerSecond: Double {
        copySeconds > 0 ? Double(bytesCopied) / copySeconds : 0
    }
}
