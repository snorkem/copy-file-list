import CopyFileListKit
import Foundation

/// Stands in for a video, serving frames held in memory, after the `FakeReader` of `tests/burnin_helpers.py`.
final class FakeFrameSource: FrameSource, @unchecked Sendable {
    let frames: [FrameImage]
    let frameRate: Double

    /// How many frames `forEachFrame` has handed out, over every call.
    private(set) var framesServed = 0

    init(_ frames: [FrameImage], frameRate: Double = 24) {
        self.frames = frames
        self.frameRate = frameRate
    }

    var frameCount: Int { frames.count }
    var width: Int { frames.first?.width ?? 0 }
    var height: Int { frames.first?.height ?? 0 }

    func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
        for (index, frame) in frames.enumerated() {
            framesServed += 1
            if try !body(index, frame) { return }
        }
    }

    func frame(at index: Int) throws -> FrameImage? {
        frames.indices.contains(index) ? frames[index] : nil
    }
}
