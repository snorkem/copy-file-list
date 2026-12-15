import CopyFileListKit
import Foundation
import Observation

/// The lists under the run bar.
nonisolated public enum ResultsTab: String, CaseIterable, Identifiable, Sendable {
    case copied
    case missing
    case skipped
    case failed
    case log

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .copied: "Copied"
        case .missing: "Missing"
        case .skipped: "Skipped"
        case .failed: "Failed"
        case .log: "Log"
        }
    }
}

/// A sheet over the main window. There is never more than one.
public enum AppSheet: Identifiable {
    case typedNames
    case typedExcludes
    case boxes(BurnInBoxes)
    case review(NameReview)

    public var id: String {
        switch self {
        case .typedNames: "names"
        case .typedExcludes: "excludes"
        case .boxes: "boxes"
        case .review: "review"
        }
    }
}

/// What the main window works with: the form, the run it starts, and the settings it remembers.
@Observable
public final class AppModel {
    public let form: JobForm
    public let monitor: RunMonitor

    /// Something to tell the user before a run can start. The window shows it and sets it back to `nil`.
    public var problem: String?

    /// The sheet that is open, if any. The boxes and the review are closed with `closeBoxes` and `endReview`.
    public var sheet: AppSheet?

    public var resultsTab: ResultsTab = .log

    /// The log file of the run going on or last finished. A dry run writes none.
    public private(set) var lastLogFile: URL?

    /// Ends when the run going on has ended. `nil` before the first run.
    @ObservationIgnored public private(set) var currentRun: Task<Void, Never>?

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let openVideo: BoxesVideoOpener

    /// The run to start once the names read from a burn-in have been checked. Its input is filled in then.
    @ObservationIgnored private var runAfterReview: (options: RunOptions, kind: RunKind, video: URL)?

    /// The last review that was gone on from, and the video it was of.
    @ObservationIgnored private var lastReview: (video: URL, review: NameReview)?

    /// - Parameters:
    ///   - store: Where the settings are kept between launches.
    ///   - openVideo: Opens a video for setting its burn-in boxes.
    ///   - starter: Starts a run.
    public init(store: SettingsStore = SettingsStore(), openVideo: @escaping BoxesVideoOpener = { try await BurnInPreview.open($0) },
                starter: @escaping RunStarter) {
        self.store = store
        self.openVideo = openVideo
        form = JobForm(settings: store.load())
        monitor = RunMonitor(starter: starter)
    }

    /// Scan Only reads a burn-in, so it is offered only when a burn-in is what is being read.
    public var canScanOnly: Bool { form.findMode == .burnIn }

    /// Whether a run can be started now. The Run menu works behind a sheet, so this has to ask for both.
    public var canStart: Bool { !monitor.isRunning && sheet == nil }

    /// Starts a run from the form, or sets `problem` when the form is not ready.
    ///
    /// A burn-in whose names are to be reviewed is read first, and the review is opened when that is
    /// done. `endReview` then goes on with the run.
    ///
    /// - Returns: A task that ends when the run has, or when the review opens, or `nil` if nothing was started.
    @discardableResult
    public func start(_ kind: RunKind) -> Task<Void, Never>? {
        guard canStart else { return nil }
        let options: RunOptions
        do {
            options = try form.runOptions(for: kind)
        } catch {
            problem = error.localizedDescription
            return nil
        }
        saveSettings()

        guard case .burnInVideo(let video, let boxes, scanOnly: false) = options.input, form.reviewNames else {
            return follow(options, kind: kind)
        }
        // The scan is handed the folders too, though it only reads the video: a folder that is not
        // there then stops it at once, and not after a long scan and a review.
        var scan = options
        scan.input = .burnInVideo(video, boxes: boxes, scanOnly: true)
        return follow(scan, kind: kind) { [self] in
            // A scan that read no names is reviewed as well: names can be added by hand, and a reading
            // that was rejected can be ticked
            guard let summary = monitor.summary, summary.succeeded else { return }
            let report = RunLog.Files(logFile: options.logFile).burnInReport
            do {
                let earlier = lastReview?.video == video ? lastReview?.review : nil
                sheet = .review(NameReview(report: try ScanReport.readReport(report), videoName: video.lastPathComponent, continuing: earlier))
                runAfterReview = (options, kind, video)
                monitor.waitForReview()
            } catch {
                let reason = "The names read from the burn-in could not be loaded: \(error.localizedDescription)"
                monitor.endAtReview(.failed(reason), saying: reason)
            }
        }
    }

    /// Starts a run and shows the list that fits once it has ended.
    private func follow(_ options: RunOptions, kind: RunKind, continuing: Bool = false,
                        then next: (() -> Void)? = nil) -> Task<Void, Never>? {
        // The log is the live view of a run. When the run ends the list that most needs looking at
        // takes its place, unless another list was chosen in the meantime.
        resultsTab = .log
        guard let run = monitor.start(options, kind: kind, continuing: continuing) else { return nil }
        lastLogFile = kind == .dryRun ? nil : options.logFile
        let task = Task {
            await run.value
            if resultsTab == .log { resultsTab = tabToShowAfterRun }
            next?()
        }
        currentRun = task
        return task
    }

    // MARK: Reviewing the names of a burn-in

    /// Closes the review, and goes on to search for the names kept or stops there.
    ///
    /// - Returns: A task that ends when the run has, or `nil` if none was started. The review stays
    ///   open, and says why, when the names could not be saved.
    @discardableResult
    public func endReview(searching: Bool) -> Task<Void, Never>? {
        guard case .review(let review) = sheet, let next = runAfterReview else { return nil }
        guard searching else {
            sheet = nil
            runAfterReview = nil
            monitor.endAtReview(.cancelled, saying: "Review cancelled. No files were copied.")
            return nil
        }

        // As in the Python tool the names kept are written beside the log, and searched for with
        // the matching rules of a burn-in
        var options = next.options
        let file = RunLog.Files(logFile: options.logFile).burnInReviewed
        do {
            try ScanReport.writeReviewedNames(review.names, videoPath: next.video.path, to: file)
        } catch {
            review.problem = "The names could not be saved: \(error.localizedDescription)"
            return nil
        }
        options.input = .burnInNames(file)
        lastReview = (next.video, review)
        sheet = nil
        runAfterReview = nil
        return follow(options, kind: next.kind, continuing: true)
    }

    // MARK: Setting the burn-in boxes

    /// Opens the window for setting the boxes of the video in the form.
    public func setBoxes() {
        guard canStart else { return }
        guard let video = JobForm.location(ofPath: form.videoPath) else {
            problem = "Choose a video file."
            return
        }
        let boxes = BurnInBoxes(video: video, boxes: form.boxes, opener: openVideo)
        sheet = .boxes(boxes)
        boxes.open()
    }

    /// Closes the window for setting the boxes, and keeps what was set or leaves the form as it was.
    public func closeBoxes(keeping: Bool) {
        guard case .boxes(let boxes) = sheet else { return }
        boxes.close()
        if keeping { form.boxes = boxes.boxes }
        sheet = nil
    }

    public func saveSettings() {
        store.save(form.settings)
    }

    /// What the user most needs to see once a run is over: failures, then names not found, then what was copied.
    private var tabToShowAfterRun: ResultsTab {
        if !monitor.failed.isEmpty { return .failed }
        if !monitor.missing.isEmpty { return .missing }
        if !monitor.copied.isEmpty { return .copied }
        return .log
    }

    /// A list's name, with how many entries it holds once it holds any.
    public func title(of tab: ResultsTab) -> String {
        let name = tab == .copied && isDryRun ? "Would Copy" : tab.title
        guard let count = count(in: tab), count > 0 else { return name }
        return "\(name) \(count.formatted())"
    }

    /// The lists on screen are of a dry run: nothing in them has been copied.
    public var isDryRun: Bool { monitor.kind == .dryRun }

    /// What to say in place of a list that is empty once a run is over. `nil` before the first run,
    /// and while one is going on.
    public func emptyNote(in tab: ResultsTab) -> String? {
        guard case .finished = monitor.state, count(in: tab) == 0 else { return nil }
        guard let summary = monitor.summary else { return "The run could not be carried out." }
        switch tab {
        case .copied:
            return isDryRun ? "Nothing would be copied." : "Nothing was copied."
        case .missing:
            // Only a search that got to its end can say that nothing is missing
            if summary.cancelled { return "The run was stopped before it finished." }
            return summary.scanOnly || summary.namesProcessed == 0 ? "No names were searched for." : "Every name was found."
        case .skipped:
            return "Nothing was skipped."
        case .failed:
            return "Nothing failed."
        case .log:
            return nil
        }
    }

    /// How many entries a list holds. The log has no count.
    public func count(in tab: ResultsTab) -> Int? {
        switch tab {
        case .copied: monitor.copied.count
        case .missing: monitor.missing.count
        case .skipped: monitor.skipped.count
        case .failed: monitor.failed.count
        case .log: nil
        }
    }

    /// The names that were not found, one per line, ready to paste into a message.
    public var missingNamesText: String {
        monitor.missing.map(\.name).joined(separator: "\n")
    }
}
