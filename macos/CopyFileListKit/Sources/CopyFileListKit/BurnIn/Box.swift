import Foundation

/// Where a burned-in name sits in the frame, as fractions of the frame's width and height.
///
/// `x` and `y` are the left and top edges, measured from the top left corner of the frame.
public struct Box: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Why a burn-in box, or a set of them, cannot be used. The messages are the Python tool's.
public enum BoxError: LocalizedError, Equatable, Sendable {
    /// The text is not four numbers separated by commas.
    case notFourNumbers(String)
    /// The numbers are not fractions of the frame.
    case notFractions(String)
    /// The box reaches past the right or bottom edge of the frame.
    case outsideFrame(String)
    /// More boxes were given than one scan can read.
    case tooMany(count: Int)

    public var errorDescription: String? {
        switch self {
        case .notFourNumbers(let text):
            "Burn-in box must be four numbers X,Y,W,H: \(text)"
        case .notFractions(let text):
            "Burn-in box values must be fractions of the frame between 0 and 1: \(text)"
        case .outsideFrame(let text):
            "Burn-in box extends outside the frame: \(text)"
        case .tooMany(let count):
            "At most \(Box.maxCount) burn-in boxes can be scanned, but \(count) were given"
        }
    }
}

extension Box {
    /// The most boxes that can be scanned in one video.
    ///
    /// Each box adds to the time a scan takes, so the limit also keeps a scan from running far
    /// longer than the video itself.
    public static let maxCount = 12

    /// Reads a box written as "X,Y,W,H" in fractions of the frame, for example "0.02,0.03,0.40,0.08".
    ///
    /// - Throws: `BoxError` if the text is not four numbers describing an area inside the frame.
    public init(parsing text: String) throws {
        let parts = BurnInPythonRules.pieces(of: text, separatedBy: ",")
        guard parts.count == 4 else { throw BoxError.notFourNumbers(text) }
        var numbers: [Double] = []
        for part in parts {
            guard let number = BurnInPythonRules.float(part) else { throw BoxError.notFourNumbers(text) }
            numbers.append(number)
        }
        let (x, y, width, height) = (numbers[0], numbers[1], numbers[2], numbers[3])

        guard x >= 0, x < 1, y >= 0, y < 1, width > 0, height > 0 else { throw BoxError.notFractions(text) }
        // A little over the edge is allowed, for the rounding in boxes that reach it
        if x + width > 1.001 || y + height > 1.001 { throw BoxError.outsideFrame(text) }
        self.init(x: x, y: y, width: min(width, 1 - x), height: min(height, 1 - y))
    }

    /// The box as "X,Y,W,H" with four decimal places, the form `init(parsing:)` reads.
    public var formatted: String {
        [x, y, width, height].map { String(format: "%.4f", $0) }.joined(separator: ",")
    }

    /// Checks that there are no more boxes than can be scanned.
    ///
    /// - Throws: `BoxError.tooMany` if there are more than `maxCount`.
    public static func validate(_ boxes: [Box]) throws {
        if boxes.count > maxCount { throw BoxError.tooMany(count: boxes.count) }
    }

    /// The box as pixel edges in a frame of the given size, kept inside the frame and never empty.
    public func pixelRect(frameWidth: Int, frameHeight: Int) -> PixelRect {
        let left = max(0, min(frameWidth - 1, BurnInPythonRules.round(x * Double(frameWidth))))
        let top = max(0, min(frameHeight - 1, BurnInPythonRules.round(y * Double(frameHeight))))
        let right = max(left + 1, min(frameWidth, BurnInPythonRules.round((x + width) * Double(frameWidth))))
        let bottom = max(top + 1, min(frameHeight, BurnInPythonRules.round((y + height) * Double(frameHeight))))
        return PixelRect(left: left, top: top, right: right, bottom: bottom)
    }

    /// Makes a box from pixel edges in a frame of the given size, kept inside the frame.
    ///
    /// The edges may be given in either order and may lie outside the frame.
    public static func fromPixels(left: Double, top: Double, right: Double, bottom: Double,
                                  frameWidth: Int, frameHeight: Int) -> Box {
        let width = Double(frameWidth), height = Double(frameHeight)
        let (low, high) = ordered(inside(left, limit: width), inside(right, limit: width))
        let (upper, lower) = ordered(inside(top, limit: height), inside(bottom, limit: height))
        return Box(x: low / width, y: upper / height, width: (high - low) / width, height: (lower - upper) / height)
    }

    /// An edge moved inside the frame. Written as Python's `max(0.0, min(limit, edge))` works,
    /// which matters only for a negative zero: it becomes a plain zero.
    private static func inside(_ edge: Double, limit: Double) -> Double {
        let capped = edge < limit ? edge : limit
        return capped > 0 ? capped : 0
    }

    private static func ordered(_ first: Double, _ second: Double) -> (Double, Double) {
        second < first ? (second, first) : (first, second)
    }
}
