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

/// What the main window works with: the form, the run it starts, and the settings it remembers.
@Observable
public final class AppModel {
    public let form: JobForm
    public let monitor: RunMonitor

    /// Something to tell the user before a run can start. The window shows it and sets it back to `nil`.
    public var problem: String?

    public var resultsTab: ResultsTab = .log

    /// The log file of the run going on or last finished. A dry run writes none.
    public private(set) var lastLogFile: URL?

    /// Ends when the run going on has ended. `nil` before the first run.
    @ObservationIgnored public private(set) var currentRun: Task<Void, Never>?

    @ObservationIgnored private let store: SettingsStore

    public init(store: SettingsStore = SettingsStore(), starter: @escaping RunStarter) {
        self.store = store
        form = JobForm(settings: store.load())
        monitor = RunMonitor(starter: starter)
    }

    /// Scan Only reads a burn-in, so it is offered only when a burn-in is what is being read.
    public var canScanOnly: Bool { form.findMode == .burnIn }

    /// Starts a run from the form, or sets `problem` when the form is not ready.
    ///
    /// - Returns: A task that ends when the run has, or `nil` if nothing was started.
    @discardableResult
    public func start(_ kind: RunKind) -> Task<Void, Never>? {
        guard !monitor.isRunning else { return nil }
        let options: RunOptions
        do {
            options = try form.runOptions(for: kind)
        } catch {
            problem = error.localizedDescription
            return nil
        }
        saveSettings()

        // The log is the live view of a run. When the run ends the list that most needs looking at
        // takes its place, unless another list was chosen in the meantime.
        resultsTab = .log
        guard let run = monitor.start(options, kind: kind) else { return nil }
        lastLogFile = kind == .dryRun ? nil : options.logFile
        let task = Task {
            await run.value
            if resultsTab == .log { resultsTab = tabToShowAfterRun }
        }
        currentRun = task
        return task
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
