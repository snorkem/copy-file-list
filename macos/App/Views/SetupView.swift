import AppModels
import SwiftUI

/// The top of the window: where to search, where to copy to, what to look for and how.
struct SetupView: View {
    @Bindable var form: JobForm

    @State private var typing: TypedList?

    /// The lists that can be typed in instead of chosen as a file.
    private enum TypedList: String, Identifiable {
        case names
        case excludes

        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.group) {
            route
            // Rows of a label and its controls. The label column has a fixed width so the controls
            // line up and take the rest of the window's width.
            VStack(alignment: .leading, spacing: 10) {
                row("Find") {
                    Picker("Find", selection: $form.findMode) {
                        ForEach(FindMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                row("") { findControls }
                row("Options") { switches }
                row("Exclude") { excludeControls }
                row("Log file") {
                    HStack(spacing: Spacing.related) {
                        PathField(prompt: "Where the log of each run is written", text: $form.logFile)
                        Button("Choose…") {
                            if let log = Panels.logFile(current: JobForm.location(ofPath: form.logFile)) {
                                form.logFile = log.displayPath
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $typing) { list in
            switch list {
            case .names:
                TypedListSheet(
                    title: "Names to Find",
                    instructions: "One name or pattern per line, such as A001_C002*.mov. Lines that start with # are ignored.",
                    text: form.typedNames
                ) { text in
                    form.typedNames = text
                    form.usesTypedNames = true
                }
            case .excludes:
                TypedListSheet(
                    title: "Files to Leave Out",
                    instructions: "One pattern per line, such as *.tmp. Files whose names match are not copied.",
                    text: form.typedExcludes
                ) { text in
                    form.typedExcludes = text
                    form.usesTypedExcludes = !form.typedExcludeList.isEmpty
                }
            }
        }
    }

    // MARK: Folders

    /// The two folder lists side by side, read as a route from the cards to the drive.
    private var route: some View {
        HStack(alignment: .top, spacing: 10) {
            FolderList(
                title: "Search in",
                use: .search,
                prompt: "Drop the folders to search here,\nor add them with +",
                panelMessage: "Choose the folders to search. Their subfolders are searched too.",
                folders: form.sources,
                add: form.addSources,
                remove: form.removeSources
            )
            Image(systemName: "arrow.right")
                .font(.title3)
                .foregroundStyle(.tertiary)
                .padding(.top, 64)
                .accessibilityHidden(true)
            FolderList(
                title: "Copy to",
                use: .copyTo,
                prompt: "Drop the folders to copy to here,\nor add them with +",
                panelMessage: "Choose the folders to copy to. Every folder gets every file found.",
                folders: form.destinations,
                add: form.addDestinations,
                remove: form.removeDestinations
            )
        }
    }

    // MARK: What to look for

    @ViewBuilder
    private var findControls: some View {
        switch form.findMode {
        case .fileList:
            if form.usesTypedNames {
                HStack(spacing: Spacing.related) {
                    Label("\(RunFormat.count(form.typedNameCount, "name")) typed in", systemImage: "text.alignleft")
                    Spacer()
                    Button("Edit…") { typing = .names }
                    Button("Use a File…") { chooseFileList() }
                }
            } else {
                HStack(spacing: Spacing.related) {
                    PathField(prompt: "A text file with one name or pattern per line", text: $form.fileListPath)
                    Button("Choose…") { chooseFileList() }
                    Button("Type Names…") { typing = .names }
                }
            }
        case .edl:
            HStack(spacing: Spacing.related) {
                PathField(prompt: "An EDL from Avid, Premiere Pro or Resolve", text: $form.edlPath)
                Button("Choose…") {
                    if let edl = Panels.file(message: "Choose the EDL whose source files are to be found.") {
                        form.edlPath = edl.displayPath
                    }
                }
            }
        case .burnIn:
            VStack(alignment: .leading, spacing: Spacing.related) {
                HStack(spacing: Spacing.related) {
                    PathField(prompt: "A video with the file names burned in", text: $form.videoPath)
                    Button("Choose…") {
                        if let video = Panels.file(message: "Choose the video whose burned-in file names are to be read.") {
                            form.videoPath = video.displayPath
                        }
                    }
                }
                HStack(spacing: 12) {
                    Button("Set Boxes…") {}
                        .disabled(true)
                        .help("Mark where the names are in the frame. With no boxes set, the app finds them itself.")
                    Text(form.boxesSummary)
                        .foregroundStyle(.secondary)
                        .dimmedWhenDisabled()
                    Spacer()
                    Toggle("Review names before copying", isOn: $form.reviewNames)
                        .help("Show the names that were read, so wrong ones can be fixed or left out before anything is searched for")
                }
            }
        }
    }

    private func chooseFileList() {
        guard let list = Panels.file(message: "Choose a text file with one name or pattern per line.") else { return }
        form.fileListPath = list.displayPath
        form.usesTypedNames = false
    }

    // MARK: Options

    private var switches: some View {
        VStack(alignment: .leading, spacing: Spacing.related) {
            HStack(spacing: 18) {
                Toggle("First match only", isOn: $form.firstMatchOnly)
                    .help("Stop at the first file found for each name")
                Toggle("Copy image sequences", isOn: $form.copyImageSequences)
                    .help("When a file found is one frame of an image sequence, copy the whole sequence into a subfolder")
                Toggle("Verify copies", isOn: $form.verify)
                    .help("Check each copy against its source by size and hash. Files over 1 GB are checked by sample.")
            }
            HStack(spacing: 18) {
                Toggle("Regular expressions", isOn: $form.useRegex)
                    .help("Read the entries of a file list, and the exclude patterns, as regular expressions")
                Toggle("Debug log", isOn: $form.debug)
                    .help("Write a detailed .debug.txt file beside the log")
                HStack(spacing: 6) {
                    Text("Skip files over")
                        .fixedSize()
                        .dimmedWhenDisabled()
                    TextField("no limit", text: $form.maxSizeText)
                        .textFieldStyle(.roundedBorder)
                        .dimmedWhenDisabled()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                    Text("MB")
                        .dimmedWhenDisabled()
                }
            }
        }
    }

    @ViewBuilder
    private var excludeControls: some View {
        if form.usesTypedExcludes {
            HStack(spacing: Spacing.related) {
                Label("\(RunFormat.count(form.typedExcludeCount, "pattern")) typed in", systemImage: "text.alignleft")
                Spacer()
                Button("Edit…") { typing = .excludes }
                Button("Clear") {
                    form.usesTypedExcludes = false
                    form.typedExcludes = ""
                }
            }
        } else {
            HStack(spacing: Spacing.related) {
                PathField(prompt: "Optional: a text file of patterns to leave out", text: $form.excludePath)
                Button("Choose…") {
                    if let file = Panels.file(message: "Choose a text file with one pattern per line.") {
                        form.excludePath = file.displayPath
                    }
                }
                Button("Type Patterns…") { typing = .excludes }
            }
        }
    }

    // MARK: Pieces

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
                .dimmedWhenDisabled()
                .frame(width: 54, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Text beside controls does not dim by itself when the form is disabled during a run, which leaves
/// it brighter than the controls it labels. This dims it with them.
private struct DimmedWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.4)
    }
}

private extension View {
    func dimmedWhenDisabled() -> some View {
        modifier(DimmedWhenDisabled())
    }
}
