import Foundation
import os

/// A run that cannot start because its log cannot be kept.
public enum RunLogError: LocalizedError, Equatable {
    case cannotCreateFolder(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .cannotCreateFolder(let path, let reason):
            "Failed to create log directory: \(path) - \(reason)"
        }
    }
}

/// Writes the files of a run, in the formats of the Python tool's `Logger`, and passes each line on
/// to whoever is watching the run.
///
/// - The run log holds every line. A run adds to a log that is already there.
/// - `LOG.missing.txt` lists the names that were not found, and `LOG.existing.txt` the files that
///   were already at the destination. Each run adds a section of its own.
/// - `LOG.debug.txt` is kept only when asked for, and starts afresh with each run. It holds the
///   console lines and the debug lines.
///
/// A dry run writes none of these except the debug log. Each line is on disk as soon as it is
/// logged, so a run that is killed keeps its log. A file that cannot be written is reported once
/// and the run carries on. Lines it could not take, on a full disk say, are kept and written as soon
/// as it takes them again.
public final class RunLog: RunLogging {
    /// Where the files of a run are. All but the log itself are named after it.
    public struct Files: Sendable, Equatable {
        public let log: URL
        public let missing: URL
        public let existing: URL
        public let debug: URL
        public let burnInNames: URL
        public let burnInReport: URL
        /// The burn-in names kept after they were checked.
        public let burnInReviewed: URL

        public init(logFile: URL) {
            func beside(_ ending: String) -> URL {
                URL(fileURLWithPath: logFile.path + ending)
            }
            log = logFile
            missing = beside(".missing.txt")
            existing = beside(".existing.txt")
            debug = beside(".debug.txt")
            burnInNames = beside(".burnin.txt")
            burnInReport = beside(".burnin.csv")
            burnInReviewed = beside(".burnin.reviewed.txt")
        }
    }

    public let files: Files
    public let dryRun: Bool
    public let debugMode: Bool

    private let clock: RunClock
    private let onLine: @Sendable (String, Bool) -> Void
    private let state: OSAllocatedUnfairLock<State>

    private struct State {
        var log: LogFile?
        var missing: LogFile?
        var existing: LogFile?
        var debug: LogFile?
    }

    private static let rule = "======================================================"

    /// Starts this run's part of each file.
    ///
    /// - Parameters:
    ///   - tool: What wrote the log, for its header: the app's name and version.
    ///   - onLine: Called with every line and whether it is meant for the console.
    /// - Throws: `RunLogError` when the folder for the log cannot be created.
    public init(logFile: URL, dryRun: Bool, debug: Bool, tool: String = "Copy File List for macOS",
                clock: RunClock = RunClock(), onLine: @escaping @Sendable (String, Bool) -> Void = { _, _ in }) throws {
        files = Files(logFile: logFile)
        self.dryRun = dryRun
        debugMode = debug
        self.clock = clock
        self.onLine = onLine

        var opened = State()
        var problems: [String] = []

        if !dryRun || debug {
            let folder = logFile.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw RunLogError.cannotCreateFolder(path: folder.path, reason: error.localizedDescription)
            }
        }

        if !dryRun {
            let session = clock.compactStamp()
            func start(_ file: URL, header: String, sessionLine: (_ isNew: Bool) -> String) -> LogFile? {
                do {
                    return try Self.openForAppending(file, header: header, sessionLine: sessionLine)
                } catch {
                    problems.append("Error initializing log file \(file.path): \(error.localizedDescription)")
                    return nil
                }
            }
            opened.missing = start(files.missing, header: "=== Missing Files Log ===") { isNew in
                "=== \(isNew ? "First " : "")Session: \(session) ==="
            }
            opened.existing = start(files.existing, header: "=== Existing Files Log ===") { isNew in
                "=== \(isNew ? "First " : "")Session: \(session) ==="
            }
            opened.log = start(files.log, header: Self.rule) { isNew in
                "\(isNew ? "" : "NEW SESSION: ")File Search and Copy Operation (\(tool)) - \(clock.stamp())"
            }
        }

        if debug {
            do {
                try Data().write(to: files.debug)
                opened.debug = LogFile(handle: try FileHandle(forWritingTo: files.debug), url: files.debug)
            } catch {
                problems.append("Error initializing log file \(files.debug.path): \(error.localizedDescription)")
            }
        }

        state = OSAllocatedUnfairLock(uncheckedState: opened)

        for problem in problems {
            onLine(problem, true)
        }
        if debug {
            self.debug("Debug logging initialized to: \(files.debug.path)")
        }
    }

    deinit {
        close()
    }

    // MARK: RunLogging

    public func log(_ message: String, console: Bool) {
        write { state in
            let problem = state.log?.add(message)
            let debugProblem = console ? state.debug?.add(message) : nil
            return [problem, debugProblem]
        }
        onLine(message, console)
    }

    public func debug(_ message: String) {
        guard debugMode else { return }
        let stamped = "\(clock.preciseStamp()) - DEBUG: \(message)"
        write { [$0.debug?.add(stamped)] }
        onLine("DEBUG: \(message)", true)
    }

    public func logMissing(_ name: String) {
        write { [$0.missing?.add(name)] }
    }

    public func logExisting(_ fileName: String) {
        write { [$0.existing?.add(fileName)] }
    }

    /// Writes to the files, and passes on what went wrong once the files are free again.
    private func write(_ body: @Sendable (inout State) -> [String??]) {
        let problems = state.withLockUnchecked(body)
        for case let problem?? in problems {
            onLine(problem, true)
        }
    }

    /// Closes the files. Lines logged afterwards still reach the listener.
    public func close() {
        state.withLockUnchecked { state in
            for file in [state.log, state.missing, state.existing, state.debug] {
                file?.close()
            }
            state = State()
        }
    }

    // MARK: Files

    /// Opens a file to add to, writing its header and this run's session line. A file that was
    /// already there gets two blank lines before the new header.
    private static func openForAppending(_ file: URL, header: String, sessionLine: (_ isNew: Bool) -> String) throws -> LogFile {
        let isNew = !FileManager.default.fileExists(atPath: file.path)
        if isNew {
            try Data().write(to: file)
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\(isNew ? "" : "\n\n")\(header)\n\(sessionLine(isNew))\n".utf8))
        return LogFile(handle: handle, url: file)
    }
}

/// One of the files of a run, open for adding to.
private struct LogFile {
    private let handle: FileHandle
    private let url: URL

    /// What the file has not been able to take yet.
    private var unwritten = Data()
    private var wasReported = false

    init(handle: FileHandle, url: URL) {
        self.handle = handle
        self.url = url
    }

    /// Adds a line, after any that could not be written before.
    ///
    /// - Returns: What to tell the user, the first time the file cannot be written.
    mutating func add(_ line: String) -> String? {
        unwritten.append(contentsOf: line.utf8)
        unwritten.append(UInt8(ascii: "\n"))
        guard let code = writeOut(), !wasReported else { return nil }
        wasReported = true
        return "Warning: Could not write to the log file \(url.path): \(String(cString: strerror(code)))"
    }

    /// Writes as much as the file will take.
    ///
    /// - Returns: The system's error number when that was not everything.
    private mutating func writeOut() -> Int32? {
        while !unwritten.isEmpty {
            let count = unwritten.withUnsafeBytes { Darwin.write(handle.fileDescriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            unwritten = Data(unwritten.dropFirst(count))
        }
        return nil
    }

    func close() {
        // A last try for lines still waiting
        var last = self
        _ = last.writeOut()
        try? handle.close()
    }
}
