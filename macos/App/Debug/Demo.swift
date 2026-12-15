#if DEBUG
import AppModels
import CopyFileListKit
import Foundation

/// Puts the window into a known state for screenshots, in debug builds only.
///
/// Launch with `-demo <name>`. Runs are scripted: nothing is searched for or copied, and the real
/// settings are neither read nor written.
enum Demo: String {
    /// As on first launch.
    case empty
    /// Filled in and ready to copy.
    case ready
    /// In the middle of a copy.
    case running
    /// After a run in which some names were not found.
    case missing
    /// Filled in for a video burn-in.
    case burnin
    /// After a run that could not copy some files.
    case failed

    static var requested: Demo? {
        UserDefaults.standard.string(forKey: "demo").flatMap(Demo.init)
    }

    private static let cards = URL(fileURLWithPath: "/private/tmp/CopyFileListDemo/CameraCards")
    private static let pulls = URL(fileURLWithPath: "/private/tmp/CopyFileListDemo/Edit/Pulls")
    private static let backup = URL(fileURLWithPath: "/private/tmp/CopyFileListDemo/Backup/Pulls")

    func makeModel() -> AppModel {
        let suite = "com.snorkem.CopyFileList.demo"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        let model = AppModel(store: SettingsStore(defaults: defaults), starter: starter)
        guard self != .empty else { return model }

        let folders = [Self.cards.appendingPathComponent("Day 01 Card A"), Self.cards.appendingPathComponent("Day 01 Card B"),
                       Self.pulls, Self.backup]
        for folder in folders {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let form = model.form
        form.addSources(Array(folders[0...1]))
        form.sources.append(URL(fileURLWithPath: "/Volumes/Day 02 Card A"))
        form.addDestinations(Array(folders[2...3]))
        form.logFile = "~/Documents/Pulls/reel_3_pull.log"
        form.verify = true
        if self == .burnin {
            form.findMode = .burnIn
            form.videoPath = "~/Desktop/Reel_3_v12_reference.mov"
        } else {
            form.findMode = .edl
            form.edlPath = "~/Desktop/Reel_3_v12.edl"
        }
        return model
    }

    func play(on model: AppModel) {
        switch self {
        case .empty, .ready, .burnin: break
        case .running, .missing, .failed: model.start(.copy)
        }
    }

    private var starter: RunStarter {
        let events = scriptedEvents
        let endsRun = self != .running
        return { _ in
            let (stream, continuation) = AsyncThrowingStream<RunEvent, any Error>.makeStream()
            for event in events { continuation.yield(event) }
            if endsRun { continuation.finish() }
            return RunHandle(events: stream) {
                var summary = RunSummary()
                summary.cancelled = true
                continuation.yield(.finished(summary))
                continuation.finish()
            }
        }
    }

    private var scriptedEvents: [RunEvent] {
        let clips = (1...116).map { number in
            let card = number % 2 == 0 ? "Day 01 Card A" : "Day 01 Card B"
            let name = String(format: "A%03d_C%03d_2209%02X.mov", 1 + number / 40, number, number * 7 % 256)
            return Self.cards.appendingPathComponent(card).appendingPathComponent(name)
        }
        var events: [RunEvent] = [
            .log("======================================================", console: true),
            .log("File Search and Copy Operation - 2026-12-15 10:42:07", console: true),
            .log("Parsing EDL file: ~/Desktop/Reel_3_v12.edl", console: true),
            .log("Detected Avid EDL format", console: true),
            .log("Found 120 unique source files in EDL", console: true),
            .phase(.searching),
            .searchProgress(done: 120, of: 120),
            .log("Total files found: 116", console: true),
            .log("Processing destination 1/2: \(Self.pulls.path)", console: true),
            .phase(.copying(destination: Self.pulls, number: 1, of: 2)),
        ]
        for name in ["A002_C014_22094F", "A003_C101_220981", "B001_C007_2209C3", "230915_T01"] {
            events.append(.missing(name: name))
        }
        let copiedCount = self == .running ? 37 : clips.count
        for clip in clips.prefix(copiedCount) {
            events.append(.copied(source: clip, destination: Self.pulls.appendingPathComponent(clip.lastPathComponent)))
        }
        events.append(.skipped(source: clips[3], destination: Self.pulls.appendingPathComponent(clips[3].lastPathComponent), reason: .alreadyThere))
        events.append(.skipped(source: clips[9], destination: Self.pulls.appendingPathComponent(clips[9].lastPathComponent), reason: .duplicateName))

        switch self {
        case .running:
            events.append(.copyProgress(CopyProgress(filesDone: 37, filesTotal: 120, bytesDone: 31_400_000_000, bytesTotal: 98_200_000_000,
                                                     currentFile: clips[37], bytesPerSecond: 412_000_000)))
        case .failed:
            for clip in clips[20...21] {
                events.append(.failed(source: clip, destination: Self.pulls.appendingPathComponent(clip.lastPathComponent),
                                      message: "The file could not be read: Input/output error"))
            }
            var summary = RunSummary()
            summary.filesCopied = 114
            summary.bytesCopied = 96_400_000_000
            summary.namesMissing = 4
            summary.copyFailures = 2
            events.append(.log("WARNING: 2 files could not be copied:", console: true))
            events.append(.finished(summary))
        default:
            var summary = RunSummary()
            summary.filesCopied = 116
            summary.bytesCopied = 98_200_000_000
            summary.namesMissing = 4
            summary.filesSkipped = 2
            events.append(.log("Operation completed successfully", console: true))
            events.append(.finished(summary))
        }
        return events
    }
}
#endif
