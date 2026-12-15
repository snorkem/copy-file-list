import CopyFileListKit
import Foundation
import Observation

/// Where the names to look for come from.
nonisolated public enum FindMode: String, CaseIterable, Identifiable, Sendable {
    case fileList
    case edl
    case burnIn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fileList: "File List"
        case .edl: "EDL"
        case .burnIn: "Video Burn-in"
        }
    }
}

/// What pressing a button in the main window starts.
nonisolated public enum RunKind: Sendable, Equatable {
    case copy
    /// Reports what would be copied and copies nothing.
    case dryRun
    /// Reads the names burned into a video and stops.
    case scanOnly
}

/// Something the form still needs before a run can start.
nonisolated public struct FormProblem: LocalizedError, Equatable {
    public var message: String
    public var errorDescription: String? { message }
}

/// Everything set in the main window: where to search, where to copy to, what to look for and how.
@Observable
public final class JobForm {
    public var sources: [URL] = []
    public var destinations: [URL] = []

    /// The path of the log file, as typed or chosen.
    public var logFile = ""

    public var findMode: FindMode = .fileList

    public var fileListPath = ""
    /// Names typed into the app, one per line. Used instead of the file list when `usesTypedNames` is on.
    public var typedNames = ""
    public var usesTypedNames = false

    public var edlPath = ""

    public var videoPath = ""
    /// Where the burned-in names are in the frame. Empty means the app finds them itself.
    public var boxes: [Box] = []
    /// Show the names read from a video for checking before anything is searched for.
    public var reviewNames = true

    public var useRegex = false
    public var firstMatchOnly = true
    public var copyImageSequences = true
    public var verify = false
    public var debug = false

    /// The size limit in megabytes, as typed. Empty or zero means no limit.
    public var maxSizeText = ""

    public var excludePath = ""
    /// Exclude patterns typed into the app, one per line. Used instead of the exclude file when `usesTypedExcludes` is on.
    public var typedExcludes = ""
    public var usesTypedExcludes = false

    /// A form with the starting values, or with the folders, log file and switches saved from last time.
    public init(settings: JobSettings? = nil) {
        guard let settings else { return }
        // Said to be folders, or macOS looks at each to find out: one on a server that does not
        // answer would hold up the app's launch
        sources = settings.sources.map { URL(fileURLWithPath: $0, isDirectory: true) }
        destinations = settings.destinations.map { URL(fileURLWithPath: $0, isDirectory: true) }
        logFile = settings.logFile
        useRegex = settings.useRegex
        firstMatchOnly = settings.firstMatchOnly
        copyImageSequences = settings.copyImageSequences
        verify = settings.verify
        debug = settings.debug
        reviewNames = settings.reviewNames
    }

    /// The part of the form that is remembered between launches.
    ///
    /// What is being looked for, the size limit and the excludes are left out on purpose: a limit
    /// or an exclude list carried over from the last job would quietly drop files from the next.
    public var settings: JobSettings {
        var settings = JobSettings()
        settings.sources = sources.map(\.path)
        settings.destinations = destinations.map(\.path)
        settings.logFile = logFile
        settings.useRegex = useRegex
        settings.firstMatchOnly = firstMatchOnly
        settings.copyImageSequences = copyImageSequences
        settings.verify = verify
        settings.debug = debug
        settings.reviewNames = reviewNames
        return settings
    }

    // MARK: Folder lists

    public func addSources(_ urls: [URL]) {
        sources = Self.adding(urls, to: sources)
    }

    public func addDestinations(_ urls: [URL]) {
        destinations = Self.adding(urls, to: destinations)
    }

    public func removeSources(_ urls: some Sequence<URL>) {
        let removed = Set(urls.map(\.standardizedFileURL.path))
        sources.removeAll { removed.contains($0.standardizedFileURL.path) }
    }

    public func removeDestinations(_ urls: some Sequence<URL>) {
        let removed = Set(urls.map(\.standardizedFileURL.path))
        destinations.removeAll { removed.contains($0.standardizedFileURL.path) }
    }

    /// Adds the folders not already listed. Anything that is not a folder is left out, so a file
    /// dragged in with a group of folders does no harm.
    private static func adding(_ urls: [URL], to folders: [URL]) -> [URL] {
        var folders = folders
        var listed = Set(folders.map(\.standardizedFileURL.path))
        for url in urls {
            let path = url.standardizedFileURL.path
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue,
                  listed.insert(path).inserted else { continue }
            folders.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        return folders
    }

    // MARK: Typed lists

    /// The names typed into the app: trimmed, without blank lines and `#` comment lines.
    public var typedNameList: [String] { Self.lines(of: typedNames) }
    public var typedNameCount: Int { typedNameList.count }

    public var typedExcludeList: [String] { Self.lines(of: typedExcludes) }
    public var typedExcludeCount: Int { typedExcludeList.count }

    /// Reads typed text the way the tool reads a list file.
    private static func lines(of text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// How many burn-in boxes are set, in the words of the Python window.
    public var boxesSummary: String {
        boxes.isEmpty ? "Burn-in boxes: found automatically" : "Burn-in boxes: \(boxes.count) set"
    }

    // MARK: Starting a run

    /// The location a typed path stands for, with `~` meaning the home folder. `nil` when nothing was typed.
    public static func location(ofPath text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
    }

    /// The run this form describes.
    ///
    /// - Throws: `FormProblem` naming the first thing still missing, in the order of the window.
    ///   Whether the files and folders named exist is checked by the run itself.
    public func runOptions(for kind: RunKind) throws -> RunOptions {
        if kind != .scanOnly {
            guard !sources.isEmpty else { throw FormProblem(message: "Add at least one folder to search in.") }
            guard !destinations.isEmpty else { throw FormProblem(message: "Add at least one folder to copy to.") }
        }
        guard let log = Self.location(ofPath: logFile) else {
            throw FormProblem(message: "Choose where to save the log file.")
        }

        var options = RunOptions(logFile: log, input: try input(for: kind))
        if kind != .scanOnly {
            options.sources = sources
            options.destinations = destinations
        }
        options.dryRun = kind == .dryRun
        options.useRegex = useRegex
        options.firstMatchOnly = firstMatchOnly
        options.copyImageSequences = copyImageSequences
        options.verify = verify
        options.debug = debug
        options.maxSizeMB = try sizeLimit()
        if usesTypedExcludes {
            options.excludePatterns = typedExcludeList
        } else {
            options.excludeFile = Self.location(ofPath: excludePath)
        }
        return options
    }

    private func input(for kind: RunKind) throws -> RunInput {
        switch findMode {
        case .fileList:
            if usesTypedNames {
                let names = typedNameList
                guard !names.isEmpty else { throw FormProblem(message: "Type at least one name, or choose a file list.") }
                return .names(names)
            }
            guard let list = Self.location(ofPath: fileListPath) else {
                throw FormProblem(message: "Choose a file list, or type the names in.")
            }
            return .fileList(list)
        case .edl:
            guard let edl = Self.location(ofPath: edlPath) else { throw FormProblem(message: "Choose an EDL file.") }
            return .edl(edl)
        case .burnIn:
            guard let video = Self.location(ofPath: videoPath) else { throw FormProblem(message: "Choose a video file.") }
            return .burnInVideo(video, boxes: boxes, scanOnly: kind == .scanOnly)
        }
    }

    private func sizeLimit() throws -> Int? {
        let text = maxSizeText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber), let megabytes = Int(text) else {
            throw FormProblem(message: "The size limit must be a whole number of megabytes.")
        }
        // Zero means no limit, as it does in the Python window
        return megabytes > 0 ? megabytes : nil
    }
}
