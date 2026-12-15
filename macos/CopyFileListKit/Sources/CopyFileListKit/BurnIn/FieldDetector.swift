/// A place in the frame where text stays put through the video.
public struct DetectedField: Sendable, Equatable {
    /// What the text at a place appears to be.
    public enum Kind: String, Sendable {
        /// Text with letters that changes through the video: a file name.
        case name
        /// A running timecode.
        case timecode
        /// Text that never changes, such as a watermark or the name of the sequence.
        case `static`
        /// Counters and other text without letters.
        case other
    }

    /// The box to scan for the text, with room for names longer than those sampled.
    public var box: Box

    public var kind: Kind

    /// How many of the sampled frames the text appeared in.
    public var seenIn: Int

    /// How many frames were sampled.
    public var samples: Int

    /// One of the texts read there: the first one found.
    public var example: String

    public init(box: Box, kind: Kind, seenIn: Int, samples: Int, example: String) {
        self.box = box
        self.kind = kind
        self.seenIn = seenIn
        self.samples = samples
        self.example = example
    }
}

/// Finds the burn-in boxes of a video automatically.
///
/// A burn-in stays in the same place through the video, while text in the picture comes and
/// goes. So frames are sampled through the video, and text found at the same place in enough of
/// them is taken for a burn-in.
public enum FieldDetector {
    /// Frames sampled through the video to look for text.
    public static let sampleCount = 20

    /// The share of the sampled frames text must appear in, at the same place, to count as a
    /// burn-in rather than text in the picture.
    public static let minPersistence = 0.3

    /// Finds where text stays in the same place through a video.
    ///
    /// - Parameters:
    ///   - video: The video to examine.
    ///   - reader: Finds and reads the text.
    ///   - sampleCount: How many frames to sample.
    ///   - progress: Called after each sampled frame with the number of frames done and `sampleCount`.
    ///   - isCancelled: Asked before each sampled frame is read; answering true stops the search.
    /// - Returns: The fields found, sorted top to bottom, then left to right.
    /// - Throws: `CancellationError` when stopped, and whatever the video or the text reader throws.
    public static func detectFields(in video: any FrameSource, reader: any TextReader,
                                    sampleCount: Int = FieldDetector.sampleCount,
                                    progress: ((Int, Int) -> Void)? = nil,
                                    isCancelled: () -> Bool = { false }) throws -> [DetectedField] {
        var clusters: [Cluster] = []
        var samples = 0
        // One frame at a time: each is read for text before the next is fetched from the video
        try video.forEachSample(sampleCount) { _, image in
            if isCancelled() { throw CancellationError() }
            let sample = samples
            samples += 1
            let pieces = try reader.findText(in: image)
            let rects = pieces.map(\.rect)
            for indexes in PixelRect.groupPieces(rects) {
                guard let first = indexes.first else { continue }
                let rect = indexes.dropFirst().reduce(rects[first]) { $0.union(rects[$1]) }
                let text = indexes.map { pieces[$0].text }.joined(separator: " ")

                if let match = clusters.firstIndex(where: { $0.matches(rect) }) {
                    clusters[match].add(rect, text, sample: sample)
                } else {
                    clusters.append(Cluster(rect, text, sample: sample))
                }
            }
            progress?(sample + 1, sampleCount)
            return true
        }

        // Burn-ins stay put; text in the picture comes and goes
        let needed = samples > 1 ? max(2, Int((minPersistence * Double(samples)).rounded(.up))) : 1
        clusters = clusters.filter { $0.samples.count >= needed }

        let fields = clusters.indices.map { index in
            DetectedField(box: box(forClusterAt: index, of: clusters, frameWidth: video.width, frameHeight: video.height),
                          kind: clusters[index].kind, seenIn: clusters[index].samples.count, samples: samples,
                          example: clusters[index].texts[0])
        }
        return sortedByPosition(fields)
    }

    /// Finds every field that holds names.
    ///
    /// Timecodes and counters are left out. Text that never changes (a watermark or the name of
    /// the sequence) is only used when no field changes, as in a video of a single clip, and then
    /// only if it looks like a file name.
    ///
    /// The parameters are those of `detectFields`.
    ///
    /// - Returns: The name fields found, sorted top to bottom, then left to right.
    public static func detectNameFields(in video: any FrameSource, reader: any TextReader,
                                        sampleCount: Int = FieldDetector.sampleCount,
                                        progress: ((Int, Int) -> Void)? = nil,
                                        isCancelled: () -> Bool = { false }) throws -> [DetectedField] {
        let fields = try detectFields(in: video, reader: reader, sampleCount: sampleCount, progress: progress, isCancelled: isCancelled)
        let names = fields.filter { $0.kind == .name }
        if !names.isEmpty { return names }
        return fields.filter { $0.kind == .static && looksLikeFileName($0.example) }
    }

    /// Cuts a list of fields down to the most that can be scanned.
    ///
    /// - Parameters:
    ///   - fields: The fields found.
    ///   - maxBoxes: The most fields to keep.
    /// - Returns: Up to `maxBoxes` fields, the ones seen most often (the earlier of two seen equally
    ///   often), sorted top to bottom, then left to right.
    public static func keepMostSeen(_ fields: [DetectedField], maxBoxes: Int = Box.maxCount) -> [DetectedField] {
        let mostSeenFirst = BurnInPythonRules.sorted(fields) { $0.seenIn > $1.seenIn }
        return sortedByPosition(Array(mostSeenFirst.prefix(max(0, maxBoxes))))
    }

    /// Says that more name fields were found than can be scanned.
    ///
    /// - Parameters:
    ///   - leftOut: The number of name fields that were not kept.
    ///   - maxBoxes: The most fields that can be scanned.
    /// - Returns: The message, or an empty string if no field was left out.
    public static func leftOutMessage(_ leftOut: Int, maxBoxes: Int = Box.maxCount) -> String {
        guard leftOut > 0 else { return "" }
        let found = leftOut == 1 ? "1 more name field was found" : "\(leftOut) more name fields were found"
        return "\(found) than the \(maxBoxes) that can be scanned, and \(leftOut == 1 ? "was" : "were") left out. "
            + "Set the burn-in boxes by hand to choose which are read."
    }

    /// Finds the burn-in boxes that hold names.
    ///
    /// The other parameters are those of `detectFields`.
    ///
    /// - Parameter maxBoxes: The most boxes to return.
    /// - Returns: Up to `maxBoxes` name fields, sorted top to bottom, then left to right.
    public static func detectBoxes(in video: any FrameSource, reader: any TextReader, maxBoxes: Int = Box.maxCount,
                                   sampleCount: Int = FieldDetector.sampleCount,
                                   progress: ((Int, Int) -> Void)? = nil,
                                   isCancelled: () -> Bool = { false }) throws -> [DetectedField] {
        keepMostSeen(try detectNameFields(in: video, reader: reader, sampleCount: sampleCount, progress: progress,
                                          isCancelled: isCancelled),
                     maxBoxes: maxBoxes)
    }

    /// Whether text looks like a file name: it has a digit, an underscore or an extension.
    ///
    /// This is the Python tool's pattern `\d|_|\.\w{2,4}$`, where the end may also be just before
    /// a line feed that ends the text.
    static func looksLikeFileName(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        if scalars.contains(where: { $0 == "_" || BurnInPythonRules.isDecimalDigit($0) }) { return true }

        var ends = [scalars.count]
        if scalars.last == "\n" { ends.append(scalars.count - 1) }
        for end in ends {
            for length in 2...4 where end - length - 1 >= 0 {
                if scalars[end - length - 1] == ".", scalars[(end - length)..<end].allSatisfy(BurnInPythonRules.isWordCharacter) {
                    return true
                }
            }
        }
        return false
    }

    /// Sorts fields top to bottom, then left to right. Tops within a hundredth of the frame's
    /// height of each other count as one row.
    private static func sortedByPosition(_ fields: [DetectedField]) -> [DetectedField] {
        BurnInPythonRules.sorted(fields) { first, second in
            let firstRow = BurnInPythonRules.roundedToHundredths(first.box.y)
            let secondRow = BurnInPythonRules.roundedToHundredths(second.box.y)
            return firstRow != secondRow ? firstRow < secondRow : first.box.x < second.box.x
        }
    }

    /// Text found at the same place in several sampled frames.
    private struct Cluster {
        /// The area all of the text found has covered.
        var rect: PixelRect
        var rects: [PixelRect]
        var texts: [String]
        /// The sampled frames the text was found in.
        var samples: Set<Int>

        init(_ rect: PixelRect, _ text: String, sample: Int) {
            self.rect = rect
            rects = [rect]
            texts = [text]
            samples = [sample]
        }

        /// Whether text sits on the same row as this cluster and overlaps it.
        func matches(_ other: PixelRect) -> Bool {
            let centreGap = Double(abs((other.top + other.bottom) - (rect.top + rect.bottom))) / 2
            let sameRow = centreGap < 0.6 * Double(min(other.height, rect.height))
            return sameRow && other.left < rect.right && rect.left < other.right
        }

        mutating func add(_ other: PixelRect, _ text: String, sample: Int) {
            rect = rect.union(other)
            rects.append(other)
            texts.append(text)
            samples.insert(sample)
        }

        /// What the text is: a name that changes, a timecode, text that never changes or something else.
        var kind: DetectedField.Kind {
            if 2 * texts.filter(NameCleanup.isTimecode).count >= texts.count { return .timecode }
            let names = texts.map(NameCleanup.clean)
            // Counters and other text with no letters are not names
            if 2 * names.filter({ $0.unicodeScalars.contains(where: BurnInPythonRules.isLetter) }).count < names.count { return .other }
            if Set(names).count == 1, samples.count > 1 { return .static }
            return .name
        }
    }

    /// Builds the box to scan for a cluster, with room for names longer than those sampled.
    private static func box(forClusterAt index: Int, of clusters: [Cluster], frameWidth: Int, frameHeight: Int) -> Box {
        let cluster = clusters[index]
        let rect = cluster.rect
        let lineHeight = Double(cluster.rects.map(\.height).max() ?? rect.height)
        let pad = 0.5 * lineHeight

        // Names grow away from the edge they are aligned to
        let lefts = cluster.rects.map(\.left), rights = cluster.rects.map(\.right)
        let leftSpread = Double((lefts.max() ?? 0) - (lefts.min() ?? 0))
        let rightSpread = Double((rights.max() ?? 0) - (rights.min() ?? 0))
        let room = 0.4 * Double(rect.width)
        var growLeft = leftSpread > lineHeight ? room : 0
        var growRight = rightSpread > lineHeight ? room : 0
        if growLeft == 0, growRight == 0 {
            growLeft = room / 2
            growRight = room / 2
        }

        var left = Double(rect.left) - pad - growLeft
        var right = Double(rect.right) + pad + growRight
        var top = Double(rect.top) - pad
        var bottom = Double(rect.bottom) + pad

        // Stop short of other fields, such as a timecode beside or under the name
        for (otherIndex, other) in clusters.enumerated() where otherIndex != index {
            let sameRow = other.rect.top < rect.bottom && rect.top < other.rect.bottom
            let sameColumn = Double(other.rect.left) < right && left < Double(other.rect.right)
            if sameRow, other.rect.right <= rect.left {
                left = max(left, Double(other.rect.right + rect.left) / 2)
            } else if sameRow, other.rect.left >= rect.right {
                right = min(right, Double(other.rect.left + rect.right) / 2)
            } else if sameColumn, other.rect.bottom <= rect.top {
                top = max(top, Double(other.rect.bottom + rect.top) / 2)
            } else if sameColumn, other.rect.top >= rect.bottom {
                bottom = min(bottom, Double(other.rect.top + rect.bottom) / 2)
            }
        }

        return Box.fromPixels(left: left, top: top, right: right, bottom: bottom, frameWidth: frameWidth, frameHeight: frameHeight)
    }
}
