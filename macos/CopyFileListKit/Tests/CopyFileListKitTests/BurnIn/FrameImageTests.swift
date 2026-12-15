import CopyFileListKit
import CoreVideo
import Foundation
import Testing

@Suite struct BurnInFrameImageTests {
    /// A 6 by 4 image whose pixels count up from 0, row by row.
    private static let counting = FrameImage(width: 6, height: 4, luma: (0..<24).map(UInt8.init))

    @Test func wholeFrameSitsAtTheTopLeftOfItsSource() {
        let image = Self.counting

        #expect(image.width == 6 && image.height == 4)
        #expect(image.luma.count == 24)
        #expect(image.source == nil)
        #expect(image.sourceRect == PixelRect(left: 0, top: 0, right: 6, bottom: 4))
    }

    @Test func croppingKeepsThePixelsInsideTheRectangle() {
        let crop = Self.counting.cropped(to: PixelRect(left: 2, top: 1, right: 5, bottom: 3))

        #expect(crop.width == 3 && crop.height == 2)
        #expect(crop.luma == [8, 9, 10, 14, 15, 16])
        #expect(crop.sourceRect == PixelRect(left: 2, top: 1, right: 5, bottom: 3))
    }

    @Test func croppingACropStillSaysWhereItSitsInTheFrame() {
        let crop = Self.counting.cropped(to: PixelRect(left: 1, top: 1, right: 6, bottom: 4))
            .cropped(to: PixelRect(left: 2, top: 1, right: 4, bottom: 3))

        #expect(crop.luma == [15, 16, 21, 22])
        #expect(crop.sourceRect == PixelRect(left: 3, top: 2, right: 5, bottom: 4))
    }

    @Test func rectangleReachingOutsideTheImageIsCutAtItsEdges() {
        let crop = Self.counting.cropped(to: PixelRect(left: -3, top: 2, right: 2, bottom: 9))

        #expect(crop.width == 2 && crop.height == 2)
        #expect(crop.luma == [12, 13, 18, 19])
        #expect(crop.sourceRect == PixelRect(left: 0, top: 2, right: 2, bottom: 4))
    }

    @Test func rectangleWithNothingInsideTheImageGivesAnEmptyImage() {
        let beside = Self.counting.cropped(to: PixelRect(left: 8, top: 0, right: 12, bottom: 4))
        let backwards = Self.counting.cropped(to: PixelRect(left: 4, top: 3, right: 2, bottom: 1))

        #expect(beside.width == 0 && beside.luma.isEmpty)
        #expect(backwards.width == 0 && backwards.height == 0 && backwards.luma.isEmpty)
    }

    @Test func cropKeepsTheDecodedFrameItCameFrom() throws {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 6, 4, kCVPixelFormatType_OneComponent8, nil, &made)
        let buffer = try #require(made)
        let image = FrameImage(width: 6, height: 4, luma: [UInt8](repeating: 0, count: 24), source: buffer)

        let crop = image.cropped(to: PixelRect(left: 1, top: 1, right: 3, bottom: 2))

        #expect(image.source === buffer)
        #expect(crop.source === buffer)
        #expect(crop.sourceRect == PixelRect(left: 1, top: 1, right: 3, bottom: 2))
    }
}

@Suite struct BurnInFrameSourceTests {
    /// A video that leaves the choice of sampled frames to the engine.
    private struct PlainSource: FrameSource {
        var frameRate = 24.0
        var frameCount: Int
        var width = 2
        var height = 1
        /// How many frames can really be read, which a video file does not always report.
        var readable: Int
        var unreadable: Set<Int> = []

        /// A frame that holds its own index (as far as a byte can), so a test can tell which frame it was given.
        private func image(_ index: Int) -> FrameImage {
            let value = UInt8(truncatingIfNeeded: index)
            return FrameImage(width: 2, height: 1, luma: [value, value])
        }

        func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
            for index in 0..<readable {
                if try !body(index, image(index)) { return }
            }
        }

        func frame(at index: Int) throws -> FrameImage? {
            (0..<readable).contains(index) && !unreadable.contains(index) ? image(index) : nil
        }
    }

    @Test func samplesComeFromTheMiddleOfEachEqualStretch() throws {
        let samples = try PlainSource(frameCount: 48, readable: 48).sampleFrames(4)

        #expect(samples.map(\.index) == [6, 18, 30, 42])
        #expect(samples.map(\.image.luma) == [[6, 6], [18, 18], [30, 30], [42, 42]])
    }

    @Test func shortVideoIsSampledOnceAFrame() throws {
        let samples = try PlainSource(frameCount: 3, readable: 3).sampleFrames(20)

        #expect(samples.map(\.index) == [0, 1, 2])
    }

    @Test func videoOfUnknownLengthIsSampledFromItsFirstFrames() throws {
        // Some files do not say how many frames they hold
        let samples = try PlainSource(frameCount: 0, readable: 30).sampleFrames(5)

        #expect(samples.map(\.index) == [0, 1, 2, 3, 4])
    }

    @Test func framesThatCannotBeReadAreLeftOutOfTheSamples() throws {
        let samples = try PlainSource(frameCount: 48, readable: 48, unreadable: [18]).sampleFrames(4)

        #expect(samples.map(\.index) == [6, 30, 42])
    }

    @Test func askingForNoSamplesGivesNone() throws {
        #expect(try PlainSource(frameCount: 48, readable: 48).sampleFrames(0).isEmpty)
        #expect(try PlainSource(frameCount: 0, readable: 48).sampleFrames(0).isEmpty)
    }

    /// A video that notes each frame fetched from it, to show the order things happen in.
    private final class WatchedSource: FrameSource {
        let frameRate = 24.0
        let frameCount: Int
        let width = 2
        let height = 1
        let readable: Int
        var events: [String] = []

        init(frameCount: Int, readable: Int) {
            self.frameCount = frameCount
            self.readable = readable
        }

        func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
            for index in 0..<readable {
                events.append("fetched \(index)")
                if try !body(index, FrameImage(width: 2, height: 1, luma: [0, 0])) { return }
            }
        }

        func frame(at index: Int) throws -> FrameImage? {
            events.append("fetched \(index)")
            return (0..<readable).contains(index) ? FrameImage(width: 2, height: 1, luma: [0, 0]) : nil
        }
    }

    @Test func samplesAreHandedOverOneAtATime() throws {
        // A frame of a large video takes tens of megabytes, so one is done with before the next is fetched
        let video = WatchedSource(frameCount: 48, readable: 48)

        try video.forEachSample(4) { index, _ in
            video.events.append("used \(index)")
            return true
        }

        #expect(video.events == ["fetched 6", "used 6", "fetched 18", "used 18", "fetched 30", "used 30", "fetched 42", "used 42"])
    }

    @Test func samplingStopsWhenToldToAndFetchesNoMoreFrames() throws {
        let video = WatchedSource(frameCount: 48, readable: 48)

        try video.forEachSample(4) { index, _ in
            video.events.append("used \(index)")
            return index < 18
        }

        #expect(video.events == ["fetched 6", "used 6", "fetched 18", "used 18"])
    }

    @Test func samplingAVideoOfUnknownLengthStopsAtTheNumberAskedFor() throws {
        let video = WatchedSource(frameCount: 0, readable: 30)
        var used: [Int] = []

        try video.forEachSample(3) { index, _ in
            used.append(index)
            return true
        }

        #expect(used == [0, 1, 2])
        // The frame after the last sample has to be fetched to see that it is one too many, but no more
        #expect(video.events == ["fetched 0", "fetched 1", "fetched 2", "fetched 3"])
    }

    @Test func anErrorWhileUsingASampleEndsTheSampling() {
        struct Stop: Error {}
        let video = WatchedSource(frameCount: 48, readable: 48)

        #expect(throws: Stop.self) {
            try video.forEachSample(4) { index, _ in
                if index == 18 { throw Stop() }
                return true
            }
        }
        #expect(video.events == ["fetched 6", "fetched 18"])
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func samplesTheSameFramesAsThePythonTool() async throws {
        var cases: [[Int]] = []
        for frameCount in [1, 2, 3, 7, 19, 20, 21, 24, 39, 40, 41, 48, 100, 1001, 86400] {
            for count in [1, 2, 3, 5, 20, 33] { cases.append([frameCount, count]) }
        }
        // The pretend reader of the Python tests picks frames by the rule of the real one
        let expected: [[Int]] = try await BurnInPython.json("""
            from burnin_helpers import FakeReader

            class Frame:
                shape = (1, 2)

            answers = []
            for frame_count, count in json.load(sys.stdin):
                reader = FakeReader([Frame()] * frame_count)
                answers.append([index for index, _ in reader.sample_frames(count)])
            print(json.dumps(answers))
            """, input: cases)

        for (entry, expected) in zip(cases, expected) {
            let samples = try PlainSource(frameCount: entry[0], readable: entry[0]).sampleFrames(entry[1])
            #expect(samples.map(\.index) == expected, "\(entry[1]) samples of \(entry[0]) frames")
        }
    }
}
