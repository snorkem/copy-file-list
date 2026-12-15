import AppModels
import SwiftUI

/// The strip between the setup and the results: how the run is going, and the buttons that start
/// and stop one.
struct RunBar: View {
    let model: AppModel

    private var monitor: RunMonitor { model.monitor }

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.related) {
                    Text(monitor.statusText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Spacing.related)
                    Text(monitor.detailText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if monitor.isRunning {
                    progressBar
                    Text(monitor.currentFile?.lastPathComponent ?? " ")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            buttons
        }
        .frame(height: 56)
    }

    @ViewBuilder
    private var progressBar: some View {
        if let fraction = monitor.fraction {
            ProgressView(value: fraction)
        } else {
            ProgressView()
                .progressViewStyle(.linear)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if monitor.isRunning {
            Button("Cancel") { monitor.cancel() }
                .disabled(monitor.isCancelling)
        } else {
            if model.canScanOnly {
                Button("Scan Only") { model.start(.scanOnly) }
                    .help("Read the names burned into the video and write them beside the log, without searching or copying")
            }
            Button("Dry Run") { model.start(.dryRun) }
                .help("Report what would be copied without copying anything")
            Button("Copy") { model.start(.copy) }
                .buttonStyle(.borderedProminent)
        }
    }

    /// Colour is used only here and for folders that cannot be reached: it says how the run ended.
    @ViewBuilder
    private var statusIcon: some View {
        switch monitor.state {
        case .idle, .running, .reviewing:
            EmptyView()
        case .finished(.succeeded):
            if (monitor.summary?.namesMissing ?? 0) > 0 {
                // The run did all it could, but there are names to chase
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.yellow)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .finished(.finishedWithProblems):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .finished(.cancelled):
            Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        case .finished(.failed):
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}
