/// The names found by scanning a video.
public struct ScanResult: Sendable, Equatable {
    /// A sighting whose name was folded into another spelling of the same name.
    public struct Merged: Sendable, Equatable {
        public var sighting: Sighting

        /// The spelling that was kept.
        public var into: String

        public init(sighting: Sighting, into: String) {
            self.sighting = sighting
            self.into = into
        }
    }

    /// The path of the video, as it was given.
    public var videoPath: String

    /// The boxes that were scanned.
    public var boxes: [Box]

    /// The fields the boxes came from when they were found automatically, one for each box. Empty when the boxes were given.
    public var autoDetected: [DetectedField]

    /// How many name fields were found beyond the most that can be scanned.
    public var fieldsLeftOut: Int

    /// Frames a second, as the video gives it.
    public var frameRate: Double

    /// How many frames were scanned.
    public var frameCount: Int

    /// How many times a box was read, over all the boxes.
    public var readCount: Int

    /// How long the scan took, in seconds.
    public var elapsed: Double

    /// Sightings whose names are used.
    public var accepted: [Sighting] = []

    /// Sightings whose names were folded into another spelling.
    public var merged: [Merged] = []

    /// Sightings that were not read consistently enough to trust.
    public var rejected: [Sighting] = []

    public init(videoPath: String, boxes: [Box], autoDetected: [DetectedField] = [], frameRate: Double, frameCount: Int,
                readCount: Int, elapsed: Double, fieldsLeftOut: Int = 0) {
        self.videoPath = videoPath
        self.boxes = boxes
        self.autoDetected = autoDetected
        self.fieldsLeftOut = fieldsLeftOut
        self.frameRate = frameRate
        self.frameCount = frameCount
        self.readCount = readCount
        self.elapsed = elapsed
    }

    /// The names found, each once, sorted as the Python tool sorts them: by the code of each
    /// character, so capitals come before small letters.
    public var names: [String] {
        var seen: Set<String> = []
        let unique = accepted.map(\.name).filter { seen.insert($0).inserted }
        return BurnInPythonRules.sorted(unique, by: BurnInPythonRules.precedes)
    }

    /// Adds the names seen in one box.
    public mutating func addSightings(accepted: [Sighting], rejected: [Sighting]) {
        self.accepted += accepted
        self.rejected += rejected
    }

    /// Folds the spellings of each name into one.
    ///
    /// Spellings that differ only by case, spaces or look-alike characters (0/O, 1/I/l) always
    /// count as the same name, whichever boxes they were read in and for however long. The
    /// spelling on screen for the most frames across all boxes is kept; if that is a tie, the one
    /// read with more confidence; and if that is a tie too, the one that sorts last, so the result
    /// never depends on the order of the boxes.
    public mutating func mergeVariants() {
        var names: [String] = []                // In the order first seen
        var frames: [String: Int] = [:]         // Name to frames seen across all boxes
        var confidence: [String: Double] = [:]  // Name to the confidence of its reads, summed over those frames
        for sighting in accepted {
            if frames[sighting.name] == nil { names.append(sighting.name) }
            frames[sighting.name, default: 0] += sighting.framesSeen
            confidence[sighting.name, default: 0] += sighting.confidence * Double(sighting.framesSeen)
        }

        /// Whether the first spelling is to be kept rather than the second.
        func outranks(_ first: String, _ second: String) -> Bool {
            let firstFrames = frames[first] ?? 0, secondFrames = frames[second] ?? 0
            if firstFrames != secondFrames { return firstFrames > secondFrames }
            let firstConfidence = (confidence[first] ?? 0) / Double(max(1, firstFrames))
            let secondConfidence = (confidence[second] ?? 0) / Double(max(1, secondFrames))
            if firstConfidence != secondConfidence { return firstConfidence > secondConfidence }
            return BurnInPythonRules.precedes(second, first)
        }

        var kept: [String: String] = [:]  // Look-alike key to the spelling kept so far
        for name in names {
            let key = LookAlike.key(name)
            if let best = kept[key], !outranks(name, best) { continue }
            kept[key] = name
        }

        var stillAccepted: [Sighting] = []
        for sighting in accepted {
            if let main = kept[LookAlike.key(sighting.name)], main != sighting.name {
                merged.append(Merged(sighting: sighting, into: main))
            } else {
                stillAccepted.append(sighting)
            }
        }
        accepted = stillAccepted
    }
}
