import CopyFileListKit
import Foundation
import Observation
import os

/// Starts a run. The app passes the real engine; tests pass a scripted one.
public typealias RunStarter = @Sendable (RunOptions) -> RunHandle

/// A file in one of the result lists.
nonisolated public struct FileResult: Identifiable, Sendable, Equatable {
    public let id: Int
    public var source: URL
    public var destination: URL
    /// Why the file was skipped, or why it failed. Empty for a file that was copied.
    public var note: String
}

/// A name in the list of names that were not found.
nonisolated public struct NameResult: Identifiable, Sendable, Equatable {
    public let id: Int
    public var name: String
}

/// Follows one run at a time and holds what the window shows of it: the status line, the progress
/// bar, the log and the result lists.
@Observable
public final class RunMonitor {
    nonisolated public enum Outcome: Equatable, Sendable {
        case succeeded
        /// The run ended, but files could not be copied, a folder was left out or there was nothing to look for.
        case finishedWithProblems
        case cancelled
        /// The run could not be carried out. The text says why.
        case failed(String)
    }

    nonisolated public enum State: Equatable, Sendable {
        case idle
        case running
        /// The names read from a burn-in are being checked. Nothing is running.
        case reviewing
        case finished(Outcome)
    }

    public private(set) var state: State = .idle

    /// What kind of run is going on, or was last.
    public private(set) var kind: RunKind?

    /// Cancel was pressed and the run has not stopped yet.
    public private(set) var isCancelling = false

    public private(set) var statusText = "Ready"

    /// Speed and time left while copying.
    public private(set) var detailText = ""

    /// How far the current stage has got, from 0 to 1. `nil` when that is not known.
    public private(set) var fraction: Double?

    public private(set) var currentFile: URL?

    /// The lines the Python tool would print to the console.
    public private(set) var logLines: [String] = []
    public private(set) var copied: [FileResult] = []
    public private(set) var missing: [NameResult] = []
    public private(set) var skipped: [FileResult] = []
    public private(set) var failed: [FileResult] = []

    public private(set) var summary: RunSummary?

    /// Goes up by one each time a run starts, so a view that only adds new log lines knows when to start over.
    public private(set) var runNumber = 0

    public var isRunning: Bool { state == .running }

    @ObservationIgnored private let starter: RunStarter
    @ObservationIgnored private var handle: RunHandle?
    @ObservationIgnored private var phase: RunPhase?
    @ObservationIgnored private var input: RunInput?
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var keepAwake: (any NSObjectProtocol)?

    public init(starter: @escaping RunStarter) {
        self.starter = starter
    }

    // MARK: Starting and stopping

    /// Starts a run and follows it to its end.
    ///
    /// - Parameter continuing: The run goes on from the one before it, as a copy does from the
    ///   reading of its names, so the log on screen is added to and not started over.
    /// - Returns: A task that ends when the run has, or `nil` if a run is already going on.
    @discardableResult
    public func start(_ options: RunOptions, kind: RunKind, continuing: Bool = false) -> Task<Void, Never>? {
        guard !isRunning else { return nil }
        clear(keepingLog: continuing)
        if !continuing { runNumber += 1 }
        self.kind = kind
        input = options.input
        state = .running
        statusText = "Starting…"

        let handle = starter(options)
        self.handle = handle
        // A long copy must not be cut short by the Mac going to sleep
        keepAwake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Searching for and copying files")

        let pending = PendingEvents()
        return Task {
            // The monitor is kept alive until the run it started has ended
            let error = await Self.collect(handle.events, into: pending) {
                self.apply(pending.take())
            }
            apply(pending.take())
            finish(error)
        }
    }

    /// Asks the run to stop. It ends, as cancelled, once it has cleaned up.
    public func cancel() {
        guard isRunning, !isCancelling, let handle else { return }
        isCancelling = true
        statusText = "Stopping…"
        detailText = ""
        handle.cancel()
    }

    /// Reads the run's events away from the main thread and hands them over in batches, so a run
    /// that reports thousands of lines a second cannot make the window stutter.
    @concurrent
    nonisolated private static func collect(_ events: AsyncThrowingStream<RunEvent, any Error>, into pending: PendingEvents,
                                            deliver: @escaping @MainActor @Sendable () -> Void) async -> (any Error)? {
        do {
            for try await event in events {
                guard pending.add(event) else { continue }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    deliver()
                }
            }
            return nil
        } catch {
            return error
        }
    }

    private func clear(keepingLog: Bool) {
        phase = nil
        isCancelling = false
        detailText = ""
        fraction = nil
        currentFile = nil
        if !keepingLog { logLines = [] }
        copied = []
        missing = []
        skipped = []
        failed = []
        summary = nil
    }

    private func finish(_ error: (any Error)?) {
        if let keepAwake { ProcessInfo.processInfo.endActivity(keepAwake) }
        keepAwake = nil
        handle = nil

        let outcome: Outcome
        if let summary {
            // With nothing to look for, nothing went wrong in the run, and it is still no success
            let didItsWork = summary.succeeded && summary.namesProcessed > 0
            outcome = summary.cancelled ? .cancelled : didItsWork ? .succeeded : .finishedWithProblems
        } else if isCancelling || error is CancellationError {
            outcome = .cancelled
        } else if let error {
            outcome = .failed(error.localizedDescription)
        } else {
            outcome = .failed("The run stopped without finishing.")
        }

        isCancelling = false
        detailText = ""
        currentFile = nil
        if outcome == .succeeded { fraction = 1 }
        statusText = endText(outcome)
        state = .finished(outcome)
    }

    // MARK: The review between reading a burn-in and copying

    /// Shows that the names have been read and are waiting to be checked.
    public func waitForReview() {
        guard !isRunning else { return }
        state = .reviewing
        statusText = "Burn-in names read. Waiting for the review…"
    }

    /// Ends a run that stops at the review.
    public func endAtReview(_ outcome: Outcome, saying text: String) {
        guard !isRunning else { return }
        state = .finished(outcome)
        statusText = text
        logLines.append(text)
    }

    // MARK: Events

    /// Takes in what the run has reported.
    public func apply(_ events: [RunEvent]) {
        for event in events {
            apply(event)
        }
    }

    private func apply(_ event: RunEvent) {
        switch event {
        case .log(let message, let console):
            guard console else { return }
            logLines.append(contentsOf: message.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        case .phase(let phase):
            self.phase = phase
            fraction = nil
            // macOS builds its text recogniser the first time a program reads text, and the wait
            // would look like a stall. Every later time this stage is over before it can be read.
            detailText = phase == .preparingTextRecognition ? "The first scan on this Mac takes about a minute to start" : ""
            currentFile = nil
            showStatus(phaseTitle(phase) + "…")
        case .scanProgress(let frame, let total):
            showProgress("frame \(frame.formatted()) of \(total.formatted())", done: frame, of: total)
        case .searchProgress(let done, let total):
            showProgress("\(done.formatted()) of \(RunFormat.count(total, "name"))", done: done, of: total)
        case .compareProgress(let file, let done, let total):
            currentFile = file
            showProgress("\(done.formatted()) of \(RunFormat.count(total, "file"))", done: done, of: total)
        case .copyProgress(let progress):
            showCopyProgress(progress)
        case .found:
            break
        case .missing(let name):
            missing.append(NameResult(id: newID(), name: name))
        case .copied(let source, let destination):
            copied.append(FileResult(id: newID(), source: source, destination: destination, note: ""))
        case .skipped(let source, let destination, let reason):
            skipped.append(FileResult(id: newID(), source: source, destination: destination, note: Self.note(for: reason)))
        case .failed(let source, let destination, let message):
            failed.append(FileResult(id: newID(), source: source, destination: destination, note: message))
        case .finished(let summary):
            self.summary = summary
        }
    }

    private func newID() -> Int {
        nextID += 1
        return nextID
    }

    private static func note(for reason: SkipReason) -> String {
        switch reason {
        case .alreadyThere: "Already at the destination"
        case .duplicateName: "Same name as a file from an earlier folder"
        }
    }

    // MARK: The status line

    /// Once Cancel has been pressed the line says so until the run has stopped.
    private func showStatus(_ text: String) {
        guard !isCancelling else { return }
        statusText = text
    }

    private func showProgress(_ text: String, done: Int, of total: Int) {
        fraction = total > 0 ? min(1, Double(done) / Double(total)) : nil
        guard let phase else { return }
        showStatus("\(phaseTitle(phase)): \(text)")
    }

    private func showCopyProgress(_ progress: CopyProgress) {
        fraction = progress.fraction
        currentFile = progress.currentFile
        guard let phase, !isCancelling else { return }
        statusText = "\(phaseTitle(phase)): \(progress.filesDone.formatted()) of \(RunFormat.count(progress.filesTotal, "file"))"

        // A dry run copies nothing, so it has no speed to show
        guard kind != .dryRun, progress.bytesPerSecond > 0 else {
            detailText = ""
            return
        }
        let speed = RunFormat.speed(progress.bytesPerSecond)
        let left = Double(progress.bytesTotal - progress.bytesDone)
        detailText = left > 0 ? "\(speed), \(RunFormat.timeLeft(seconds: left / progress.bytesPerSecond))" : speed
    }

    private func phaseTitle(_ phase: RunPhase) -> String {
        switch phase {
        case .readingInput:
            return "Reading what to look for"
        case .preparingTextRecognition:
            return "Getting text recognition ready"
        case .findingBurnInBoxes:
            return "Finding the burn-in boxes"
        case .scanningVideo:
            return "Reading the burn-in"
        case .searching:
            return "Searching"
        case .comparing(let destination, let number, let total):
            return "Checking the files already in \(Self.place(destination, number, of: total))"
        case .copying(let destination, let number, let total):
            let action = kind == .dryRun ? "Checking what would go to" : "Copying to"
            return "\(action) \(Self.place(destination, number, of: total))"
        }
    }

    /// A destination's name, with its number when there are several.
    private static func place(_ destination: URL, _ number: Int, of total: Int) -> String {
        destination.lastPathComponent + (total > 1 ? " (\(number) of \(total))" : "")
    }

    /// Why a run had nothing to look for.
    private var nothingToLookForText: String {
        switch input {
        case .burnInVideo(_, let boxes, _):
            boxes.isEmpty ? "No file names were found in the video." : "No names were read in the boxes set. Check them with Set Boxes…"
        case .edl: "The EDL names no files."
        default: "The list has no names in it."
        }
    }

    private func endText(_ outcome: Outcome) -> String {
        switch outcome {
        case .failed(let reason):
            return reason
        case .cancelled:
            guard let summary, !summary.dryRun, summary.filesCopied > 0 else { return "Cancelled." }
            let verb = summary.filesCopied == 1 ? "was" : "were"
            return "Cancelled. \(RunFormat.count(summary.filesCopied, "file")) \(verb) copied before the run was stopped."
        case .finishedWithProblems:
            if let summary, summary.succeeded { return nothingToLookForText }
            var problems: [String] = []
            if let summary, summary.copyFailures > 0 {
                problems.append("\(RunFormat.count(summary.copyFailures, "file")) could not be copied")
            }
            if let summary, summary.destinationsSkipped > 0 {
                let verb = summary.destinationsSkipped == 1 ? "was" : "were"
                problems.append("\(RunFormat.count(summary.destinationsSkipped, "destination")) \(verb) skipped")
            }
            if let summary, summary.foldersNotSearched > 0 {
                problems.append("\(RunFormat.count(summary.foldersNotSearched, "folder")) could not be searched")
            }
            let tally = summary.map { " \(Self.tally($0))." } ?? ""
            return "Finished with problems: \(problems.joined(separator: ", ")).\(tally)"
        case .succeeded:
            guard let summary else { return "Done." }
            if summary.scanOnly { return "Scan done. \(RunFormat.count(summary.namesProcessed, "name")) read." }
            return "\(summary.dryRun ? "Dry run done" : "Done"). \(Self.tally(summary))."
        }
    }

    /// What was copied, what was already there and what was not found, as one phrase.
    private static func tally(_ summary: RunSummary) -> String {
        let would = summary.dryRun ? "would be " : ""
        var parts: [String] = []
        if summary.filesCopied > 0 {
            parts.append("\(RunFormat.count(summary.filesCopied, "file")) \(would)copied (\(RunFormat.bytes(summary.bytesCopied)))")
        } else {
            parts.append("No files \(would)copied")
        }
        if summary.filesSkipped > 0 { parts.append("\(summary.filesSkipped.formatted()) already there") }
        if summary.namesMissing > 0 { parts.append("\(RunFormat.count(summary.namesMissing, "name")) not found") }
        return parts.joined(separator: ", ")
    }
}

/// Events waiting to be shown, filled from the run's thread and emptied on the main one.
nonisolated private final class PendingEvents: Sendable {
    private struct Contents {
        var events: [RunEvent] = []
        var deliveryIsDue = false
    }

    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    /// Adds an event.
    ///
    /// - Returns: Whether a delivery has to be arranged. False while one is already on its way.
    func add(_ event: RunEvent) -> Bool {
        contents.withLock { contents in
            contents.events.append(event)
            if contents.deliveryIsDue { return false }
            contents.deliveryIsDue = true
            return true
        }
    }

    func take() -> [RunEvent] {
        contents.withLock { contents in
            defer { contents = Contents() }
            return contents.events
        }
    }
}
