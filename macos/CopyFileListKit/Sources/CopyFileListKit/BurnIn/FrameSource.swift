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

    /// Up to `count` frames spread evenly through the video, in order.
    ///
    /// There is a ready-made version that follows the Python tool, built on the other calls.
    func sampleFrames(_ count: Int) throws -> [(index: Int, image: FrameImage)]

    /// The frame at an index, or `nil` if it cannot be read.
    func frame(at index: Int) throws -> FrameImage?
}

extension FrameSource {
    /// Picks the frames the Python tool samples: the middle frame of each of `count` equal
    /// stretches of the video. A frame that cannot be read is left out.
    ///
    /// A video that does not say how long it is gives its first `count` frames instead.
    public func sampleFrames(_ count: Int) throws -> [(index: Int, image: FrameImage)] {
        var samples: [(index: Int, image: FrameImage)] = []
        guard frameCount > 0 else {
            try forEachFrame { index, image in
                guard index < count else { return false }
                samples.append((index, image))
                return true
            }
            return samples
        }

        let count = min(count, frameCount)
        for sample in 0..<max(0, count) {
            let index = Int((Double(sample) + 0.5) * Double(frameCount) / Double(count))
            if let image = try frame(at: index) { samples.append((index, image)) }
        }
        return samples
    }
}
