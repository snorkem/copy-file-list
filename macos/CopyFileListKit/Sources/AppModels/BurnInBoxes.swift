import CopyFileListKit
import CoreGraphics
import Foundation
import Observation

/// The video behind the window for setting the burn-in boxes. The app opens a real one; tests
/// stand in for it.
nonisolated public protocol BoxesVideo: Sendable {
    /// The number of frames the video says it holds, or 0 when it does not say.
    var frameCount: Int { get }
    var frameRate: Double { get }
    var frameSize: CGSize { get }

    /// The frame at an index, or `nil` if it cannot be read.
    func frame(at index: Int) async throws -> BurnInPreview.Frame?

    /// The names that can be read in each box, in the order of the boxes.
    func names(in frame: BurnInPreview.Frame, boxes: [Box]) async throws -> [[String]]

    /// Finds the boxes that hold names. `onStep` is called from another thread as it goes.
    func findBoxes(onStep: @escaping @Sendable (VideoScan.Step) -> Void) async throws -> BurnInPreview.Found
}

extension BurnInPreview: BoxesVideo {
    nonisolated public func findBoxes(onStep: @escaping @Sendable (VideoScan.Step) -> Void) async throws -> Found {
        try await findBoxes(sampleCount: FieldDetector.sampleCount, onStep: onStep)
    }
}

/// Opens a video for setting its boxes.
public typealias BoxesVideoOpener = @Sendable (URL) async throws -> any BoxesVideo

/// What the window for setting the burn-in boxes works with: the frame shown, the boxes drawn on
/// it, what each of them reads there, and the search for boxes.
@Observable
public final class BurnInBoxes: Identifiable {
    nonisolated public enum State: Equatable, Sendable {
        case opening
        case ready
        /// The video cannot be shown. The text says why.
        case failed(String)
    }

    /// What a box reads on the frame shown.
    nonisolated public enum Reading: Equatable, Sendable {
        case waiting
        case names([String])
        case unavailable

        public var text: String {
            switch self {
            case .waiting: "Reading…"
            case .names(let names): names.isEmpty ? "(no name found here)" : names.joined(separator: " | ")
            case .unavailable: "(not available)"
            }
        }
    }

    public let video: URL
    public private(set) var state: State = .opening

    /// The frame chosen with the slider. The picture follows once it has been decoded.
    public private(set) var frameIndex = 0
    public private(set) var frameCount = 0

    /// The frame on screen.
    public private(set) var frame: BurnInPreview.Frame?

    /// What each box reads, in the order of the boxes.
    public private(set) var readings: [Reading] = []

    /// The line under the list of boxes: what the search is doing or found, or what to do next.
    public private(set) var status = ""

    /// Auto-Detect is looking through the video. The boxes cannot be changed while it does.
    public private(set) var isFinding = false

    /// Set when Auto-Detect needs to know whether the boxes already drawn may be replaced.
    public var asksToReplace = false

    private var editor: BoxEditor
    private var unreadableFrame: Int?

    @ObservationIgnored private let opener: BoxesVideoOpener
    /// How long the boxes and the slider have to be still before the boxes are read.
    @ObservationIgnored private let readDelay: Duration
    /// How long a read may take before the window says what the wait is for.
    @ObservationIgnored private let longRead: Duration
    @ObservationIgnored private var opened: (any BoxesVideo)?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var boxesBeforeDrag: [Box] = []
    @ObservationIgnored private var wantedFrame: Int?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var finding: Task<Void, Never>?

    public init(video: URL, boxes: [Box], readDelay: Duration = .milliseconds(300), longRead: Duration = .seconds(3),
                opener: @escaping BoxesVideoOpener) {
        self.video = video
        self.readDelay = readDelay
        self.longRead = longRead
        self.opener = opener
        editor = BoxEditor(boxes: boxes)
        boxesChanged()
    }

    // MARK: Opening and closing

    /// Opens the video and shows its middle frame, where a burn-in is more likely than on the first.
    ///
    /// - Returns: A task that ends when the video is open, or cannot be opened.
    @discardableResult
    public func open() -> Task<Void, Never> {
        if let opening { return opening }
        let task = Task {
            do {
                let video = try await opener(video)
                guard !isClosed else { return }
                opened = video
                frameCount = video.frameCount
                state = .ready
                frameIndex = frameCount / 2
                load(frameIndex)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
        opening = task
        return task
    }

    /// Stops everything that is going on. The window calls this when it closes.
    public func close() {
        isClosed = true
        for task in [opening, showing, reading, finding] { task?.cancel() }
    }

    // MARK: The frame shown

    public var frameSize: CGSize { opened?.frameSize ?? .zero }

    /// Where the frame shown is in the video, as a timecode and a frame number counted from 1.
    public var positionText: String {
        guard state == .ready, let opened else { return "" }
        if unreadableFrame == frameIndex { return "Frame \(frameIndex + 1) could not be read" }
        let timecode = Timecode.string(frame: frameIndex, frameRate: opened.frameRate)
        return "\(timecode)  (frame \(frameIndex + 1) of \(max(1, frameCount)))"
    }

    public func show(frame index: Int) {
        guard state == .ready, !isClosed else { return }
        let index = min(max(0, index), max(0, frameCount - 1))
        guard index != frameIndex else { return }
        frameIndex = index
        load(index)
    }

    public func step(by frames: Int) {
        show(frame: frameIndex + frames)
    }

    /// Decodes a frame and shows it. One frame is decoded at a time, and when the slider has moved
    /// on by the time it is done the frames passed on the way are never asked for.
    private func load(_ index: Int) {
        wantedFrame = index
        guard showing == nil else { return }
        showing = Task {
            defer { showing = nil }
            while let index = wantedFrame, let opened {
                wantedFrame = nil
                let frame = try? await opened.frame(at: index)
                guard !isClosed else { return }
                if let frame {
                    self.frame = frame
                    unreadableFrame = nil
                    readBoxes()
                } else {
                    unreadableFrame = index
                }
            }
        }
    }

    // MARK: The boxes

    public var boxes: [Box] { editor.boxes }
    public var selected: Int? { editor.selected }
    /// The box being drawn, before it joins the list.
    public var drawing: Box? { editor.drawing }

    public func select(_ index: Int?) {
        editor.select(index)
    }

    /// What a press at a point of the picture would take hold of, for choosing the pointer.
    public func target(at point: CGPoint, in picture: CGRect) -> BoxEditor.Target {
        isFinding ? .outside : editor.target(at: point, in: picture)
    }

    public func press(at point: CGPoint, in picture: CGRect) {
        guard !isFinding else { return }
        boxesBeforeDrag = boxes
        if !editor.press(at: point, in: picture) {
            status = "At most \(Box.maxCount) boxes can be set. Delete one to draw another."
        }
    }

    public func drag(to point: CGPoint, in picture: CGRect) {
        guard !isFinding else { return }
        editor.drag(to: point, in: picture)
    }

    public func release(at point: CGPoint, in picture: CGRect) {
        guard !isFinding else { return }
        editor.release(at: point, in: picture)
        // A click only selects a box, and what the boxes read stays as it was
        if boxes != boxesBeforeDrag { boxesChanged() }
    }

    public func deleteSelected() {
        guard !isFinding, editor.selected != nil else { return }
        editor.deleteSelected()
        boxesChanged()
    }

    public func clear() {
        guard !isFinding else { return }
        editor.replaceBoxes(with: [])
        boxesChanged()
    }

    private func boxesChanged() {
        status = boxes.isEmpty ? "No boxes set: they will be found automatically." : ""
        readBoxes()
    }

    /// Reads the boxes on the frame shown, once nothing has changed for a moment. Whatever was
    /// being read before is given up, so old text never appears beside a new picture or box.
    private func readBoxes() {
        reading?.cancel()
        reading = nil
        readings = boxes.map { _ in .waiting }
        guard !boxes.isEmpty, let frame, let opened, !isClosed else { return }
        let boxes = boxes
        reading = Task {
            do {
                try await Task.sleep(for: readDelay)
                // What was said before, such as what Auto-Detect found, is said again afterwards
                let before = status
                let notice = Task {
                    try await Task.sleep(for: longRead)
                    status = Self.preparingText
                }
                defer {
                    notice.cancel()
                    if status == Self.preparingText { status = before }
                }
                let names = try await opened.names(in: frame, boxes: boxes)
                guard !Task.isCancelled else { return }
                readings = names.map { .names($0) }
            } catch {
                guard !Task.isCancelled else { return }
                readings = boxes.map { _ in .unavailable }
                status = error.localizedDescription
            }
        }
    }

    // MARK: Auto-Detect

    /// Looks for the boxes in the video, after asking when that would replace boxes already set.
    public func autoDetect() {
        if boxes.isEmpty {
            findBoxes()
        } else {
            asksToReplace = true
        }
    }

    /// Looks for the boxes in the video and sets the ones found.
    ///
    /// - Returns: A task that ends when the search has, or `nil` if it could not be started.
    @discardableResult
    public func findBoxes() -> Task<Void, Never>? {
        guard let opened, !isFinding, !isClosed else { return nil }
        isFinding = true
        status = "Looking for burn-in names…"
        let task = Task {
            do {
                let found = try await opened.findBoxes { step in
                    Task { @MainActor in self.showFinding(step) }
                }
                isFinding = false
                guard !Task.isCancelled else {
                    status = ""
                    return
                }
                take(found)
            } catch {
                isFinding = false
                status = Task.isCancelled ? "" : error.localizedDescription
            }
        }
        finding = task
        return task
    }

    public func stopFinding() {
        finding?.cancel()
    }

    private static let preparingText = "Getting text recognition ready… The first time on this Mac takes about a minute."

    private func showFinding(_ step: VideoScan.Step) {
        // The last steps can arrive after the search has ended
        guard isFinding, finding?.isCancelled != true else { return }
        switch step {
        case .preparingTextRecognition:
            status = Self.preparingText
        case .findingBoxes(let done, let total):
            status = "Looking for burn-in names…" + (done > 0 ? " \(done * 100 / max(1, total))%" : "")
        case .scanning:
            break
        }
    }

    private func take(_ found: BurnInPreview.Found) {
        guard !found.boxes.isEmpty else {
            status = "No burn-in names were found. Draw the boxes by hand."
            return
        }
        editor.replaceBoxes(with: found.boxes)
        boxesChanged()
        let count = found.boxes.count
        var text = "Found \(count) box\(count == 1 ? "" : "es"). Check \(count == 1 ? "it" : "them") against the picture."
        let leftOut = FieldDetector.leftOutMessage(found.leftOut)
        if !leftOut.isEmpty { text += " \(leftOut)" }
        status = text
    }
}
