import CopyFileListKit
import CoreGraphics

/// The burn-in boxes drawn on a picture, and what pressing and dragging on it does to them.
///
/// Boxes are kept as fractions of the frame, so they stay where they are when the window is
/// resized. Points and rectangles are in the window's points, and `picture` is always the part of
/// the window the frame is drawn in.
nonisolated public struct BoxEditor: Equatable, Sendable {
    /// What is under a point.
    public enum Target: Equatable, Sendable {
        /// A corner of the selected box, which resizes it.
        case corner(right: Bool, bottom: Bool)
        /// A box, by its place in the list. Dragging moves it.
        case box(Int)
        /// The picture itself, where dragging draws a new box.
        case picture
        case outside
    }

    private enum Drag: Equatable, Sendable {
        case drawing(from: CGPoint)
        case moving(from: CGPoint, original: Box)
        /// Resizing: the corner opposite the one being dragged stays where it is.
        case resizing(fixed: CGPoint)
    }

    /// The smallest side a box can have, as a fraction of the frame.
    public static let minimumSize = 0.01

    /// The size in points of the squares drawn on the corners of the selected box. A press this
    /// close to a corner takes hold of it.
    public static let handleSize: CGFloat = 10

    public private(set) var boxes: [Box]

    /// The place in the list of the box that Delete would remove.
    public private(set) var selected: Int?

    /// The box being drawn. It joins the list when the button is let go, if it is big enough to be
    /// more than a click.
    public private(set) var drawing: Box?

    private var drag: Drag?

    public init(boxes: [Box] = []) {
        self.boxes = boxes
    }

    // MARK: The list

    public mutating func select(_ index: Int?) {
        selected = index.flatMap { boxes.indices.contains($0) ? $0 : nil }
    }

    public mutating func deleteSelected() {
        guard let selected else { return }
        boxes.remove(at: selected)
        self.selected = nil
        drag = nil
    }

    public mutating func replaceBoxes(with boxes: [Box]) {
        self = BoxEditor(boxes: boxes)
    }

    // MARK: Pressing and dragging

    /// What a press at a point would take hold of. Where boxes overlap the selected one comes first.
    public func target(at point: CGPoint, in picture: CGRect) -> Target {
        if let selected {
            let rect = Self.rect(of: boxes[selected], in: picture)
            for (right, x) in [(false, rect.minX), (true, rect.maxX)] {
                for (bottom, y) in [(false, rect.minY), (true, rect.maxY)]
                where abs(point.x - x) <= Self.handleSize && abs(point.y - y) <= Self.handleSize {
                    return .corner(right: right, bottom: bottom)
                }
            }
            if rect.contains(point) { return .box(selected) }
        }
        if let index = boxes.firstIndex(where: { Self.rect(of: $0, in: picture).contains(point) }) {
            return .box(index)
        }
        return picture.contains(point) ? .picture : .outside
    }

    /// Starts a drag.
    ///
    /// - Returns: False if a new box was asked for and there are already as many as can be scanned.
    @discardableResult
    public mutating func press(at point: CGPoint, in picture: CGRect) -> Bool {
        drag = nil
        drawing = nil
        let start = Self.fraction(point, of: picture)
        switch target(at: point, in: picture) {
        case .corner(let right, let bottom):
            guard let selected else { return true }
            let box = boxes[selected]
            drag = .resizing(fixed: CGPoint(x: right ? box.x : box.x + box.width, y: bottom ? box.y : box.y + box.height))
        case .box(let index):
            selected = index
            drag = .moving(from: start, original: boxes[index])
        case .picture:
            guard boxes.count < Box.maxCount else { return false }
            selected = nil
            drag = .drawing(from: start)
        case .outside:
            break
        }
        return true
    }

    /// Moves, resizes or draws the box being dragged so that it follows the pointer.
    public mutating func drag(to point: CGPoint, in picture: CGRect) {
        let now = Self.fraction(point, of: picture)
        switch drag {
        case .drawing(let start):
            drawing = Self.box(between: start, and: now)
        case .moving(let start, let original):
            guard let selected else { return }
            boxes[selected].x = min(1 - original.width, max(0, original.x + (now.x - start.x)))
            boxes[selected].y = min(1 - original.height, max(0, original.y + (now.y - start.y)))
        case .resizing(let fixed):
            guard let selected else { return }
            boxes[selected] = Self.box(between: fixed, and: now)
        case nil:
            break
        }
    }

    /// Ends a drag where the button was let go.
    public mutating func release(at point: CGPoint, in picture: CGRect) {
        drag(to: point, in: picture)
        defer {
            drag = nil
            drawing = nil
        }
        switch drag {
        case .drawing:
            // A click or a tiny drag is not a box
            guard let drawing, drawing.width >= Self.minimumSize, drawing.height >= Self.minimumSize else { return }
            boxes.append(drawing)
            selected = boxes.count - 1
        case .resizing:
            guard let selected else { return }
            var box = boxes[selected]
            box.width = max(box.width, Self.minimumSize)
            box.height = max(box.height, Self.minimumSize)
            box.x = min(box.x, 1 - box.width)
            box.y = min(box.y, 1 - box.height)
            boxes[selected] = box
        case .moving, nil:
            break
        }
    }

    private static func box(between first: CGPoint, and second: CGPoint) -> Box {
        Box(x: min(first.x, second.x), y: min(first.y, second.y), width: abs(second.x - first.x), height: abs(second.y - first.y))
    }

    /// A point as fractions of the picture, kept inside it.
    private static func fraction(_ point: CGPoint, of picture: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (point.x - picture.minX) / max(1, picture.width))),
                y: min(1, max(0, (point.y - picture.minY) / max(1, picture.height))))
    }

    // MARK: Where things are drawn

    /// The part of an area a frame is drawn in: as large as fits, in the middle, keeping its shape.
    public static func pictureRect(for frame: CGSize, in area: CGSize) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return .zero }
        let scale = min(area.width / frame.width, area.height / frame.height)
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height)
    }

    public static func rect(of box: Box, in picture: CGRect) -> CGRect {
        CGRect(x: picture.minX + box.x * picture.width, y: picture.minY + box.y * picture.height,
               width: box.width * picture.width, height: box.height * picture.height)
    }

    /// Where the number of a box is drawn.
    ///
    /// The tag sits above the top left corner of the box so that it does not cover the name. A box
    /// at the top of the frame has no room there, so its tag goes under its bottom right corner,
    /// clear of the tag of a box stacked right below it. A box with no room there either has its
    /// tag inside, at the top right, since names start at the left.
    public static func tagRect(for box: Box, number: Int, in picture: CGRect) -> CGRect {
        let rect = rect(of: box, in: picture)
        let size = CGSize(width: number < 10 ? 22 : 30, height: 20)
        if rect.minY - size.height >= picture.minY {
            return CGRect(origin: CGPoint(x: rect.minX, y: rect.minY - size.height), size: size)
        }
        let top = rect.maxY + size.height <= picture.maxY ? rect.maxY : rect.minY
        return CGRect(origin: CGPoint(x: rect.maxX - size.width, y: top), size: size)
    }

    /// The colour of a box's outline and of its row in the list, as `0xRRGGBB`.
    ///
    /// They are the Python tool's: one for each box, all light enough to show against a dark
    /// picture and to carry black text.
    public static func colour(ofBox index: Int) -> UInt32 {
        colours[index % colours.count]
    }

    private static let colours: [UInt32] = [0xFFCC00, 0x00D0FF, 0xFF5FA2, 0x7DFF6A, 0xFF8C1A, 0xB18CFF,
                                            0x00E6B0, 0xFF5A4F, 0xC8F03C, 0x6EA8FF, 0xF0A0FF, 0xE6E6E6]
}
