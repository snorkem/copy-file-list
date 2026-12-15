import CopyFileListKit
import CoreGraphics
import Foundation
import os
import Testing

/// Looking at single frames of a pretend video, as the window for setting the boxes does.
@Suite struct BurnInPreviewTests {
    private static let top = Box(x: 0.02, y: 0.03, width: 0.9, height: 0.12)
    private static let bottom = Box(x: 0.02, y: 0.85, width: 0.9, height: 0.12)

    private func shot(_ top: String, _ bottom: String) -> FrameImage {
        PretendFrames.frame([(position: (x: 20, y: 18), text: top), (position: (x: 20, y: 315), text: bottom)])
    }

    @Test func saysHowLongAndLargeTheVideoIs() {
        let preview = BurnInPreview(video: FakeFrameSource([shot("A001.mov", "T01.wav")], frameRate: 25), reader: FakeTextReader([]))
        #expect(preview.frameCount == 1)
        #expect(preview.frameRate == 25)
        #expect(preview.frameSize == CGSize(width: 640, height: 360))
    }

    @Test func givesAFrameWithItsPicture() async throws {
        let preview = BurnInPreview(video: FakeFrameSource([PretendFrames.blank(), shot("A001.mov", "T01.wav")]), reader: FakeTextReader([]))

        let frame = try #require(try await preview.frame(at: 1))
        #expect(frame.index == 1)
        #expect(frame.picture.width == 640 && frame.picture.height == 360)
        // The picture is the frame asked for: the pretend text's outline starts at 20, 18
        let pixels = try #require(frame.picture.dataProvider?.data as Data?)
        #expect(pixels[18 * frame.picture.bytesPerRow + 20] == PretendFrames.textLevel)
        #expect(pixels[10 * frame.picture.bytesPerRow + 20] == 0)
    }

    @Test func aFrameThatIsNotThereIsNil() async throws {
        let preview = BurnInPreview(video: FakeFrameSource([PretendFrames.blank()]), reader: FakeTextReader([]))
        #expect(try await preview.frame(at: 5) == nil)
    }

    @Test func readsTheNamesInEachBoxInTheOrderOfTheBoxes() async throws {
        let preview = BurnInPreview(video: FakeFrameSource([shot("A001.mov", "T01.wav")]), reader: FakeTextReader(["A001.mov", "T01.wav"]))
        let frame = try #require(try await preview.frame(at: 0))
        let empty = Box(x: 0.1, y: 0.4, width: 0.5, height: 0.1)

        #expect(try await preview.names(in: frame, boxes: [Self.bottom, empty, Self.top]) == [["T01.wav"], [], ["A001.mov"]])
    }

    @Test func readingStopsBetweenBoxesWhenItIsNoLongerWanted() async throws {
        let reader = FakeTextReader(["A001.mov", "T01.wav"])
        let preview = BurnInPreview(video: FakeFrameSource([shot("A001.mov", "T01.wav")]), reader: reader)
        let frame = try #require(try await preview.frame(at: 0))

        let task = Task { try await preview.names(in: frame, boxes: [Self.top, Self.bottom]) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(reader.readCalls == 0)
    }

    @Test func findsTheBoxesThatHoldNames() async throws {
        let frames = ["A001.mov", "A002.mov", "A003.mov"].flatMap { name in Array(repeating: shot(name, "T\(name)"), count: 10) }
        let names = ["A001.mov", "A002.mov", "A003.mov"].flatMap { [$0, "T\($0)"] }
        let preview = BurnInPreview(video: FakeFrameSource(frames), reader: FakeTextReader(names))
        let steps = OSAllocatedUnfairLock(initialState: [VideoScan.Step]())

        let found = try await preview.findBoxes { step in steps.withLock { $0.append(step) } }

        #expect(found.boxes.count == 2)
        #expect(found.leftOut == 0)
        let seen = steps.withLock { $0 }
        #expect(seen.first == .preparingTextRecognition)
        #expect(seen.dropFirst().first == .findingBoxes(done: 0, of: FieldDetector.sampleCount))
        #expect(seen.last == .findingBoxes(done: FieldDetector.sampleCount, of: FieldDetector.sampleCount))
    }

    /// As `test_auto_detect_reports_the_name_fields_it_left_out` in `tests/test_burnin_gui.py`.
    @Test func saysHowManyNameFieldsWereLeftOut() async throws {
        let (frames, names) = PretendFrames.thirteenNameFields()
        let preview = BurnInPreview(video: FakeFrameSource(frames), reader: FakeTextReader(names))

        let found = try await preview.findBoxes()
        #expect(found.boxes.count == 12)
        #expect(found.leftOut == 1)
    }
}
