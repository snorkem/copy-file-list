import Foundation
import os
@testable import CopyFileListKit

/// Everything a run reported, for tests to check.
struct RunResult {
    var events: [RunEvent] = []

    /// What the run threw instead of finishing, if it did.
    var error: (any Error)?

    var errorMessage: String? {
        error.map { ($0 as? LocalizedError)?.errorDescription ?? "\($0)" }
    }

    var summary: RunSummary? {
        for case .finished(let summary) in events.reversed() { return summary }
        return nil
    }

    /// Every line of the log, split where a message holds several.
    var lines: [String] {
        events.flatMap { event -> [String] in
            if case .log(let text, _) = event { return text.components(separatedBy: "\n") }
            return []
        }
    }

    /// The lines meant for the console as well as the log file.
    var consoleLines: [String] {
        events.flatMap { event -> [String] in
            if case .log(let text, true) = event { return text.components(separatedBy: "\n") }
            return []
        }
    }

    var copied: [(source: URL, destination: URL)] {
        events.compactMap { event in
            if case .copied(let source, let destination) = event { return (source, destination) }
            return nil
        }
    }

    var skipped: [(source: URL, destination: URL, reason: SkipReason)] {
        events.compactMap { event in
            if case .skipped(let source, let destination, let reason) = event { return (source, destination, reason) }
            return nil
        }
    }

    var failed: [(source: URL, destination: URL, message: String)] {
        events.compactMap { event in
            if case .failed(let source, let destination, let message) = event { return (source, destination, message) }
            return nil
        }
    }

    var missing: [String] {
        events.compactMap { event in
            if case .missing(let name) = event { return name }
            return nil
        }
    }

    var found: [(name: String, files: [URL], lookAlike: Bool)] {
        events.compactMap { event in
            if case .found(let name, let files, let lookAlike) = event { return (name, files, lookAlike) }
            return nil
        }
    }

    var phases: [RunPhase] {
        events.compactMap { event in
            if case .phase(let phase) = event { return phase }
            return nil
        }
    }
}

/// 15 December 2026, 10:42:07, in a fixed time zone.
let harnessClock: RunClock = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 42, second: 7))!
    return RunClock(now: { date }, timeZone: calendar.timeZone)
}()

/// Runs a job to its end, the way the app does: started, and followed by its events.
///
/// - Parameter textReader: What reads the text of a burn-in video. Left out, it is the real reader.
func finish(_ options: RunOptions, textReader: (any TextReader)? = nil) async -> RunResult {
    let run = if let textReader {
        CopyRun(options: options, tool: "the tests", clock: harnessClock, textReader: textReader)
    } else {
        CopyRun(options: options, tool: "the tests", clock: harnessClock)
    }
    let handle = run.start()
    var result = RunResult()
    do {
        for try await event in handle.events {
            result.events.append(event)
        }
    } catch {
        result.error = error
    }
    return result
}

/// Runs a job and cancels it at the first event that makes `cancelWhen` true.
///
/// The run is cancelled from inside, at the moment it reports the event, so the test does not
/// depend on how quickly a listener gets round to cancelling. A cancel through the handle arrives
/// at some later point that changes from one run of the tests to the next.
func finish(_ options: RunOptions, cancelWhen: @escaping @Sendable (RunEvent) -> Bool) async -> RunResult {
    let events = OSAllocatedUnfairLock(initialState: [RunEvent]())
    let run = CopyRun(options: options, tool: "the tests", clock: harnessClock)
    let task = Task.detached {
        try await run.run { event in
            events.withLock { $0.append(event) }
            if cancelWhen(event) {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
    }
    var result = RunResult()
    do {
        try await task.value
    } catch {
        result.error = error
    }
    result.events = events.withLock { $0 }
    return result
}

extension TempTree {
    /// The lines of a missing or existing list that this run added: those after the last session line.
    func lastSession(of path: String) throws -> [String] {
        let lines = try contents(path).components(separatedBy: "\n").filter { !$0.isEmpty }
        guard let start = lines.lastIndex(where: { $0.hasPrefix("===") && $0.contains("Session: ") }) else { return lines }
        return Array(lines[(start + 1)...])
    }
}
