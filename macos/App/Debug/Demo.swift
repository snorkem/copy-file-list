#if DEBUG
import AppModels
import CopyFileListKit
import Foundation

/// Puts the window into a known state for screenshots, in debug builds only.
///
/// Launch with `-demo <name>`. Runs are scripted: nothing is searched for or copied, and the real
/// settings are neither read nor written. The exceptions are `real`, `realburnin` and `boxes`, which
/// use the engine on a small folder of files they make in the temporary folder. Add `-tab <name>` to
/// choose the results list shown once the run has ended, and `-run scan` or `-run dry` to start a
/// Scan Only or a Dry Run in place of a copy.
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
    /// After a real copy, done by the engine, of a few small files made for the purpose.
    case real
    /// A real run, done by the engine, that reads its names from the video given with
    /// `-demoVideo <path>`: the Python tool's burn-in test video, which holds ten names.
    case realburnin
    /// Setting the burn-in boxes of the video given with `-demoVideo <path>`.
    case boxes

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

        let usesEngine = self == .real || self == .realburnin || self == .boxes
        let model = AppModel(store: SettingsStore(defaults: defaults), starter: usesEngine ? Engine.start : starter)
        guard self != .empty else { return model }
        if self == .real {
            fillForRealRun(model.form)
            return model
        }
        if self == .realburnin || self == .boxes {
            fillForRealBurnIn(model.form)
            return model
        }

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
        case .running, .missing, .failed, .real: model.start(isDryRun ? .dryRun : .copy)
        case .boxes: model.setBoxes()
        case .realburnin:
            switch UserDefaults.standard.string(forKey: "run") {
            case "scan": model.start(.scanOnly)
            case "dry": model.start(.dryRun)
            default: model.start(.copy)
            }
        }
        if let tab = UserDefaults.standard.string(forKey: "tab").flatMap(ResultsTab.init) {
            Task {
                await model.currentRun?.value
                model.resultsTab = tab
            }
        }
    }

    /// Makes a small shoot's worth of files and an EDL that asks for some of them.
    private func fillForRealRun(_ form: JobForm) {
        let top = URL(fileURLWithPath: "/private/tmp/CopyFileListDemo/Real")
        try? FileManager.default.removeItem(at: top)
        func write(_ path: String, _ text: String) {
            let file = top.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
        }
        for clip in 1...6 {
            write("Cards/Day 01 Card A/CLIPS/A001_C00\(clip)_2209AB.mov", String(repeating: "picture ", count: 4000 * clip))
        }
        write("Cards/Day 01 Card B/B001_C001_2209CD.mov", String(repeating: "picture ", count: 9000))
        write("Cards/Sound/230915_T01.WAV", String(repeating: "sound ", count: 5000))
        for frame in 1001...1008 {
            write("Cards/VFX/sh010_comp_v02/sh010_comp_v02.\(frame).exr", String(repeating: "frame ", count: 3000))
        }
        var edl = "TITLE: REEL 3 v12\nFCM: NON-DROP FRAME\n"
        let wanted = ["A001_C001_2209AB", "a001_c003_2209ab.mov", "A001_C005_2209AB", "B001_C001_2209CD", "230915_T01",
                      "sh010_comp_v02.1004.exr", "A002_C014_22094F", "B001_C007_2209C3"]
        for (number, name) in wanted.enumerated() {
            edl += String(format: "%03d  AX V     C        01:00:00:00 01:00:05:00 01:00:00:00 01:00:05:00\n", number + 1)
            edl += "* SOURCE FILE: \(name)\n"
        }
        write("Reel_3_v12.edl", edl)

        form.addSources([top.appendingPathComponent("Cards")])
        // Set directly: the folder is not there yet, and the run is what makes it
        form.destinations = [top.appendingPathComponent("Edit/Pulls").standardizedFileURL]
        form.logFile = top.appendingPathComponent("Logs/reel_3_pull.log").path
        form.findMode = .edl
        form.edlPath = top.appendingPathComponent("Reel_3_v12.edl").path
        form.verify = true
    }

    /// Makes files with eight of the ten names burned into the Python tool's test video, so a run
    /// from that video finds most of them and reports two as missing.
    private func fillForRealBurnIn(_ form: JobForm) {
        let top = URL(fileURLWithPath: "/private/tmp/CopyFileListDemo/RealBurnIn")
        try? FileManager.default.removeItem(at: top)
        let onCards = ["A001_C002_2209AB.mov", "B002_C014_take3.mov", "GX014234.MP4", "Interview Cam B.MP4", "MVI_0011_S5B8.MXF",
                       "230915_T01.WAV", "DRUMS_Tr12.wav", "MIX_FINAL_v03.wav"]
        for (number, name) in onCards.enumerated() {
            let folder = name.lowercased().hasSuffix("wav") ? "Sound" : "Day 01 Card A"
            let file = top.appendingPathComponent("Cards/\(folder)/\(name)")
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(String(repeating: "picture ", count: 3000 * (number + 1)).utf8).write(to: file)
        }

        form.addSources([top.appendingPathComponent("Cards")])
        // Set directly: the folder is not there yet, and the run is what makes it
        form.destinations = [top.appendingPathComponent("Edit/Pulls").standardizedFileURL]
        form.logFile = top.appendingPathComponent("Logs/reel_3_pull.log").path
        form.findMode = .burnIn
        form.videoPath = UserDefaults.standard.string(forKey: "demoVideo") ?? ""
        form.verify = true
    }

    private var isDryRun: Bool { UserDefaults.standard.string(forKey: "run") == "dry" }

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
            summary.namesProcessed = 120
            summary.filesCopied = 114
            summary.bytesCopied = 96_400_000_000
            summary.namesMissing = 4
            summary.copyFailures = 2
            events.append(.log("WARNING: 2 files could not be copied:", console: true))
            events.append(.finished(summary))
        default:
            var summary = RunSummary()
            summary.namesProcessed = 120
            summary.dryRun = isDryRun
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
