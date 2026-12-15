import AppModels
import CopyFileListKit
import CoreGraphics
import Foundation
import Testing

/// The window for setting the burn-in boxes, after the box dialog tests of `tests/test_burnin_gui.py`.
@Suite struct BurnInBoxesTests {
    private let file = URL(fileURLWithPath: "/Volumes/Edit/reference.mov")
    private let first = Box(x: 0.1, y: 0.1, width: 0.4, height: 0.1)
    private let second = Box(x: 0.1, y: 0.8, width: 0.5, height: 0.1)
    private let picture = CGRect(x: 0, y: 0, width: 640, height: 360)

    private func opened(_ video: FakeBoxesVideo, boxes: [Box] = []) async -> BurnInBoxes {
        let model = BurnInBoxes(video: file, boxes: boxes, readDelay: .zero) { _ in video }
        await model.open().value
        #expect(await eventually { model.frame != nil })
        return model
    }

    private func draw(_ model: BurnInBoxes, from start: CGPoint, to end: CGPoint) {
        model.press(at: start, in: picture)
        model.drag(to: end, in: picture)
        model.release(at: end, in: picture)
    }

    // MARK: Opening and looking through the video

    @Test func opensInTheMiddleOfTheVideoWithTheBoxesItWasGiven() async {
        // A burn-in is more likely in the middle than on the first frame
        let model = await opened(FakeBoxesVideo(), boxes: [first])
        #expect(model.state == .ready)
        #expect(model.frameIndex == 6)
        #expect(model.frame?.index == 6)
        #expect(model.positionText == "00:00:00:06  (frame 7 of 12)")
        #expect(model.boxes == [first])
        #expect(model.boxes.map(\.formatted) == ["0.1000,0.1000,0.4000,0.1000"])
    }

    @Test func aVideoThatCannotBeOpenedSaysWhy() async {
        let model = BurnInBoxes(video: file, boxes: [], readDelay: .zero) { url in
            throw VideoError.noPicture(path: url.path)
        }
        #expect(model.state == .opening)
        await model.open().value
        #expect(model.state == .failed("Could not open video file: /Volumes/Edit/reference.mov\nThe file has no picture in it."))
        #expect(model.frame == nil)
    }

    @Test func anotherFrameCanBeShown() async {
        let model = await opened(FakeBoxesVideo())
        model.show(frame: 3)
        #expect(model.frameIndex == 3)
        #expect(await eventually { model.frame?.index == 3 })
        #expect(model.positionText == "00:00:00:03  (frame 4 of 12)")

        model.step(by: 1)
        #expect(model.frameIndex == 4)
        model.step(by: -10)
        #expect(model.frameIndex == 0)
        model.show(frame: 400)
        #expect(model.frameIndex == 11)
    }

    @Test func draggingTheSliderShowsWhereItStopsWithoutDecodingEveryFrameOnTheWay() async {
        let video = FakeBoxesVideo(frameCount: 2000, frameDelay: .milliseconds(20))
        let model = await opened(video)
        for index in 0...1500 { model.show(frame: index) }

        #expect(await eventually { model.frame?.index == 1500 })
        #expect(video.framesAsked.count <= 4, "\(video.framesAsked)")
    }

    @Test func aFrameThatCannotBeReadSaysSoAndKeepsTheLastPicture() async {
        let model = await opened(FakeBoxesVideo(unreadable: [8]))
        model.show(frame: 8)
        #expect(await eventually { model.positionText == "Frame 9 could not be read" })
        #expect(model.frame?.index == 6)
        model.show(frame: 9)
        #expect(await eventually { model.positionText == "00:00:00:09  (frame 10 of 12)" })
    }

    // MARK: What the boxes read

    @Test func eachBoxShowsWhatItReadsOnTheFrameShown() async {
        let model = await opened(FakeBoxesVideo(emptyWidths: [50]), boxes: [first, second])
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"]), .names([])] })
        #expect(model.readings.map(\.text) == ["frame 6 | box 40", "(no name found here)"])

        model.show(frame: 2)
        #expect(await eventually { model.readings.first == .names(["frame 2", "box 40"]) })
    }

    @Test func aBoxThatWasChangedIsReadAgainAndDoesNotKeepItsOldText() async {
        let model = await opened(FakeBoxesVideo(), boxes: [first])
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"])] })

        model.select(0)
        draw(model, from: CGPoint(x: 320, y: 72), to: CGPoint(x: 448, y: 108))  // Its bottom right corner
        #expect(model.readings == [.waiting])
        #expect(await eventually { model.readings == [.names(["frame 6", "box 60"])] })
    }

    @Test func readingThatFailsSaysSo() async {
        let model = await opened(FakeBoxesVideo(readingFails: true), boxes: [first])
        #expect(await eventually { model.readings == [.unavailable] })
        #expect(model.readings.first?.text == "(not available)")
        #expect(model.status == "The text could not be read.")
    }

    @Test func aLongReadSaysWhatItIsWaitingForUntilItIsDone() async {
        // The first read on a Mac waits most of a minute for macOS to get its text recognition ready
        let video = FakeBoxesVideo(readTime: .milliseconds(200))
        let model = BurnInBoxes(video: file, boxes: [first], readDelay: .zero, longRead: .milliseconds(10)) { _ in video }
        await model.open().value

        #expect(await eventually { model.status == "Getting text recognition ready… The first time on this Mac takes about a minute." })
        #expect(model.readings == [.waiting])
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"])] })
        #expect(model.status == "")
    }

    @Test func aQuickReadSaysNothingAboutWaiting() async throws {
        let video = FakeBoxesVideo()
        let model = BurnInBoxes(video: file, boxes: [first], readDelay: .zero, longRead: .milliseconds(60)) { _ in video }
        await model.open().value
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"])] })

        try await Task.sleep(for: .milliseconds(120))
        #expect(model.status == "")
    }

    @Test func withNoBoxesNothingIsRead() async {
        let video = FakeBoxesVideo()
        let model = await opened(video)
        model.show(frame: 3)
        #expect(await eventually { model.frame?.index == 3 })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(video.readsStarted == 0)
        #expect(model.status == "No boxes set: they will be found automatically.")
    }

    // MARK: Changing the boxes

    @Test func drawingAndDeletingKeepsTheListInStep() async {
        let model = await opened(FakeBoxesVideo())
        draw(model, from: CGPoint(x: 64, y: 36), to: CGPoint(x: 320, y: 72))
        #expect(model.boxes.count == 1)
        #expect(model.readings.count == 1)
        #expect(model.status == "")
        #expect(model.selected == 0)

        model.deleteSelected()
        #expect(model.boxes.isEmpty)
        #expect(model.readings.isEmpty)
        #expect(model.status == "No boxes set: they will be found automatically.")
    }

    @Test func aClickThatOnlySelectsDoesNotReadAgain() async {
        let video = FakeBoxesVideo()
        let model = await opened(video, boxes: [first])
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"])] })

        draw(model, from: CGPoint(x: 192, y: 54), to: CGPoint(x: 192, y: 54))
        #expect(model.selected == 0)
        #expect(model.readings == [.names(["frame 6", "box 40"])])
        #expect(video.readsStarted == 1)
    }

    @Test func aThirteenthBoxIsRefusedWithAReason() async {
        let twelve = (0..<12).map { Box(x: 0.05, y: 0.02 + 0.08 * Double($0), width: 0.3, height: 0.06) }
        let model = await opened(FakeBoxesVideo(), boxes: twelve)
        draw(model, from: CGPoint(x: 400, y: 100), to: CGPoint(x: 600, y: 140))
        #expect(model.boxes == twelve)
        #expect(model.status == "At most 12 boxes can be set. Delete one to draw another.")
    }

    @Test func clearingRemovesEveryBox() async {
        let model = await opened(FakeBoxesVideo(), boxes: [first, second])
        model.clear()
        #expect(model.boxes.isEmpty)
        #expect(model.readings.isEmpty)
    }

    // MARK: Auto-Detect

    @Test func autoDetectSetsTheBoxesItFinds() async {
        let model = await opened(FakeBoxesVideo(finding: .finds([first, second], leftOut: 0)))
        await model.findBoxes()?.value
        #expect(model.boxes == [first, second])
        #expect(model.status == "Found 2 boxes. Check them against the picture.")
        #expect(!model.isFinding)
        #expect(await eventually { model.readings.allSatisfy { $0 != .waiting } })
        #expect(model.status == "Found 2 boxes. Check them against the picture.")
    }

    @Test func autoDetectSaysWhenNameFieldsWereLeftOut() async {
        let twelve = (0..<12).map { Box(x: 0.05, y: 0.02 + 0.08 * Double($0), width: 0.3, height: 0.06) }
        let model = await opened(FakeBoxesVideo(finding: .finds(twelve, leftOut: 2)))
        await model.findBoxes()?.value
        #expect(model.boxes == twelve)
        #expect(model.status == "Found 12 boxes. Check them against the picture. "
            + "2 more name fields were found than the 12 that can be scanned, and were left out. "
            + "Set the burn-in boxes by hand to choose which are read.")
    }

    @Test func whatAutoDetectSaysIsStillThereAfterALongRead() async {
        let video = FakeBoxesVideo(readTime: .milliseconds(100), finding: .finds([first], leftOut: 2))
        let model = BurnInBoxes(video: file, boxes: [], readDelay: .zero, longRead: .milliseconds(10)) { _ in video }
        await model.open().value
        await model.findBoxes()?.value
        let found = model.status
        #expect(found.hasPrefix("Found 1 box."))

        #expect(await eventually { model.status.hasPrefix("Getting text recognition ready") })
        #expect(await eventually { model.readings == [.names(["frame 6", "box 40"])] })
        #expect(model.status == found)
    }

    @Test func autoDetectThatFindsNothingKeepsTheBoxesSet() async {
        let model = await opened(FakeBoxesVideo(finding: .finds([], leftOut: 0)), boxes: [first])
        await model.findBoxes()?.value
        #expect(model.boxes == [first])
        #expect(model.status == "No burn-in names were found. Draw the boxes by hand.")
    }

    @Test func autoDetectAsksBeforeItReplacesBoxes() async {
        let model = await opened(FakeBoxesVideo(finding: .finds([second], leftOut: 0)), boxes: [first])
        model.autoDetect()
        #expect(model.asksToReplace)
        #expect(!model.isFinding)

        let empty = await opened(FakeBoxesVideo(finding: .finds([second], leftOut: 0)))
        empty.autoDetect()
        #expect(!empty.asksToReplace)
        #expect(await eventually { empty.boxes == [second] })
        #expect(empty.status == "Found 1 box. Check it against the picture.")
    }

    @Test func autoDetectShowsHowFarItIsAndCanBeStopped() async {
        let video = FakeBoxesVideo(finding: .goesOn(after: .findingBoxes(done: 7, of: 20)))
        let model = await opened(video, boxes: [first])
        let finding = model.findBoxes()
        #expect(model.isFinding)
        #expect(await eventually { model.status == "Looking for burn-in names… 35%" })

        // The boxes are about to be replaced, so they cannot be changed in the meantime
        draw(model, from: CGPoint(x: 400, y: 100), to: CGPoint(x: 600, y: 140))
        #expect(model.boxes == [first])

        model.stopFinding()
        await finding?.value
        #expect(!model.isFinding)
        #expect(model.boxes == [first])
        #expect(model.status == "")
        #expect(video.findingWasCancelled)
    }

    @Test func autoDetectExplainsTheWaitForTextRecognition() async {
        let model = await opened(FakeBoxesVideo(finding: .goesOn(after: .preparingTextRecognition)))
        model.findBoxes()
        #expect(await eventually {
            model.status == "Getting text recognition ready… The first time on this Mac takes about a minute."
        })
        model.close()
    }

    @Test func autoDetectThatFailsSaysWhy() async {
        let model = await opened(FakeBoxesVideo(finding: .fails), boxes: [first])
        await model.findBoxes()?.value
        #expect(model.status == "The text could not be read.")
        #expect(model.boxes == [first])
        #expect(!model.isFinding)
    }

    // MARK: Closing

    @Test func closingStopsWhatIsGoingOn() async {
        let video = FakeBoxesVideo(finding: .goesOn(after: .findingBoxes(done: 1, of: 20)))
        let model = await opened(video)
        let finding = model.findBoxes()
        #expect(await eventually { model.status.hasPrefix("Looking") })
        model.close()
        await finding?.value
        #expect(video.findingWasCancelled)
        let asked = video.framesAsked.count
        model.show(frame: 1)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(video.framesAsked.count == asked)
    }
}
