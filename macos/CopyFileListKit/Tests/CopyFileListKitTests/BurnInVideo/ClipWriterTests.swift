import AVFoundation
import Foundation
import Testing
@testable import CopyFileListKit

@Suite("The test helper that renders burn-in clips")
struct ClipWriterTests {
    let tree: TempTree

    init() throws {
        tree = try TempTree()
    }

    @Test func writesAVideoOfTheLengthSizeAndRateAskedFor() async throws {
        let clip = tree.url("clip.mp4")

        try await ClipWriter.write(to: clip, shots: [("A001_C002.mov", "230915_T01.WAV"), ("GX014234.MP4", "DRUMS.wav")],
                             framesPerShot: 6, width: 640, height: 360, fps: 24)

        let asset = AVURLAsset(url: clip)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let (size, rate) = try await track.load(.naturalSize, .nominalFrameRate)
        #expect(size == CGSize(width: 640, height: 360))
        #expect(abs(rate - 24) < 0.01)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        #expect(reader.startReading())
        var frames = 0
        while output.copyNextSampleBuffer() != nil { frames += 1 }
        #expect(frames == 12)
    }

    @Test func aClipComesOutTheSameHoweverManyAreWrittenAtOnce() async throws {
        // Tests run side by side, and a test that reads text needs the text to be as sharp every
        // time. Frames that are not evenly spaced show a second difference: the frame rate the
        // file reports.
        let folder = tree.root
        let times = [0.0, 0.02, 0.05, 0.2, 0.22, 0.4, 0.45, 0.5, 0.7, 0.72, 0.9, 0.95]

        let written = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<24 {
                group.addTask {
                    let clip = folder.appendingPathComponent("clip\(index).mp4")
                    try await ClipWriter.write(to: clip, shots: [(top: "A001_C002.mov", bottom: "230915_T01.WAV"), (top: "GX014234.MP4", bottom: "DRUMS.wav")],
                                               framesPerShot: 6, width: 640, height: 360, frameTimes: times)
                    let track = try #require(try await AVURLAsset(url: clip).loadTracks(withMediaType: .video).first)
                    let size = try FileManager.default.attributesOfItem(atPath: clip.path)[.size] as? Int ?? 0
                    return "\(size) bytes at \(try await track.load(.nominalFrameRate)) frames a second"
                }
            }
            var all: Set<String> = []
            for try await one in group { all.insert(one) }
            return all
        }

        #expect(written.count == 1, "\(written.sorted())")
    }

    @Test func theTextIsWhiteOnItsBackingBox() throws {
        // One frame, drawn but not encoded, so exact pixel values can be checked
        let frame = try ClipWriter.frame(top: "A001_C002.mov", bottom: "230915_T01.WAV", index: 0, backing: 1.0,
                                         width: 640, height: 360, fps: 24)
        let layout = ClipWriter.layout(width: 640, height: 360)

        // Just inside the backing box, left of the text: solid black
        let inBox = frame.pixel(x: Int(layout.top.x) - 6, y: Int(layout.top.y) + 10)
        #expect(inBox.red == 0 && inBox.green == 0 && inBox.blue == 0)

        // Somewhere in the top name's row of text there is pure white
        let row = (Int(layout.top.x)..<Int(layout.top.x) + 200).map { frame.pixel(x: $0, y: Int(layout.top.y) + 18) }
        #expect(row.contains { $0.red == 255 && $0.green == 255 && $0.blue == 255 })

        // Away from all text the moving picture shows: not black, not white
        let picture = frame.pixel(x: 320, y: 180)
        #expect(picture.red >= 40 && picture.red <= 180)
    }

    @Test func aHalfOpaqueBackingLetsThePictureThrough() throws {
        let solid = try ClipWriter.frame(top: "A001", bottom: "B001", index: 0, backing: 1.0, width: 640, height: 360, fps: 24)
        let half = try ClipWriter.frame(top: "A001", bottom: "B001", index: 0, backing: 0.5, width: 640, height: 360, fps: 24)
        let layout = ClipWriter.layout(width: 640, height: 360)
        let (x, y) = (Int(layout.top.x) - 6, Int(layout.top.y) + 10)

        #expect(solid.pixel(x: x, y: y).red == 0)
        #expect(half.pixel(x: x, y: y).red > 10)
    }
}
