import CoreVideo
import Foundation
import Testing
@testable import CopyFileListKit

@Suite("Reading burned-in text with Apple's text recognition")
struct VisionTextReaderTests {
    static let top = "A001_C002_2209AB.mov"
    static let bottom = "DRUMS_Tr2.wav"
    static let size = (width: 1280, height: 720)

    /// Boxes around where the clip helper draws the two names, as in the Python tool's tests.
    static let topBox = PixelRect(left: 20, top: 20, right: 700, bottom: 110)
    static let bottomBox = PixelRect(left: 20, top: 610, right: 700, bottom: 700)

    let reader = VisionTextReader()

    /// One drawn frame, as it would come out of a video.
    private func frame(top: String = top, bottom: String = bottom, index: Int = 5, backing: Double = 1.0) throws -> FrameImage {
        let drawn = try ClipWriter.frame(top: top, bottom: bottom, index: index, backing: backing,
                                         width: Self.size.width, height: Self.size.height, fps: 24)
        return FrameImage(decoded: drawn.buffer)
    }

    /// Runs reading work the way a scan does: on a thread of its own.
    private func reading<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await onOwnThread { _ in try work() }
    }

    @Test func readsANameOnItsBackingBox() async throws {
        let box = try frame().cropped(to: Self.topBox)

        let read = try await reading { [reader] in try reader.readLine(in: box) }

        #expect(LookAlike.key(read.text) == LookAlike.key(Self.top))
        #expect(read.confidence > 0.3 && read.confidence <= 1)
    }

    @Test func readsANameDrawnStraightOverThePicture() async throws {
        let box = try frame().cropped(to: Self.bottomBox)

        let read = try await reading { [reader] in try reader.readLine(in: box) }

        // No character of this name has a look-alike, so it has to come back exactly
        #expect(read.text == Self.bottom)
    }

    @Test func readsANameOnAHalfOpaqueBackingBox() async throws {
        let box = try frame(backing: 0.5).cropped(to: Self.topBox)

        let read = try await reading { [reader] in try reader.readLine(in: box) }

        #expect(LookAlike.key(read.text) == LookAlike.key(Self.top))
    }

    @Test func findsTheLineOfTextInABox() async throws {
        let box = try frame().cropped(to: Self.topBox)

        let lines = try await reading { [reader] in try reader.findLines(in: box) }

        // The name is drawn 36 points high from (40, 40) in the frame, which is (20, 20) in the box
        let line = try #require(lines.first)
        let drawnRight = 20 + Int(ClipWriter.width(of: Self.top))
        #expect(lines.count == 1)
        #expect(abs(line.left - 20) <= 8, "\(line)")
        #expect(line.top >= 12 && line.top <= 34, "\(line)")
        #expect(line.bottom >= 48 && line.bottom <= 72, "\(line)")
        #expect(abs(line.right - drawnRight) <= 10, "\(line), drawn to \(drawnRight)")
    }

    @Test func aLineFoundInABoxCanBeCutOutAndReadOnItsOwn() async throws {
        // What the tracker does: find the lines, then read each with a little room around it
        let box = try frame().cropped(to: Self.bottomBox)

        let read = try await reading { [reader] in
            let line = try #require(try reader.findLines(in: box).first)
            let pad = max(4, line.height / 6)
            let cut = box.cropped(to: PixelRect(left: line.left - pad, top: line.top - pad,
                                                right: line.right + pad, bottom: line.bottom + pad))
            return try reader.readLine(in: cut)
        }

        #expect(read.text == Self.bottom)
    }

    @Test func readsOnlyWhatIsInsideThePartItIsGiven() async throws {
        let frame = try frame()
        // The left half of the frame's top strip holds the name; the right part holds the timecode
        let nameSide = frame.cropped(to: PixelRect(left: 0, top: 0, right: 700, bottom: 130))
        let timecodeSide = frame.cropped(to: PixelRect(left: 900, top: 0, right: 1280, bottom: 130))

        let (name, timecode) = try await reading { [reader] in
            (try reader.readLine(in: nameSide).text, try reader.readLine(in: timecodeSide).text)
        }

        #expect(LookAlike.key(name) == LookAlike.key(Self.top))
        #expect(NameCleanup.isTimecode(timecode), "\(timecode)")
    }

    @Test func findsAllTheTextInAWholeFrame() async throws {
        let frame = try frame()

        let found = try await reading { [reader] in try reader.findText(in: frame) }

        let texts = found.map { LookAlike.key($0.text) }
        #expect(texts.contains(LookAlike.key(Self.top)))
        #expect(texts.contains(LookAlike.key(Self.bottom)))
        #expect(found.contains { NameCleanup.isTimecode($0.text) })

        // Each text is where it was drawn
        let top = try #require(found.first { LookAlike.key($0.text) == LookAlike.key(Self.top) })
        #expect(abs(top.rect.left - 40) <= 8 && top.rect.top >= 30 && top.rect.bottom <= 95, "\(top.rect)")
        let bottom = try #require(found.first { LookAlike.key($0.text) == LookAlike.key(Self.bottom) })
        #expect(abs(bottom.rect.left - 40) <= 8 && bottom.rect.top >= 620 && bottom.rect.bottom <= 685, "\(bottom.rect)")
        let timecode = try #require(found.first { NameCleanup.isTimecode($0.text) })
        #expect(abs(timecode.rect.left - 980) <= 8 && timecode.rect.top >= 30 && timecode.rect.bottom <= 95, "\(timecode.rect)")
        #expect(found.allSatisfy { $0.confidence > 0 && $0.confidence <= 1 })
    }

    @Test func theLinesOfAWholeFrameComeTopToBottomThenLeftToRight() async throws {
        let frame = try frame()

        let lines = try await reading { [reader] in try reader.findLines(in: frame) }

        // The name and the timecode share the top row but are far apart, so they stay two lines
        #expect(lines.count == 3)
        #expect(lines.map(\.left).prefix(2).map { $0 < 640 } == [true, false])
        #expect(lines[2].top > 600)
    }

    @Test func aPartWithNoTextReadsAsNothing() async throws {
        let picture = try frame().cropped(to: PixelRect(left: 300, top: 250, right: 900, bottom: 450))

        let (read, lines) = try await reading { [reader] in (try reader.readLine(in: picture), try reader.findLines(in: picture)) }

        #expect(read.text == "" && read.confidence == 0)
        #expect(lines.isEmpty)
    }

    @Test func gettingReadyNeedsNoVideoAndCanBeDoneMoreThanOnce() async throws {
        try await reading { [reader] in
            try reader.prepare()
            try reader.prepare()
        }
    }

    // The limit is only there to end a run that has stalled. It is long because these reads
    // wait their turn behind every other test that is reading text.
    @Test(.timeLimit(.minutes(5)))
    func manyReadsStartedAtOnceAllFinish() async throws {
        // Apple's text recognition stops for good when about 64 reads are waiting inside it at
        // the same moment: seen as a run that never ended. One scan reads one box at a time, but
        // several scans side by side, as in a test run, can start that many.
        let box = try frame().cropped(to: Self.bottomBox)

        let texts = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<80 {
                group.addTask { [reader] in try await onOwnThread { _ in try reader.readLine(in: box).text } }
            }
            var all: [String] = []
            for try await text in group { all.append(text) }
            return all
        }

        #expect(texts.count == 80)
        #expect(Set(texts) == [Self.bottom])
    }

    // MARK: A read that fails

    private struct Failed: Error, Equatable {
        let attempt: Int
    }

    @Test func aReadThatFailsIsTriedAgain() throws {
        // The first read a program makes also loads the recogniser, and on a busy Mac that
        // first read was seen to fail with an error from inside macOS while the very next
        // one worked
        var attempts = 0

        let text = try VisionTextReader.attempting(3) {
            attempts += 1
            if attempts == 1 { throw Failed(attempt: attempts) }
            return "A001.mov"
        }

        #expect(text == "A001.mov")
        #expect(attempts == 2)
    }

    @Test func aReadThatWorksIsNotRepeated() throws {
        var attempts = 0

        let text = try VisionTextReader.attempting(3) {
            attempts += 1
            return "A001.mov"
        }

        #expect(text == "A001.mov")
        #expect(attempts == 1)
    }

    @Test func aReadThatKeepsFailingGivesUpWithItsLastError() {
        var attempts = 0

        #expect(throws: Failed(attempt: 3)) {
            try VisionTextReader.attempting(3) {
                attempts += 1
                throw Failed(attempt: attempts)
            }
        }
        #expect(attempts == 3)
    }

    @Test func aFailedReadUnderRosettaSaysHowToGetOutOfIt() {
        // Apple's text recognition does not run in an Intel program on an Apple silicon Mac, and
        // its own error says only "The operation couldn't be completed"
        let error = TextRecognitionError(reason: "The operation couldn’t be completed.", isUnderRosetta: true)

        #expect(error.localizedDescription == """
            Text cannot be read while the app runs with Rosetta.
            In the Finder, turn off "Open using Rosetta" in the app's Get Info window.
            """)
    }

    @Test func aFailedReadElsewhereSaysWhatFailedAndWhy() {
        let error = TextRecognitionError(reason: "Out of memory.", isUnderRosetta: false)

        #expect(error.localizedDescription == "macOS's text recognition could not read the picture: Out of memory.")
    }

    @Test func anEmptyImageReadsAsNothing() async throws {
        let empty = FrameImage(width: 0, height: 0, luma: [])

        let (read, lines, texts) = try await reading { [reader] in
            (try reader.readLine(in: empty), try reader.findLines(in: empty), try reader.findText(in: empty))
        }

        #expect(read.text == "" && read.confidence == 0)
        #expect(lines.isEmpty && texts.isEmpty)
    }

    @Test func readsAnImageThatIsOnlyBrightness() async throws {
        // An image with no decoded frame behind it, as the rules' own tests make them. The name on
        // its backing box is used: as brightness alone, the strongly coloured picture behind the
        // other name is nearly as bright as the text.
        let box = try frame().cropped(to: Self.topBox)
        let grey = FrameImage(width: box.width, height: box.height, luma: box.luma)
        #expect(grey.source == nil)

        let (read, lines) = try await reading { [reader] in (try reader.readLine(in: grey), try reader.findLines(in: grey)) }

        #expect(LookAlike.key(read.text) == LookAlike.key(Self.top))
        #expect(lines.count == 1)
        #expect(abs((lines.first?.left ?? 0) - 20) <= 8)
    }

    @Test func readsDarkTextOnALightBox() async throws {
        // Brightness turned upside down: the white name on its black box becomes black on white
        let box = try frame().cropped(to: Self.topBox)
        let turned = FrameImage(width: box.width, height: box.height, luma: box.luma.map { 255 - $0 })

        let read = try await reading { [reader] in try reader.readLine(in: turned) }

        #expect(LookAlike.key(read.text) == LookAlike.key(Self.top))
    }
}
