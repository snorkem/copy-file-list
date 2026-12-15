import AppModels
import CopyFileListKit
import CoreGraphics
import Foundation
import os

/// Stands in for an opened video. Each frame's names are "frame N, box W", where W is the width of
/// the box in hundredths of the frame, so a test can tell which frame and which box was read.
nonisolated final class FakeBoxesVideo: BoxesVideo {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The text could not be read." }
    }

    enum Finding: Sendable {
        case finds([Box], leftOut: Int)
        case fails
        /// Reports this step and goes on looking until it is cancelled.
        case goesOn(after: VideoScan.Step)
    }

    private struct State {
        var framesAsked: [Int] = []
        var readsStarted = 0
        var findingWasCancelled = false
    }

    let frameCount: Int
    let frameRate = 24.0
    let frameSize = CGSize(width: 64, height: 36)

    private let unreadable: Set<Int>
    private let emptyWidths: Set<Int>
    private let readingFails: Bool
    private let frameDelay: Duration
    private let readTime: Duration
    private let finding: Finding
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(frameCount: Int = 12, unreadable: Set<Int> = [], emptyWidths: Set<Int> = [], readingFails: Bool = false,
         frameDelay: Duration = .zero, readTime: Duration = .zero, finding: Finding = .finds([], leftOut: 0)) {
        self.frameCount = frameCount
        self.unreadable = unreadable
        self.emptyWidths = emptyWidths
        self.readingFails = readingFails
        self.frameDelay = frameDelay
        self.readTime = readTime
        self.finding = finding
    }

    var framesAsked: [Int] { state.withLock { $0.framesAsked } }
    var readsStarted: Int { state.withLock { $0.readsStarted } }
    var findingWasCancelled: Bool { state.withLock { $0.findingWasCancelled } }

    func frame(at index: Int) async throws -> BurnInPreview.Frame? {
        state.withLock { $0.framesAsked.append(index) }
        try await Task.sleep(for: frameDelay)
        guard !unreadable.contains(index) else { return nil }
        let luma = [UInt8](repeating: 0, count: 4)
        let picture = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!.makeImage()!
        return BurnInPreview.Frame(index: index, picture: picture, image: FrameImage(width: 2, height: 2, luma: luma))
    }

    func names(in frame: BurnInPreview.Frame, boxes: [Box]) async throws -> [[String]] {
        state.withLock { $0.readsStarted += 1 }
        try await Task.sleep(for: readTime)
        if readingFails { throw Failure() }
        return boxes.map { box in
            let width = Int((box.width * 100).rounded())
            return emptyWidths.contains(width) ? [] : ["frame \(frame.index)", "box \(width)"]
        }
    }

    func findBoxes(onStep: @escaping @Sendable (VideoScan.Step) -> Void) async throws -> BurnInPreview.Found {
        switch finding {
        case .finds(let boxes, let leftOut):
            return BurnInPreview.Found(fields: boxes.map {
                DetectedField(box: $0, kind: .name, seenIn: 20, samples: 20, example: "A001.mov")
            }, leftOut: leftOut)
        case .fails:
            throw Failure()
        case .goesOn(let step):
            onStep(step)
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                state.withLock { $0.findingWasCancelled = true }
                throw error
            }
            return BurnInPreview.Found(fields: [])
        }
    }
}

/// Waits for something that happens a little later on the main actor.
///
/// - Returns: Whether it happened before the time was up.
func eventually(within limit: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + limit
    while !condition() {
        guard clock.now < end else { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}
