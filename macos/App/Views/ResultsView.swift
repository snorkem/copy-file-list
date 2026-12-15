import AppModels
import SwiftUI

/// The bottom of the window: what the run copied, could not find, skipped and failed on, and its log.
struct ResultsView: View {
    @Bindable var model: AppModel

    private var monitor: RunMonitor { model.monitor }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.related) {
                Picker("Results", selection: $model.resultsTab) {
                    ForEach(ResultsTab.allCases) { tab in
                        Text(title(of: tab)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if model.resultsTab == .missing, !monitor.missing.isEmpty {
                    Button("Copy Names") { Panels.copyToClipboard(model.missingNamesText) }
                        .help("Put the names that were not found on the clipboard, one per line")
                }
                Button("Show Log File") {
                    if let log = model.lastLogFile { Panels.showInFinder([log]) }
                }
                .disabled(model.lastLogFile == nil || monitor.isRunning)
            }
            .padding(.horizontal, Spacing.margin)
            .padding(.vertical, Spacing.related)
            Divider()
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 200)
    }

    /// A list's name, with how many entries it holds once it holds any.
    private func title(of tab: ResultsTab) -> String {
        guard let count = model.count(in: tab), count > 0 else { return tab.title }
        return "\(tab.title) \(count.formatted())"
    }

    @ViewBuilder
    private var list: some View {
        switch model.resultsTab {
        case .copied:
            CopiedTable(rows: monitor.copied)
                .overlay { emptyNote(monitor.copied.isEmpty, "Nothing was copied.") }
        case .missing:
            Table(monitor.missing) {
                TableColumn("Name") { row in
                    Text(row.name).monospaced().textSelection(.enabled)
                }
            }
            .overlay { emptyNote(monitor.missing.isEmpty, "Every name was found.") }
        case .skipped:
            ProblemTable(rows: monitor.skipped)
                .overlay { emptyNote(monitor.skipped.isEmpty, "Nothing was skipped.") }
        case .failed:
            ProblemTable(rows: monitor.failed)
                .overlay { emptyNote(monitor.failed.isEmpty, "Nothing failed.") }
        case .log:
            LogView(lines: monitor.logLines, runNumber: monitor.runNumber)
                .overlay { emptyNote(monitor.logLines.isEmpty && !monitor.isRunning, "The log of a run appears here.", always: true) }
        }
    }

    /// What an empty list says. Before the first run the lists say nothing about a run that has not happened.
    @ViewBuilder
    private func emptyNote(_ isEmpty: Bool, _ text: String, always: Bool = false) -> some View {
        if isEmpty, always || monitor.state != .idle, !monitor.isRunning || always {
            Text(text)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        }
    }
}

/// Files that were copied: the file, where it was found and where it went.
private struct CopiedTable: View {
    let rows: [FileResult]

    @State private var selection: Set<FileResult.ID> = []

    var body: some View {
        Table(rows, selection: $selection) {
            TableColumn("File") { row in
                Text(row.source.lastPathComponent).monospaced()
            }
            .width(min: 160, ideal: 280)
            TableColumn("From") { row in
                Text(row.source.deletingLastPathComponent().displayPath)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
            TableColumn("To") { row in
                Text(row.destination.deletingLastPathComponent().displayPath)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
        }
        .contextMenu(forSelectionType: FileResult.ID.self) { chosen in
            Button("Show Original in Finder") { Panels.showInFinder(files(chosen).map(\.source)) }
            Button("Show Copy in Finder") { Panels.showInFinder(files(chosen).map(\.destination)) }
        } primaryAction: { chosen in
            Panels.showInFinder(files(chosen).map(\.destination))
        }
    }

    private func files(_ chosen: Set<FileResult.ID>) -> [FileResult] {
        rows.filter { chosen.contains($0.id) }
    }
}

/// Files that were skipped or could not be copied: the file, why, and where it was found.
private struct ProblemTable: View {
    let rows: [FileResult]

    @State private var selection: Set<FileResult.ID> = []

    var body: some View {
        Table(rows, selection: $selection) {
            TableColumn("File") { row in
                Text(row.source.lastPathComponent).monospaced()
            }
            .width(min: 160, ideal: 240)
            TableColumn("Why") { row in
                Text(row.note).help(row.note)
            }
            .width(min: 160, ideal: 340)
            TableColumn("From") { row in
                Text(row.source.deletingLastPathComponent().displayPath)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
        }
        .contextMenu(forSelectionType: FileResult.ID.self) { chosen in
            Button("Show Original in Finder") {
                Panels.showInFinder(rows.filter { chosen.contains($0.id) }.map(\.source))
            }
        } primaryAction: { chosen in
            Panels.showInFinder(rows.filter { chosen.contains($0.id) }.map(\.source))
        }
    }
}

/// The run's log, as text that can be selected and copied. New lines are added to what is already
/// shown, so a long log stays quick.
private struct LogView: NSViewRepresentable {
    let lines: [String]
    let runNumber: Int

    final class Coordinator {
        var linesShown = 0
        var runShown = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.isRichText = false
            // With the text container's own padding of 5 this lines the log up with the window's margin
            text.textContainerInset = NSSize(width: 15, height: 10)
            text.usesFindBar = true
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, let storage = text.textStorage else { return }
        let shown = context.coordinator
        if shown.runShown != runNumber || lines.count < shown.linesShown {
            storage.setAttributedString(NSAttributedString())
            shown.linesShown = 0
            shown.runShown = runNumber
        }
        guard lines.count > shown.linesShown else { return }

        // Follow the log only while the view is already at its end, so scrolling back to read is not undone
        let wasAtEnd = text.visibleRect.maxY >= text.bounds.maxY - 24
        let added = lines[shown.linesShown...].joined(separator: "\n") + "\n"
        storage.append(NSAttributedString(string: added, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]))
        shown.linesShown = lines.count
        if wasAtEnd { text.scrollToEndOfDocument(nil) }
    }
}
