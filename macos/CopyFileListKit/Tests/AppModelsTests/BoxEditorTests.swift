import AppModels
import CopyFileListKit
import CoreGraphics
import Testing

/// Drawing and changing boxes on a picture of 640 by 360 points, after the preview tests of
/// `tests/test_burnin_gui.py`.
@Suite struct BoxEditorTests {
    private let picture = CGRect(x: 0, y: 0, width: 640, height: 360)

    private func drag(_ editor: inout BoxEditor, _ start: (Double, Double), _ end: (Double, Double), in picture: CGRect? = nil) {
        let picture = picture ?? self.picture
        editor.press(at: CGPoint(x: start.0, y: start.1), in: picture)
        editor.drag(to: CGPoint(x: end.0, y: end.1), in: picture)
        editor.release(at: CGPoint(x: end.0, y: end.1), in: picture)
    }

    private func rounded(_ box: Box?) -> [Double] {
        guard let box else { return [] }
        return [box.x, box.y, box.width, box.height].map { ($0 * 100).rounded() / 100 }
    }

    private func twelveBoxes() -> [Box] {
        (0..<12).map { Box(x: 0.05, y: 0.02 + 0.08 * Double($0), width: 0.3, height: 0.06) }
    }

    // MARK: Drawing

    @Test func draggingOnThePictureDrawsABox() {
        var editor = BoxEditor()
        drag(&editor, (64, 36), (320, 72))

        #expect(editor.boxes.map(rounded) == [[0.1, 0.1, 0.4, 0.1]])
        #expect(editor.selected == 0)
    }

    @Test func aBoxCanBeDrawnFromAnyCorner() {
        var editor = BoxEditor()
        drag(&editor, (320, 72), (64, 36))
        #expect(rounded(editor.boxes.first) == [0.1, 0.1, 0.4, 0.1])
    }

    @Test func aBoxBeingDrawnIsShownButIsNotInTheListUntilItIsFinished() {
        var editor = BoxEditor()
        editor.press(at: CGPoint(x: 64, y: 36), in: picture)
        editor.drag(to: CGPoint(x: 320, y: 72), in: picture)

        #expect(rounded(editor.drawing) == [0.1, 0.1, 0.4, 0.1])
        #expect(editor.boxes.isEmpty)

        editor.release(at: CGPoint(x: 320, y: 72), in: picture)
        #expect(editor.drawing == nil)
        #expect(editor.boxes.count == 1)
    }

    @Test func aDragThatLeavesThePictureStopsAtItsEdge() {
        var editor = BoxEditor()
        drag(&editor, (576, 324), (900, 700))
        #expect(rounded(editor.boxes.first) == [0.9, 0.9, 0.1, 0.1])
    }

    @Test func aClickDoesNotMakeABoxAndDropsTheSelection() {
        var editor = BoxEditor(boxes: [Box(x: 0.5, y: 0.5, width: 0.2, height: 0.1)])
        editor.select(0)
        drag(&editor, (100, 100), (102, 101))

        #expect(editor.boxes.count == 1)
        #expect(editor.selected == nil)
    }

    @Test func aPressBesideThePictureDrawsNothing() {
        // A wide window leaves bars at the sides of the picture
        let picture = CGRect(x: 100, y: 0, width: 640, height: 360)
        var editor = BoxEditor()
        drag(&editor, (20, 100), (400, 200), in: picture)
        #expect(editor.boxes.isEmpty)
    }

    @Test func noMoreThanTwelveBoxesCanBeDrawn() {
        var editor = BoxEditor()
        var refused: [Int] = []
        for index in 0..<13 {
            let left = Double(20 + 320 * (index % 2)), top = Double(10 + 50 * (index / 2))
            if !editor.press(at: CGPoint(x: left, y: top), in: picture) { refused.append(index) }
            editor.release(at: CGPoint(x: left + 180, y: top + 30), in: picture)
        }
        #expect(editor.boxes.count == 12)
        #expect(refused == [12])
    }

    // MARK: Changing

    @Test func aBoxCanBeMovedResizedAndDeleted() {
        var editor = BoxEditor()
        drag(&editor, (64, 36), (320, 72))

        drag(&editor, (192, 54), (256, 90))  // The middle of the box
        #expect(rounded(editor.boxes.first) == [0.2, 0.2, 0.4, 0.1])

        drag(&editor, (384, 108), (448, 144))  // Its bottom right corner
        #expect(rounded(editor.boxes.first) == [0.2, 0.2, 0.5, 0.2])

        editor.deleteSelected()
        #expect(editor.boxes.isEmpty)
        #expect(editor.selected == nil)
    }

    @Test(arguments: [
        (corner: (128.0, 72.0), to: (64.0, 36.0), expected: [0.1, 0.1, 0.5, 0.3]),
        (corner: (384.0, 72.0), to: (448.0, 36.0), expected: [0.2, 0.1, 0.5, 0.3]),
        (corner: (128.0, 144.0), to: (64.0, 180.0), expected: [0.1, 0.2, 0.5, 0.3]),
        (corner: (384.0, 144.0), to: (448.0, 180.0), expected: [0.2, 0.2, 0.5, 0.3]),
    ])
    func draggingACornerKeepsTheOppositeOneInPlace(corner: (Double, Double), to end: (Double, Double), expected: [Double]) {
        var editor = BoxEditor(boxes: [Box(x: 0.2, y: 0.2, width: 0.4, height: 0.2)])
        editor.select(0)
        drag(&editor, corner, end)
        #expect(rounded(editor.boxes.first) == expected)
    }

    @Test func aBoxCannotBeMovedOutOfThePicture() {
        var editor = BoxEditor(boxes: [Box(x: 0.2, y: 0.2, width: 0.4, height: 0.2)])
        drag(&editor, (256, 108), (2000, -500))
        #expect(rounded(editor.boxes.first) == [0.6, 0, 0.4, 0.2])
    }

    @Test func aBoxShrunkToNothingKeepsASmallestSizeInsideThePicture() throws {
        // The bottom right corner of the picture: growing the box back must not push it outside
        var editor = BoxEditor(boxes: [Box(x: 0.8, y: 0.8, width: 0.2, height: 0.2)])
        editor.select(0)
        drag(&editor, (512, 288), (640, 360))

        let box = try #require(editor.boxes.first)
        #expect(abs(box.width - BoxEditor.minimumSize) < 1e-9 && abs(box.height - BoxEditor.minimumSize) < 1e-9)
        #expect(box.x + box.width <= 1 + 1e-9 && box.y + box.height <= 1 + 1e-9)
    }

    @Test func pressingABoxSelectsItAndTheSelectedOneComesFirstWhereTwoOverlap() {
        let boxes = [Box(x: 0.1, y: 0.1, width: 0.4, height: 0.4), Box(x: 0.3, y: 0.3, width: 0.4, height: 0.4)]
        var editor = BoxEditor(boxes: boxes)
        let overlap = CGPoint(x: 0.4 * 640, y: 0.4 * 360)

        #expect(editor.target(at: overlap, in: picture) == .box(0))
        editor.select(1)
        #expect(editor.target(at: overlap, in: picture) == .box(1))
    }

    @Test func whatAPressWouldDoDependsOnWhatIsUnderIt() {
        var editor = BoxEditor(boxes: [Box(x: 0.2, y: 0.2, width: 0.4, height: 0.2)])
        let corner = CGPoint(x: 128, y: 72)
        // The corners can be dragged only on the selected box, where they are drawn
        #expect(editor.target(at: corner, in: picture) == .box(0))
        editor.select(0)
        #expect(editor.target(at: corner, in: picture) == .corner(right: false, bottom: false))
        #expect(editor.target(at: CGPoint(x: 384, y: 144), in: picture) == .corner(right: true, bottom: true))
        #expect(editor.target(at: CGPoint(x: 600, y: 300), in: picture) == .picture)
        #expect(editor.target(at: CGPoint(x: 700, y: 300), in: picture) == .outside)
    }

    @Test func selectingABoxThatIsNotThereSelectsNone() {
        var editor = BoxEditor(boxes: [Box(x: 0.2, y: 0.2, width: 0.4, height: 0.2)])
        editor.select(4)
        #expect(editor.selected == nil)
    }

    @Test func replacingTheBoxesDropsTheSelection() {
        var editor = BoxEditor(boxes: twelveBoxes())
        editor.select(11)
        editor.replaceBoxes(with: [Box(x: 0.2, y: 0.2, width: 0.4, height: 0.2)])
        #expect(editor.boxes.count == 1)
        #expect(editor.selected == nil)
    }

    // MARK: Where things are drawn

    @Test func thePictureKeepsItsShapeInTheMiddleOfItsArea() {
        let wide = BoxEditor.pictureRect(for: CGSize(width: 1920, height: 1080), in: CGSize(width: 1000, height: 360))
        #expect(wide == CGRect(x: 180, y: 0, width: 640, height: 360))
        let tall = BoxEditor.pictureRect(for: CGSize(width: 1920, height: 1080), in: CGSize(width: 640, height: 500))
        #expect(tall == CGRect(x: 0, y: 70, width: 640, height: 360))
        #expect(BoxEditor.pictureRect(for: .zero, in: CGSize(width: 640, height: 500)) == .zero)
    }

    @Test func numberTagsOfBoxesStackedAtTheTopOfThePictureDoNotCoverEachOther() {
        // The first box has no room above it for its tag, and the second sits right under it
        let boxes = [Box(x: 0.05, y: 0.02, width: 0.4, height: 0.1), Box(x: 0.05, y: 0.14, width: 0.4, height: 0.1)]
        let tags = boxes.enumerated().map { BoxEditor.tagRect(for: $1, number: $0 + 1, in: picture) }
        #expect(!tags[0].intersects(tags[1]))
    }

    @Test func theTagOfABoxAsTallAsThePictureIsStillInsideIt() {
        let tag = BoxEditor.tagRect(for: Box(x: 0, y: 0, width: 1, height: 1), number: 1, in: picture)
        #expect(picture.contains(tag))
    }

    @Test func aNumberTagIsWideEnoughForTwoDigits() {
        let box = Box(x: 0.05, y: 0.5, width: 0.2, height: 0.04)
        #expect(BoxEditor.tagRect(for: box, number: 10, in: picture).width > BoxEditor.tagRect(for: box, number: 9, in: picture).width)
    }

    @Test func eachOfTwelveBoxesHasItsOwnColour() {
        #expect(Set((0..<Box.maxCount).map(BoxEditor.colour(ofBox:))).count == 12)
    }
}
