import CopyFileListKit
import Foundation

/// Stands in for a video, serving frames held in memory, after the `FakeReader` of `tests/burnin_helpers.py`.
final class FakeFrameSource: FrameSource {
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

    /// Picks frames as the Python helper does, which is also how the real Python reader picks them.
    func sampleFrames(_ count: Int) throws -> [(index: Int, image: FrameImage)] {
        let count = min(count, frameCount)
        return (0..<max(0, count)).map { sample in
            let index = Int((Double(sample) + 0.5) * Double(frameCount) / Double(count))
            return (index, frames[index])
        }
    }

    func frame(at index: Int) throws -> FrameImage? {
        frames.indices.contains(index) ? frames[index] : nil
    }
}
