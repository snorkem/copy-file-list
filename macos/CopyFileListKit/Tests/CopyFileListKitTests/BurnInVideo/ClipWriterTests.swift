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

        try ClipWriter.write(to: clip, shots: [("A001_C002.mov", "230915_T01.WAV"), ("GX014234.MP4", "DRUMS.wav")],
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
