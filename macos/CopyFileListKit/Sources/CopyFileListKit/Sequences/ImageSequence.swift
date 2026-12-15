import Foundation

/// The frames of one image sequence: numbered files that sit together in a folder.
public struct ImageSequence: Sendable, Equatable {
    /// The subfolder of the destination the sequence is copied into.
    ///
    /// It is the frames' shared name without the frame number and the separators before it, or
    /// the source folder's name for frames named only by number.
    public var name: String

    /// The folder the frames are in.
    public var directory: URL

    /// Every frame of the sequence, in frame order.
    public var frames: [URL]

    /// The lowest frame number.
    public var firstFrame: Int

    /// The highest frame number.
    public var lastFrame: Int

    /// How many frame numbers between the first and the last have no file.
    public var missingFrames: Int

    public init(name: String, directory: URL, frames: [URL], firstFrame: Int, lastFrame: Int, missingFrames: Int) {
        self.name = name
        self.directory = directory
        self.frames = frames
        self.firstFrame = firstFrame
        self.lastFrame = lastFrame
        self.missingFrames = missingFrames
    }
}
