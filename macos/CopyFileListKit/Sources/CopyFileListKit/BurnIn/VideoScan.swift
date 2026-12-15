import Foundation

/// Reads the names burned into a video file, with the video decoded by macOS and the text read
/// by its text recognition. It is the Python tool's `scan_video` for a real file.
public enum VideoScan {
    /// What a scan is doing, for whoever started it to show.
    public enum Step: Sendable, Equatable {
        /// Getting the text recogniser ready. It is quick, except for the first time on a Mac,
        /// when macOS builds the recogniser and it takes most of a minute.
        case preparingTextRecognition
        /// Looking for the name fields in frames sampled through the video. It is sent with
        /// nothing done when the search starts.
        case findingBoxes(done: Int, of: Int)
        /// Reading the names from every frame. The total is an estimate until the last frame.
        /// When the boxes were given, it is sent with no frame done when the reading starts.
        case scanning(frame: Int, of: Int)
    }

    /// Scans every frame of a video for the names in its burn-in boxes.
    ///
    /// The work is done on a thread of its own. Cancelling the task that waits for it stops the scan.
    ///
    /// - Parameters:
    ///   - video: The video file.
    ///   - boxes: The burn-in boxes to read, up to `Box.maxCount`. Empty to have them found automatically.
    ///   - reader: Finds and reads the text.
    ///   - onStep: Called from the scan's thread as it goes.
    /// - Throws: `BoxError` for boxes that cannot be scanned, `VideoError` for a video that cannot
    ///   be read, `BurnInScanError.noNamesFound` if no boxes were given and none were found, and
    ///   `CancellationError` if the scan was stopped.
    public static func run(_ video: URL, boxes: [Box], reader: any TextReader = VisionTextReader(),
                           onStep: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> ScanResult {
        try Box.validate(boxes)
        let frames = try await VideoFrames.open(video)
        return try await onOwnThread { isCancelled in
            onStep(.preparingTextRecognition)
            try reader.prepare()
            // Say what comes next before its first frame is read, which can take a while
            onStep(boxes.isEmpty ? .findingBoxes(done: 0, of: FieldDetector.sampleCount)
                                 : .scanning(frame: 0, of: frames.frameCount))
            return try BurnInScanner.scan(video: frames, videoPath: video.path, boxes: boxes, reader: reader,
                                          detectProgress: { onStep(.findingBoxes(done: $0, of: $1)) },
                                          scanProgress: { onStep(.scanning(frame: $0, of: $1)) },
                                          isCancelled: isCancelled)
        }
    }

    /// Finds the burn-in boxes that hold names, without scanning the video.
    ///
    /// - Parameters:
    ///   - video: The video file.
    ///   - sampleCount: How many frames to look at.
    ///   - reader: Finds and reads the text.
    ///   - onStep: Called from the search's thread as it goes.
    /// - Returns: Up to `Box.maxCount` name fields, sorted top to bottom, then left to right.
    public static func findBoxes(in video: URL, sampleCount: Int = FieldDetector.sampleCount,
                                 reader: any TextReader = VisionTextReader(),
                                 onStep: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> [DetectedField] {
        let frames = try await VideoFrames.open(video)
        return try await onOwnThread { isCancelled in
            onStep(.preparingTextRecognition)
            try reader.prepare()
            onStep(.findingBoxes(done: 0, of: sampleCount))
            return try FieldDetector.detectBoxes(in: frames, reader: reader, sampleCount: sampleCount,
                                                 progress: { onStep(.findingBoxes(done: $0, of: $1)) },
                                                 isCancelled: isCancelled)
        }
    }
}
