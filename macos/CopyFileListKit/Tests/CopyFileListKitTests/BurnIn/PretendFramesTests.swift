import CopyFileListKit
import Foundation
import Testing

/// The burn-in tests stand on pretend text, a pretend text reader and a pretend video. These
/// tests check that those stand-ins behave as the ones in `tests/burnin_helpers.py` do.
@Suite struct BurnInPretendFramesTests {
    // MARK: Pretend text

    @Test func pretendTextIsAnOutlinedBlockThatGrowsWithTheText() {
        let block = PretendFrames.text("A001.mov")

        #expect(block.height == 24)
        #expect(block.width == 12 * 8)
        #expect(Set(block.luma) == [0, 255])
        for x in 0..<block.width {
            #expect(block.luma[x] == 255 && block.luma[23 * block.width + x] == 255)
        }
        for y in 0..<block.height {
            #expect(block.luma[y * block.width] == 255 && block.luma[y * block.width + block.width - 1] == 255)
        }
    }

    @Test func pretendTextIsTheSameEveryTimeAndDifferentForEveryText() {
        let texts = ["A001_C001.mov", "A001_C002.mov", "A001_C0O1.mov", "A001_C00l.mov", "B001_C001.mov", "A001_C001.mxf",
                     "abc", "acb", "bca", "ABC", "000000", "000001", "000010", "01:00:00:00", "01:00:00:01", "01:00:01:00"]
            + (0..<48).map { "F\($0)" }

        #expect(PretendFrames.text("A001_C001.mov").luma == PretendFrames.text("A001_C001.mov").luma)
        #expect(Set(texts.map { PretendFrames.text($0).luma }).count == texts.count)
    }

    @Test func textsThatDifferByOneCharacterDifferInManyPixels() {
        // The tracker notices a new name by the pixels that go dark, so one changed character has to change plenty
        let first = PretendFrames.text("A001_C001.mov").luma, second = PretendFrames.text("A001_C002.mov").luma

        let wentDark = zip(first, second).filter { $0 == 255 && $1 == 0 }.count
        #expect(wentDark > 200)
    }

    @Test func frameHoldsEachTextWhereItWasDrawn() {
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov"), ((40, 300), "230915_T01.WAV")])

        #expect(frame.width == 640 && frame.height == 360)
        let rect = PretendFrames.rect(of: "A001_C001.mov", at: (40, 30))
        #expect(rect == PixelRect(left: 40, top: 30, right: 40 + 12 * 13, bottom: 54))
        #expect(frame.cropped(to: rect).luma == PretendFrames.text("A001_C001.mov").luma)
        #expect(frame.cropped(to: PretendFrames.rect(of: "230915_T01.WAV", at: (40, 300))).luma
                == PretendFrames.text("230915_T01.WAV").luma)
        #expect(frame.cropped(to: PixelRect(left: 0, top: 60, right: 640, bottom: 290)).luma.allSatisfy { $0 == 0 })
    }

    @Test func textIsDrawnOverABackgroundWithoutDarkeningIt() {
        let background = PretendFrames.blank(level: 90)
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov")], background: background)

        let drawn = frame.cropped(to: PretendFrames.rect(of: "A001_C001.mov", at: (40, 30))).luma
        let block = PretendFrames.text("A001_C001.mov").luma
        #expect(zip(drawn, block).allSatisfy { $0 == ($1 == 255 ? 255 : 90) })
        #expect(frame.luma[0] == 90)
        #expect(background.luma.allSatisfy { $0 == 90 })
    }

    @Test func thirteenNameFieldsHoldOneMoreRowThanCanBeScanned() {
        let (frames, names) = PretendFrames.thirteenNameFields()

        #expect(frames.count == 40)
        #expect(names.count == 26 && Set(names).count == 26)
        #expect(names.prefix(4) == ["R003_A.mov", "R003_B.mov", "R030_A.mov", "R030_B.mov"])
        #expect(FakeTextReader(names).findLines(in: frames[0]).count == 13)
    }

    // MARK: The pretend text reader

    @Test func readerFindsEachBlockTopToBottomThenLeftToRight() {
        let frame = PretendFrames.frame([((300, 200), "C"), ((40, 200), "B.mov"), ((40, 30), "A001_C001.mov")])
        let reader = FakeTextReader(["A001_C001.mov", "B.mov", "C"])

        #expect(reader.findLines(in: frame) == [
            PretendFrames.rect(of: "A001_C001.mov", at: (40, 30)), PretendFrames.rect(of: "B.mov", at: (40, 200)),
            PretendFrames.rect(of: "C", at: (300, 200)),
        ])
    }

    @Test func readerReadsTheTextsItKnowsAndNothingElse() {
        let reader = FakeTextReader(["A001_C001.mov"])

        let known = reader.readLine(in: PretendFrames.text("A001_C001.mov"))
        let unknown = reader.readLine(in: PretendFrames.text("B002_C002.mov"))
        let nothing = reader.readLine(in: PretendFrames.blank(width: 40, height: 20))

        #expect(known.text == "A001_C001.mov" && known.confidence == 0.99)
        #expect(unknown.text == "" && unknown.confidence == 0)
        #expect(nothing.text == "" && nothing.confidence == 0)
    }

    @Test func readerReadsABlockWithRoomAroundIt() {
        // The tracker hands over each line with a margin
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov")])
        let line = frame.cropped(to: PixelRect(left: 30, top: 22, right: 260, bottom: 70))

        #expect(FakeTextReader(["A001_C001.mov"]).readLine(in: line).text == "A001_C001.mov")
    }

    @Test func readerSeesOnlyWhatIsBrighterThanItsLevel() {
        // A picture at 230 is bright, but not text to the pretend reader
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov")], background: PretendFrames.blank(level: 240))
        let reader = FakeTextReader(["A001_C001.mov"])

        #expect(reader.findLines(in: frame) == [PretendFrames.rect(of: "A001_C001.mov", at: (40, 30))])
        #expect(reader.findLines(in: PretendFrames.blank(level: 240)).isEmpty)
        #expect(reader.findLines(in: PretendFrames.blank(level: 241, width: 8, height: 4))
                == [PixelRect(left: 0, top: 0, right: 8, bottom: 4)])
    }

    @Test func readerCanBeMadeToMisread() {
        var calls = 0
        let reader = FakeTextReader(["MVI_0O1l.MXF"]) { text in
            calls += 1
            return calls % 2 == 0 ? text : "MVI_0O1I.MXF"
        }
        let block = PretendFrames.text("MVI_0O1l.MXF")

        #expect(reader.readLine(in: block).text == "MVI_0O1I.MXF")
        #expect(reader.readLine(in: block).text == "MVI_0O1l.MXF")
        // Nothing read means nothing to misread
        #expect(reader.readLine(in: PretendFrames.text("unknown")).text == "")
        #expect(calls == 2)
    }

    @Test func readerCountsItsFindsAndItsReads() {
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov")])
        let reader = FakeTextReader(["A001_C001.mov"])

        _ = reader.findLines(in: frame)
        _ = reader.readLine(in: frame)
        _ = reader.readLine(in: frame)
        // Reading a whole frame is not counted, as in the Python helper
        _ = reader.findText(in: frame)

        #expect(reader.findCalls == 1)
        #expect(reader.readCalls == 2)
    }

    @Test func readerReadsAWholeFrameLeavingOutWhatItCannotRead() {
        let frame = PretendFrames.frame([((40, 30), "A001_C001.mov"), ((40, 100), "not known"), ((360, 30), "01:00:00:00")])

        let lines = FakeTextReader(["A001_C001.mov", "01:00:00:00"]).findText(in: frame)

        #expect(lines == [
            TextLine(rect: PretendFrames.rect(of: "A001_C001.mov", at: (40, 30)), text: "A001_C001.mov", confidence: 0.99),
            TextLine(rect: PretendFrames.rect(of: "01:00:00:00", at: (360, 30)), text: "01:00:00:00", confidence: 0.99),
        ])
    }

    @Test func readerTreatsAShapeInsideAnotherAsPartOfIt() {
        // A ring with a dot in its hole is one thing to find, as it is for OpenCV's outer contours
        let rows = [
            "............",
            ".#######....",
            ".#.....#..#.",
            ".#..#..#....",
            ".#.....#....",
            ".#######....",
        ]
        let image = FrameImage(width: 12, height: 6, luma: rows.joined().map { $0 == "#" ? 255 : 0 })

        #expect(FakeTextReader([]).findLines(in: image) == [
            PixelRect(left: 1, top: 1, right: 8, bottom: 6), PixelRect(left: 10, top: 2, right: 11, bottom: 3),
        ])
    }

    @Test func readerJoinsPixelsThatTouchAtACorner() {
        let rows = [
            "#...",
            ".#..",
            "...#",
        ]
        let image = FrameImage(width: 4, height: 3, luma: rows.joined().map { $0 == "#" ? 255 : 0 })

        #expect(FakeTextReader([]).findLines(in: image) == [
            PixelRect(left: 0, top: 0, right: 2, bottom: 2), PixelRect(left: 3, top: 2, right: 4, bottom: 3),
        ])
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func readerFindsTheSameShapesAsThePythonHelper() async throws {
        // Speckle of several densities: full of shapes inside shapes, holes and corner contacts
        var state: UInt64 = 20261215
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        var images: [FrameImage] = []
        for index in 0..<36 {
            let width = 3 + next(30), height = 3 + next(20), density = 15 + (index % 6) * 12
            images.append(FrameImage(width: width, height: height,
                                     luma: (0..<(width * height)).map { _ in next(100) < density ? 255 : 0 }))
        }
        let expected: [[[Int]]] = try await BurnInPython.json("""
            import numpy
            from burnin_helpers import FakeEngine
            engine = FakeEngine([])
            answers = []
            for width, height, rows in json.load(sys.stdin):
                image = numpy.array([[255 if char == '#' else 0 for char in row] for row in rows], dtype=numpy.uint8)
                answers.append(sorted(list(rect) for rect in engine.find_lines(image)))
            print(json.dumps(answers))
            """, input: images.map { image in
                MaskCase(width: image.width, height: image.height, rows: (0..<image.height).map { row in
                    String(image.luma[(row * image.width)..<((row + 1) * image.width)].map { $0 == 255 ? "#" : "." })
                })
            })

        let reader = FakeTextReader([])
        for (image, expected) in zip(images, expected) {
            let found = reader.findLines(in: image).map { [$0.left, $0.top, $0.right, $0.bottom] }
            #expect(found.sorted { $0.lexicographicallyPrecedes($1) } == expected, "\(image.width)x\(image.height)")
        }
    }

    /// One speckled image sent to Python, which reads it as a list of three.
    private struct MaskCase: Encodable {
        var width: Int
        var height: Int
        var rows: [String]

        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(width)
            try list.encode(height)
            try list.encode(rows)
        }
    }

    // MARK: The pretend video

    @Test func pretendVideoServesItsFramesInOrder() throws {
        let frames = (0..<5).map { PretendFrames.blank(level: UInt8($0), width: 8, height: 6) }
        let video = FakeFrameSource(frames, frameRate: 25)
        var seen: [(Int, UInt8)] = []

        try video.forEachFrame { index, image in
            seen.append((index, image.luma[0]))
            return true
        }

        #expect(video.frameRate == 25 && video.frameCount == 5 && video.width == 8 && video.height == 6)
        #expect(seen.map(\.0) == [0, 1, 2, 3, 4] && seen.map(\.1) == [0, 1, 2, 3, 4])
        #expect(try video.frame(at: 3)?.luma[0] == 3)
        #expect(try video.frame(at: 5) == nil)
        #expect(video.framesServed == 5)
    }

    @Test func pretendVideoStopsWhenToldTo() throws {
        let video = FakeFrameSource((0..<5).map { PretendFrames.blank(level: UInt8($0), width: 8, height: 6) })
        var seen: [Int] = []

        try video.forEachFrame { index, _ in
            seen.append(index)
            return index < 2
        }

        #expect(seen == [0, 1, 2])
        #expect(video.framesServed == 3)
    }

    @Test func pretendVideoRunsAtTwentyFourFramesASecondUnlessTold() {
        #expect(FakeFrameSource([PretendFrames.blank()]).frameRate == 24)
    }

    @Test func pretendVideoSamplesTheMiddleOfEachEqualStretch() throws {
        let video = FakeFrameSource((0..<48).map { PretendFrames.blank(level: UInt8($0), width: 8, height: 6) })

        let samples = try video.sampleFrames(4)

        #expect(samples.map(\.index) == [6, 18, 30, 42])
        #expect(samples.map(\.image.luma[0]) == [6, 18, 30, 42])
        #expect(try video.sampleFrames(100).map(\.index) == Array(0..<48))
    }
}
