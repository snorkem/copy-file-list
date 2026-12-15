import CopyFileListKit
import Foundation

/// Pretend text and pretend frames for the burn-in tests, after `tests/burnin_helpers.py`.
///
/// A line of text is stood in for by a block: an outline around a pattern that only that text
/// has. The pretend text reader recognises the blocks, so the burn-in rules can be tested without
/// real text recognition.
enum PretendFrames {
    /// Brightness of pretend text.
    static let textLevel: UInt8 = 255
    /// The level above which the pretend text reader sees text.
    static let readerLevel: UInt8 = 240

    static let frameWidth = 640
    static let frameHeight = 360

    /// A position in a frame, from its top left corner.
    typealias Position = (x: Int, y: Int)

    /// Draws the block that stands for a line of text.
    ///
    /// The block is `textLevel` where the "text" is and 0 elsewhere, and its width grows with the
    /// length of the text: twelve pixels a byte. The pattern is not the one numpy gives the Python
    /// tests, and does not need to be. It is made of four-pixel cells, eighteen to a byte of the
    /// text: eight of them spell the byte, so no two texts can share a pattern, and the rest come
    /// from a generator seeded by the whole text, so one changed character changes cells all over.
    static func text(_ text: String, height: Int = 24) -> FrameImage {
        let bytes = Array(text.utf8)
        precondition(!bytes.isEmpty && height >= 8, "Pretend text needs some text and some height")
        let rows = height / 4, columns = 3 * bytes.count
        let width = 4 * columns, blockHeight = 4 * rows

        // FNV-1a of the text seeds a SplitMix64 generator
        var state = bytes.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        func nextBit() -> Bool {
            state &+= 0x9E3779B97F4A7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58476D1CE4E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D049BB133111EB
            return (mixed ^ (mixed >> 31)) & 1 == 1
        }

        var luma = [UInt8](repeating: 0, count: width * blockHeight)
        for row in 0..<rows {
            for column in 0..<columns {
                let byte = bytes[column / 3], cell = row * 3 + column % 3
                let random = nextBit()
                let lit = cell < 8 ? (byte >> UInt8(cell)) & 1 == 1 : random
                guard lit else { continue }
                for y in (4 * row)..<(4 * row + 4) {
                    for x in (4 * column)..<(4 * column + 4) { luma[y * width + x] = textLevel }
                }
            }
        }
        for x in 0..<width {
            luma[x] = textLevel
            luma[(blockHeight - 1) * width + x] = textLevel
        }
        for y in 0..<blockHeight {
            luma[y * width] = textLevel
            luma[y * width + width - 1] = textLevel
        }
        return FrameImage(width: width, height: blockHeight, luma: luma)
    }

    /// A frame of one brightness all over.
    static func blank(level: UInt8 = 0, width: Int = frameWidth, height: Int = frameHeight) -> FrameImage {
        FrameImage(width: width, height: height, luma: [UInt8](repeating: level, count: width * height))
    }

    /// Builds a frame holding pretend text.
    ///
    /// - Parameters:
    ///   - texts: Each text and the position it is drawn at.
    ///   - background: The frame to draw on, which is left as it was. Black if not given.
    static func frame(_ texts: [(position: Position, text: String)], background: FrameImage? = nil) -> FrameImage {
        let background = background ?? blank()
        var luma = background.luma
        for (position, text) in texts {
            let block = self.text(text)
            for y in 0..<block.height where (0..<background.height).contains(position.y + y) {
                for x in 0..<block.width where (0..<background.width).contains(position.x + x) {
                    // Only the bright pixels are drawn, so the picture shows through the rest
                    if block.luma[y * block.width + x] > 0 {
                        luma[(position.y + y) * background.width + position.x + x] = textLevel
                    }
                }
            }
        }
        return FrameImage(width: background.width, height: background.height, luma: luma)
    }

    /// Where `frame` puts a text.
    static func rect(of text: String, at position: Position) -> PixelRect {
        let block = self.text(text)
        return PixelRect(left: position.x, top: position.y, right: position.x + block.width, bottom: position.y + block.height)
    }

    /// Pretend frames with one more name field than can be scanned.
    ///
    /// - Returns: 40 frames holding 13 rows of names that change once, and every name in them.
    static func thirteenNameFields() -> (frames: [FrameImage], names: [String]) {
        let rows = (0..<13).map { 3 + 27 * $0 }
        let names = rows.map { row in ["A", "B"].map { String(format: "R%03d_\($0).mov", row) } }
        let shots = (0..<2).map { shot in
            frame(zip(rows, names).map { (position: (x: 40, y: $0), text: $1[shot]) })
        }
        return ((0..<40).map { shots[$0 / 20] }, names.flatMap { $0 })
    }
}
