import Foundation

/// Where the names to search for come from.
public enum RunInput: Sendable, Equatable {
    /// A text file with one name or pattern per line.
    case fileList(URL)

    /// Names or patterns typed into the app, matched like a file list.
    case names([String])

    /// An EDL whose source file or clip names are searched for.
    case edl(URL)

    /// A video whose burned-in file names are read and searched for.
    ///
    /// With no boxes, the name fields are found automatically. With `scanOnly`, the names are
    /// written next to the log and nothing is searched for or copied.
    case burnInVideo(URL, boxes: [Box], scanOnly: Bool)

    /// A list of burn-in names: a `.burnin.txt` file that has been checked, or the names kept in the
    /// review screen. Matched like burn-in names, look-alike characters included.
    case burnInNames(URL)

    /// Whether names are matched the burn-in way: without case, then by look-alike characters.
    public var isBurnIn: Bool {
        switch self {
        case .burnInVideo, .burnInNames: true
        case .fileList, .names, .edl: false
        }
    }

    /// Whether names are matched without regard to case, as EDL and burn-in names are.
    public var matchesNamesWithoutCase: Bool {
        switch self {
        case .edl, .burnInVideo, .burnInNames: true
        case .fileList, .names: false
        }
    }
}

/// Everything that defines one run: what to look for, where, and how to copy it.
public struct RunOptions: Sendable, Equatable {
    /// Folders to search, in the order they are tried.
    public var sources: [URL]

    /// Folders to copy to. Each gets every file found.
    public var destinations: [URL]

    /// The run log. The missing, existing, debug and burn-in files are written beside it.
    public var logFile: URL

    public var input: RunInput

    /// Treat file-list entries and exclude patterns as regular expressions instead of glob patterns.
    public var useRegex: Bool

    /// Files larger than this many megabytes are skipped. `nil` means no limit.
    public var maxSizeMB: Int?

    /// A text file of patterns, one per line. Files whose names match any of them are skipped.
    public var excludeFile: URL?

    /// Patterns given directly, used as well as those in `excludeFile`.
    public var excludePatterns: [String]

    /// Report what would be copied without copying anything.
    public var dryRun: Bool

    /// Use only the first file found for each name.
    public var firstMatchOnly: Bool

    /// When a file found is one frame of an image sequence, copy the whole sequence into a subfolder.
    public var copyImageSequences: Bool

    /// Check each copy against its source by size and hash.
    public var verify: Bool

    /// Keep a detailed debug log beside the run log.
    public var debug: Bool

    public init(sources: [URL] = [], destinations: [URL] = [], logFile: URL, input: RunInput,
                useRegex: Bool = false, maxSizeMB: Int? = nil, excludeFile: URL? = nil, excludePatterns: [String] = [],
                dryRun: Bool = false, firstMatchOnly: Bool = false, copyImageSequences: Bool = true,
                verify: Bool = false, debug: Bool = false) {
        self.sources = sources
        self.destinations = destinations
        self.logFile = logFile
        self.input = input
        self.useRegex = useRegex
        self.maxSizeMB = maxSizeMB
        self.excludeFile = excludeFile
        self.excludePatterns = excludePatterns
        self.dryRun = dryRun
        self.firstMatchOnly = firstMatchOnly
        self.copyImageSequences = copyImageSequences
        self.verify = verify
        self.debug = debug
    }
}
