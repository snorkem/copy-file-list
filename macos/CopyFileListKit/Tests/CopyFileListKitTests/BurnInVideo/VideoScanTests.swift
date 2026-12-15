import Foundation
import os
import Testing
@testable import CopyFileListKit

/// The real-reading scenarios of `tests/test_burnin_ocr.py`, with the video decoded by macOS and
/// the text read by Apple's recogniser.
///
/// Names are compared with look-alike characters folded, as a burn-in run matches them: the
/// recogniser takes a zero for the letter O more readily than the Python engine does.
@Suite("Scanning a real video for its burned-in names")
struct VideoScanTests {
    static let shots = [("A001_C002_2209AB.mov", "230915_T01.WAV"),
                        ("GX014234.MP4", "DRUMS_Tr12.wav"),
                        ("Scene12_Take03_CamA.R3D", "MIX_FINAL_v03.wav")]
    static let allNames = shots.flatMap { [$0.0, $0.1] }
    static let size = (width: 1280, height: 720)

    /// Boxes around where the clip helper draws the two names.
    static let topBox = Box.fromPixels(left: 20, top: 20, right: 700, bottom: 110, frameWidth: size.width, frameHeight: size.height)
    static let bottomBox = Box.fromPixels(left: 20, top: 610, right: 700, bottom: 700, frameWidth: size.width, frameHeight: size.height)

    let tree: TempTree

    init() throws {
        tree = try TempTree()
    }

    /// A clip of three shots of twelve frames, each with a name at the top and another at the bottom.
    private func clip(_ name: String = "reference.mp4", backing: Double = 1.0) async throws -> URL {
        let url = tree.url(name)
        try await ClipWriter.write(to: url, shots: Self.shots, backing: backing, width: Self.size.width, height: Self.size.height)
        return url
    }

    private func folded(_ names: [String]) -> [String] {
        names.map(LookAlike.key).sorted()
    }

    /// The Python tool's own burn-in test video. Git leaves it out, so it is only there on a
    /// machine where it has been generated.
    static let pythonTestVideo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tests/burnin_test_video.mp4")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: pythonTestVideo.path)))
    func readsTheSameNamesAsThePythonToolFromItsTestVideo() async throws {
        // What the Python tool (3.5) reads from this video when it finds the boxes itself,
        // recorded on 2026-12-15
        let python = ["230915_T01.WAV", "230915_T02.WAV", "A001_C002_2209AB.mov", "B002_C014_take3.mov", "DRUMS_Tr12.wav",
                      "GX014234.MP4", "Interview Cam B.MP4", "MIX_FINAL_v03.wav", "MVI_001L_S5B8.MXF", "Scene12_Take03_CamA.R3D"]

        let result = try await VideoScan.run(Self.pythonTestVideo, boxes: [])

        #expect(folded(result.names) == folded(python))
        #expect(result.boxes.count == 2)
    }

    @Test func readsTheNamesInTheGivenBoxes() async throws {
        let result = try await VideoScan.run(try await clip(), boxes: [Self.topBox, Self.bottomBox])

        #expect(folded(result.names) == folded(Self.allNames))
        #expect(result.frameCount == 36)
        #expect(abs(result.frameRate - 24) < 0.01)
        #expect(result.boxes == [Self.topBox, Self.bottomBox])
        #expect(result.autoDetected.isEmpty)

        // Each top name is first read on the first frame of its shot
        let everyReading = result.accepted + result.merged.map(\.sighting)
        let firstFrames = Self.shots.map { shot in
            everyReading.filter { $0.boxIndex == 1 && LookAlike.key($0.name) == LookAlike.key(shot.0) }.map(\.firstFrame).min()
        }
        #expect(firstFrames == [0, 12, 24])
        // Far fewer reads than frames: the text is only read when it may have changed
        #expect(result.readCount < 54, "\(result.readCount) reads")
    }

    @Test func aHalfOpaqueBackingReadsTheSameNames() async throws {
        let result = try await VideoScan.run(try await clip("half.mp4", backing: 0.5), boxes: [Self.topBox])

        #expect(folded(result.names) == folded(Self.shots.map(\.0)))
    }

    @Test func aProResVideoReadsTheSameNames() async throws {
        // Its frames reach the text reader in a ten-bit layout, not the eight-bit one of H.264
        let url = tree.url("reference.mov")
        try await ClipWriter.write(to: url, shots: Self.shots, width: Self.size.width, height: Self.size.height, proRes: true)

        let result = try await VideoScan.run(url, boxes: [Self.topBox, Self.bottomBox])

        #expect(folded(result.names) == folded(Self.allNames))
        #expect(result.frameCount == 36)
    }

    @Test func findsTheNameBoxesAndNotTheTimecode() async throws {
        let fields = try await BurnInPreview.open(try await clip()).findBoxes(sampleCount: 9).fields

        #expect(fields.count == 2)
        guard fields.count == 2 else { return }
        let top = fields[0].box.pixelRect(frameWidth: Self.size.width, frameHeight: Self.size.height)
        let bottom = fields[1].box.pixelRect(frameWidth: Self.size.width, frameHeight: Self.size.height)
        // Each box holds the start of its name, and neither reaches the timecode at the top right
        #expect(top.left <= 40 && top.top <= 45 && top.bottom >= 75, "\(top)")
        #expect(bottom.left <= 40 && bottom.top <= 635 && bottom.bottom >= 665, "\(bottom)")
        #expect(top.right < 980 && bottom.right < 980)
        #expect(fields.allSatisfy { $0.kind == .name })
    }

    @Test func aFrameOfARealVideoIsShownInColourAndItsNamesCanBeRead() async throws {
        let preview = try await BurnInPreview.open(try await clip())
        #expect(preview.frameSize == CGSize(width: Self.size.width, height: Self.size.height))

        let frame = try #require(try await preview.frame(at: preview.frameCount / 2))
        #expect(frame.picture.width == Self.size.width && frame.picture.height == Self.size.height)
        #expect(frame.picture.colorSpace?.model == .rgb)

        let names = try await preview.names(in: frame, boxes: [Self.topBox, Self.bottomBox])
        #expect(names.map(folded) == [folded([Self.shots[1].0]), folded([Self.shots[1].1])], "\(names)")
    }

    @Test func withNoBoxesGivenItFindsThemAndReadsTheSameNames() async throws {
        let result = try await VideoScan.run(try await clip(), boxes: [])

        #expect(folded(result.names) == folded(Self.allNames))
        #expect(result.boxes.count == 2)
        #expect(result.autoDetected.count == 2)
        #expect(result.fieldsLeftOut == 0)
    }

    @Test func saysWhatItIsDoingInOrder() async throws {
        let steps = OSAllocatedUnfairLock(initialState: [VideoScan.Step]())

        _ = try await VideoScan.run(try await clip(), boxes: []) { step in steps.withLock { $0.append(step) } }

        let seen = steps.withLock { $0 }
        #expect(seen.first == .preparingTextRecognition)
        // Twenty frames are looked at for boxes, then every frame is scanned. The search says it
        // has started before its first frame is read, so the wait for that frame has a name.
        let finding = seen.compactMap { step -> Int? in if case .findingBoxes(let done, 20) = step { done } else { nil } }
        #expect(finding == Array(0...20))
        let scanning = seen.compactMap { step -> [Int]? in if case .scanning(let frame, let total) = step { [frame, total] } else { nil } }
        #expect(scanning.first == [1, 36])
        #expect(scanning.last == [36, 36])
        // Nothing is found before the recogniser is ready, and nothing is scanned before the boxes are found
        let firstFinding = try #require(seen.firstIndex { if case .findingBoxes = $0 { true } else { false } })
        let firstScanning = try #require(seen.firstIndex { if case .scanning = $0 { true } else { false } })
        #expect(firstFinding == 1 && firstScanning == 22)
    }

    @Test func withBoxesGivenTheScanSaysItHasStartedBeforeItsFirstFrame() async throws {
        let steps = OSAllocatedUnfairLock(initialState: [VideoScan.Step]())

        _ = try await VideoScan.run(try await clip(), boxes: [Self.topBox]) { step in steps.withLock { $0.append(step) } }

        let seen = steps.withLock { $0 }
        #expect(Array(seen.prefix(3)) == [.preparingTextRecognition, .scanning(frame: 0, of: 36), .scanning(frame: 1, of: 36)])
        #expect(!seen.contains { if case .findingBoxes = $0 { true } else { false } })
    }

    /// A reader that notes the order it is called in, and passes each call on to the real one.
    private final class WatchedReader: TextReader, @unchecked Sendable {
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

    @Test func theReaderIsMadeReadyOnceBeforeAnythingIsRead() async throws {
        let reader = WatchedReader()

        _ = try await VideoScan.run(try await clip(), boxes: [], reader: reader)

        let calls = reader.calls.withLock { $0 }
        #expect(calls.first == "prepare")
        #expect(calls.filter { $0 == "prepare" }.count == 1)
        #expect(calls.filter { $0 == "findText" }.count == 20)
        #expect(calls.contains("readLine"))
    }

    @Test func stopsWhenTheTaskIsCancelled() async throws {
        let url = try await clip()
        let reached = AsyncStream<Void>.makeStream()
        let task = Task {
            try await VideoScan.run(url, boxes: [Self.topBox]) { step in
                if case .scanning(let frame, _) = step, frame >= 1 { reached.continuation.yield() }
            }
        }
        for await _ in reached.stream { break }

        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func aVideoWithNoNamesInItSaysSo() async throws {
        // Only the running timecode is on screen
        let url = tree.url("bare.mp4")
        try await ClipWriter.write(to: url, shots: [("", ""), ("", "")], width: Self.size.width, height: Self.size.height)

        let error = await #expect(throws: BurnInScanError.self) { _ = try await VideoScan.run(url, boxes: []) }

        #expect(error == .noNamesFound(videoPath: url.path))
        #expect(error?.errorDescription
                == "No burn-in names were found in: \(url.path)\nSet the burn-in boxes by hand to say where the names are.")
    }

    @Test func aFileThatIsNotAVideoSaysSo() async throws {
        let notVideo = try tree.file("notes.mov", "not pictures")

        let error = await #expect(throws: VideoError.self) { _ = try await VideoScan.run(notVideo, boxes: [Self.topBox]) }

        #expect(error?.errorDescription?.hasPrefix("Could not open video file: \(notVideo.path)\n") == true)
    }

    @Test func tooManyBoxesAreRefusedBeforeTheVideoIsRead() async throws {
        let boxes = (0..<13).map { Box(x: 0.01 * Double($0), y: 0.1, width: 0.2, height: 0.1) }

        await #expect(throws: BoxError.tooMany(count: 13)) { _ = try await VideoScan.run(try await clip(), boxes: boxes) }
    }
}
