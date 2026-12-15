import Foundation

/// Why a run cannot start. The messages are those of the Python tool.
public enum RunError: LocalizedError, Equatable {
    /// What a run reads its names from.
    public enum InputKind: String, Sendable {
        case fileList = "File list"
        case edl = "EDL file"
        case burnInVideo = "Burn-in video"
        case excludeFile = "Exclude file"
    }

    case noSources
    case sourceMissing(path: String)
    case sourceUnreadable(path: String)
    case noDestinations
    case fileMissing(InputKind, path: String)
    case fileUnreadable(InputKind, path: String)

    /// A file the run reads from is one its log would write to.
    case logIsInput(InputKind, path: String)

    /// A name in the list is not a regular expression the app can read.
    case invalidPattern(String, reason: String)

    /// An exclude pattern is not a regular expression the app can read.
    case invalidExcludePattern(String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .noSources: "No source directories specified"
        case .sourceMissing(let path): "Source directory does not exist: \(path)"
        case .sourceUnreadable(let path): "Source directory is not readable: \(path)"
        case .noDestinations: "No destination directories specified"
        case .fileMissing(let kind, let path): "\(kind.rawValue) does not exist: \(path)"
        case .fileUnreadable(let kind, let path): "\(kind.rawValue) is not readable: \(path)"
        case .logIsInput(let kind, let path):
            "\(kind.rawValue) is a file this run's log would write to: \(path)\nChoose another log file."
        case .invalidPattern(let pattern, let reason): "Invalid regex pattern: \(pattern) - \(reason)"
        case .invalidExcludePattern(let pattern, let reason): "Invalid exclude regex pattern: \(pattern) - \(reason)"
        }
    }
}

/// The checks made before a run does anything, in the order of the Python tool's `_validate_inputs`:
/// sources, destinations, what to look for, then the exclude file.
///
/// A destination that does not exist is not a problem: the run creates it. A burn-in scan that only
/// writes its names needs neither sources nor destinations.
enum RunValidation {
    static func check(_ options: RunOptions) throws {
        let scanOnly: Bool
        if case .burnInVideo(_, _, true) = options.input { scanOnly = true } else { scanOnly = false }
        let manager = FileManager.default

        if options.sources.isEmpty, !scanOnly {
            throw RunError.noSources
        }
        for source in options.sources {
            var isFolder: ObjCBool = false
            guard manager.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue else {
                throw RunError.sourceMissing(path: source.path)
            }
            guard manager.isReadableFile(atPath: source.path) else {
                throw RunError.sourceUnreadable(path: source.path)
            }
        }

        if options.destinations.isEmpty, !scanOnly {
            throw RunError.noDestinations
        }

        switch options.input {
        case .fileList(let file), .burnInNames(let file):
            try checkFile(file, .fileList)
        case .edl(let file):
            try checkFile(file, .edl)
        case .burnInVideo(let video, let boxes, _):
            try checkFile(video, .burnInVideo)
            // Checked now, before a long scan
            try Box.validate(boxes)
        case .names:
            break
        }

        if let exclude = options.excludeFile {
            try checkFile(exclude, .excludeFile)
        }
    }

    /// Makes sure the run's log does not write into a file the run reads.
    ///
    /// Asked before the log is started, which is why it is apart from the other checks. It is an
    /// easy mistake to make: the list of names an earlier run did not find is beside that run's log,
    /// and the log file is remembered from one run to the next.
    static func checkLog(_ options: RunOptions) throws {
        let files = RunLog.Files(logFile: options.logFile)
        var written: [URL] = options.dryRun ? [] : [files.log, files.missing, files.existing]
        if options.debug { written.append(files.debug) }

        var read: [(RunError.InputKind, URL)] = []
        switch options.input {
        case .fileList(let file), .burnInNames(let file): read.append((.fileList, file))
        case .edl(let file): read.append((.edl, file))
        case .burnInVideo(let video, _, _):
            read.append((.burnInVideo, video))
            written += [files.burnInNames, files.burnInReport]
        case .names: break
        }
        if let exclude = options.excludeFile { read.append((.excludeFile, exclude)) }

        for (kind, file) in read where written.contains(where: { isSameFile($0, file) }) {
            throw RunError.logIsInput(kind, path: file.path)
        }
    }

    /// Whether two paths lead to one file that is there.
    private static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        var (one, other) = (stat(), stat())
        guard stat(first.path, &one) == 0, stat(second.path, &other) == 0 else { return false }
        return one.st_dev == other.st_dev && one.st_ino == other.st_ino
    }

    private static func checkFile(_ file: URL, _ kind: RunError.InputKind) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else {
            throw RunError.fileMissing(kind, path: file.path)
        }
        guard FileManager.default.isReadableFile(atPath: file.path) else {
            throw RunError.fileUnreadable(kind, path: file.path)
        }
    }
}
