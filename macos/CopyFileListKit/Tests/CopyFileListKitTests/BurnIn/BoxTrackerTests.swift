import CopyFileListKit
import Foundation
import Testing

/// Following the text of a burn-in box through a video, with a pretend text reader.
@Suite struct BurnInBoxTrackerTests {
    private static let namePosition: PretendFrames.Position = (40, 30)
    private static let wholeFrame = Box(x: 0, y: 0, width: 1, height: 1)

    /// Runs a tracker over frames and returns it.
    private func track(_ frames: [FrameImage], _ reader: any TextReader, box: Box = wholeFrame) throws -> BoxTracker {
        let tracker = BoxTracker(box: box, boxIndex: 1, reader: reader)
        for (frameIndex, frame) in frames.enumerated() {
            try tracker.process(frameIndex: frameIndex, frame: frame)
        }
        return tracker
    }

    /// Frames showing each name in turn.
    private func shots(_ names: [String], _ framesPerShot: Int, background: FrameImage? = nil) -> [FrameImage] {
        names.flatMap { name in
            Array(repeating: PretendFrames.frame([(Self.namePosition, name)], background: background), count: framesPerShot)
        }
    }

    /// Sightings as name to first frame and frames seen.
    private func seen(_ sightings: [Sighting]) -> [String: [Int]] {
        Dictionary(sightings.map { ($0.name, [$0.firstFrame, $0.framesSeen]) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Ported from tests/test_burnin_tracker.py

    @Test func readsOnlyWhenTheNameChanges() throws {
        let names = ["A001_C001.mov", "A001_C002.mov"]
        let reader = FakeTextReader(names)

        let tracker = try track(shots(names, 30), reader)

        let (accepted, rejected) = tracker.sightings()
        #expect(seen(accepted) == ["A001_C001.mov": [0, 30], "A001_C002.mov": [30, 30]])
        #expect(rejected.isEmpty)
        // The lines of text are only looked for when the text is new
        #expect(reader.findCalls == 2)
        #expect(tracker.readCount < 15)
    }

    @Test func pictureMovingBehindTheTextAddsNoNames() throws {
        let names = ["A001_C001.mov", "B002_C014_take3.mov"]
        let reader = FakeTextReader(names)
        var frames: [FrameImage] = []
        for frameIndex in 0..<80 {
            // A bright bar sweeping across the frame, behind the text
            var picture = [UInt8](repeating: 0, count: PretendFrames.frameWidth * PretendFrames.frameHeight)
            let bar = (frameIndex * 23) % PretendFrames.frameWidth
            for y in 0..<PretendFrames.frameHeight {
                for x in bar..<min(bar + 60, PretendFrames.frameWidth) { picture[y * PretendFrames.frameWidth + x] = 230 }
            }
            let background = FrameImage(width: PretendFrames.frameWidth, height: PretendFrames.frameHeight, luma: picture)
            frames.append(PretendFrames.frame([(Self.namePosition, names[frameIndex / 40])], background: background))
        }

        let tracker = try track(frames, reader)

        let (accepted, rejected) = tracker.sightings()
        // The new name is still caught on its first frame
        #expect(seen(accepted) == ["A001_C001.mov": [0, 40], "B002_C014_take3.mov": [40, 40]])
        #expect(rejected.isEmpty)
        #expect(tracker.readCount < 40)
    }

    @Test func runningTimecodeInTheBoxIsIgnored() throws {
        let name = "A001_C001.mov"
        let timecodes = (0..<24).map { String(format: "01:00:00:%02d", $0) }
        let reader = FakeTextReader([name] + timecodes)
        let frames = (0..<60).map { PretendFrames.frame([(Self.namePosition, name), ((360, 30), timecodes[$0 % 24])]) }

        let tracker = try track(frames, reader)

        let (accepted, rejected) = tracker.sightings()
        #expect(seen(accepted) == [name: [0, 60]])
        #expect(rejected.isEmpty)
        #expect(tracker.readCount < 15)
    }

    @Test func textThatNeverSettlesIsRejected() throws {
        let counters = (0..<30).map { String(format: "F%03d", $0) }
        let reader = FakeTextReader(counters)

        let tracker = try track(counters.map { PretendFrames.frame([(Self.namePosition, $0)]) }, reader)

        let (accepted, rejected) = tracker.sightings()
        #expect(accepted.isEmpty)
        #expect(rejected.count == 30)
    }

    @Test func spellingsTextRecognitionCannotTellApartCountAsOneName() throws {
        var flips = 0
        let reader = FakeTextReader(["MVI_0O1l.MXF"]) { text in
            defer { flips += 1 }
            return flips % 2 == 1 ? text : "MVI_0O1I.MXF"
        }

        let tracker = try track(shots(["MVI_0O1l.MXF"], 40), reader)

        let (accepted, rejected) = tracker.sightings()
        #expect(accepted.map(\.name).sorted() == ["MVI_0O1I.MXF", "MVI_0O1l.MXF"])
        #expect(rejected.isEmpty)
        // The flipping spelling is not mistaken for a stream of new names
        #expect(tracker.readCount < 12)
    }

    @Test func nameOnScreenForThreeFramesIsCaught() throws {
        let reader = FakeTextReader(["A001_C001.mov", "FLASH_01.mov", "BLINK_01.mov"])
        let frames = shots(["A001_C001.mov"], 20) + shots(["FLASH_01.mov"], 3) + shots(["A001_C001.mov"], 20)
            + shots(["BLINK_01.mov"], 1) + shots(["A001_C001.mov"], 20)

        let (accepted, rejected) = try track(frames, reader).sightings()

        #expect(seen(accepted) == ["A001_C001.mov": [0, 60], "FLASH_01.mov": [20, 3]])
        // A single frame cannot be told from a misread, so it is reported but not used
        #expect(seen(rejected) == ["BLINK_01.mov": [43, 1]])
    }

    @Test func nameAppearingInAnEmptyBoxIsRead() throws {
        let reader = FakeTextReader(["A001_C001.mov"])
        let frames = Array(repeating: PretendFrames.frame([]), count: 20) + shots(["A001_C001.mov"], 20)

        let (accepted, _) = try track(frames, reader).sightings()

        #expect(seen(accepted) == ["A001_C001.mov": [20, 20]])
    }

    @Test func onlyTheBoxIsRead() throws {
        let reader = FakeTextReader(["A001_C001.mov", "OUTSIDE_THE_BOX.mov"])
        let frame = PretendFrames.frame([(Self.namePosition, "A001_C001.mov"), ((40, 300), "OUTSIDE_THE_BOX.mov")])

        let (accepted, _) = try track(Array(repeating: frame, count: 20), reader,
                                      box: Box(x: 0, y: 0, width: 1, height: 0.3)).sightings()

        #expect(seen(accepted) == ["A001_C001.mov": [0, 20]])
    }

    // MARK: More of the same rules

    @Test func theNumbersTheRulesTurnOnAreThePythonTools() {
        #expect(BoxTracker.safetyInterval == 12)
        #expect(BoxTracker.confirmReads == 2)
        #expect(BoxTracker.minRun == 3)
        #expect(BoxTracker.defaultTextLevel == 240)
        #expect(BoxTracker.glyphLevel == 0.9)
        #expect(BoxTracker.brightLevel == 0.75)
        #expect(BoxTracker.darkLevel == 0.5)
    }

    @Test func nameThatStaysIsReadThreeTimesThenEveryTwelveFrames() throws {
        let reader = FakeTextReader(["A001_C001.mov"])

        let tracker = try track(shots(["A001_C001.mov"], 30), reader)

        // Frames 0, 1 and 2 (the read and its two confirmations), then 14 and 26
        #expect(tracker.readCount == 5)
        #expect(reader.readCalls == 5)
        #expect(reader.findCalls == 1)
        #expect(tracker.lastFrame == 29)
    }

    @Test func sightingSaysWhichBoxHowManyReadsAndHowSure() throws {
        let reader = FakeTextReader(["A001_C001.mov"])
        let tracker = BoxTracker(box: Self.wholeFrame, boxIndex: 4, reader: reader)
        for (frameIndex, frame) in shots(["A001_C001.mov"], 30).enumerated() {
            try tracker.process(frameIndex: frameIndex, frame: frame)
        }

        let (accepted, _) = tracker.sightings()

        #expect(tracker.box == Self.wholeFrame && tracker.boxIndex == 4)
        #expect(accepted == [Sighting(name: "A001_C001.mov", boxIndex: 4, firstFrame: 0, framesSeen: 30, reads: 5, confidence: 0.99)])
    }

    @Test func twoNamesInOneBoxAreBothFollowed() throws {
        let reader = FakeTextReader(["A001_C001.mov", "A001_C002.mov", "230915_T01.WAV"])
        let frames = (0..<40).map {
            PretendFrames.frame([(Self.namePosition, $0 < 20 ? "A001_C001.mov" : "A001_C002.mov"), ((40, 100), "230915_T01.WAV")])
        }

        let (accepted, rejected) = try track(frames, reader).sightings()

        #expect(seen(accepted) == ["A001_C001.mov": [0, 20], "A001_C002.mov": [20, 20], "230915_T01.WAV": [0, 40]])
        #expect(rejected.isEmpty)
    }

    @Test func nameThatLeavesTheBoxStopsBeingCounted() throws {
        let reader = FakeTextReader(["A001_C001.mov"])
        let frames = shots(["A001_C001.mov"], 20) + Array(repeating: PretendFrames.frame([]), count: 20)

        let (accepted, _) = try track(frames, reader).sightings()

        #expect(seen(accepted) == ["A001_C001.mov": [0, 20]])
    }

    @Test func trackerThatHasSeenNothingHasNoSightings() {
        let tracker = BoxTracker(box: Self.wholeFrame, boxIndex: 1, reader: FakeTextReader([]))

        let (accepted, rejected) = tracker.sightings()

        #expect(accepted.isEmpty && rejected.isEmpty)
        #expect(tracker.readCount == 0 && tracker.lastFrame == -1)
    }

    @Test func frameOfAnotherSizeIsReadAfresh() throws {
        // The Python tool cannot compare frames of two sizes and stops. Here the box is simply read again.
        let reader = FakeTextReader(["A001_C001.mov"])
        let small = shots(["A001_C001.mov"], 6)
        let large = (0..<6).map { _ in
            PretendFrames.frame([(Self.namePosition, "A001_C001.mov")], background: PretendFrames.blank(width: 800, height: 450))
        }

        let tracker = try track(small + large, reader)

        #expect(seen(tracker.sightings().accepted) == ["A001_C001.mov": [0, 12]])
        #expect(reader.findCalls == 2)
    }

    private struct BrokenReader: TextReader {
        struct Failure: Error {}

        func findLines(in image: FrameImage) throws -> [PixelRect] { throw Failure() }
        func readLine(in image: FrameImage) throws -> (text: String, confidence: Double) { throw Failure() }
        func findText(in image: FrameImage) throws -> [TextLine] { throw Failure() }
    }

    @Test func failureOfTheTextReaderIsPassedOn() {
        let tracker = BoxTracker(box: Self.wholeFrame, boxIndex: 1, reader: BrokenReader())

        #expect(throws: BrokenReader.Failure.self) {
            try tracker.process(frameIndex: 0, frame: PretendFrames.frame([]))
        }
        #expect(tracker.readCount == 0)
    }

    // MARK: Reading one frame

    /// A reader that finds lines where it is told to, and notes which part of the frame it is given to read.
    private final class MarginReader: TextReader, @unchecked Sendable {
        let lines: [PixelRect]
        var asked: [PixelRect] = []

        init(_ lines: [PixelRect]) { self.lines = lines }

        func findLines(in image: FrameImage) -> [PixelRect] { lines }

        func readLine(in image: FrameImage) -> (text: String, confidence: Double) {
            asked.append(image.sourceRect)
            return ("", 0)
        }

        func findText(in image: FrameImage) -> [TextLine] { [] }
    }

    @Test func lineIsReadWithAMarginOfASixthOfItsHeightAndAtLeastFourPixels() throws {
        let reader = MarginReader([PixelRect(left: 50, top: 40, right: 120, bottom: 52),
                                   PixelRect(left: 50, top: 100, right: 120, bottom: 160)])

        try BoxTracker(box: Self.wholeFrame, boxIndex: 1, reader: reader)
            .process(frameIndex: 0, frame: PretendFrames.blank(level: 0, width: 300, height: 200))

        #expect(reader.asked == [PixelRect(left: 46, top: 36, right: 124, bottom: 56),
                                 PixelRect(left: 40, top: 90, right: 130, bottom: 170)])
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func linesAreReadWithTheMarginsThePythonTrackerGivesThem() async throws {
        // Lines of many heights, some against the edges of the box
        var lines: [PixelRect] = []
        for (index, height) in [1, 5, 11, 12, 13, 23, 24, 25, 29, 30, 31, 36, 47, 48, 59, 60, 61, 90].enumerated() {
            let left = [0, 2, 9, 40][index % 4], top = [0, 3, 20, 100][(index / 2) % 4]
            lines.append(PixelRect(left: left, top: top, right: left + 30 + 7 * index, bottom: min(200, top + height)))
        }
        lines.append(PixelRect(left: 250, top: 150, right: 300, bottom: 200))
        let expected: [[Int]] = try await BurnInPython.json("""
            import numpy
            from burnin_ocr.engine import OCREngine, Rect
            from burnin_ocr.regions import Box
            from burnin_ocr.tracker import BoxTracker

            frame = numpy.zeros((200, 300), dtype=numpy.uint8)
            asked = []

            class MarginEngine(OCREngine):
                def __init__(self, lines):
                    self.lines = lines
                def find_lines(self, image):
                    return self.lines
                def read_line(self, image):
                    # Where the image given lies in the frame, from where its pixels are in memory
                    offset = image.__array_interface__['data'][0] - frame.__array_interface__['data'][0]
                    top, left = divmod(offset, frame.shape[1])
                    asked.append([left, top, left + image.shape[1], top + image.shape[0]])
                    return '', 0.0
                def find_text(self, image):
                    return []

            BoxTracker(Box(0, 0, 1, 1), 1, MarginEngine([Rect(*line) for line in json.load(sys.stdin)])).process(0, frame)
            print(json.dumps(asked))
            """, input: lines.map { [$0.left, $0.top, $0.right, $0.bottom] })
        let reader = MarginReader(lines)

        try BoxTracker(box: Self.wholeFrame, boxIndex: 1, reader: reader)
            .process(frameIndex: 0, frame: PretendFrames.blank(level: 0, width: 300, height: 200))

        #expect(reader.asked.map { [$0.left, $0.top, $0.right, $0.bottom] } == expected)
        #expect(expected.count == lines.count)
    }

    @Test func boxOfASingleFrameIsReadForItsNames() throws {
        let frame = PretendFrames.frame([(Self.namePosition, "A001_C001.mov"), ((360, 30), "01:00:00:00"),
                                         ((40, 100), "230915_T01.WAV"), ((40, 300), "OUTSIDE_THE_BOX.mov")])
        let reader = FakeTextReader(["A001_C001.mov", "01:00:00:00", "230915_T01.WAV", "OUTSIDE_THE_BOX.mov"])

        let names = try readBox(frame, box: Box(x: 0, y: 0, width: 1, height: 0.5), reader: reader)

        // The timecode beside the name is not a name
        #expect(names.map(\.name) == ["A001_C001.mov", "230915_T01.WAV"])
        #expect(names.map(\.confidence) == [0.99, 0.99])
    }

    @Test func boxWithNoTextReadsAsNoNames() throws {
        let names = try readBox(PretendFrames.frame([]), box: Self.wholeFrame, reader: FakeTextReader([]))

        #expect(names.isEmpty)
    }
}
