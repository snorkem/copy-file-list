/// A rectangle in pixels. `right` and `bottom` are one past the last pixel inside it.
public struct PixelRect: Sendable, Hashable {
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Int { right - left }
    public var height: Int { bottom - top }

    /// The smallest rectangle holding both this rectangle and another.
    public func union(_ other: PixelRect) -> PixelRect {
        PixelRect(left: min(left, other.left), top: min(top, other.top),
                  right: max(right, other.right), bottom: max(bottom, other.bottom))
    }

    /// Groups pieces of text that sit side by side on the same row.
    ///
    /// Text recognition often splits a file name at underscores or spaces. Pieces on the same row
    /// belong together unless the gap between them is wide enough to mean they are separate fields.
    ///
    /// - Returns: Groups of indexes into `pieces`, each ordered left to right.
    public static func groupPieces(_ pieces: [PixelRect]) -> [[Int]] {
        var groups: [(bounds: PixelRect, indexes: [Int])] = []
        let leftToRight = BurnInPythonRules.sorted(Array(pieces.indices)) { pieces[$0].left < pieces[$1].left }
        for index in leftToRight {
            let piece = pieces[index]
            let joined = groups.firstIndex { group in
                let line = group.bounds
                let overlap = min(piece.bottom, line.bottom) - max(piece.top, line.top)
                let sameRow = Double(overlap) > 0.5 * Double(min(piece.height, line.height))
                let gap = piece.left - line.right
                return sameRow && Double(gap) < 1.5 * Double(max(piece.height, line.height))
            }
            if let joined {
                groups[joined].bounds = groups[joined].bounds.union(piece)
                groups[joined].indexes.append(index)
            } else {
                groups.append((piece, [index]))
            }
        }
        return groups.map(\.indexes)
    }

    /// Joins pieces of text into lines, sorted top to bottom, then left to right.
    public static func groupIntoLines(_ pieces: [PixelRect]) -> [PixelRect] {
        let lines = groupPieces(pieces).map { indexes in
            indexes.dropFirst().reduce(pieces[indexes[0]]) { $0.union(pieces[$1]) }
        }
        return BurnInPythonRules.sorted(lines) { ($0.top, $0.left) < ($1.top, $1.left) }
    }
}

/// A line of text found in an image.
public struct TextLine: Sendable, Equatable {
    /// Where the line is in the image.
    public var rect: PixelRect
    public var text: String
    /// How sure the reader is of the text, from 0 to 1.
    public var confidence: Double

    public init(rect: PixelRect, text: String, confidence: Double) {
        self.rect = rect
        self.text = text
        self.confidence = confidence
    }
}
