import Foundation

/// The files of a run once the image sequences among them have been filled in.
public struct SequenceExpansion: Sendable {
    /// The matched files, with each frame of a sequence replaced by the whole sequence in frame
    /// order. A sequence appears once, where its first matched frame stood.
    public var files: [URL]

    /// The folder inside the destination that each sequence frame is copied into. Files that are
    /// not part of a sequence have no entry and go to the top of the destination.
    public var subfolders: [URL: String]

    /// How many sequences were filled in.
    public var sequenceCount: Int

    /// How many frames those sequences put in `files`, the matched frames included.
    public var frameCount: Int

    /// Frames left out because their names match an exclude pattern.
    public var excluded: Int

    /// Frames left out because they are over the size limit.
    public var tooLarge: Int

    /// With only `files`, this is the result when image sequences are not being copied: the
    /// matched files as they are, none of them in a subfolder.
    public init(files: [URL] = [], subfolders: [URL: String] = [:], sequenceCount: Int = 0, frameCount: Int = 0,
                excluded: Int = 0, tooLarge: Int = 0) {
        self.files = files
        self.subfolders = subfolders
        self.sequenceCount = sequenceCount
        self.frameCount = frameCount
        self.excluded = excluded
        self.tooLarge = tooLarge
    }
}

/// Replaces each matched file that is one frame of an image sequence with every frame of that
/// sequence, and says which subfolder of the destination the frames go in.
///
/// The frames added are put to the run's filters, as the search put the matched files to them.
/// A matched frame is always kept. Each sequence is reported to the log, with a warning when
/// frame numbers are missing from it.
///
/// "First match only" does not limit this: one matched frame still brings its whole sequence.
///
/// - Parameters:
///   - files: The files the search matched, in the order they will be copied.
///   - detector: Finds the sequences. Use the same one for the whole run.
///   - isExcluded: Whether a frame is left out by the exclude patterns.
///   - isTooLarge: Whether a frame is left out by the size limit. It is asked only about frames
///     that are not excluded. A frame it turns down counts as too large even if the real trouble
///     was that its size could not be read; the variant taking `maxSizeMB` tells those apart.
///   - log: The run log.
public func expandImageSequences(_ files: [URL], detector: ImageSequenceDetector,
                                 isExcluded: (URL) -> Bool, isTooLarge: (URL) -> Bool,
                                 log: any RunLogging = NoLog()) -> SequenceExpansion {
    expandImageSequences(files, detector: detector, log: log) { frame in
        if isExcluded(frame) { return .excluded }
        return isTooLarge(frame) ? .tooLarge : .kept
    }
}

/// Replaces each matched file that is one frame of an image sequence with every frame of that
/// sequence, reading the frames' sizes itself.
///
/// This is `expandImageSequences(_:detector:isExcluded:isTooLarge:log:)` with the Python tool's
/// size rule built in: a frame is too large when it is over `maxSizeMB` megabytes of 1,048,576
/// bytes, and a frame whose size cannot be read is left out without being counted.
///
/// - Parameter maxSizeMB: The size limit. `nil`, or zero as in Python, means no limit, and then
///   no sizes are read.
public func expandImageSequences(_ files: [URL], detector: ImageSequenceDetector,
                                 isExcluded: (URL) -> Bool, maxSizeMB: Int?,
                                 log: any RunLogging = NoLog()) -> SequenceExpansion {
    let limit = maxSizeMB.flatMap { $0 > 0 ? Double($0) : nil }
    return expandImageSequences(files, detector: detector, log: log) { frame in
        if isExcluded(frame) { return .excluded }
        guard let limit else { return .kept }
        guard let bytes = fileSize(of: frame) else { return .unreadable }
        return Double(bytes) / 1_048_576 > limit ? .tooLarge : .kept
    }
}

/// What the run's filters make of one frame.
private enum FrameVerdict {
    case kept, excluded, tooLarge
    /// Its size could not be read, so it cannot be copied. Python drops such a frame silently.
    case unreadable
}

private func expandImageSequences(_ files: [URL], detector: ImageSequenceDetector, log: any RunLogging,
                                  verdict: (URL) -> FrameVerdict) -> SequenceExpansion {
    var expansion = SequenceExpansion()
    // Sequences already filled in, known by their first frame as in Python
    var expanded: Set<URL> = []

    for file in files {
        guard let sequence = detector.detect(file), let firstFrame = sequence.frames.first else {
            expansion.files.append(file)
            continue
        }
        // Python lists the frames again for every matched frame and drops the repeats when it
        // plans the copy. Listing them once, at the first matched frame, comes to the same thing.
        guard expanded.insert(firstFrame).inserted else { continue }

        // One file can have URLs that are not equal: FileManager writes a semicolon or a
        // precomposed accent differently from a URL built out of the file's name. The paths
        // still compare equal, so the matched frame is looked for by path when its URL is not there.
        let matchedIndex = sequence.frames.firstIndex(of: file)
            ?? sequence.frames.firstIndex { $0.path == file.path }
        var kept: [URL] = []
        for (index, frame) in sequence.frames.enumerated() {
            if index == matchedIndex {
                // It passed the filters in the search, so it is not put to them again, and it is
                // handed on under the URL the caller knows it by
                kept.append(file)
                continue
            }
            switch verdict(frame) {
            case .kept: kept.append(frame)
            case .excluded: expansion.excluded += 1
            case .tooLarge: expansion.tooLarge += 1
            case .unreadable: break
            }
        }

        expansion.sequenceCount += 1
        expansion.frameCount += kept.count
        expansion.files.append(contentsOf: kept)
        // Frames with no name to share (numbers only, at the top of a disk) stay out of the map
        // and so go to the top of the destination, which is where Python's empty name puts them
        if !sequence.name.isEmpty {
            for frame in kept { expansion.subfolders[frame] = sequence.name }
        }

        log.log("Image sequence: \(sequence.name) (\(kept.count) frames, "
            + "\(sequence.firstFrame)-\(sequence.lastFrame)) in "
            + "\(file.deletingLastPathComponent().path) -> \(sequence.name)/")
        if sequence.missingFrames != 0 {
            let plural = sequence.missingFrames != 1 ? "s" : ""
            log.log("  WARNING: \(sequence.missingFrames) frame\(plural) missing between "
                + "\(sequence.firstFrame) and \(sequence.lastFrame)")
        }
    }
    return expansion
}

/// The size of a file in bytes, following a link to what it points at, or `nil` if it cannot be read.
private func fileSize(of file: URL) -> Int64? {
    var information = stat()
    // The path is passed as the text it is, because a URL's file system representation can
    // rewrite accents in a name, and a disk that tells the two forms apart would not find it
    return stat(file.path, &information) == 0 ? Int64(information.st_size) : nil
}
