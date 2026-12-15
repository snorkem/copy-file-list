import Foundation
import os

/// One run of the tool: read the names, find their files, and copy them to every destination.
///
/// The steps and the log lines follow the Python tool's `FileProcessor.run`. Where the two differ
/// on purpose:
///
/// - The source folders are walked once, not once for every name.
/// - A destination that cannot be made is skipped and the others are still copied to. The Python
///   tool gives up the whole run there.
/// - A regular expression the app cannot read stops the run before anything is searched. The
///   Python tool warns and treats the name as one with no match.
/// - A cancelled run still ends with its summary, marked as cancelled.
/// - A burn-in scan that only writes its names says so in the log as well as on screen.
/// - An error is logged once, not three times.
public struct CopyRun: Sendable {
    public let options: RunOptions
    private let tool: String
    private let clock: RunClock
    private let textReader: any TextReader

    /// - Parameters:
    ///   - tool: What the log's first line calls the program doing the run.
    ///   - clock: Where the dates in the log and the elapsed time come from.
    ///   - textReader: What finds and reads the text of a burn-in video.
    public init(options: RunOptions, tool: String = "Copy File List for macOS", clock: RunClock = RunClock(),
                textReader: any TextReader = VisionTextReader()) {
        self.options = options
        self.tool = tool
        self.clock = clock
        self.textReader = textReader
    }

    /// Starts the run in the background.
    ///
    /// The events end with `RunEvent.finished`, or throw when the run cannot be carried out: its
    /// log cannot be kept, a folder or file it was given is not there, or its input cannot be read.
    /// Dropping the events without reading them to the end cancels the run.
    public func start() -> RunHandle {
        let (events, continuation) = AsyncThrowingStream.makeStream(of: RunEvent.self, throwing: (any Error).self)
        let task = Task.detached(priority: .userInitiated) {
            do {
                try await run { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { termination in
            if case .cancelled = termination { task.cancel() }
        }
        return RunHandle(events: events, cancel: { task.cancel() })
    }

    /// Carries out the run on the caller's task. Cancelling that task stops the run.
    ///
    /// - Parameter emit: Called for every event, in order, on the task doing the work. It should
    ///   return quickly, since the run waits for it.
    func run(emit: @escaping @Sendable (RunEvent) -> Void) async throws {
        try RunValidation.checkLog(options)
        let log = try RunLog(logFile: options.logFile, dryRun: options.dryRun, debug: options.debug,
                             tool: tool, clock: clock) { message, console in
            emit(.log(message, console: console))
        }
        defer { log.close() }
        log.debug("Starting file processing operation")

        do {
            var work = Work(options: options, clock: clock, log: log, textReader: textReader, emit: emit)
            let summary = try await work.perform()
            emit(.finished(summary))
        } catch {
            log.log("Error: \(Self.message(of: error))")
            throw error
        }
    }

    /// What an error says, as the log should give it.
    static func message(of error: any Error) -> String {
        (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// The state of a run while it is carried out.
private struct Work {
    let options: RunOptions
    let clock: RunClock
    let log: RunLog
    let textReader: any TextReader
    let emit: @Sendable (RunEvent) -> Void

    var summary = RunSummary()

    /// The run was cancelled while it still had work to do.
    var stopped = false

    private static let megabyte: Int64 = 1024 * 1024

    mutating func perform() async throws -> RunSummary {
        let started = clock.now()
        summary.dryRun = options.dryRun
        summary.sourcesSpecified = options.sources.count

        try RunValidation.check(options)
        try checkExcludePatterns()
        emit(.phase(.readingInput))
        var names: [String] = []
        do {
            names = try await readNames()
        } catch is CancellationError {
            // Only the scan of a burn-in video takes long enough to be stopped
            stopped = true
        }
        summary.namesProcessed = names.count
        if case .burnInVideo(_, _, scanOnly: true) = options.input, !stopped {
            // As in the Python tool, a scan that only writes its names ends here, with no totals
            summary.scanOnly = true
            summary.elapsed = clock.now().timeIntervalSince(started)
            log.log("Burn-in scan completed. Names written to: \(log.files.burnInNames.path)")
            return summary
        }
        let filters = readFilters()
        let mode = MatchMode(input: options.input, useRegex: options.useRegex)
        if mode == .regex {
            for name in names {
                if let reason = NamePattern.regexError(in: name) { throw RunError.invalidPattern(name, reason: reason) }
            }
        }
        if !stopped {
            logWhatTheRunIs()
        }

        if !shouldStop() {
            emit(.phase(.searching))
            let index = FileIndex(sources: options.sources, excluding: options.destinations, log: log)
            summary.directoriesSearched = index.directoriesSearched
            summary.foldersNotSearched = index.foldersNotSearched
            if !shouldStop() {
                let finder = FileFinder(index: index, mode: mode, filters: filters,
                                        firstMatchOnly: options.firstMatchOnly, log: log)
                let found = search(for: names, with: finder)
                if !shouldStop() {
                    let files = withSequences(found, filters: filters)
                    summary.filesFound = Set(files.files.map(\.path)).count
                    await copy(files)
                }
            }
        }

        if stopped {
            log.log("\nOperation cancelled by user.")
        }
        if summary.copyFailures > 0 {
            log.log("Warning: \(summary.copyFailures) file\(summary.copyFailures == 1 ? "" : "s") failed to copy")
        }
        summary.cancelled = stopped
        summary.elapsed = clock.now().timeIntervalSince(started)
        log.debug("Operation completed in \(String(format: "%.2f", summary.elapsed)) seconds")
        for line in SummaryText.lines(for: summary, input: options.input, stamp: clock.stamp()) {
            log.log(line)
        }
        return summary
    }

    /// Whether the run has been cancelled. Asked only where work remains, so a cancel that arrives
    /// when everything is done does not turn a finished run into a cancelled one.
    private mutating func shouldStop() -> Bool {
        if Task.isCancelled { stopped = true }
        return stopped
    }

    // MARK: What to look for

    private mutating func readNames() async throws -> [String] {
        switch options.input {
        case .fileList(let file), .burnInNames(let file):
            do {
                let names = try NameList.load(file)
                log.debug("Loaded \(names.count) patterns from \(file.path)")
                return names
            } catch {
                log.log("Error loading file list: \(CopyRun.message(of: error))")
                throw error
            }
        case .names(let typed):
            return NameList.parse(typed.joined(separator: "\n"))
        case .edl(let file):
            return try EDLParser.parse(fileAt: file, log: log).names
        case .burnInVideo(let video, let boxes, _):
            return try await readBurnIn(video, boxes: boxes)
        }
    }

    /// Reads the file names burned into a video, and writes them and a report of every name read
    /// beside the log. Both are written in a dry run too: they are the result of the scan, not of
    /// the copying.
    private mutating func readBurnIn(_ video: URL, boxes: [Box]) async throws -> [String] {
        log.log("Reading burn-in names from: \(video.path)")
        if boxes.isEmpty {
            log.log("No burn-in boxes given. Looking for them in the video...")
        } else {
            log.log("Burn-in boxes given: \(boxes.count)")
        }

        // The scan reports from a thread of its own, one step at a time
        let emit = emit
        let stage = OSAllocatedUnfairLock<RunPhase?>(initialState: nil)
        @Sendable func enter(_ phase: RunPhase) {
            let isNew = stage.withLock { current in
                defer { current = phase }
                return current != phase
            }
            if isNew { emit(.phase(phase)) }
        }
        let result = try await VideoScan.run(video, boxes: boxes, reader: textReader) { step in
            switch step {
            case .preparingTextRecognition:
                enter(.preparingTextRecognition)
            case .findingBoxes(let done, let total):
                enter(.findingBurnInBoxes)
                emit(.scanProgress(frame: done, of: total))
            case .scanning(let frame, let total):
                enter(.scanningVideo)
                emit(.scanProgress(frame: frame, of: total))
            }
        }

        for line in BurnInLogText.lines(for: result) {
            log.log(line.text, console: line.console)
        }

        let files = log.files
        try FileManager.default.createDirectory(at: files.log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ScanReport.writeNames(result, to: files.burnInNames)
        try ScanReport.writeReport(result, to: files.burnInReport)
        log.log("Burn-in names written to: \(files.burnInNames.path)")
        log.log("Burn-in report written to: \(files.burnInReport.path)")
        summary.burnInNamesFile = files.burnInNames
        summary.burnInReportFile = files.burnInReport
        return result.names
    }

    /// Stops the run when an exclude pattern cannot be read. Asked before the names are read, which
    /// for a burn-in can take many minutes.
    private func checkExcludePatterns() throws {
        guard options.useRegex else { return }
        // A pattern that cannot be read would exclude nothing, and files the user meant to leave
        // behind would be copied. A file that cannot be read is reported by `readFilters`
        let inFile = options.excludeFile.flatMap { try? NameList.load($0) } ?? []
        for pattern in inFile + NameList.parse(options.excludePatterns.joined(separator: "\n")) {
            if let reason = NamePattern.regexError(in: pattern) {
                throw RunError.invalidExcludePattern(pattern, reason: reason)
            }
        }
    }

    /// The exclude patterns, from the exclude file and those given directly, with the size limit.
    private func readFilters() -> SearchFilters {
        var patterns: [String] = []
        if let file = options.excludeFile {
            do {
                patterns = try NameList.load(file)
            } catch {
                // As in the Python tool, the run goes on without the file's patterns
                log.log("Warning: Error loading exclude patterns: \(CopyRun.message(of: error))")
            }
        }
        patterns += NameList.parse(options.excludePatterns.joined(separator: "\n"))
        if options.excludeFile != nil || !patterns.isEmpty {
            log.log("Loaded \(patterns.count) exclude patterns")
        }
        return SearchFilters(excludePatterns: patterns, excludeUsesRegex: options.useRegex, maxSizeMB: options.maxSizeMB)
    }

    private func logWhatTheRunIs() {
        log.log("\n\(SummaryText.rule)")
        log.log("Source Directories: \(options.sources.map(\.path).joined(separator: ", "))")
        switch options.input {
        case .edl(let file):
            log.log("EDL File: \(file.path)")
            log.log("Using case-insensitive file matching")
        case .burnInVideo(let video, _, _):
            log.log("Burn-in Video: \(video.path)")
            log.log("Using case-insensitive file matching, then look-alike character matching")
        case .burnInNames(let file):
            log.log("Burn-in Names: \(file.path)")
            log.log("Using case-insensitive file matching, then look-alike character matching")
        case .fileList(let file):
            log.log("File List: \(file.path)")
        case .names:
            log.log("File List: \(summary.namesProcessed) name\(summary.namesProcessed == 1 ? "" : "s") typed in")
        }
        if options.verify {
            log.log("Verification: Enabled")
        }
        log.log("Image sequences: \(options.copyImageSequences ? "Enabled" : "Disabled")")
        log.log("\(SummaryText.rule)\n")
    }

    // MARK: Searching

    /// Looks for every name, and returns the files found in the order they were found.
    private mutating func search(for names: [String], with finder: FileFinder) -> [URL] {
        var files: [URL] = []
        var lookAlikeLines: [String] = []

        for (position, name) in names.enumerated() {
            if shouldStop() { break }

            var outcome = finder.find(name)
            var lookAlike = false
            // A burn-in name with no file of that name may have been misread
            if outcome.files.isEmpty, options.input.isBurnIn {
                // This finds the files of exactly that name again, so what the first search left out
                // is not counted as well
                outcome = finder.findLookAlikes(name)
                if !outcome.files.isEmpty {
                    lookAlike = true
                    summary.lookAlikeMatches += 1
                    lookAlikeLines += outcome.files.map {
                        "  LOOK-ALIKE MATCH: burn-in name '\(name)' matched file: \($0.path)"
                    }
                }
            }
            summary.excludedByPattern += outcome.excluded
            summary.excludedBySize += outcome.tooLarge

            if outcome.files.isEmpty {
                log.log("  No files found matching: \(name) in any source directory", console: false)
                log.logMissing(name)
                summary.namesMissing += 1
                emit(.missing(name: name))
            } else {
                files += outcome.files
                emit(.found(name: name, files: outcome.files, lookAlike: lookAlike))
            }
            emit(.searchProgress(done: position + 1, of: names.count))
        }

        for line in lookAlikeLines {
            log.log(line)
        }
        return files
    }

    /// The files found, with each frame of an image sequence replaced by its whole sequence.
    private mutating func withSequences(_ files: [URL], filters: SearchFilters) -> SequenceExpansion {
        guard options.copyImageSequences else { return SequenceExpansion(files: files) }
        let expansion = expandImageSequences(files, detector: ImageSequenceDetector(log: log),
                                             isExcluded: { filters.excludes(fileName: $0.lastPathComponent) },
                                             maxSizeMB: options.maxSizeMB, log: log)
        summary.excludedByPattern += expansion.excluded
        summary.excludedBySize += expansion.tooLarge
        summary.imageSequences = expansion.sequenceCount
        summary.sequenceFrames = expansion.frameCount
        return expansion
    }

    // MARK: Copying

    private mutating func copy(_ files: SequenceExpansion) async {
        let count = options.destinations.count
        for (offset, destination) in options.destinations.enumerated() {
            if shouldStop() { return }
            let copying = RunPhase.copying(destination: destination, number: offset + 1, of: count)
            emit(.phase(copying))
            log.log("\n\(SummaryText.rule)")
            log.log("Processing destination \(offset + 1)/\(count): \(destination.path)")
            log.log("\(SummaryText.rule)\n")

            guard prepare(destination) else {
                summary.destinationsSkipped += 1
                continue
            }

            // With Verify on, files already there are read in full, which can take longer than the
            // copying: it has a phase of its own from the first one read
            var isComparing = false
            let plan = CopyPlanner.plan(files: files.files, destination: destination, subfolders: files.subfolders,
                                        verify: options.verify, dryRun: options.dryRun, log: log) { file, done, total in
                if !isComparing { emit(.phase(.comparing(destination: destination, number: offset + 1, of: count))) }
                isComparing = true
                emit(.compareProgress(file: file, done: done, of: total))
            }
            if plan.wasStopped {
                stopped = true
                return
            }
            if isComparing { emit(.phase(copying)) }
            summary.filesFound = plan.all.count
            summary.filesSkipped += plan.existing.count
            summary.duplicatesSkipped += plan.duplicates.count
            for file in plan.duplicates {
                emit(.skipped(source: file.source, destination: file.destination, reason: .duplicateName))
            }
            for file in plan.existing {
                emit(.skipped(source: file.source, destination: file.destination, reason: .alreadyThere))
            }

            guard hasRoom(destination, for: plan.bytesToCopy) else {
                summary.destinationsSkipped += 1
                continue
            }

            let would = options.dryRun
            log.log(would ? "Files that would be processed: \(plan.all.count)" : "Files to process: \(plan.all.count)")
            log.log(would ? "Files that would be copied: \(plan.toCopy.count)" : "Files to copy: \(plan.toCopy.count)")
            log.log("Total copy size\(would ? " would be" : ""): \(plan.bytesToCopy / Self.megabyte) MB")

            let emit = emit
            let outcome = await FileCopier(dryRun: options.dryRun, verify: options.verify, log: log).copy(plan.toCopy) { event in
                switch event {
                case .progress(let progress):
                    emit(.copyProgress(progress))
                case .copied(let file):
                    emit(.copied(source: file.source, destination: file.destination))
                case .failed(let failure):
                    emit(.failed(source: failure.file.source, destination: failure.file.destination, message: failure.message))
                }
            }
            let replaced = Set(plan.replaced.map(\.destination.path))
            summary.filesReplaced += outcome.copied.count(where: { replaced.contains($0.destination.path) })
            summary.filesCopied += outcome.copied.count
            summary.bytesCopied += outcome.bytesCopied
            summary.copyFailures += outcome.failures.count
            summary.copySeconds += outcome.seconds
            if outcome.cancelled {
                stopped = true
                return
            }
        }
    }

    /// Makes the destination folder if it is not there. Returns false when it cannot be used.
    private func prepare(_ destination: URL) -> Bool {
        let path = destination.path
        if CopyPath.isDirectory(path) { return true }
        if options.dryRun {
            log.log("Note: Destination directory does not exist, but would be created in actual run: \(path)")
            return true
        }
        do {
            try CopyPath.makeDirectories(path)
            log.log("Created destination directory: \(path)")
            return true
        } catch {
            log.log("Error: Failed to create destination directory: \(path) - \(CopyRun.message(of: error))")
            return false
        }
    }

    /// Whether the destination has room for the files, with the Python tool's 5% to spare.
    private func hasRoom(_ destination: URL, for bytes: Int64) -> Bool {
        let path = destination.path
        if options.dryRun {
            log.log("Would check for at least \(bytes / Self.megabyte) MB of free space in \(path)")
            return true
        }
        do {
            let available = try DiskSpace.availableBytes(at: destination)
            let required = DiskSpace.required(for: bytes)
            if available >= required { return true }
            // The Python tool prints the two figures to the terminal. The app has only the log
            log.log("Error: Insufficient disk space in destination: \(path)")
            log.log("Available: \(available / Self.megabyte) MB")
            log.log("Required: \(required / Self.megabyte) MB (including 5% safety margin)")
        } catch {
            log.log("Error: Could not check the free space in destination: \(path) - \(CopyRun.message(of: error))")
        }
        return false
    }
}
