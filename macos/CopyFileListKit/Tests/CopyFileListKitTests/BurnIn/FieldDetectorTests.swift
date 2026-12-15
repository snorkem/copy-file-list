@testable import CopyFileListKit
import Foundation
import Testing

/// Finding the burn-in boxes automatically, with a pretend text reader.
@Suite struct BurnInFieldDetectorTests {
    private static let names = ["A001_C001.mov", "B002_C014_take3.mov", "C003_C007.mov", "D004_C001_pickup.mov"]
    private static let timecodes = (0..<24).map { String(format: "01:00:00:%02d", $0) }
    private static let namePosition: PretendFrames.Position = (40, 60)

    /// A pretend video whose frames hold the texts `textsForFrame` returns for each frame index.
    private func video(frameCount: Int = 48,
                       _ textsForFrame: (Int) -> [(position: PretendFrames.Position, text: String)]) -> FakeFrameSource {
        FakeFrameSource((0..<frameCount).map { PretendFrames.frame(textsForFrame($0)) })
    }

    private func pixels(_ box: Box) -> PixelRect {
        box.pixelRect(frameWidth: PretendFrames.frameWidth, frameHeight: PretendFrames.frameHeight)
    }

    private func contains(_ box: Box, _ rect: PixelRect) -> Bool {
        let area = pixels(box)
        return area.left <= rect.left && area.top <= rect.top && area.right >= rect.right && area.bottom >= rect.bottom
    }

    private func overlaps(_ box: Box, _ rect: PixelRect) -> Bool {
        let area = pixels(box)
        return area.left < rect.right && rect.left < area.right && area.top < rect.bottom && rect.top < area.bottom
    }

    // MARK: Ported from tests/test_burnin_autodetect.py

    @Test func findsTheNameBoxAndLeavesOutTheTimecode() throws {
        let timecodePosition: PretendFrames.Position = (400, 60)
        let reference = video { [(Self.namePosition, Self.names[$0 / 12]), (timecodePosition, Self.timecodes[$0 % 24])] }

        let fields = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(Self.names + Self.timecodes))

        #expect(fields.map(\.kind) == [.name])
        // The box has room for every name, and stops short of the timecode beside it
        let box = try #require(fields.first).box
        for name in Self.names {
            #expect(contains(box, PretendFrames.rect(of: name, at: Self.namePosition)), "room for \(name)")
        }
        #expect(!overlaps(box, PretendFrames.rect(of: Self.timecodes[0], at: timecodePosition)))
    }

    @Test func fieldsAreClassified() throws {
        let reference = video { frame in
            [(Self.namePosition, Self.names[frame / 12]), ((40, 140), Self.timecodes[frame % 24]),
             ((40, 220), "PROPERTY OF STUDIO"), ((40, 300), String(format: "%06d", frame))]
        }
        let reader = FakeTextReader(Self.names + Self.timecodes + ["PROPERTY OF STUDIO"] + (0..<48).map { String(format: "%06d", $0) })

        let fields = try FieldDetector.detectFields(in: reference, reader: reader)

        #expect(fields.map(\.kind) == [.name, .timecode, .static, .other])
    }

    @Test func textInThePictureIsNotABurnIn() throws {
        // A sign in the picture, on screen for a moment
        let reference = video { frame in
            [(Self.namePosition, Self.names[frame / 12])] + ((20..<26).contains(frame) ? [((300, 200), "EXIT_SIGN")] : [])
        }

        let fields = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(Self.names + ["EXIT_SIGN"]))

        #expect(fields.count == 1)
        #expect(contains(try #require(fields.first).box, PretendFrames.rect(of: Self.names[0], at: Self.namePosition)))
    }

    @Test func boxStopsShortOfTextAboveAndBelowIt() throws {
        let counterPosition: PretendFrames.Position = (40, 20)
        let timecodePosition: PretendFrames.Position = (40, 100)
        let reference = video { frame in
            [(Self.namePosition, Self.names[frame / 12]), (counterPosition, String(format: "%06d", frame)),
             (timecodePosition, Self.timecodes[frame % 24])]
        }
        let reader = FakeTextReader(Self.names + Self.timecodes + (0..<48).map { String(format: "%06d", $0) })

        let fields = try FieldDetector.detectBoxes(in: reference, reader: reader)

        #expect(fields.count == 1)
        let box = try #require(fields.first).box
        #expect(!overlaps(box, PretendFrames.rect(of: "000000", at: counterPosition)))
        #expect(!overlaps(box, PretendFrames.rect(of: Self.timecodes[0], at: timecodePosition)))
    }

    @Test func videoOfASingleClipUsesTheNameThatNeverChanges() throws {
        let reference = video { [(Self.namePosition, "A001_C001.mov"), ((40, 300), Self.timecodes[$0 % 24])] }

        let fields = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(["A001_C001.mov"] + Self.timecodes))

        #expect(fields.map(\.kind) == [.static])
        #expect(fields.map(\.example) == ["A001_C001.mov"])
    }

    @Test func everyNameFieldIsKeptSortedByPosition() throws {
        let rows = [20, 90, 160, 230, 300]
        let names = rows.map { row in (0..<4).map { "R\(row)_\($0).mov" } }
        let reference = video { frame in zip(rows, names).map { (position: (x: 40, y: $0), text: $1[frame / 12]) } }

        let fields = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(names.flatMap { $0 }))

        #expect(fields.count == 5)
        let tops = fields.map { pixels($0.box).top }
        #expect(tops == tops.sorted())
    }

    @Test func fieldsOverTheLimitAreLeftOutLeastSeenFirst() throws {
        // The middle row is only on screen for half of the video
        let rows = [20, 160, 300]
        let names = rows.map { row in (0..<4).map { "R\(row)_\($0).mov" } }
        let reference = video { frame in
            zip(rows, names).filter { row, _ in row != 160 || (12..<36).contains(frame) }
                .map { (position: (x: 40, y: $0), text: $1[frame / 12]) }
        }

        let found = try FieldDetector.detectNameFields(in: reference, reader: FakeTextReader(names.flatMap { $0 }))
        let kept = FieldDetector.keepMostSeen(found, maxBoxes: 2)

        #expect(found.count == 3)
        #expect(kept.count == 2)
        #expect(contains(kept[0].box, PretendFrames.rect(of: names[0][0], at: (40, 20))))
        #expect(contains(kept[1].box, PretendFrames.rect(of: names[2][0], at: (40, 300))))
    }

    @Test func leftOutMessageSaysHowManyNameFieldsWereNotKept() {
        #expect(FieldDetector.leftOutMessage(0) == "")
        #expect(FieldDetector.leftOutMessage(1) == "1 more name field was found than the 12 that can be scanned, and was left out. "
                + "Set the burn-in boxes by hand to choose which are read.")
        #expect(FieldDetector.leftOutMessage(3, maxBoxes: 2) == "3 more name fields were found than the 2 that can be scanned, and were left out. "
                + "Set the burn-in boxes by hand to choose which are read.")
    }

    // MARK: More of the same rules

    @Test func theNumbersTheRulesTurnOnAreThePythonTools() {
        #expect(FieldDetector.sampleCount == 20)
        #expect(FieldDetector.minPersistence == 0.3)
        #expect(FieldDetector.leftOutMessage(-2) == "")
    }

    @Test func fieldSaysHowOftenItWasSeenAndGivesAnExample() throws {
        let reference = video { frame in
            [(Self.namePosition, Self.names[frame / 12])] + ((12..<36).contains(frame) ? [((40, 300), "230915_T0\(frame / 12).WAV")] : [])
        }

        let fields = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(Self.names + ["230915_T01.WAV", "230915_T02.WAV"]))

        // Twenty frames are sampled; the lower name is on screen for the middle half of them
        #expect(fields.map(\.samples) == [20, 20])
        #expect(fields.map(\.seenIn) == [20, 10])
        #expect(fields.map(\.example) == ["A001_C001.mov", "230915_T01.WAV"])
        #expect(fields.map(\.kind) == [.name, .name])
    }

    @Test func textThatNeverChangesAndDoesNotLookLikeAFileNameIsNotUsed() throws {
        let reference = video { _ in [((40, 220), "PROPERTY OF STUDIO")] }

        let fields = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(["PROPERTY OF STUDIO"]))
        let names = try FieldDetector.detectNameFields(in: reference, reader: FakeTextReader(["PROPERTY OF STUDIO"]))

        #expect(fields.map(\.kind) == [.static])
        #expect(names.isEmpty)
    }

    @Test func textLooksLikeAFileNameWithADigitAnUnderscoreOrAnExtension() {
        #expect(FieldDetector.looksLikeFileName("A001"))
        #expect(FieldDetector.looksLikeFileName("clip_a"))
        #expect(FieldDetector.looksLikeFileName("Interview Cam B.MP4"))
        #expect(FieldDetector.looksLikeFileName("report.mov"))
        #expect(FieldDetector.looksLikeFileName("report.jpeg"))
        #expect(!FieldDetector.looksLikeFileName("report.jpegs"))
        #expect(!FieldDetector.looksLikeFileName("report.m"))
        #expect(!FieldDetector.looksLikeFileName("PROPERTY OF STUDIO"))
        #expect(!FieldDetector.looksLikeFileName("report.mov "))
        #expect(!FieldDetector.looksLikeFileName(""))
    }

    @Test func progressCountsTheSampledFramesAgainstTheNumberAskedFor() throws {
        var progress: [[Int]] = []
        let reference = video { [(Self.namePosition, Self.names[$0 / 12])] }

        _ = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(Self.names)) { progress.append([$0, $1]) }

        #expect(progress == (1...20).map { [$0, 20] })
    }

    @Test func shortVideoIsSampledOnceAFrame() throws {
        var progress: [[Int]] = []
        let reference = video(frameCount: 5) { [(Self.namePosition, Self.names[$0 / 2])] }

        let fields = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(Self.names)) { progress.append([$0, $1]) }

        // The total stays the number asked for, as the Python tool reports it
        #expect(progress == (1...5).map { [$0, 20] })
        #expect(fields.map(\.samples) == [5])
        #expect(fields.map(\.seenIn) == [5])
    }

    @Test func singleFrameIsEnoughToFindAField() throws {
        let reference = video(frameCount: 1) { _ in [(Self.namePosition, "A001_C001.mov")] }

        let fields = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(["A001_C001.mov"]))

        // One sample cannot show whether a name changes, so it counts as a name
        #expect(fields.map(\.kind) == [.name])
        #expect(fields.map(\.seenIn) == [1])
    }

    @Test func fewerSamplesCanBeAskedFor() throws {
        let reference = video { [(Self.namePosition, Self.names[$0 / 12])] }

        let fields = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(Self.names), sampleCount: 4)

        #expect(fields.map(\.samples) == [4])
    }

    @Test func videoWithNoFramesHasNoFields() throws {
        #expect(try FieldDetector.detectFields(in: FakeFrameSource([]), reader: FakeTextReader([])).isEmpty)
    }

    @Test func keepingTheMostSeenKeepsTheEarlierOfEquallySeenFields() {
        func field(_ y: Double, _ x: Double, seenIn: Int, _ example: String) -> DetectedField {
            DetectedField(box: Box(x: x, y: y, width: 0.2, height: 0.05), kind: .name, seenIn: seenIn, samples: 20, example: example)
        }
        let fields = [field(0.1, 0.1, seenIn: 12, "a"), field(0.3, 0.1, seenIn: 20, "b"), field(0.5, 0.1, seenIn: 12, "c"),
                      field(0.7, 0.1, seenIn: 20, "d"), field(0.9, 0.1, seenIn: 12, "e")]

        #expect(FieldDetector.keepMostSeen(fields, maxBoxes: 3).map(\.example) == ["a", "b", "d"])
        #expect(FieldDetector.keepMostSeen(fields, maxBoxes: 9).map(\.example) == ["a", "b", "c", "d", "e"])
        #expect(FieldDetector.keepMostSeen(fields, maxBoxes: 0).isEmpty)
        #expect(FieldDetector.keepMostSeen(fields).count == 5)
    }

    @Test func fieldsOnOneRowAreSortedLeftToRight() {
        func field(_ y: Double, _ x: Double, _ example: String) -> DetectedField {
            DetectedField(box: Box(x: x, y: y, width: 0.2, height: 0.05), kind: .name, seenIn: 20, samples: 20, example: example)
        }
        // Tops within a hundredth of the frame's height count as the same row
        let fields = [field(0.104, 0.6, "right"), field(0.3, 0.1, "below"), field(0.096, 0.1, "left")]

        #expect(FieldDetector.keepMostSeen(fields).map(\.example) == ["left", "right", "below"])
    }

    @Test func detectionStopsWhenCancelled() {
        let reference = video { [(Self.namePosition, Self.names[$0 / 12])] }
        let reader = FakeTextReader(Self.names)
        var checks = 0
        var samplesDone = 0

        #expect(throws: CancellationError.self) {
            _ = try FieldDetector.detectBoxes(in: reference, reader: reader, progress: { done, _ in samplesDone = done },
                                              isCancelled: {
                                                  checks += 1
                                                  return checks > 3
                                              })
        }
        // It is asked before each sampled frame, and the frame it stops at is not read
        #expect(checks == 4)
        #expect(samplesDone == 3)
    }

    /// A video that counts the frames fetched from it one by one.
    private final class CountingSource: FrameSource {
        let frames: [FrameImage]
        let frameRate = 24.0
        var fetched = 0

        init(_ frames: [FrameImage]) { self.frames = frames }

        var frameCount: Int { frames.count }
        var width: Int { frames.first?.width ?? 0 }
        var height: Int { frames.first?.height ?? 0 }

        func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
            for (index, frame) in frames.enumerated() where try !body(index, frame) { return }
        }

        func frame(at index: Int) throws -> FrameImage? {
            fetched += 1
            return frames.indices.contains(index) ? frames[index] : nil
        }
    }

    @Test func sampledFramesAreFetchedOneAtATimeAsTheyAreRead() throws {
        let reference = CountingSource(video { [(Self.namePosition, Self.names[$0 / 12])] }.frames)
        var fetchedAtEachStep: [Int] = []

        _ = try FieldDetector.detectFields(in: reference, reader: FakeTextReader(Self.names)) { _, _ in
            fetchedAtEachStep.append(reference.fetched)
        }

        // When the first frame has been read only one has been fetched, and so on
        #expect(fetchedAtEachStep == Array(1...20))
    }

    @Test func cancellingStopsFetchingFrames() {
        let reference = CountingSource(video { [(Self.namePosition, Self.names[$0 / 12])] }.frames)
        var checks = 0

        #expect(throws: CancellationError.self) {
            _ = try FieldDetector.detectBoxes(in: reference, reader: FakeTextReader(Self.names), isCancelled: {
                checks += 1
                return checks > 3
            })
        }
        // Three frames were read, and the fourth had been fetched when the stop was noticed
        #expect(reference.fetched == 4)
    }

    private struct BrokenReader: TextReader {
        struct Failure: Error {}

        func findLines(in image: FrameImage) throws -> [PixelRect] { throw Failure() }
        func readLine(in image: FrameImage) throws -> (text: String, confidence: Double) { throw Failure() }
        func findText(in image: FrameImage) throws -> [TextLine] { throw Failure() }
    }

    @Test func failureOfTheTextReaderIsPassedOn() {
        let reference = video { [(Self.namePosition, Self.names[$0 / 12])] }

        #expect(throws: BrokenReader.Failure.self) { _ = try FieldDetector.detectFields(in: reference, reader: BrokenReader()) }
    }

    // MARK: Compared with the Python tool

    @Test(.enabled(if: PythonReference.isAvailable))
    func recognisesFileNamesAsThePythonToolDoes() async throws {
        let texts = ["A001", "clip_a", "Interview Cam B.MP4", "report.mov", "report.jpeg", "report.jpegs", "report.m", "report.",
                     "PROPERTY OF STUDIO", "report.mov ", "report.mov\n", "report.mov\n\n", "report.mov\r", "", ".mov", "a.b.c",
                     "name.\u{00E9}t\u{00E9}", "name.\u{4E2D}\u{6587}", "\u{0663}", "x.\u{00BD}\u{00BD}", "x._ab", "x.ab_", "x.a-b",
                     "x.ab\n", "x.abcd\n", "no hint here", "ends.with.dot.", "..", "a.bc", "a..bc", "é"]
        let expected: [Bool] = try await BurnInPython.json("""
            from burnin_ocr.autodetect import FILENAME_HINT
            print(json.dumps([bool(FILENAME_HINT.search(text)) for text in json.load(sys.stdin)]))
            """, input: texts)

        for (text, expected) in zip(texts, expected) {
            #expect(FieldDetector.looksLikeFileName(text) == expected, "\(String(reflecting: text))")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func keepsTheSameFieldsAsThePythonTool() async throws {
        var state: UInt64 = 77
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        var cases: [(fields: [DetectedField], maxBoxes: Int)] = []
        for index in 0..<40 {
            let fields = (0..<(index % 17)).map { number in
                // Tops close to a row apart, some on the same row, some an exact half hundredth
                let y = [0.1, 0.104, 0.105, 0.115, 0.125, 0.3, 0.296, 0.5, 0.7, 0.905][next(10)]
                return DetectedField(box: Box(x: Double(next(8)) / 10, y: y, width: 0.2, height: 0.05), kind: .name,
                                     seenIn: [6, 12, 12, 20, 20, 20][next(6)], samples: 20, example: "field \(number)")
            }
            cases.append((fields, [0, 1, 2, 4, 12, 12, 30][index % 7]))
        }
        let messages: [String] = try await BurnInPython.json("""
            from burnin_ocr.autodetect import left_out_message
            print(json.dumps([left_out_message(left_out, max_boxes) for left_out, max_boxes in json.load(sys.stdin)]))
            """, input: [[-1, 12], [0, 12], [1, 12], [2, 12], [1, 1], [5, 3], [40, 12]])
        let expected: [[String]] = try await BurnInPython.json("""
            from burnin_ocr.autodetect import DetectedField, keep_most_seen
            from burnin_ocr.regions import Box
            answers = []
            for fields, max_boxes in json.load(sys.stdin):
                fields = [DetectedField(Box(*map(unbits, box)), 'name', seen_in, 20, example) for box, seen_in, example in fields]
                answers.append([field.example for field in keep_most_seen(fields, max_boxes)])
            print(json.dumps(answers))
            """, input: cases.map { entry in
                KeepCase(fields: entry.fields.map { FieldCase(box: [$0.box.x, $0.box.y, $0.box.width, $0.box.height].map(BurnInPython.bits),
                                                              seenIn: $0.seenIn, example: $0.example) },
                         maxBoxes: entry.maxBoxes)
            })

        for (entry, expected) in zip(cases, expected) {
            #expect(FieldDetector.keepMostSeen(entry.fields, maxBoxes: entry.maxBoxes).map(\.example) == expected,
                    "\(entry.fields.count) fields, keeping \(entry.maxBoxes)")
        }
        #expect([(-1, 12), (0, 12), (1, 12), (2, 12), (1, 1), (5, 3), (40, 12)].map { FieldDetector.leftOutMessage($0.0, maxBoxes: $0.1) } == messages)
    }

    /// A field sent to Python, which reads it as a list of three.
    private struct FieldCase: Encodable {
        var box: [String]
        var seenIn: Int
        var example: String

        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(box)
            try list.encode(seenIn)
            try list.encode(example)
        }
    }

    /// Fields and a limit sent to Python, which reads them as a list of two.
    private struct KeepCase: Encodable {
        var fields: [FieldCase]
        var maxBoxes: Int

        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(fields)
            try list.encode(maxBoxes)
        }
    }
}
