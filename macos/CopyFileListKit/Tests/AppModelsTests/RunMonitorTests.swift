import AppModels
import CopyFileListKit
import Foundation
import os
import Testing

@Suite struct RunMonitorTests {
    private let options = RunOptions(logFile: URL(fileURLWithPath: "/tmp/pull.log"), input: .names(["A"]))
    private let pulls = URL(fileURLWithPath: "/Volumes/Edit/Pulls")

    private func file(_ name: String, in folder: String = "/Volumes/Cards/A") -> URL {
        URL(fileURLWithPath: folder).appendingPathComponent(name)
    }

    /// A run that reports the given events and ends, with an error if one is given.
    private func scripted(_ events: [RunEvent], error: (any Error)? = nil) -> RunStarter {
        { _ in
            let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: error)
            return RunHandle(events: stream, cancel: {})
        }
    }

    private func finishedRun(_ events: [RunEvent], kind: RunKind = .copy, error: (any Error)? = nil) async -> RunMonitor {
        let monitor = RunMonitor(starter: scripted(events, error: error))
        await monitor.start(options, kind: kind)?.value
        return monitor
    }

    private func summary(_ change: (inout RunSummary) -> Void = { _ in }) -> RunSummary {
        var summary = RunSummary()
        summary.namesProcessed = 5
        change(&summary)
        return summary
    }

    // MARK: How a run ends

    @Test func startsIdle() {
        let monitor = RunMonitor(starter: scripted([]))
        #expect(monitor.state == .idle)
        #expect(!monitor.isRunning)
        #expect(monitor.statusText == "Ready")
    }

    @Test func aRunThatDoesEverythingEndsAsSucceeded() async {
        let monitor = await finishedRun([.finished(summary { $0.filesCopied = 3; $0.bytesCopied = 3_000_000 })])
        #expect(monitor.state == .finished(.succeeded))
        #expect(monitor.summary?.filesCopied == 3)
        #expect(monitor.statusText == "Done. 3 files copied (\(RunFormat.bytes(3_000_000))).")
        #expect(monitor.fraction == 1)
    }

    @Test func namesNotFoundAreMentionedButDoNotMakeTheRunAProblem() async {
        let monitor = await finishedRun([.finished(summary { $0.filesCopied = 1; $0.bytesCopied = 10; $0.namesMissing = 4 })])
        #expect(monitor.state == .finished(.succeeded))
        #expect(monitor.statusText == "Done. 1 file copied (\(RunFormat.bytes(10))), 4 names not found.")
    }

    @Test func aDryRunSaysWhatWouldBeCopied() async {
        let events: [RunEvent] = [.finished(summary { $0.dryRun = true; $0.filesCopied = 2; $0.bytesCopied = 2048 })]
        let monitor = await finishedRun(events, kind: .dryRun)
        #expect(monitor.statusText == "Dry run done. 2 files would be copied (\(RunFormat.bytes(2048))).")
    }

    @Test func aScanOnlyRunSaysHowManyNamesWereRead() async {
        let events: [RunEvent] = [.finished(summary { $0.scanOnly = true; $0.namesProcessed = 10 })]
        let monitor = await finishedRun(events, kind: .scanOnly)
        #expect(monitor.state == .finished(.succeeded))
        #expect(monitor.statusText == "Scan done. 10 names read.")
    }

    @Test func filesThatCouldNotBeCopiedMakeTheRunEndWithProblems() async {
        let monitor = await finishedRun([.finished(summary { $0.filesCopied = 5; $0.copyFailures = 2 })])
        #expect(monitor.state == .finished(.finishedWithProblems))
        #expect(monitor.statusText == "Finished with problems: 2 files could not be copied. 5 files copied (\(RunFormat.bytes(0))).")
    }

    @Test func aSkippedDestinationMakesTheRunEndWithProblems() async {
        let monitor = await finishedRun([.finished(summary { $0.destinationsSkipped = 1 })])
        #expect(monitor.state == .finished(.finishedWithProblems))
        #expect(monitor.statusText == "Finished with problems: 1 destination was skipped. No files copied.")
    }

    @Test func aFolderThatCouldNotBeSearchedMakesTheRunEndWithProblems() async {
        let monitor = await finishedRun([.finished(summary { $0.foldersNotSearched = 1; $0.namesMissing = 3 })])
        #expect(monitor.state == .finished(.finishedWithProblems))
        #expect(monitor.statusText == "Finished with problems: 1 folder could not be searched. No files copied, 3 names not found.")
    }

    @Test(arguments: [
        (RunInput.burnInVideo(URL(fileURLWithPath: "/ref.mov"), boxes: [], scanOnly: false), "No file names were found in the video."),
        (.burnInVideo(URL(fileURLWithPath: "/ref.mov"), boxes: [Box(x: 0, y: 0, width: 0.5, height: 0.1)], scanOnly: true),
         "No names were read in the boxes set. Check them with Set Boxes…"),
        (.edl(URL(fileURLWithPath: "/reel.edl")), "The EDL names no files."),
        (.fileList(URL(fileURLWithPath: "/pull.txt")), "The list has no names in it."),
    ])
    func aRunWithNothingToLookForIsNotASuccess(input: RunInput, text: String) async {
        let monitor = RunMonitor(starter: scripted([.finished(RunSummary())]))
        await monitor.start(RunOptions(logFile: options.logFile, input: input), kind: .copy)?.value
        #expect(monitor.state == .finished(.finishedWithProblems))
        #expect(monitor.statusText == text)
    }

    @Test func anErrorFromTheRunIsShownAsItsReason() async {
        struct Refused: LocalizedError { var errorDescription: String? { "File list does not exist: /nowhere.txt" } }
        let monitor = await finishedRun([.log("starting", console: true)], error: Refused())
        #expect(monitor.state == .finished(.failed("File list does not exist: /nowhere.txt")))
        #expect(monitor.statusText == "File list does not exist: /nowhere.txt")
    }

    @Test func aRunThatEndsWithoutASummaryIsAFailure() async {
        let monitor = await finishedRun([.phase(.searching)])
        #expect(monitor.state == .finished(.failed("The run stopped without finishing.")))
    }

    // MARK: Cancelling

    @Test func cancellingAsksTheRunToStopAndWaitsForIt() async {
        let asked = OSAllocatedUnfairLock(initialState: false)
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let monitor = RunMonitor { _ in
            RunHandle(events: stream) {
                asked.withLock { $0 = true }
                var summary = RunSummary()
                summary.cancelled = true
                summary.filesCopied = 2
                continuation.yield(.finished(summary))
                continuation.finish()
            }
        }
        let task = monitor.start(options, kind: .copy)
        #expect(monitor.isRunning)

        monitor.cancel()
        #expect(monitor.isCancelling)
        #expect(monitor.statusText == "Stopping…")
        await task?.value

        #expect(asked.withLock { $0 })
        #expect(monitor.state == .finished(.cancelled))
        #expect(!monitor.isCancelling)
        #expect(monitor.statusText == "Cancelled. 2 files were copied before the run was stopped.")
    }

    @Test func aRunCancelledBeforeItReportsAnythingEndsAsCancelled() async {
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let monitor = RunMonitor { _ in
            RunHandle(events: stream) { continuation.finish(throwing: CancellationError()) }
        }
        let task = monitor.start(options, kind: .copy)
        monitor.cancel()
        await task?.value
        #expect(monitor.state == .finished(.cancelled))
        #expect(monitor.statusText == "Cancelled.")
    }

    @Test func cancellingWhenNothingIsRunningDoesNothing() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.cancel()
        #expect(monitor.state == .idle)
        #expect(!monitor.isCancelling)
    }

    // MARK: Starting

    @Test func aSecondRunCannotStartWhileOneIsRunning() async {
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let started = OSAllocatedUnfairLock(initialState: 0)
        let monitor = RunMonitor { _ in
            started.withLock { $0 += 1 }
            return RunHandle(events: stream, cancel: {})
        }
        let first = monitor.start(options, kind: .copy)
        #expect(monitor.start(options, kind: .copy) == nil)
        #expect(started.withLock { $0 } == 1)

        continuation.yield(.finished(RunSummary()))
        continuation.finish()
        await first?.value
    }

    @Test func aNewRunClearsWhatTheLastOneShowed() async {
        // The first run reports and ends; the second stays open so its starting state can be looked at
        let (open, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let first = scripted([
            .log("first run", console: true),
            .missing(name: "A001"),
            .copied(source: file("B.mov"), destination: pulls.appendingPathComponent("B.mov")),
            .finished(RunSummary()),
        ])
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let monitor = RunMonitor { options in
            let number = runs.withLock { count in count += 1; return count }
            return number == 1 ? first(options) : RunHandle(events: open, cancel: {})
        }
        await monitor.start(options, kind: .copy)?.value
        #expect(monitor.missing.count == 1)
        #expect(monitor.copied.count == 1)
        #expect(monitor.summary != nil)

        let task = monitor.start(options, kind: .dryRun)
        #expect(monitor.state == .running)
        #expect(monitor.missing.isEmpty)
        #expect(monitor.logLines.isEmpty)
        #expect(monitor.copied.isEmpty)
        #expect(monitor.summary == nil)
        #expect(monitor.kind == .dryRun)
        continuation.finish()
        await task?.value
    }

    // MARK: What is shown while it runs

    @Test func consoleLinesAreKeptAndFileOnlyLinesAreNot() async {
        let monitor = await finishedRun([
            .log("Found 3 files", console: true),
            .log("  Copied to: /Volumes/Edit/Pulls/A.mov", console: false),
            .log("Done", console: true),
            .finished(RunSummary()),
        ])
        #expect(monitor.logLines == ["Found 3 files", "Done"])
    }

    @Test func aLogMessageOfSeveralLinesIsKeptAsSeveralLines() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.log("WARNING: 2 files could not be copied:\n  A.mov\n  B.mov", console: true)])
        #expect(monitor.logLines == ["WARNING: 2 files could not be copied:", "  A.mov", "  B.mov"])
    }

    @Test func resultsAreSortedIntoTheirLists() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([
            .found(name: "A001", files: [file("A001.mov")], lookAlike: false),
            .missing(name: "Z999"),
            .copied(source: file("A001.mov"), destination: pulls.appendingPathComponent("A001.mov")),
            .skipped(source: file("B002.mov"), destination: pulls.appendingPathComponent("B002.mov"), reason: .alreadyThere),
            .skipped(source: file("A001.mov", in: "/Volumes/Cards/B"), destination: pulls.appendingPathComponent("A001.mov"), reason: .duplicateName),
            .failed(source: file("C003.mov"), destination: pulls.appendingPathComponent("C003.mov"), message: "Permission denied"),
        ])
        #expect(monitor.missing.map(\.name) == ["Z999"])
        #expect(monitor.copied.map(\.source) == [file("A001.mov")])
        #expect(monitor.copied.first?.destination == pulls.appendingPathComponent("A001.mov"))
        #expect(monitor.skipped.map(\.note) == ["Already at the destination", "Same name as a file from an earlier folder"])
        #expect(monitor.failed.map(\.note) == ["Permission denied"])
        #expect(Set(monitor.skipped.map(\.id)).count == 2)
    }

    @Test func searchingShowsHowManyNamesAreDone() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.searching)])
        #expect(monitor.statusText == "Searching…")
        #expect(monitor.fraction == nil)

        monitor.apply([.searchProgress(done: 30, of: 120)])
        #expect(monitor.statusText == "Searching: 30 of 120 names")
        #expect(monitor.fraction == 0.25)
    }

    @Test func gettingTextRecognitionReadySaysTheFirstTimeIsSlow() {
        // The first burn-in scan on a Mac waits most of a minute here, and should not look stuck
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.preparingTextRecognition)])
        #expect(monitor.statusText == "Getting text recognition ready…")
        #expect(monitor.detailText == "The first scan on this Mac takes about a minute to start")
        #expect(monitor.fraction == nil)

        monitor.apply([.phase(.scanningVideo)])
        #expect(monitor.detailText == "")
    }

    @Test func readingABurnInShowsTheFrame() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.findingBurnInBoxes), .scanProgress(frame: 5, of: 20)])
        #expect(monitor.statusText == "Finding the burn-in boxes: frame 5 of 20")
        #expect(monitor.fraction == 0.25)

        monitor.apply([.phase(.scanningVideo), .scanProgress(frame: 120, of: 240)])
        #expect(monitor.statusText == "Reading the burn-in: frame 120 of 240")
        #expect(monitor.fraction == 0.5)
    }

    @Test func copyingShowsFilesSpeedAndTimeLeft() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.copying(destination: pulls, number: 1, of: 1))])
        #expect(monitor.statusText == "Copying to Pulls…")

        let progress = CopyProgress(filesDone: 37, filesTotal: 120, bytesDone: 2_500_000_000, bytesTotal: 10_000_000_000,
                                    currentFile: file("A001.mov"), bytesPerSecond: 50_000_000)
        monitor.apply([.copyProgress(progress)])
        #expect(monitor.statusText == "Copying to Pulls: 37 of 120 files")
        #expect(monitor.fraction == 0.25)
        #expect(monitor.detailText == "\(RunFormat.speed(50_000_000)), \(RunFormat.timeLeft(seconds: 150))")
        #expect(monitor.currentFile == file("A001.mov"))
    }

    @Test func comparingWhatIsAlreadyThereSaysSoAndShowsHowFarItIs() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.comparing(destination: pulls, number: 1, of: 1)), .compareProgress(file: file("B.mov"), done: 3, of: 12)])
        #expect(monitor.statusText == "Checking the files already in Pulls: 3 of 12 files")
        #expect(monitor.fraction == 0.25)
        #expect(monitor.currentFile == file("B.mov"))
    }

    @Test func copyingToSeveralDestinationsSaysWhichOne() {
        let monitor = RunMonitor(starter: scripted([]))
        monitor.apply([.phase(.copying(destination: pulls, number: 2, of: 3))])
        #expect(monitor.statusText == "Copying to Pulls (2 of 3)…")
    }

    @Test func aDryRunDoesNotClaimToBeCopying() async {
        let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
        let monitor = RunMonitor { _ in RunHandle(events: stream, cancel: {}) }
        let task = monitor.start(options, kind: .dryRun)
        monitor.apply([.phase(.copying(destination: pulls, number: 1, of: 1)),
                       .copyProgress(CopyProgress(filesDone: 3, filesTotal: 9, bytesDone: 3, bytesTotal: 9))])
        #expect(monitor.statusText == "Checking what would go to Pulls: 3 of 9 files")
        #expect(monitor.detailText.isEmpty)
        continuation.finish()
        await task?.value
    }

    @Test func manyEventsAllArrive() async {
        var events: [RunEvent] = (0..<5000).map { .log("line \($0)", console: true) }
        events.append(.finished(summary()))
        let monitor = await finishedRun(events)
        #expect(monitor.logLines.count == 5000)
        #expect(monitor.logLines.last == "line 4999")
        #expect(monitor.state == .finished(.succeeded))
    }
}

@Suite struct RunFormatTests {
    @Test func timeLeftIsRoundedToSomethingReadable() {
        #expect(RunFormat.timeLeft(seconds: 20) == "less than a minute left")
        #expect(RunFormat.timeLeft(seconds: 59) == "less than a minute left")
        #expect(RunFormat.timeLeft(seconds: 60) == "about 1 min left")
        #expect(RunFormat.timeLeft(seconds: 150) == "about 3 min left")
        #expect(RunFormat.timeLeft(seconds: 3600) == "about 1 hr left")
        #expect(RunFormat.timeLeft(seconds: 3900) == "about 1 hr 5 min left")
    }

    @Test func aSpeedIsBytesASecond() {
        #expect(RunFormat.speed(50_000_000) == "\(RunFormat.bytes(50_000_000))/s")
    }

    @Test func countsUseTheSingularForOne() {
        #expect(RunFormat.count(1, "file") == "1 file")
        #expect(RunFormat.count(2, "file") == "2 files")
        #expect(RunFormat.count(0, "name") == "0 names")
    }
}
