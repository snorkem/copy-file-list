import Foundation
import os
import Testing
@testable import CopyFileListKit

/// Whole runs that read their names from a real video, as `tests/test_burnin_ocr.py` runs them:
/// a clip of three shots, each with a file name at the top and another at the bottom, and a folder
/// holding the six files named.
@Suite("A run that reads its names from a burn-in video")
struct BurnInVideoRunTests {
    static let shots = VideoScanTests.shots
    static let names = VideoScanTests.allNames
    static let boxes = [VideoScanTests.topBox, VideoScanTests.bottomBox]

    let tree: TempTree
    let media: URL
    let pulls: URL
    let log: URL

    init() throws {
        tree = try TempTree()
        media = try tree.folder("media")
        for name in Self.names {
            try tree.file("media/\(name)", "media of \(name)")
        }
        try tree.file("media/unrelated.mov", "not named in the video")
        pulls = tree.url("pulls")
        log = tree.url("logs/pull.log")
    }

    private func clip() async throws -> URL {
        let url = tree.url("reference.mp4")
        try await ClipWriter.write(to: url, shots: Self.shots, width: VideoScanTests.size.width, height: VideoScanTests.size.height)
        return url
    }

    private func options(_ video: URL, boxes: [Box] = [], scanOnly: Bool = false,
                         _ change: (inout RunOptions) -> Void = { _ in }) -> RunOptions {
        var options = RunOptions(sources: [media], destinations: [pulls], logFile: log,
                                 input: .burnInVideo(video, boxes: boxes, scanOnly: scanOnly))
        change(&options)
        return options
    }

    private func folded(_ names: [String]) -> [String] {
        names.map(LookAlike.key).sorted()
    }

    private var namesFile: URL { URL(fileURLWithPath: log.path + ".burnin.txt") }
    private var reportFile: URL { URL(fileURLWithPath: log.path + ".burnin.csv") }

    @Test func copiesTheFilesTheVideoNames() async throws {
        let video = try await clip()

        let result = await finish(options(video))

        #expect(result.error == nil, "\(result.errorMessage ?? "")")
        #expect(tree.listing("pulls") == Self.names.sorted())
        #expect(try tree.contents("pulls/GX014234.MP4") == "media of GX014234.MP4")

        let summary = try #require(result.summary)
        #expect(summary.succeeded && !summary.scanOnly)
        #expect(summary.namesProcessed == 6)
        #expect(summary.namesMissing == 0)
        #expect(summary.filesCopied == 6)
        #expect(summary.burnInNamesFile?.path == namesFile.path)
        #expect(summary.burnInReportFile?.path == reportFile.path)

        // The scan is described as the Python tool describes it
        let lines = result.consoleLines
        #expect(lines.contains("Reading burn-in names from: \(video.path)"))
        #expect(lines.contains("No burn-in boxes given. Looking for them in the video..."))
        #expect(lines.filter { $0.hasPrefix("  Box ") && $0.contains("(auto-detected, e.g. ") }.count == 2)
        #expect(lines.contains { $0.wholeMatch(of: /Burn-in scan: 36 frames checked, \d+ OCR reads, \d+s/) != nil })
        #expect(lines.contains("Burn-in names found: 6"))
        #expect(lines.contains("Burn-in names written to: \(namesFile.path)"))
        #expect(lines.contains("Burn-in report written to: \(reportFile.path)"))
        #expect(lines.contains("Burn-in video scanned: \(video.path)"))

        // What was read is kept beside the log
        #expect(folded(try NameList.load(namesFile)) == folded(Self.names))
        #expect(try ScanReport.readReport(reportFile).count >= 6)
    }

    @Test func saysWhichStageItHasReached() async throws {
        let result = await finish(options(try await clip()))

        #expect(result.phases == [.readingInput, .preparingTextRecognition, .findingBurnInBoxes, .scanningVideo, .searching,
                                  .copying(destination: pulls, number: 1, of: 1)])

        // Progress through the sampled frames, then through every frame of the video
        var stage: RunPhase?
        var progress: [RunPhase: [[Int]]] = [:]
        for event in result.events {
            if case .phase(let phase) = event { stage = phase }
            if case .scanProgress(let frame, let total) = event, let stage { progress[stage, default: []].append([frame, total]) }
        }
        #expect(progress[.findingBurnInBoxes] == (0...20).map { [$0, 20] })
        #expect(progress[.scanningVideo]?.last == [36, 36])
        #expect(progress.keys.count == 2)
    }

    /// A reader that counts its calls and passes them on to the real one.
    private final class CountingReader: TextReader, @unchecked Sendable {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        private let real = VisionTextReader()

        func prepare() throws {
            calls.withLock { $0.append("prepare") }
            try real.prepare()
        }

        func findLines(in image: FrameImage) throws -> [PixelRect] {
            calls.withLock { $0.append("findLines") }
            return try real.findLines(in: image)
        }

        func readLine(in image: FrameImage) throws -> (text: String, confidence: Double) {
            calls.withLock { $0.append("readLine") }
            return try real.readLine(in: image)
        }

        func findText(in image: FrameImage) throws -> [TextLine] {
            calls.withLock { $0.append("findText") }
            return try real.findText(in: image)
        }
    }

    @Test func boxesThatAreGivenAreReadWithoutLookingForAny() async throws {
        let reader = CountingReader()

        let result = await finish(options(try await clip(), boxes: Self.boxes), textReader: reader)

        #expect(result.error == nil, "\(result.errorMessage ?? "")")
        #expect(tree.listing("pulls") == Self.names.sorted())
        #expect(result.consoleLines.contains("Burn-in boxes given: 2"))
        #expect(result.consoleLines.contains("  Box 1: \(Self.boxes[0].formatted)"))
        #expect(result.consoleLines.contains("  Box 2: \(Self.boxes[1].formatted)"))
        #expect(!result.phases.contains(.findingBurnInBoxes))
        #expect(result.phases.contains(.scanningVideo))

        // The reader the run was given did the reading, and no whole frame was searched for text
        let calls = reader.calls.withLock { $0 }
        #expect(calls.first == "prepare")
        #expect(calls.contains("readLine"))
        #expect(!calls.contains("findText"))
    }

    @Test func aScanOnlyRunWritesTheNamesAndStops() async throws {
        let video = try await clip()
        var scan = options(video, boxes: Self.boxes, scanOnly: true)
        // A scan needs nowhere to search and nowhere to copy to
        scan.sources = []
        scan.destinations = []

        let result = await finish(scan)

        #expect(result.error == nil, "\(result.errorMessage ?? "")")
        let summary = try #require(result.summary)
        #expect(summary.scanOnly && summary.succeeded)
        #expect(summary.namesProcessed == 6, "read \((try? NameList.load(namesFile)) ?? [])")
        #expect(summary.filesFound == 0 && summary.filesCopied == 0)
        #expect(summary.burnInNamesFile?.path == namesFile.path)
        #expect(summary.burnInReportFile?.path == reportFile.path)
        #expect(folded(try NameList.load(namesFile)) == folded(Self.names))

        #expect(result.consoleLines.last == "Burn-in scan completed. Names written to: \(namesFile.path)")
        // Nothing was searched for, so there are no totals to give
        #expect(!result.lines.contains { $0.contains("Summary - ") })
        #expect(!result.phases.contains(.searching))
        #expect(!tree.exists("pulls"))
    }

    @Test func aDryRunStillWritesWhatTheScanRead() async throws {
        let result = await finish(options(try await clip(), boxes: Self.boxes) { $0.dryRun = true })

        #expect(result.error == nil, "\(result.errorMessage ?? "")")
        let summary = try #require(result.summary)
        #expect(summary.dryRun)
        #expect(summary.filesCopied == 6)
        #expect(!tree.exists("pulls"))
        // The names are the result of the scan, not of the copying, so they are kept
        #expect(folded(try NameList.load(namesFile)) == folded(Self.names))
        #expect(tree.exists("logs/pull.log.burnin.csv"))
        #expect(!tree.exists("logs/pull.log"))
    }

    @Test func cancellingDuringTheScanEndsTheRunAsCancelled() async throws {
        let run = CopyRun(options: options(try await clip(), boxes: Self.boxes), tool: "the tests", clock: harnessClock)
        let handle = run.start()
        var result = RunResult()

        do {
            for try await event in handle.events {
                result.events.append(event)
                if case .scanProgress = event { handle.cancel() }
            }
        } catch {
            result.error = error
        }

        #expect(result.error == nil, "\(result.errorMessage ?? "")")
        let summary = try #require(result.summary)
        #expect(summary.cancelled && !summary.succeeded)
        #expect(summary.filesCopied == 0)
        #expect(result.lines.contains("Operation cancelled by user."))
        #expect(!result.phases.contains(.searching))
        #expect(!tree.exists("pulls"))
        // A scan that was stopped part of the way has no list of names worth keeping
        #expect(!FileManager.default.fileExists(atPath: namesFile.path))
    }

    @Test func aVideoThatIsNotThereStopsTheRunBeforeItStarts() async throws {
        let missing = tree.url("gone.mov")

        let result = await finish(options(missing))

        #expect(result.errorMessage == "Burn-in video does not exist: \(missing.path)")
        #expect(result.phases.isEmpty)
    }

    @Test func tooManyBoxesStopTheRunBeforeTheVideoIsRead() async throws {
        let boxes = (0..<13).map { Box(x: 0.01 * Double($0), y: 0.1, width: 0.2, height: 0.1) }

        let result = await finish(options(try await clip(), boxes: boxes))

        #expect(result.errorMessage == "At most 12 burn-in boxes can be scanned, but 13 were given")
        #expect(result.phases.isEmpty)
    }

    @Test func aFileThatIsNotAVideoFailsTheRunAndTheLogSaysWhy() async throws {
        let notVideo = try tree.file("notes.mov", "not pictures")

        let result = await finish(options(notVideo, boxes: Self.boxes))

        let message = try #require(result.errorMessage)
        #expect(message.hasPrefix("Could not open video file: \(notVideo.path)\n"))
        #expect(result.lines.contains("Error: Could not open video file: \(notVideo.path)"))
        #expect(result.summary == nil)
        #expect(!tree.exists("pulls"))
    }
}

@Suite("What the log says about a burn-in scan")
struct BurnInLogTextTests {
    private func sighting(_ name: String, box: Int = 1) -> Sighting {
        Sighting(name: name, boxIndex: box, firstFrame: 0, framesSeen: 12, reads: 2, confidence: 0.9)
    }

    private func lines(_ result: ScanResult) -> [String] {
        BurnInLogText.lines(for: result).map { "\($0.console ? "both" : "file") | \($0.text)" }
    }

    @Test func aScanWithGivenBoxesIsDescribedAsThePythonToolDescribesIt() {
        var result = ScanResult(videoPath: "/v/ref.mov", boxes: [Box(x: 0.1, y: 0.2, width: 0.3, height: 0.05)],
                                frameRate: 24, frameCount: 4321, readCount: 97, elapsed: 75.9)
        result.addSightings(accepted: [sighting("A001_C001.mov"), sighting("A001_C002.mov")], rejected: [])

        #expect(lines(result) == [
            "both |   Box 1: 0.1000,0.2000,0.3000,0.0500",
            "both | Burn-in scan: 4321 frames checked, 97 OCR reads, 1m 15s",
            "both | Burn-in names found: 2",
        ])
    }

    @Test func boxesThatWereFoundSayWhatWasSeenInThem() {
        let box = Box(x: 0.1, y: 0.2, width: 0.3, height: 0.05)
        let field = DetectedField(box: box, kind: .name, seenIn: 20, samples: 20, example: "A001_C001.mov")
        let result = ScanResult(videoPath: "/v/ref.mov", boxes: [box], autoDetected: [field],
                                frameRate: 24, frameCount: 10, readCount: 1, elapsed: 0.4, fieldsLeftOut: 2)

        #expect(lines(result) == [
            "both |   Box 1: 0.1000,0.2000,0.3000,0.0500 (auto-detected, e.g. A001_C001.mov)",
            "both | Warning: 2 more name fields were found than the 12 that can be scanned, and were left out. "
                + "Set the burn-in boxes by hand to choose which are read.",
            "both | Burn-in scan: 10 frames checked, 1 OCR reads, 0s",
            "both | Burn-in names found: 0",
        ])
    }

    @Test func misreadsAreListedInTheLogFileAndCountedOnTheConsole() {
        var result = ScanResult(videoPath: "/v/ref.mov", boxes: [Box(x: 0.1, y: 0.2, width: 0.3, height: 0.05)],
                                frameRate: 24, frameCount: 100, readCount: 9, elapsed: 3)
        result.accepted = [sighting("A001_C001.mov")]
        result.merged = [.init(sighting: sighting("A0O1_C001.mov"), into: "A001_C001.mov")]
        result.rejected = [sighting("A0_1 C0"), sighting("x")]

        #expect(lines(result) == [
            "both |   Box 1: 0.1000,0.2000,0.3000,0.0500",
            "both | Burn-in scan: 100 frames checked, 9 OCR reads, 3s",
            "both | Burn-in names found: 1",
            "file |   MERGED misread: 'A0O1_C001.mov' into 'A001_C001.mov'",
            "file |   REJECTED (not read consistently): 'A0_1 C0'",
            "file |   REJECTED (not read consistently): 'x'",
            "both | Burn-in misreads merged: 1, rejected: 2",
        ])
    }
}
