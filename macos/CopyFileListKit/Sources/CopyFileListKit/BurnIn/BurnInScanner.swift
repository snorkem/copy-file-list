import Foundation

/// What can stop a scan before it reads a frame.
public enum BurnInScanError: LocalizedError, Equatable, Sendable {
    /// No boxes were given and no name fields were found in the video.
    case noNamesFound(videoPath: String)

    public var errorDescription: String? {
        switch self {
        case .noNamesFound(let videoPath):
            "No burn-in names were found in: \(videoPath)\nSet the burn-in boxes by hand to say where the names are."
        }
    }
}

/// Scans a video for the names in its burn-in boxes.
public enum BurnInScanner {
    /// Frames between progress updates.
    public static let progressInterval = 24

    /// Scans every frame of a video for the names in its burn-in boxes.
    ///
    /// - Parameters:
    ///   - video: The video to scan.
    ///   - videoPath: The path of the video, for the result and for messages.
    ///   - boxes: The burn-in boxes to read, up to `Box.maxCount`. Empty to have them found automatically.
    ///   - reader: Finds and reads the text.
    ///   - detectProgress: Called while finding the boxes, with the sampled frames done and the number to sample.
    ///   - scanProgress: Called during the scan, with the frames done and the number of frames in the video.
    ///   - isCancelled: Asked before each frame is read; answering true stops the scan.
    /// - Returns: The names found, with the spellings of each name folded into one.
    /// - Throws: `BurnInScanError.noNamesFound` if no boxes were given and none were found, `BoxError`
    ///   if the boxes cannot be scanned, `CancellationError` if the scan was stopped, and whatever the
    ///   video or the text reader throws.
    public static func scan(video: any FrameSource, videoPath: String, boxes: [Box], reader: any TextReader,
                            detectProgress: ((Int, Int) -> Void)? = nil, scanProgress: ((Int, Int) -> Void)? = nil,
                            isCancelled: () -> Bool = { false }) throws -> ScanResult {
        let clock = ContinuousClock()
        let start = clock.now
        if isCancelled() { throw CancellationError() }

        var boxes = boxes
        var autoDetected: [DetectedField] = []
        var fieldsLeftOut = 0
        if boxes.isEmpty {
            let found = try FieldDetector.detectNameFields(in: video, reader: reader, progress: detectProgress, isCancelled: isCancelled)
            autoDetected = FieldDetector.keepMostSeen(found)
            fieldsLeftOut = found.count - autoDetected.count
            boxes = autoDetected.map(\.box)
            if boxes.isEmpty { throw BurnInScanError.noNamesFound(videoPath: videoPath) }
        }
        try Box.validate(boxes)

        let trackers = boxes.enumerated().map { BoxTracker(box: $1, boxIndex: $0 + 1, reader: reader) }
        var framesDone = 0
        try video.forEachFrame { frameIndex, frame in
            if isCancelled() { throw CancellationError() }
            for tracker in trackers { try tracker.process(frameIndex: frameIndex, frame: frame) }
            framesDone = frameIndex + 1
            if frameIndex % progressInterval == 0 { scanProgress?(framesDone, max(video.frameCount, framesDone)) }
            return true
        }
        scanProgress?(framesDone, framesDone)

        let elapsed = clock.now - start
        var result = ScanResult(videoPath: videoPath, boxes: boxes, autoDetected: autoDetected, frameRate: video.frameRate,
                                frameCount: framesDone, readCount: trackers.reduce(0) { $0 + $1.readCount },
                                elapsed: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
                                fieldsLeftOut: fieldsLeftOut)
        for tracker in trackers {
            let sightings = tracker.sightings()
            result.addSightings(accepted: sightings.accepted, rejected: sightings.rejected)
        }
        result.mergeVariants()
        return result
    }
}
