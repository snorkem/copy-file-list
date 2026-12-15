import CoreGraphics
import CoreVideo
import Foundation
import VideoToolbox

/// A video opened for setting its burn-in boxes: it shows single frames, reads the boxes on them
/// and finds the boxes that hold names.
///
/// Decoding and reading wait on the system, so each call does its work on a thread of its own.
/// Cancelling the task that waits for a call stops the work at the next frame or box.
public struct BurnInPreview: Sendable {
    /// One frame of the video, to be shown and read.
    public struct Frame: Sendable {
        public let index: Int
        /// The frame as it is shown on screen.
        public let picture: CGImage
        let image: FrameImage

        public init(index: Int, picture: CGImage, image: FrameImage) {
            self.index = index
            self.picture = picture
            self.image = image
        }
    }

    /// The boxes found in a video.
    public struct Found: Sendable, Equatable {
        /// The fields that hold names, sorted top to bottom, then left to right.
        public let fields: [DetectedField]
        /// How many more fields there were than can be scanned.
        public let leftOut: Int

        public init(fields: [DetectedField], leftOut: Int = 0) {
            self.fields = fields
            self.leftOut = leftOut
        }

        public var boxes: [Box] { fields.map(\.box) }
    }

    private let video: any FrameSource & Sendable
    private let reader: any TextReader

    /// - Parameters:
    ///   - video: The frames to show.
    ///   - reader: Finds and reads the text.
    public init(video: any FrameSource & Sendable, reader: any TextReader = VisionTextReader()) {
        self.video = video
        self.reader = reader
    }

    /// Opens a video file.
    ///
    /// - Throws: `VideoError` if macOS cannot open the file or it holds no picture.
    public static func open(_ url: URL, reader: any TextReader = VisionTextReader()) async throws -> BurnInPreview {
        BurnInPreview(video: try await VideoFrames.open(url), reader: reader)
    }

    /// The number of frames the video says it holds, or 0 when it does not say. It can be a little out.
    public var frameCount: Int { video.frameCount }

    /// Frames a second, or 0 when the video does not say.
    public var frameRate: Double { video.frameRate }

    /// The size of a frame in pixels.
    public var frameSize: CGSize { CGSize(width: video.width, height: video.height) }

    /// The frame at an index, or `nil` if it cannot be read.
    public func frame(at index: Int) async throws -> Frame? {
        try await onOwnThread { [video] _ in
            guard let image = try video.frame(at: index), let picture = Self.picture(of: image) else { return nil }
            return Frame(index: index, picture: picture, image: image)
        }
    }

    /// The names that can be read in each box of one frame, in the order of the boxes.
    ///
    /// - Throws: `CancellationError` if the task waiting for the names was cancelled, and whatever
    ///   the text reader throws.
    public func names(in frame: Frame, boxes: [Box]) async throws -> [[String]] {
        try await onOwnThread { [reader] isCancelled in
            try reader.prepare()
            return try boxes.map { box in
                if isCancelled() { throw CancellationError() }
                return try readBox(frame.image, box: box, reader: reader).map(\.name)
            }
        }
    }

    /// Finds the boxes that hold names, from frames sampled through the video.
    ///
    /// - Parameters:
    ///   - sampleCount: How many frames to look at.
    ///   - onStep: Called from the search's thread as it goes.
    /// - Returns: Up to `Box.maxCount` boxes. None when no names were found.
    /// - Throws: `CancellationError` if the task waiting for the boxes was cancelled, and whatever
    ///   the video or the text reader throws.
    public func findBoxes(sampleCount: Int = FieldDetector.sampleCount,
                          onStep: @escaping @Sendable (VideoScan.Step) -> Void = { _ in }) async throws -> Found {
        try await onOwnThread { [video, reader] isCancelled in
            onStep(.preparingTextRecognition)
            try reader.prepare()
            onStep(.findingBoxes(done: 0, of: sampleCount))
            let found = try FieldDetector.detectNameFields(in: video, reader: reader, sampleCount: sampleCount,
                                                           progress: { onStep(.findingBoxes(done: $0, of: $1)) },
                                                           isCancelled: isCancelled)
            let kept = FieldDetector.keepMostSeen(found)
            return Found(fields: kept, leftOut: found.count - kept.count)
        }
    }

    /// A frame as a picture: in colour when it came from a video, and otherwise from its brightness.
    private static func picture(of image: FrameImage) -> CGImage? {
        if let source = image.source {
            var picture: CGImage?
            VTCreateCGImageFromCVPixelBuffer(source, options: nil, imageOut: &picture)
            return picture
        }
        guard let data = CGDataProvider(data: Data(image.luma) as CFData) else { return nil }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: image.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: data, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
