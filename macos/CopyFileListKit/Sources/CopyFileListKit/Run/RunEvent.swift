import Foundation

/// The stage a run has reached.
public enum RunPhase: Sendable, Hashable {
    case readingInput
    /// Getting macOS's text recognition ready before a burn-in video is read. It is over at once,
    /// except the first time on a Mac, when macOS builds the recogniser and it takes most of a minute.
    case preparingTextRecognition
    case findingBurnInBoxes
    case scanningVideo
    case searching
    /// With Verify on, comparing the contents of files already at a destination with their originals.
    case comparing(destination: URL, number: Int, of: Int)
    /// Copying to one destination, counted from 1.
    case copying(destination: URL, number: Int, of: Int)
}

/// Why a file that was found is not being copied.
public enum SkipReason: Sendable, Equatable {
    /// The destination already holds a file that matches.
    case alreadyThere
    /// A file with the same name from an earlier source is already going to this destination.
    case duplicateName
}

/// How far the copying to one destination has got.
public struct CopyProgress: Sendable, Equatable {
    public var filesDone: Int
    public var filesTotal: Int
    public var bytesDone: Int64
    public var bytesTotal: Int64

    /// The file being copied, if one is.
    public var currentFile: URL?

    /// The copying speed so far.
    public var bytesPerSecond: Double

    public init(filesDone: Int = 0, filesTotal: Int = 0, bytesDone: Int64 = 0, bytesTotal: Int64 = 0,
                currentFile: URL? = nil, bytesPerSecond: Double = 0) {
        self.filesDone = filesDone
        self.filesTotal = filesTotal
        self.bytesDone = bytesDone
        self.bytesTotal = bytesTotal
        self.currentFile = currentFile
        self.bytesPerSecond = bytesPerSecond
    }

    /// The share of the bytes copied, from 0 to 1. When the sizes are not known it follows the file count.
    public var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        if filesTotal > 0 { return min(1, Double(filesDone) / Double(filesTotal)) }
        return 0
    }
}

/// Something that happened during a run, for whoever started it to show.
public enum RunEvent: Sendable {
    /// A line of the run log. `console` is false for lines the Python tool keeps to the log file.
    case log(String, console: Bool)

    case phase(RunPhase)

    /// Progress through the video while finding boxes or reading names.
    case scanProgress(frame: Int, of: Int)

    /// Progress through the names being searched for.
    case searchProgress(done: Int, of: Int)

    /// A name and the files that matched it. `lookAlike` marks a burn-in name matched by look-alike characters.
    case found(name: String, files: [URL], lookAlike: Bool)

    /// A name with no file to copy.
    case missing(name: String)

    /// Progress through the files found, while those already at the destination are compared.
    case compareProgress(file: URL, done: Int, of: Int)

    case copyProgress(CopyProgress)

    /// A file copied, or in a dry run a file that would be.
    case copied(source: URL, destination: URL)

    case skipped(source: URL, destination: URL, reason: SkipReason)

    case failed(source: URL, destination: URL, message: String)

    /// The run is over. Nothing follows this.
    case finished(RunSummary)
}
