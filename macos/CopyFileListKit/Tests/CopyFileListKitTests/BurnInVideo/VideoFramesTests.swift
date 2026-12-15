import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import CopyFileListKit

@Suite("Reading the frames of a video file")
struct VideoFramesTests {
    let tree: TempTree
    static let shots = [("A001_C002.mov", "230915_T01.WAV"), ("GX014234.MP4", "DRUMS.wav")]

    init() throws {
        tree = try TempTree()
    }

    /// A 12-frame clip, 640 by 360, in which every frame differs from the one before.
    private func clip(_ name: String = "clip.mp4", fps: Int = 24, frameTimes: [Double]? = nil) async throws -> URL {
        let url = tree.url(name)
        try await ClipWriter.write(to: url, shots: Self.shots, framesPerShot: 6, width: 640, height: 360, fps: fps,
                                   frameTimes: frameTimes)
        return url
    }

    /// A sound file of silence: 16-bit, one channel, 8,000 samples a second.
    private static func silentWAV(samples: Int) -> Data {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let size = UInt32(samples * 2)
        var data = Data("RIFF".utf8) + bytes(36 + size) + Data("WAVEfmt ".utf8)
        data += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16000))
        data += bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(size)
        return data + Data(count: samples * 2)
    }

    /// The brightness of every frame, read from the start.
    private func allFrames(of video: VideoFrames) async throws -> [[UInt8]] {
        try await onOwnThread { _ in
            var frames: [[UInt8]] = []
            try video.forEachFrame { _, image in
                frames.append(image.luma)
                return true
            }
            return frames
        }
    }

    /// The numbers of the frames a reading gives, until `goOn` says to stop.
    private func indexes(of video: VideoFrames,
                         goOn: @escaping @Sendable (Int) throws -> Bool = { _ in true }) async throws -> [Int] {
        try await onOwnThread { _ in
            var seen: [Int] = []
            try video.forEachFrame { index, _ in
                seen.append(index)
                return try goOn(index)
            }
            return seen
        }
    }

    /// The brightness of one frame asked for by number, or `nil` when the video gives none.
    private func frame(_ index: Int, of video: VideoFrames) async throws -> [UInt8]? {
        try await onOwnThread { _ in try video.frame(at: index)?.luma }
    }

    /// The average difference between two pictures of one size, per pixel.
    private func difference(_ first: [UInt8], _ second: [UInt8]) -> Double {
        guard first.count == second.count, !first.isEmpty else { return .infinity }
        var total = 0
        for index in first.indices { total += abs(Int(first[index]) - Int(second[index])) }
        return Double(total) / Double(first.count)
    }

    /// A turn of a frame's brightness: what is at `from(column, row)` goes to each place.
    private func turned(_ luma: [UInt8], width: Int, to newWidth: Int, _ from: (Int, Int) -> (Int, Int)) -> [UInt8] {
        luma.indices.map { index in
            let (column, row) = from(index % newWidth, index / newWidth)
            return luma[row * width + column]
        }
    }

    @Test(arguments: [90, 180, 270])
    func aVideoThatIsShownTurnedIsReadTheWayItIsShown(degrees: Int) async throws {
        // As a phone held upright records: the picture lies on its side in the file
        let upright = try await clip("upright.mp4")
        let url = tree.url("turned.mp4")
        try await ClipWriter.write(to: url, shots: Self.shots, framesPerShot: 6, width: 640, height: 360,
                                   transform: CGAffineTransform(rotationAngle: Double(degrees) * .pi / 180))
        let video = try await VideoFrames.open(url)
        let stored = try #require(try await frame(3, of: try await VideoFrames.open(upright)))

        let isOnItsSide = degrees != 180
        #expect(video.width == (isOnItsSide ? 360 : 640))
        #expect(video.height == (isOnItsSide ? 640 : 360))
        let expected = switch degrees {
        case 90: turned(stored, width: 640, to: 360) { column, row in (row, 359 - column) }
        case 180: turned(stored, width: 640, to: 640) { column, row in (639 - column, 359 - row) }
        default: turned(stored, width: 640, to: 360) { column, row in (639 - row, column) }
        }
        #expect(difference(try #require(try await frame(3, of: video)), expected) < 3)
        #expect(difference(try await allFrames(of: video)[3], expected) < 3)
    }

    @Test func saysWhatTheVideoHolds() async throws {
        let video = try await VideoFrames.open(try await clip())

        #expect(video.width == 640)
        #expect(video.height == 360)
        #expect(abs(video.frameRate - 24) < 0.01)
        #expect(video.frameCount == 12)
    }

    @Test func givesEveryFrameInOrderFromTheStart() async throws {
        let video = try await VideoFrames.open(try await clip())

        struct Seen: Sendable, Equatable {
            var index: Int, width: Int, height: Int, hasSource: Bool, sourceRect: PixelRect, bytes: Int
        }
        let seen = try await onOwnThread { _ in
            var seen: [Seen] = []
            try video.forEachFrame { index, image in
                seen.append(Seen(index: index, width: image.width, height: image.height, hasSource: image.source != nil,
                                 sourceRect: image.sourceRect, bytes: image.luma.count))
                return true
            }
            return seen
        }

        let whole = PixelRect(left: 0, top: 0, right: 640, bottom: 360)
        #expect(seen == (0..<12).map {
            Seen(index: $0, width: 640, height: 360, hasSource: true, sourceRect: whole, bytes: 640 * 360)
        })
    }

    @Test func brightnessIsTheLargestOfRedGreenAndBlue() async throws {
        let video = try await VideoFrames.open(try await clip())
        let frames = try await allFrames(of: video)
        let layout = ClipWriter.layout(width: 640, height: 360)

        for index in [0, 5, 11] {
            let drawn = try ClipWriter.frame(top: Self.shots[index / 6].0, bottom: Self.shots[index / 6].1, index: index,
                                             backing: 1.0, width: 640, height: 360, fps: 24)
            func luma(_ x: Int, _ y: Int) -> Int { Int(frames[index][y * 640 + x]) }

            // In the picture, away from the text. The picture is strongly coloured, so the largest
            // colour value is far from the grey a television-style brightness would give.
            for x in stride(from: 20, to: 620, by: 40) {
                let pixel = drawn.pixel(x: x, y: 180)
                let largest = Int(max(pixel.red, pixel.green, pixel.blue))
                #expect(abs(luma(x, 180) - largest) <= 24, "frame \(index), x \(x): \(luma(x, 180)) for \(pixel)")
            }
            // Inside the backing box beside the top name: black
            #expect(luma(Int(layout.top.x) - 6, Int(layout.top.y) + 10) < 30)
            // The top name itself has white in it
            let textRow = (Int(layout.top.x)..<Int(layout.top.x) + 200).map { luma($0, Int(layout.top.y) + 18) }
            #expect((textRow.max() ?? 0) > 215)
        }
    }

    @Test func framesArriveAsTheDecoderMakesThem() async throws {
        // Asking for red, green and blue instead makes macOS convert every frame, which was
        // measured to take three times as long as decoding it
        let video = try await VideoFrames.open(try await clip())

        #expect(video.layout == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    }

    @Test(arguments: [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC])
    func theCommonCompressedKindsAreTakenInTheirOwnEightBitLayout(codec: CMVideoCodecType) {
        #expect(VideoFrames.layout(forCodec: codec) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    }

    @Test(arguments: [
        kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422,
        kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ,
    ])
    func everyProResKindIsTakenInItsOwnTenBitLayout(codec: CMVideoCodecType) {
        #expect(VideoFrames.layout(forCodec: codec) == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
    }

    @Test(arguments: [
        kCMVideoCodecType_MPEG4Video, kCMVideoCodecType_JPEG, kCMVideoCodecType_DVCPROHD1080p30, kCMVideoCodecType_MPEG2Video,
        CMVideoCodecType(0x4156_646E),   // "AVdn": Avid DNxHD and DNxHR
    ] as [CMVideoCodecType?] + [nil])
    func anyOtherKindIsAskedForInRedGreenAndBlue(codec: CMVideoCodecType?) {
        // Their decoders were measured to be no faster in another layout (DNxHR: 630 frames a
        // second either way), so they keep the layout the comparison with Python was made in
        #expect(VideoFrames.layout(forCodec: codec) == kCVPixelFormatType_32BGRA)
    }

    /// Lets a value that is only used on one thread at a time be handed to that thread.
    private struct Handed<Value>: @unchecked Sendable {
        let value: Value
    }

    @Test func aFrameReadForTextIsTheSamePictureAsOneDecodedStraightToRedGreenAndBlue() async throws {
        // Converting only the frames that are read must not change what the text reader sees
        let url = try await clip()
        let video = try await VideoFrames.open(url)
        let asset = AVURLAsset(url: url)
        let track = Handed(value: try #require(try await asset.loadTracks(withMediaType: .video).first))

        let (layout, largest) = try await onOwnThread { _ -> (OSType?, Int) in
            guard let picture = try video.frame(at: 4)?.source else { return (nil, 0) }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track.value, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            reader.add(output)
            reader.startReading()
            var straight: CVPixelBuffer?
            for _ in 0...4 { straight = output.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) }
            guard let expected = straight else { return (nil, 0) }

            CVPixelBufferLockBaseAddress(picture, .readOnly)
            CVPixelBufferLockBaseAddress(expected, .readOnly)
            defer {
                CVPixelBufferUnlockBaseAddress(picture, .readOnly)
                CVPixelBufferUnlockBaseAddress(expected, .readOnly)
            }
            var largest = 0
            for y in 0..<360 {
                let a = CVPixelBufferGetBaseAddress(picture)!.advanced(by: y * CVPixelBufferGetBytesPerRow(picture)).assumingMemoryBound(to: UInt8.self)
                let b = CVPixelBufferGetBaseAddress(expected)!.advanced(by: y * CVPixelBufferGetBytesPerRow(expected)).assumingMemoryBound(to: UInt8.self)
                for x in 0..<(640 * 4) where x % 4 != 3 { largest = max(largest, abs(Int(a[x]) - Int(b[x]))) }
            }
            return (CVPixelBufferGetPixelFormatType(picture), largest)
        }

        #expect(layout == kCVPixelFormatType_32BGRA)
        #expect(largest <= 2, "the largest difference in a colour value is \(largest)")
    }

    private func proResClip() async throws -> URL {
        let url = tree.url("clip.mov")
        try await ClipWriter.write(to: url, shots: Self.shots, framesPerShot: 6, width: 640, height: 360, proRes: true)
        return url
    }

    @Test func aProResVideoIsReadInItsOwnTenBitLayout() async throws {
        let video = try await VideoFrames.open(try await proResClip())

        #expect(video.frameCount == 12)
        #expect(video.width == 640 && video.height == 360)
        #expect(video.layout == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)

        // The brightness is that of the picture that was drawn
        let frames = try await allFrames(of: video)
        #expect(frames.count == 12)
        for index in [0, 7] {
            let drawn = try ClipWriter.frame(top: Self.shots[index / 6].0, bottom: Self.shots[index / 6].1, index: index,
                                             backing: 1.0, width: 640, height: 360, fps: 24)
            for x in stride(from: 20, to: 620, by: 40) {
                let pixel = drawn.pixel(x: x, y: 180)
                let largest = Int(max(pixel.red, pixel.green, pixel.blue))
                let read = Int(frames[index][180 * 640 + x])
                #expect(abs(read - largest) <= 24, "frame \(index), x \(x): \(read) for \(pixel)")
            }
        }
        #expect(try await frame(7, of: video) == frames[7])
    }

    // MARK: Formats from Apple's Pro Video Formats

    /// Avid's DNxHD and DNxHR video and MXF files are read by parts of macOS that come with
    /// Apple's Pro Video Formats, which is installed apart from macOS.
    static let hasProVideoFormats = FileManager.default.fileExists(atPath: "/Library/Video/Professional Video Workflow Plug-Ins/DNXDecoder.bundle")
        && FileManager.default.fileExists(atPath: "/Library/Video/Professional Video Workflow Plug-Ins/AppleMXFImport.bundle")

    /// A three-frame DNxHR clip, 320 by 180, kept with the tests because macOS cannot write one.
    private static func fixture(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    @Test(.enabled(if: hasProVideoFormats), arguments: ["dnxhr.mov", "dnxhr.mxf"])
    func anAvidDNxVideoIsRead(name: String) async throws {
        let video = try await VideoFrames.open(try Self.fixture(name))

        #expect(video.width == 320 && video.height == 180)
        #expect(video.frameCount == 3)
        #expect(video.layout == kCVPixelFormatType_32BGRA)
        #expect(abs(video.frameRate - 24) < 0.01)
        let frames = try await allFrames(of: video)
        #expect(frames.count == 3)
        // A picture, not an empty frame: it has the black of the backing box and the bright bands
        #expect((frames[0].min() ?? 255) < 30 && (frames[0].max() ?? 0) > 150)
        #expect(try await frame(2, of: video) == frames[2])
    }

    @Test func aPartOfAFrameHasTheBrightnessOfThatPartOfTheWholeFrame() async throws {
        let video = try await VideoFrames.open(try await clip())
        let part = PixelRect(left: 30, top: 20, right: 330, bottom: 90)
        let innerPart = PixelRect(left: 10, top: 5, right: 60, bottom: 25)
        let (whole, cut, inner) = try await onOwnThread { _ in
            var result: (whole: [UInt8], cut: FrameImage, inner: FrameImage)?
            try video.forEachFrame { index, image in
                guard index == 3 else { return true }
                // Cut first, so the part's brightness is worked out on its own
                let cut = image.cropped(to: part)
                let inner = cut.cropped(to: innerPart)
                _ = (cut.luma, inner.luma)
                result = (image.luma, cut, inner)
                return false
            }
            return try #require(result)
        }

        #expect(cut.width == 300 && cut.height == 70)
        #expect(cut.sourceRect == part)
        var expected: [UInt8] = []
        for row in part.top..<part.bottom { expected.append(contentsOf: whole[(row * 640 + part.left)..<(row * 640 + part.right)]) }
        #expect(cut.luma == expected)
        // And a part of the part
        #expect(inner.sourceRect == PixelRect(left: 40, top: 25, right: 90, bottom: 45))
        #expect(inner.luma.count == 50 * 20)
        var expectedInner: [UInt8] = []
        for row in 25..<45 { expectedInner.append(contentsOf: whole[(row * 640 + 40)..<(row * 640 + 90)]) }
        #expect(inner.luma == expectedInner)
    }

    @Test func stopsWhenToldTo() async throws {
        let video = try await VideoFrames.open(try await clip())

        let seen = try await indexes(of: video) { $0 < 3 }

        #expect(seen == [0, 1, 2, 3])
    }

    @Test func anErrorWhileLookingAtAFrameEndsTheReading() async throws {
        struct Stop: Error {}
        let video = try await VideoFrames.open(try await clip())

        await #expect(throws: Stop.self) {
            try await indexes(of: video) { index in
                if index == 1 { throw Stop() }
                return true
            }
        }
        // And the video can still be read afterwards
        #expect(try await indexes(of: video).count == 12)
    }

    @Test func canBeReadAgainFromTheStart() async throws {
        let video = try await VideoFrames.open(try await clip())

        let first = try await allFrames(of: video)
        let second = try await allFrames(of: video)

        #expect(first.count == 12)
        #expect(first == second)
    }

    @Test(arguments: [24, 25, 30])
    func readsOneFrameByItsNumber(fps: Int) async throws {
        let video = try await VideoFrames.open(try await clip(fps: fps))
        let frames = try await allFrames(of: video)

        for index in 0..<12 {
            let luma = try #require(try await frame(index, of: video), "frame \(index)")
            #expect(luma == frames[index], "frame \(index) at \(fps) frames a second")
        }
        // The frames really do differ, so the check above means something
        #expect(difference(frames[4], frames[5]) > 1)
    }

    @Test func aFrameNumberPastTheEndGivesNothingAndOneBeforeTheStartGivesTheFirst() async throws {
        let video = try await VideoFrames.open(try await clip())
        let frames = try await allFrames(of: video)

        #expect(try await frame(12, of: video) == nil)
        #expect(try await frame(500, of: video) == nil)
        #expect(try await frame(-3, of: video) == frames[0])
    }

    @Test func samplesAreSpreadEvenlyThroughTheVideo() async throws {
        let video = try await VideoFrames.open(try await clip())
        let frames = try await allFrames(of: video)

        let samples = try await onOwnThread { _ in try video.sampleFrames(4).map { (index: $0.index, luma: $0.image.luma) } }

        #expect(samples.map(\.index) == [1, 4, 7, 10])
        for sample in samples { #expect(sample.luma == frames[sample.index]) }
    }

    @Test func aVideoWithUnevenFrameTimesStillGivesEveryFrameOnce() async throws {
        // Twelve frames in one second, bunched up and spread out
        let times = [0.0, 0.02, 0.05, 0.2, 0.22, 0.4, 0.45, 0.5, 0.7, 0.72, 0.9, 0.95]
        let video = try await VideoFrames.open(try await clip("uneven.mp4", frameTimes: times))

        #expect(try await indexes(of: video) == Array(0..<12))
        #expect(video.frameRate > 0)
        // The count is worked out from the length and the average rate, so it can be a frame out
        #expect(abs(video.frameCount - 12) <= 1, "\(video.frameCount) frames at \(video.frameRate) a second")
        // Sampling by number still lands inside the video
        #expect(try await onOwnThread { _ in try video.sampleFrames(4).count } == 4)
    }

    @Test(.timeLimit(.minutes(1)))
    func manyVideosCanBeReadAtTheSameTime() async throws {
        // More at once than there are processor cores. Reading straight from a task, without a
        // thread of its own, never finishes here.
        let url = try await clip()
        let counts = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<(ProcessInfo.processInfo.activeProcessorCount * 2 + 4) {
                group.addTask {
                    let video = try await VideoFrames.open(url)
                    return try await onOwnThread { _ in
                        var count = 0
                        try video.forEachFrame { _, image in
                            count += image.cropped(to: PixelRect(left: 0, top: 0, right: 8, bottom: 8)).luma.isEmpty ? 0 : 1
                            return true
                        }
                        return count
                    }
                }
            }
            return try await group.reduce(into: [Int]()) { $0.append($1) }
        }

        #expect(counts.allSatisfy { $0 == 12 })
    }

    @Test func stoppingTheTaskIsPassedOnToTheWork() async throws {
        let started = AsyncStream<Void>.makeStream()
        let task = Task {
            try await onOwnThread { isCancelled in
                started.continuation.yield()
                while !isCancelled() { Thread.sleep(forTimeInterval: 0.002) }
                return "stopped"
            }
        }
        for await _ in started.stream { break }

        task.cancel()

        #expect(try await task.value == "stopped")
    }

    @Test func aFileThatIsNotAVideoSaysSo() async throws {
        let notVideo = try tree.file("notes.mp4", "these are not pictures")

        let error = await #expect(throws: VideoError.self) { try await VideoFrames.open(notVideo) }

        #expect(error?.errorDescription?.hasPrefix("Could not open video file: \(notVideo.path)\n") == true)
        // It ends by saying what can be read, and what the Avid formats need
        #expect(error?.errorDescription?.hasSuffix(
            "The app reads the video formats macOS supports, such as MOV and MP4 files with H.264, HEVC or ProRes video. "
                + "Avid DNxHD and DNxHR video and MXF files also need Apple's Pro Video Formats to be installed. "
                + "Convert other kinds to MOV or MP4 first.") == true)
    }

    @Test func aVideoThatIsNotThereSaysSo() async throws {
        let missing = tree.url("gone.mov")

        let error = await #expect(throws: VideoError.self) { try await VideoFrames.open(missing) }

        #expect(error?.errorDescription?.hasPrefix("Could not open video file: \(missing.path)\n") == true)
    }

    @Test func aFileWithSoundButNoPictureSaysSo() async throws {
        let sound = try tree.file("sound.wav", data: Self.silentWAV(samples: 4000))

        let error = await #expect(throws: VideoError.self) { try await VideoFrames.open(sound) }

        #expect(error == .noPicture(path: sound.path))
        #expect(error?.errorDescription == "Could not open video file: \(sound.path)\nThe file has no picture in it.")
    }
}
