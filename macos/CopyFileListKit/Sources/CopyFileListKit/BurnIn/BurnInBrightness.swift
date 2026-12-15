/// The brightness sums the box tracker needs, done the way the Python tool's libraries do them.
///
/// The Python tracker leans on numpy for the level of the text and on OpenCV for clearing specks.
/// Both have details (how a percentile falls between two pixels, what happens at the edge of an
/// image) that decide whether a box is read on a given frame, so they are reproduced exactly here.
enum BurnInBrightness {
    /// `numpy.percentile(pixels, 95)` for pixels given as a count of each of the 256 byte values.
    ///
    /// - Returns: The level, or `nil` when there are no pixels.
    static func percentile95(of histogram: [Int]) -> Double? {
        let count = histogram.reduce(0, +)
        guard count > 0 else { return nil }

        /// The pixel at a position, were the pixels sorted.
        func sorted(_ position: Int) -> Int {
            var passed = 0
            for (value, pixels) in histogram.enumerated() {
                passed += pixels
                if position < passed { return value }
            }
            return histogram.count - 1
        }

        // numpy's default method: the place 95% of the way along the sorted pixels, and when that
        // falls between two pixels, a value in proportion between them
        let place = Double(count - 1) * 0.95
        if place >= Double(count - 1) { return Double(sorted(count - 1)) }
        let lower = Int(place.rounded(.down))
        let share = place - Double(lower)
        let below = sorted(lower), above = sorted(lower + 1)
        let step = Double(above - below)
        // numpy works from whichever pixel is nearer, which rounds differently in the last place
        return share >= 0.5 ? Double(above) - step * (1 - share) : Double(below) + step * share
    }

    /// A brightness level, ready to compare pixels with.
    ///
    /// The levels the tracker uses are fractions, and every pixel of every frame is compared with
    /// them. Each level is turned once into the whole numbers that give the same answers, so the
    /// comparisons stay whole-number ones.
    struct Cut {
        /// The lowest pixel value that is above the level.
        private let firstAbove: Int
        /// The lowest pixel value that is not below the level.
        private let firstNotBelow: Int

        init(_ level: Double) {
            if level.isNaN {
                // Nothing compares as above or below a level that is not a number
                firstAbove = 256
                firstNotBelow = 0
            } else {
                firstAbove = level < 0 ? 0 : (level >= 255 ? 256 : Int(level.rounded(.down)) + 1)
                firstNotBelow = level <= 0 ? 0 : (level > 255 ? 256 : Int(level.rounded(.up)))
            }
        }

        /// Whether a pixel is brighter than the level.
        func isAbove(_ pixel: UInt8) -> Bool { Int(pixel) >= firstAbove }

        /// Whether a pixel is darker than the level.
        func isBelow(_ pixel: UInt8) -> Bool { Int(pixel) < firstNotBelow }
    }

    /// Clears isolated specks from a mask, as OpenCV's `morphologyEx(mask, MORPH_OPEN, 2x2 ones)` does.
    ///
    /// A pixel survives the first pass only if it and its neighbours above, to the left and
    /// diagonally up-left are all set; the second pass then sets every pixel that has a survivor
    /// in that same square. OpenCV anchors a two by two square at its bottom right, so what is
    /// kept ends up one pixel down and to the right, and neighbours beyond the edge of the image
    /// count as set in the first pass and as clear in the second. The tracker only counts the
    /// pixels left, but the count depends on both of those.
    ///
    /// The mask is given and returned as the places of its set pixels, counted row by row, since
    /// the masks the tracker makes are nearly empty.
    ///
    /// - Parameter pixels: The set pixels, each listed once, in any order.
    /// - Returns: The pixels set afterwards, each listed once.
    static func opened(_ pixels: [Int], width: Int, height: Int) -> [Int] {
        guard !pixels.isEmpty else { return [] }
        var isSet = [Bool](repeating: false, count: width * height)
        for pixel in pixels { isSet[pixel] = true }

        var kept: [Int] = []
        var isKept = [Bool](repeating: false, count: width * height)
        for pixel in pixels {
            let x = pixel % width, y = pixel / width
            guard x == 0 || isSet[pixel - 1], y == 0 || isSet[pixel - width],
                  x == 0 || y == 0 || isSet[pixel - width - 1] else { continue }
            for (right, down) in [(0, 0), (1, 0), (0, 1), (1, 1)] where x + right < width && y + down < height {
                let spread = pixel + down * width + right
                if !isKept[spread] {
                    isKept[spread] = true
                    kept.append(spread)
                }
            }
        }
        return kept
    }
}
