import AppModels
import CopyFileListKit
import Foundation
import os
import Testing

/// Reading a burn-in, checking the names and copying the ones kept, with the reading of the video
/// stood in for by a prepared report. The searching and copying are the real engine's.
/// After `test_run_reviews_the_names_then_copies_the_ones_kept` in `tests/test_burnin_gui.py`.
@Suite final class BurnInFlowTests {
    private let root: URL
    private let defaultsName: String
    private let model: AppModel
    private let started = OSAllocatedUnfairLock(initialState: [RunOptions]())

    private let namesRead = OSAllocatedUnfairLock(initialState: 3)

    private static let report = """
        Name,Box,First Seen,First Frame,Frames Seen,Reads,Confidence,Status
        A001_C002.mov,1,00:00:00:00,0,48,6,1.00,accepted
        SND_0018.BWF,2,00:00:00:00,0,48,6,0.97,accepted
        B002_C001.mov,1,00:00:02:00,48,48,6,1.00,accepted

        """

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("copyfilelist-flow-tests-\(UUID().uuidString)", isDirectory: true)
        defaultsName = temporarySettingsName()
        let started = started, namesRead = namesRead
        model = AppModel(store: SettingsStore(defaults: UserDefaults(suiteName: defaultsName)!), starter: { options in
            started.withLock { $0.append(options) }
            guard case .burnInVideo(_, _, scanOnly: true) = options.input else {
                return CopyRun(options: options, tool: "the tests").start()
            }
            // Stands in for the scan: it reports what the scan would, from the report beside the log
            let (events, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
            continuation.yield(.log("scanned", console: true))
            var summary = RunSummary()
            summary.scanOnly = true
            summary.namesProcessed = namesRead.withLock { $0 }
            continuation.yield(.finished(summary))
            continuation.finish()
            return RunHandle(events: events, cancel: {})
        })

        try write("src/A001_C002.mov", "first clip")
        try write("src/SND_0O18.BWF", "a sound")
        try write("src/B002_C001.mov", "another clip")
        try write("reference.mov", "not really a video")
        try write("logs/pull.log.burnin.csv", Self.report)
        model.form.sources = [url("src")]
        model.form.destinations = [url("dest")]
        model.form.logFile = url("logs/pull.log").path
        model.form.findMode = .burnIn
        model.form.videoPath = url("reference.mov").path
        model.form.boxes = [Box(x: 0.1, y: 0.1, width: 0.4, height: 0.1)]
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
    }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func write(_ path: String, _ contents: String) throws {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
    }

    private func files(in path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url(path).path)) ?? []).sorted()
    }

    private var review: NameReview? {
        if case .review(let review) = model.sheet { review } else { nil }
    }

    @Test func theNamesAreReviewedAndOnlyTheOnesKeptAreCopied() async throws {
        await model.start(.copy)?.value

        // The scan is given the boxes, and the copy waits for the review
        #expect(started.withLock { $0.map(\.input) }
            == [.burnInVideo(url("reference.mov"), boxes: model.form.boxes, scanOnly: true)])
        #expect(model.monitor.state == .reviewing)
        #expect(model.monitor.statusText == "Burn-in names read. Waiting for the review…")
        #expect(files(in: "dest").isEmpty)
        let review = try #require(review)
        #expect(review.heading == "3 names were read from reference.mov")
        #expect(review.names == ["A001_C002.mov", "SND_0018.BWF", "B002_C001.mov"])

        review.rows[2].isTicked = false
        await model.endReview(searching: true)?.value

        #expect(model.sheet == nil)
        let reviewed = url("logs/pull.log.burnin.reviewed.txt")
        #expect(try String(contentsOf: reviewed, encoding: .utf8)
            == "# Names read from the burn-in of: \(url("reference.mov").path) (reviewed)\nA001_C002.mov\nSND_0018.BWF\n")
        #expect(started.withLock { $0.last?.input } == .burnInNames(reviewed))
        // The name left unticked is not copied; the misread one is matched by look-alike characters
        #expect(files(in: "dest") == ["A001_C002.mov", "SND_0O18.BWF"])
        #expect(model.monitor.state == .finished(.succeeded))
        #expect(model.monitor.statusText.hasPrefix("Done. 2 files copied"))
        #expect(model.resultsTab == .copied)

        // The log on screen goes on from the reading of the names
        let log = model.monitor.logLines
        let scanned = try #require(log.firstIndex(of: "scanned"))
        let matched = try #require(log.firstIndex { $0.contains("LOOK-ALIKE MATCH") })
        #expect(scanned < matched)
        #expect(model.monitor.runNumber == 1)
    }

    @Test func cancellingTheReviewCopiesNothing() async {
        await model.start(.copy)?.value
        #expect(model.endReview(searching: false) == nil)

        #expect(model.sheet == nil)
        #expect(model.monitor.state == .finished(.cancelled))
        #expect(model.monitor.statusText == "Review cancelled. No files were copied.")
        #expect(model.monitor.logLines.last == "Review cancelled. No files were copied.")
        #expect(!FileManager.default.fileExists(atPath: url("dest").path))
        #expect(started.withLock { $0.count } == 1)
    }

    @Test func aDryRunIsReviewedTooAndCopiesNothing() async {
        await model.start(.dryRun)?.value
        #expect(started.withLock { $0.first?.dryRun } == true)
        #expect(model.monitor.state == .reviewing)
        await model.endReview(searching: true)?.value

        #expect(started.withLock { $0.last?.dryRun } == true)
        #expect(model.monitor.statusText.hasPrefix("Dry run done. 3 files would be copied"))
        #expect(files(in: "dest").isEmpty)
        #expect(model.lastLogFile == nil)
    }

    @Test func theCopyAfterADryRunKeepsTheCorrections() async throws {
        await model.start(.dryRun)?.value
        try #require(review).rows[0].name = "corrected.mov"
        await model.endReview(searching: true)?.value

        await model.start(.copy)?.value
        let second = try #require(review)
        #expect(second.names.first == "corrected.mov")
        #expect(second.carriesChangesOver)
        model.endReview(searching: false)

        // The names of another video are another matter
        try write("other.mov", "not really a video")
        model.form.videoPath = url("other.mov").path
        await model.start(.copy)?.value
        #expect(try #require(review).names.first == "A001_C002.mov")
    }

    @Test func aScanThatReadNothingIsStillReviewedSoNamesCanBeAdded() async throws {
        namesRead.withLock { $0 = 0 }
        try write("logs/pull.log.burnin.csv", Self.report.components(separatedBy: "\n")[0] + "\n")
        await model.start(.copy)?.value
        #expect(try #require(review).heading == "No names were read from reference.mov")
        #expect(model.monitor.state == .reviewing)
    }

    @Test func withoutReviewTheVideoIsReadAndCopiedInOneRun() {
        model.form.reviewNames = false
        model.start(.copy)
        #expect(started.withLock { $0.map(\.input) }
            == [.burnInVideo(url("reference.mov"), boxes: model.form.boxes, scanOnly: false)])
    }

    @Test func scanOnlyEndsWithoutAReview() async {
        await model.start(.scanOnly)?.value
        #expect(model.sheet == nil)
        #expect(model.monitor.state == .finished(.succeeded))
        #expect(model.monitor.statusText == "Scan done. 3 names read.")
    }

    @Test func nothingElseCanBeStartedDuringTheReview() async {
        await model.start(.copy)?.value
        #expect(!model.canStart)
        #expect(model.start(.copy) == nil)
        #expect(started.withLock { $0.count } == 1)
    }

    @Test func theFoldersAreCheckedBeforeTheVideoIsRead() async {
        // The scan is handed the folders, so a card that is not plugged in is found out before a
        // long scan and not after it
        await model.start(.copy)?.value
        #expect(started.withLock { $0.first?.sources } == [url("src")])
    }

    @Test func aReportThatCannotBeReadEndsTheRunWithTheReason() async throws {
        try FileManager.default.removeItem(at: url("logs/pull.log.burnin.csv"))
        await model.start(.copy)?.value

        #expect(model.sheet == nil)
        guard case .finished(.failed(let reason)) = model.monitor.state else {
            Issue.record("The run should have failed: \(model.monitor.state)")
            return
        }
        #expect(reason.hasPrefix("The names read from the burn-in could not be loaded: "))
        #expect(model.monitor.statusText == reason)
    }

    @Test func aReviewThatCannotBeSavedStaysOpenAndSaysWhy() async throws {
        await model.start(.copy)?.value
        let review = try #require(review)
        // A folder where the list would be written
        try FileManager.default.createDirectory(at: url("logs/pull.log.burnin.reviewed.txt"), withIntermediateDirectories: true)

        #expect(model.endReview(searching: true) == nil)
        #expect(self.review === review)
        #expect(review.problem?.hasPrefix("The names could not be saved: ") == true)
        #expect(started.withLock { $0.count } == 1)
    }
}
