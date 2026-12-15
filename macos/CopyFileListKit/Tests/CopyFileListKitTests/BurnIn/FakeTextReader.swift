import CopyFileListKit
import Foundation

/// Stands in for text recognition: finds and "reads" the blocks drawn by `PretendFrames.text`.
///
/// It works as the `FakeEngine` of `tests/burnin_helpers.py` does. Anything brighter than
/// `PretendFrames.readerLevel` is text to it. It finds the outermost shapes, as OpenCV's outer
/// contours do, and reads a shape by looking its pattern up among the texts it was told about.
final class FakeTextReader: TextReader, @unchecked Sendable {
    /// Pattern of a block, as bytes of 0 and 255 row by row, to the text it stands for.
    private let known: [[UInt8]: String]
    private let misread: ((String) -> String)?
    private let lock = NSLock()
    private var finds = 0
    private var reads = 0

    /// - Parameters:
    ///   - texts: Every text the frames may hold.
    ///   - misread: Called with each text read, and returns what the reader reports instead.
    init(_ texts: [String], misread: ((String) -> String)? = nil) {
        known = Dictionary(texts.map { (PretendFrames.text($0).luma, $0) }, uniquingKeysWith: { first, _ in first })
        self.misread = misread
    }

    /// A reader for blocks drawn somewhere else, such as by the Python helpers.
    ///
    /// - Parameter blocks: The pattern of each block, as bytes of 0 and 255 row by row, and its text.
    init(blocks: [[UInt8]: String], misread: ((String) -> String)? = nil) {
        known = blocks
        self.misread = misread
    }

    /// How many times `findLines` has been called.
    var findCalls: Int { lock.withLock { finds } }

    /// How many times `readLine` has been called.
    var readCalls: Int { lock.withLock { reads } }

    func findLines(in image: FrameImage) -> [PixelRect] {
        lock.withLock { finds += 1 }
        return find(image)
    }

    func readLine(in image: FrameImage) -> (text: String, confidence: Double) {
        lock.withLock { reads += 1 }
        return read(image)
    }

    func findText(in image: FrameImage) -> [TextLine] {
        find(image).compactMap { rect in
            let (text, confidence) = read(image.cropped(to: rect))
            return text.isEmpty ? nil : TextLine(rect: rect, text: text, confidence: confidence)
        }
    }

    // MARK: Finding

    /// The bounds of each outermost shape, top to bottom, then left to right.
    ///
    /// Pixels that touch, corners included, are one shape. A shape lying in a hole of another is
    /// not found on its own, which is what OpenCV's `RETR_EXTERNAL` gives the Python helper.
    private func find(_ image: FrameImage) -> [PixelRect] {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return [] }
        let text = image.luma.map { $0 > PretendFrames.readerLevel }

        // The background that reaches the edge of the image, moving up, down and sideways only
        var outside = [Bool](repeating: false, count: width * height)
        var pending: [Int] = []
        func reach(_ x: Int, _ y: Int) {
            guard (0..<width).contains(x), (0..<height).contains(y) else { return }
            let index = y * width + x
            if !text[index], !outside[index] {
                outside[index] = true
                pending.append(index)
            }
        }
        for x in 0..<width {
            reach(x, 0)
            reach(x, height - 1)
        }
        for y in 0..<height {
            reach(0, y)
            reach(width - 1, y)
        }
        while let index = pending.popLast() {
            let x = index % width, y = index / width
            reach(x - 1, y)
            reach(x + 1, y)
            reach(x, y - 1)
            reach(x, y + 1)
        }

        func isOutside(_ x: Int, _ y: Int) -> Bool {
            guard (0..<width).contains(x), (0..<height).contains(y) else { return true }
            return outside[y * width + x]
        }

        var visited = [Bool](repeating: false, count: width * height)
        var rects: [PixelRect] = []
        for start in 0..<(width * height) where text[start] && !visited[start] {
            var rect = PixelRect(left: width, top: height, right: 0, bottom: 0)
            var outermost = false
            var shape = [start]
            visited[start] = true
            while let index = shape.popLast() {
                let x = index % width, y = index / width
                rect = rect.union(PixelRect(left: x, top: y, right: x + 1, bottom: y + 1))
                if isOutside(x - 1, y) || isOutside(x + 1, y) || isOutside(x, y - 1) || isOutside(x, y + 1) {
                    outermost = true
                }
                for nextY in max(0, y - 1)...min(height - 1, y + 1) {
                    for nextX in max(0, x - 1)...min(width - 1, x + 1) {
                        let next = nextY * width + nextX
                        if text[next], !visited[next] {
                            visited[next] = true
                            shape.append(next)
                        }
                    }
                }
            }
            if outermost { rects.append(rect) }
        }
        return rects.sorted { ($0.top, $0.left, $0.right, $0.bottom) < ($1.top, $1.left, $1.right, $1.bottom) }
    }

    // MARK: Reading

    /// Reads the one block in an image: everything bright in it, taken together.
    private func read(_ image: FrameImage) -> (text: String, confidence: Double) {
        let width = image.width
        var bounds: PixelRect?
        for (index, level) in image.luma.enumerated() where level > PretendFrames.readerLevel {
            let pixel = PixelRect(left: index % width, top: index / width, right: index % width + 1, bottom: index / width + 1)
            bounds = bounds?.union(pixel) ?? pixel
        }
        guard let bounds else { return ("", 0) }

        let block = image.cropped(to: bounds).luma.map { $0 > PretendFrames.readerLevel ? PretendFrames.textLevel : 0 }
        guard var text = known[block] else { return ("", 0) }
        if let misread { text = misread(text) }
        return (text, text.isEmpty ? 0 : 0.99)
    }
}
