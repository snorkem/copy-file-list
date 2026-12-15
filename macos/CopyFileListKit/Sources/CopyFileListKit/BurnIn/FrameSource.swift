import Foundation

/// What a burn-in scan needs from a video. It mirrors the Python tool's `VideoReader`.
public protocol FrameSource {
    /// Frames a second, or 0 when the video does not say.
    var frameRate: Double { get }

    /// The number of frames the video says it holds, or 0 when it does not say.
    var frameCount: Int { get }

    /// The width of a frame in pixels.
    var width: Int { get }

    /// The height of a frame in pixels.
    var height: Int { get }

    /// Calls `body` with every frame in order, from the start of the video. `body` returns false to stop early.
    ///
    /// An error thrown by `body` ends the reading and is thrown on to the caller.
    func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws

    /// Calls `body` with up to `count` frames spread evenly through the video, in order. `body`
    /// returns false to stop early.
    ///
    /// Each frame is fetched only when the one before it has been dealt with: a frame of a large
    /// video takes tens of megabytes, and reading one for text takes long enough to want to stop
    /// in between. An error thrown by `body` ends the sampling and is thrown on to the caller.
    ///
    /// There is a ready-made version that follows the Python tool, built on the other calls.
    func forEachSample(_ count: Int, _ body: (Int, FrameImage) throws -> Bool) throws

    /// The frame at an index, or `nil` if it cannot be read.
    func frame(at index: Int) throws -> FrameImage?
}

extension FrameSource {
    /// Picks the frames the Python tool samples: the middle frame of each of `count` equal
    /// stretches of the video. A frame that cannot be read is left out.
    ///
    /// A video that does not say how long it is gives its first `count` frames instead.
    public func forEachSample(_ count: Int, _ body: (Int, FrameImage) throws -> Bool) throws {
        guard frameCount > 0 else {
            try forEachFrame { index, image in
                guard index < count else { return false }
                return try body(index, image)
            }
            return
        }

        let count = min(count, frameCount)
        for sample in 0..<max(0, count) {
            let index = Int((Double(sample) + 0.5) * Double(frameCount) / Double(count))
            // Emptying the pool after each frame keeps what macOS made while reading its text from
            // piling up until the last one
            let goOn = try autoreleasepool { try frame(at: index).map { try body(index, $0) } ?? true }
            if !goOn { return }
        }
    }

    /// The frames `forEachSample` gives, all at once. This keeps every one of them in memory
    /// together, so it is for small videos and tests.
    public func sampleFrames(_ count: Int) throws -> [(index: Int, image: FrameImage)] {
        var samples: [(index: Int, image: FrameImage)] = []
        try forEachSample(count) { index, image in
            samples.append((index, image))
            return true
        }
        return samples
    }
}
