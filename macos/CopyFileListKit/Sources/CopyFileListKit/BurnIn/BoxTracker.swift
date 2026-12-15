/// A name read from a burn-in box.
public struct Sighting: Sendable, Equatable {
    public var name: String

    /// The box the name was read in, counted from 1.
    public var boxIndex: Int

    /// The first frame the name was read on.
    public var firstFrame: Int

    /// How many frames the name stood in the box, taking each read to stand until the next.
    public var framesSeen: Int

    /// How many reads gave this name.
    public var reads: Int

    /// How sure the text reader was, averaged over those reads, from 0 to 1.
    public var confidence: Double

    public init(name: String, boxIndex: Int, firstFrame: Int, framesSeen: Int, reads: Int, confidence: Double) {
        self.name = name
        self.boxIndex = boxIndex
        self.firstFrame = firstFrame
        self.framesSeen = framesSeen
        self.reads = reads
        self.confidence = confidence
    }
}

/// Follows the text in one burn-in box, reading it only when it changes.
///
/// Every frame is compared with the frame of the last read, in two ways:
///
/// - Have pixels of the name stopped being text-bright? Only pixels that have stayed text-bright
///   since the name appeared are followed, so picture moving behind the text (with no backing, or
///   a semi-transparent one) does not set this off, and a new name is caught on its first frame.
/// - Has something text-bright appeared beside the name, or in an empty box? Moving picture can
///   set this off, so reads started this way are spaced out while they keep finding the same text.
///
/// A false alarm only costs an extra read; it cannot add a name.
///
/// A tracker keeps what it has learned between frames, so it is used from one place at a time.
public final class BoxTracker {
    /// Frames between reads when nothing appears to change, as a safety net for changes too small
    /// for the pixel comparison to notice.
    public static let safetyInterval = 12

    /// Extra reads on the frames after the reading changes, to confirm it.
    public static let confirmReads = 2

    /// A name must be read this many times in a row to count. A real name is always read at least
    /// this often (the first read plus its confirmations); a reading that keeps changing is a misread.
    public static let minRun = confirmReads + 1

    /// Brightness of the text, used until some text has been read.
    public static let defaultTextLevel = 240.0

    /// The share of the text's brightness above which a pixel is followed as part of a name.
    public static let glyphLevel = 0.9

    /// The share of the text's brightness above which a pixel counts as text.
    public static let brightLevel = 0.75

    /// The share of the text's brightness below which a pixel counts as background.
    public static let darkLevel = 0.5

    /// The box being followed.
    public let box: Box

    /// The number given to the box, which its sightings carry.
    public let boxIndex: Int

    /// How many times the box has been read.
    public private(set) var readCount = 0

    /// The last frame given to `process`, or -1 before the first.
    public private(set) var lastFrame = -1

    typealias NameRead = (name: String, confidence: Double)

    /// Every read so far: the frame, and the names found on it in the order they were found.
    private(set) var reads: [(frame: Int, names: [NameRead])] = []

    private let reader: any TextReader

    // What is remembered from the last read
    private var reference: [UInt8]?           // Brightness of the box
    private var size = (width: 0, height: 0)  // Size of the box in pixels
    private var nameRects: [PixelRect] = []   // Where the names were
    private var glyphs: [Int]?                // Pixels of the names: text-bright ever since the names appeared
    private var checkMask: [Bool] = []        // Pixels watched for new text
    private var watchedRows: [Int] = []       // The rows that have any of them
    private var bright = BurnInBrightness.Cut(0)  // Above this a pixel counts as text
    private var dark = BurnInBrightness.Cut(0)    // Below this a pixel counts as background
    private var minPixels = 0                 // Changed pixels needed to call the text changed
    private var lastKey: [String]?            // The last reading, with look-alike characters folded
    private var lastReadFrame = -1
    private var confirmLeft = 0
    private var backoff = 0                   // Fewest frames between reads set off by new bright pixels

    /// - Parameters:
    ///   - box: The box to follow.
    ///   - boxIndex: The number its sightings carry; a scan counts its boxes from 1.
    ///   - reader: Finds and reads the text.
    public init(box: Box, boxIndex: Int, reader: any TextReader) {
        self.box = box
        self.boxIndex = boxIndex
        self.reader = reader
    }

    /// Checks one frame, reading the box if its text may have changed.
    ///
    /// - Parameters:
    ///   - frameIndex: Index of the frame in the video.
    ///   - frame: The whole frame.
    /// - Throws: Whatever the text reader throws. The frame then counts as not processed.
    public func process(frameIndex: Int, frame: FrameImage) throws {
        let crop = frame.cropped(to: box.pixelRect(frameWidth: frame.width, frameHeight: frame.height))
        if reference != nil, size != (crop.width, crop.height) {
            // Pixels of two sizes cannot be compared, so start again as if nothing had been read.
            // (The Python tool stops with an error here.)
            reference = nil
            glyphs = nil
            nameRects = []
        }

        let sinceRead = frameIndex - lastReadFrame
        if reference == nil {
            try read(frameIndex, crop, findLines: true)
        } else if confirmLeft > 0 || sinceRead >= Self.safetyInterval {
            try read(frameIndex, crop, findLines: false)
        } else {
            let brightness = crop.luma
            if nameGone(brightness) {
                try read(frameIndex, crop, findLines: false)
            } else if sinceRead >= backoff, textAppeared(brightness) {
                try read(frameIndex, crop, findLines: true, spacedOut: true)
            }
        }
        lastFrame = frameIndex
    }

    /// Compares the box with the last read: have pixels of the names stopped being text-bright?
    private func nameGone(_ brightness: [UInt8]) -> Bool {
        guard let glyphs else { return false }
        var gone = 0
        for pixel in glyphs where bright.isBelow(brightness[pixel]) { gone += 1 }
        return gone > minPixels
    }

    /// Compares the box with the last read: have dark pixels turned text-bright?
    private func textAppeared(_ brightness: [UInt8]) -> Bool {
        guard let reference else { return false }
        var appeared: [Int] = []
        for row in watchedRows {
            for pixel in (row * size.width)..<((row + 1) * size.width)
            where checkMask[pixel] && bright.isAbove(brightness[pixel]) && dark.isBelow(reference[pixel]) {
                appeared.append(pixel)
            }
        }
        // Ignore isolated specks of noise
        return BurnInBrightness.opened(appeared, width: size.width, height: size.height).count > minPixels
    }

    /// Reads the text in the box and makes this frame the new reference.
    ///
    /// - Parameters:
    ///   - findLines: Look for the lines of text again, rather than first trying the places they
    ///     were in at the last read.
    ///   - spacedOut: The read was set off by new bright pixels, so wait longer before the next
    ///     one if the text turns out unchanged.
    private func read(_ frameIndex: Int, _ crop: FrameImage, findLines: Bool, spacedOut: Bool = false) throws {
        var same: [NameRead]?
        if !findLines, !nameRects.isEmpty {
            // Read the same lines again. Finding the lines is the slow part and is only repeated
            // if the text differs.
            let again = try readLines(crop, nameRects).names
            if key(again) == lastKey { same = again }
        }

        let names: [NameRead]
        let brightness = crop.luma
        if let same {
            // Same text: keep following only the pixels that are still text-bright
            glyphs = glyphs?.filter { bright.isAbove(brightness[$0]) }
            names = same
        } else {
            let found = try readLines(crop, try reader.findLines(in: crop))
            setRegions(crop, nameRects: found.nameRects, otherRects: found.otherRects, keepGlyphs: key(found.names) == lastKey)
            names = found.names
        }
        reference = brightness
        size = (crop.width, crop.height)
        readCount += 1

        let key = key(names)
        if key != lastKey {
            // Confirm a new reading on the next frames before trusting it
            confirmLeft = Self.confirmReads
            backoff = 0
        } else {
            confirmLeft = max(0, confirmLeft - 1)
            if spacedOut { backoff = min(Self.safetyInterval, max(2, backoff * 2)) }
        }

        lastKey = key
        lastReadFrame = frameIndex
        reads.append((frameIndex, names))
    }

    /// Folds a reading so that spellings text recognition cannot tell apart count as the same text.
    private func key(_ names: [NameRead]) -> [String] {
        names.map { LookAlike.key($0.name) }
    }

    /// Reads lines of text in the box.
    ///
    /// - Returns: The names read with how sure the reader was of each, where they are, and where
    ///   other text (timecodes and the like) is.
    private func readLines(_ crop: FrameImage, _ rects: [PixelRect]) throws
        -> (names: [NameRead], nameRects: [PixelRect], otherRects: [PixelRect]) {
        var names: [NameRead] = [], nameRects: [PixelRect] = [], otherRects: [PixelRect] = []
        for rect in rects {
            let pad = max(4, BurnInPythonRules.floorDivide(rect.height, 6))
            let line = crop.cropped(to: PixelRect(left: max(0, rect.left - pad), top: max(0, rect.top - pad),
                                                  right: min(crop.width, rect.right + pad),
                                                  bottom: min(crop.height, rect.bottom + pad)))
            // A line with no pixels has nothing to read, and a real reader may not accept one
            let (text, confidence) = line.luma.isEmpty ? ("", 0) : try reader.readLine(in: line)
            let name = NameCleanup.clean(text)
            if name.isEmpty {
                otherRects.append(rect)
            } else {
                // The same name on two lines is one name, with the confidence of the first
                if !names.contains(where: { $0.name == name }) { names.append((name, confidence)) }
                nameRects.append(rect)
            }
        }
        return (names, nameRects, otherRects)
    }

    /// Remembers where the text is, and so where to look for changes.
    ///
    /// - Parameters:
    ///   - nameRects: Where the names are.
    ///   - otherRects: Where other text (timecodes and the like) is.
    ///   - keepGlyphs: The names are the same as at the last read, so keep what has been learned
    ///     about which pixels belong to them.
    private func setRegions(_ crop: FrameImage, nameRects: [PixelRect], otherRects: [PixelRect], keepGlyphs: Bool) {
        let width = crop.width, height = crop.height, brightness = crop.luma
        self.nameRects = nameRects

        /// The rows or columns of the box between two edges, which may lie outside it or be out of order.
        func span(_ from: Int, _ to: Int, limit: Int) -> Range<Int> {
            let start = min(max(from, 0), limit)
            return start..<min(max(to, start), limit)
        }

        // Set the brightness thresholds from the text just read
        var textLevel = Self.defaultTextLevel
        var lineHeight = height
        if !nameRects.isEmpty {
            var histogram = [Int](repeating: 0, count: 256)
            for rect in nameRects {
                for y in span(rect.top, rect.bottom, limit: height) {
                    for x in span(rect.left, rect.right, limit: width) { histogram[Int(brightness[y * width + x])] += 1 }
                }
            }
            textLevel = BurnInBrightness.percentile95(of: histogram) ?? Self.defaultTextLevel
            lineHeight = nameRects.map(\.height).max() ?? height
        }
        bright = BurnInBrightness.Cut(Self.brightLevel * textLevel)
        dark = BurnInBrightness.Cut(Self.darkLevel * textLevel)
        // About a quarter of one character's strokes
        let twelfth = Double(lineHeight) / 12
        minPixels = max(6, Int(twelfth * twelfth))

        // The pixels of the names: those well above the text threshold, so that video noise does
        // not carry them across it. Bright picture behind the text is in here too at first, and
        // drops out as it moves.
        let glyphCut = BurnInBrightness.Cut(Self.glyphLevel * textLevel)
        // With the same names as before, only pixels already followed can stay
        var allowed: [Bool]?
        if keepGlyphs, let known = self.glyphs {
            var followed = [Bool](repeating: false, count: width * height)
            for pixel in known { followed[pixel] = true }
            allowed = followed
        }
        var glyphs: [Int] = []
        var listed = [Bool](repeating: false, count: width * height)  // Name rectangles can overlap
        for rect in nameRects {
            for y in span(rect.top, rect.bottom, limit: height) {
                for x in span(rect.left, rect.right, limit: width) {
                    let pixel = y * width + x
                    if glyphCut.isAbove(brightness[pixel]), !listed[pixel], allowed?[pixel] ?? true {
                        listed[pixel] = true
                        glyphs.append(pixel)
                    }
                }
            }
        }
        self.glyphs = glyphs

        // Watch for new text across the full width of each row holding a name, since the next
        // name may be longer. With no name on screen, watch the whole box.
        var mask = [Bool](repeating: nameRects.isEmpty, count: width * height)
        for rect in nameRects {
            let pad = max(2, BurnInPythonRules.floorDivide(rect.height, 6))
            for y in span(rect.top - pad, rect.bottom + pad, limit: height) {
                for x in 0..<width { mask[y * width + x] = true }
            }
        }
        // Running timecodes change every frame; leave them out
        for rect in otherRects {
            let pad = max(2, BurnInPythonRules.floorDivide(rect.height, 6))
            for y in span(rect.top - pad, rect.bottom + pad, limit: height) {
                for x in span(rect.left - pad, rect.right + pad, limit: width) { mask[y * width + x] = false }
            }
        }
        checkMask = mask
        watchedRows = (0..<height).filter { row in mask[(row * width)..<((row + 1) * width)].contains(true) }
    }

    /// Sums the reads up into the names seen in this box.
    ///
    /// - Returns: The names to use, and those that were not read consistently enough to be trusted.
    public func sightings() -> (accepted: [Sighting], rejected: [Sighting]) {
        struct Total {
            var firstFrame: Int
            var framesSeen = 0
            var reads = 0
            var confidenceSum = 0.0
        }
        var names: [String] = []           // In the order first read
        var totals: [String: Total] = [:]
        var runs: [String: Int] = [:]      // Folded spelling to reads in a row up to the current read
        var longestRun: [String: Int] = [:]

        for (position, read) in reads.enumerated() {
            // A reading stands until the next read
            let nextFrame = position + 1 < reads.count ? reads[position + 1].frame : lastFrame + 1
            // Spellings text recognition cannot tell apart count towards the same run
            var current: [String: Int] = [:]
            for (name, _) in read.names {
                let key = LookAlike.key(name)
                current[key] = (runs[key] ?? 0) + 1
            }
            runs = current
            for (key, run) in runs { longestRun[key] = max(longestRun[key] ?? 0, run) }

            for (name, confidence) in read.names {
                if totals[name] == nil {
                    totals[name] = Total(firstFrame: read.frame)
                    names.append(name)
                }
                totals[name]?.framesSeen += nextFrame - read.frame
                totals[name]?.reads += 1
                totals[name]?.confidenceSum += confidence
            }
        }

        var accepted: [Sighting] = [], rejected: [Sighting] = []
        for name in names {
            guard let total = totals[name] else { continue }
            let sighting = Sighting(name: name, boxIndex: boxIndex, firstFrame: total.firstFrame, framesSeen: total.framesSeen,
                                    reads: total.reads, confidence: total.confidenceSum / Double(total.reads))
            if longestRun[LookAlike.key(name)] ?? 0 >= Self.minRun {
                accepted.append(sighting)
            } else {
                rejected.append(sighting)
            }
        }
        return (accepted, rejected)
    }
}

/// Reads the names in a burn-in box of a single frame.
///
/// - Returns: Each name found, with how sure the text reader was of it.
public func readBox(_ frame: FrameImage, box: Box, reader: any TextReader) throws -> [(name: String, confidence: Double)] {
    let tracker = BoxTracker(box: box, boxIndex: 0, reader: reader)
    try tracker.process(frameIndex: 0, frame: frame)
    return tracker.reads.first?.names ?? []
}
