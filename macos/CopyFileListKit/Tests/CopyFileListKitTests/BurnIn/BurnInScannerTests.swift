import CopyFileListKit
import Foundation
import Testing

/// Scanning a whole video for the names in its burn-in boxes, with a pretend video and text reader.
@Suite struct BurnInScannerTests {
    private static let top = ["A001_C001.mov", "A001_C002.mov"]
    private static let bottom = ["230915_T01.WAV", "230915_T02.WAV"]
    private static let twoBoxes = [Box(x: 0, y: 0, width: 1, height: 0.3), Box(x: 0, y: 0.7, width: 1, height: 0.3)]

    /// Forty frames with a name at the top and another at the bottom, both changing half way.
    private static func twoNameVideo(frameRate: Double = 24) -> FakeFrameSource {
        FakeFrameSource((0..<40).map { PretendFrames.frame([((40, 30), top[$0 / 20]), ((40, 300), bottom[$0 / 20])]) },
                        frameRate: frameRate)
    }

    private static func sortedAsPythonSorts(_ names: [String]) -> [String] {
        names.sorted { Array($0.unicodeScalars.map(\.value)).lexicographicallyPrecedes($1.unicodeScalars.map(\.value)) }
    }

    // MARK: Ported from tests/test_burnin_tracker.py

    @Test func scanPoolsTheNamesOfEveryBox() throws {
        var progress: [[Int]] = []

        let result = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: Self.twoBoxes,
                                            reader: FakeTextReader(Self.top + Self.bottom),
                                            scanProgress: { progress.append([$0, $1]) })

        #expect(result.names == Self.sortedAsPythonSorts(Self.top + Self.bottom))
        #expect(Dictionary(uniqueKeysWithValues: result.accepted.map { ($0.name, $0.boxIndex) })
                == ["A001_C001.mov": 1, "A001_C002.mov": 1, "230915_T01.WAV": 2, "230915_T02.WAV": 2])
        #expect(result.frameCount == 40)
        #expect(progress.first == [1, 40])
        #expect(progress.last == [40, 40])
    }

    @Test func scanReadsMoreThanFourBoxes() throws {
        let rows = [10, 70, 130, 190, 250, 310]
        let names = rows.map { ["R\($0)_A.mov", "R\($0)_B.mov"] }
        let video = FakeFrameSource((0..<40).map { frame in
            PretendFrames.frame(zip(rows, names).map { (position: (x: 40, y: $0), text: $1[frame / 20]) })
        })
        let boxes = (0..<6).map { Box(x: 0, y: Double($0) / 6, width: 1, height: 1.0 / 6) }

        let result = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: boxes,
                                            reader: FakeTextReader(names.flatMap { $0 }))

        #expect(result.names == Self.sortedAsPythonSorts(names.flatMap { $0 }))
        #expect(Set(result.accepted.map(\.boxIndex)) == [1, 2, 3, 4, 5, 6])
    }

    @Test func scanFindsTheBoxesWhenNoneAreGiven() throws {
        let names = ["A001_C001.mov", "B002_C014_take3.mov", "C003_C007.mov", "D004_C001_pickup.mov"]
        let timecodes = (0..<24).map { String(format: "01:00:00:%02d", $0) }
        let video = FakeFrameSource((0..<48).map { PretendFrames.frame([((40, 30), names[$0 / 12]), ((40, 300), timecodes[$0 % 24])]) })

        let result = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: [], reader: FakeTextReader(names + timecodes))

        #expect(result.names == Self.sortedAsPythonSorts(names))
        #expect(result.boxes.count == 1)
        #expect(result.autoDetected.count == 1)
        #expect(result.autoDetected.map(\.box) == result.boxes)
        #expect(ScanReport.describeBoxes(result).first?.hasPrefix("Box 1: ") == true)
        #expect(ScanReport.describeBoxes(result).first?.contains("auto-detected") == true)
        #expect(result.fieldsLeftOut == 0)
    }

    @Test func scanCountsTheNameFieldsItHadToLeaveOut() throws {
        let (frames, names) = PretendFrames.thirteenNameFields()

        let result = try BurnInScanner.scan(video: FakeFrameSource(frames), videoPath: "reference.mov", boxes: [],
                                            reader: FakeTextReader(names))

        #expect(result.boxes.count == 12)
        #expect(result.names.count == 24)
        #expect(result.fieldsLeftOut == 1)
        #expect(FieldDetector.leftOutMessage(result.fieldsLeftOut)
                == "1 more name field was found than the 12 that can be scanned, and was left out. "
                + "Set the burn-in boxes by hand to choose which are read.")
    }

    @Test func scanWithNoTextToFindIsAnError() {
        let video = FakeFrameSource(Array(repeating: PretendFrames.blank(), count: 24))

        #expect(throws: BurnInScanError.noNamesFound(videoPath: "reference.mov")) {
            _ = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: [], reader: FakeTextReader([]))
        }
    }

    // MARK: More of the same rules

    @Test func errorForNoNamesSaysWhatToDoInThePythonToolsWords() {
        #expect(BurnInScanError.noNamesFound(videoPath: "/media/reference.mov").errorDescription
                == "No burn-in names were found in: /media/reference.mov\nSet the burn-in boxes by hand to say where the names are.")
        #expect(BurnInScanError.noNamesFound(videoPath: "/media/reference.mov").localizedDescription
                == "No burn-in names were found in: /media/reference.mov\nSet the burn-in boxes by hand to say where the names are.")
    }

    @Test func progressIsReportedEveryTwentyFourFramesAndAtTheEnd() throws {
        var progress: [[Int]] = []
        var detectProgress: [[Int]] = []

        _ = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: Self.twoBoxes,
                                   reader: FakeTextReader(Self.top + Self.bottom),
                                   detectProgress: { detectProgress.append([$0, $1]) }, scanProgress: { progress.append([$0, $1]) })

        #expect(BurnInScanner.progressInterval == 24)
        #expect(progress == [[1, 40], [25, 40], [40, 40]])
        // Boxes that are given are not looked for
        #expect(detectProgress.isEmpty)
    }

    @Test func findingTheBoxesReportsItsOwnProgress() throws {
        var progress: [[Int]] = []
        var detectProgress: [[Int]] = []

        let result = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: [],
                                            reader: FakeTextReader(Self.top + Self.bottom),
                                            detectProgress: { detectProgress.append([$0, $1]) }, scanProgress: { progress.append([$0, $1]) })

        #expect(detectProgress == (1...20).map { [$0, 20] })
        #expect(progress == [[1, 40], [25, 40], [40, 40]])
        #expect(result.boxes.count == 2)
        #expect(result.names.count == 4)
    }

    /// A video that does not say how many frames it holds.
    private final class UnknownLengthSource: FrameSource {
        let frames: [FrameImage]
        init(_ frames: [FrameImage]) { self.frames = frames }

        var frameRate: Double { 0 }
        var frameCount: Int { 0 }
        var width: Int { frames[0].width }
        var height: Int { frames[0].height }

        func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
            for (index, frame) in frames.enumerated() {
                if try !body(index, frame) { return }
            }
        }

        func frame(at index: Int) throws -> FrameImage? { frames.indices.contains(index) ? frames[index] : nil }
    }

    @Test func videoThatDoesNotSayItsLengthCountsUpAsItGoes() throws {
        var progress: [[Int]] = []
        let frames = (0..<50).map { PretendFrames.frame([((40, 30), Self.top[$0 / 25])]) }

        let result = try BurnInScanner.scan(video: UnknownLengthSource(frames), videoPath: "reference.mov", boxes: [],
                                            reader: FakeTextReader(Self.top), scanProgress: { progress.append([$0, $1]) })

        #expect(progress == [[1, 1], [25, 25], [49, 49], [50, 50]])
        #expect(result.frameCount == 50)
        #expect(result.frameRate == 0)
        // The boxes were found from the first twenty frames, which hold one name only
        #expect(result.autoDetected.map(\.kind) == [.static])
        #expect(result.names == Self.top)
    }

    @Test func resultSaysWhatWasScannedAndHowMuchWasRead() throws {
        let reader = FakeTextReader(Self.top + Self.bottom)

        let result = try BurnInScanner.scan(video: Self.twoNameVideo(frameRate: 23.976), videoPath: "/media/reference.mov",
                                            boxes: Self.twoBoxes, reader: reader)

        #expect(result.videoPath == "/media/reference.mov")
        #expect(result.boxes == Self.twoBoxes)
        #expect(result.autoDetected.isEmpty)
        #expect(result.fieldsLeftOut == 0)
        #expect(result.frameRate == 23.976)
        #expect(result.frameCount == 40)
        // Each box is read at frames 0, 1, 2, 14, then 20, 21, 22 for the new name and 34
        #expect(result.readCount == 16)
        // A changed name is read twice: once where the old one was, once where the lines are found afresh
        #expect(reader.readCalls == 18)
        #expect(result.elapsed >= 0)
        #expect(result.elapsed < 60)
        // Box by box, in the order each name was first read
        #expect(result.accepted.map(\.name) == ["A001_C001.mov", "A001_C002.mov", "230915_T01.WAV", "230915_T02.WAV"])
        #expect(result.accepted.map(\.boxIndex) == [1, 1, 2, 2])
        #expect(result.accepted.map(\.firstFrame) == [0, 20, 0, 20])
        #expect(result.accepted.map(\.framesSeen) == [20, 20, 20, 20])
        #expect(result.accepted.map(\.reads) == [4, 4, 4, 4])
        #expect(result.accepted.allSatisfy { abs($0.confidence - 0.99) < 1e-9 })
        #expect(result.merged.isEmpty)
        #expect(result.rejected.isEmpty)
    }

    @Test func spellingsReadInDifferentBoxesAreMerged() throws {
        // The same clip is named in both boxes, and the reader takes the O in the lower one for a zero
        let video = FakeFrameSource(Array(repeating: PretendFrames.frame([((40, 30), "SND_0O18.BWF"), ((40, 300), "SND_0O18.BWF")]), count: 30))
        var reads = 0
        let reader = FakeTextReader(["SND_0O18.BWF"]) { text in
            defer { reads += 1 }
            return reads % 2 == 0 ? text : "SND_0018.BWF"
        }

        let result = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: Self.twoBoxes, reader: reader)

        #expect(result.names.count == 1)
        #expect(result.accepted.count == 1)
        #expect(result.merged.count == 1)
        #expect(result.merged.first?.into == result.names.first)
        #expect(Set(result.accepted.map(\.boxIndex) + result.merged.map(\.sighting.boxIndex)) == [1, 2])
    }

    @Test func moreThanTwelveBoxesIsAnError() {
        let boxes = (0..<13).map { Box(x: 0, y: Double($0) / 13, width: 1, height: 1.0 / 13) }
        let video = Self.twoNameVideo()

        #expect(throws: BoxError.tooMany(count: 13)) {
            _ = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: boxes, reader: FakeTextReader(Self.top))
        }
        // Nothing is read from a video whose boxes are wrong
        #expect(video.framesServed == 0)
    }

    @Test func twelveBoxesCanBeScanned() throws {
        let boxes = (0..<12).map { Box(x: 0, y: Double($0) / 12, width: 1, height: 1.0 / 12) }

        let result = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: boxes,
                                            reader: FakeTextReader(Self.top + Self.bottom))

        #expect(result.boxes.count == 12)
        #expect(Set(result.accepted.map(\.boxIndex)) == [2, 11])
    }

    @Test func scanStopsWhenCancelled() {
        let video = Self.twoNameVideo()
        var progress: [[Int]] = []

        #expect(throws: CancellationError.self) {
            _ = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: Self.twoBoxes,
                                       reader: FakeTextReader(Self.top + Self.bottom), scanProgress: { progress.append([$0, $1]) },
                                       isCancelled: { video.framesServed > 10 })
        }
        // The frame it was cancelled on is not read, and no more frames are asked for
        #expect(video.framesServed == 11)
        #expect(progress == [[1, 40]])
    }

    @Test func scanStopsWhenCancelledWhileFindingTheBoxes() {
        let video = Self.twoNameVideo()
        var detectProgress: [[Int]] = []

        #expect(throws: CancellationError.self) {
            _ = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: [],
                                       reader: FakeTextReader(Self.top + Self.bottom),
                                       detectProgress: { detectProgress.append([$0, $1]) },
                                       isCancelled: { detectProgress.count >= 5 })
        }
        #expect(detectProgress.count == 5)
        #expect(video.framesServed == 0)
    }

    @Test func scanCancelledBeforeItStartsReadsNothing() {
        let video = Self.twoNameVideo()
        let reader = FakeTextReader(Self.top + Self.bottom)

        #expect(throws: CancellationError.self) {
            _ = try BurnInScanner.scan(video: video, videoPath: "reference.mov", boxes: Self.twoBoxes, reader: reader,
                                       isCancelled: { true })
        }
        #expect(reader.readCalls == 0)
    }

    private struct BrokenReader: TextReader {
        struct Failure: Error {}

        func findLines(in image: FrameImage) throws -> [PixelRect] { throw Failure() }
        func readLine(in image: FrameImage) throws -> (text: String, confidence: Double) { throw Failure() }
        func findText(in image: FrameImage) throws -> [TextLine] { throw Failure() }
    }

    @Test func failureOfTheTextReaderIsPassedOn() {
        #expect(throws: BrokenReader.Failure.self) {
            _ = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: Self.twoBoxes, reader: BrokenReader())
        }
        #expect(throws: BrokenReader.Failure.self) {
            _ = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov", boxes: [], reader: BrokenReader())
        }
    }

    @Test func boxReachingPastTheFrameIsReadAsFarAsTheFrameGoes() throws {
        // As in the Python tool, only a box typed as text is refused for this; a scan takes the part inside the frame
        let result = try BurnInScanner.scan(video: Self.twoNameVideo(), videoPath: "reference.mov",
                                            boxes: [Box(x: -0.5, y: -0.2, width: 3, height: 0.5)], reader: FakeTextReader(Self.top))

        #expect(result.names == Self.top)
    }

    @Test func videoWithNoFramesGivesAnEmptyResultForBoxesThatAreGiven() throws {
        var progress: [[Int]] = []

        let result = try BurnInScanner.scan(video: FakeFrameSource([]), videoPath: "reference.mov", boxes: Self.twoBoxes,
                                            reader: FakeTextReader(Self.top), scanProgress: { progress.append([$0, $1]) })

        #expect(result.names.isEmpty)
        #expect(result.frameCount == 0)
        #expect(result.readCount == 0)
        #expect(progress == [[0, 0]])
    }
}
