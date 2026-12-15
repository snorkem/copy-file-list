import AppModels
import SwiftUI
import UniformTypeIdentifiers

/// A list of folders with add and remove buttons. Folders can also be dragged in from the Finder.
struct FolderList: View {
    /// What a run does with the folders in a list.
    enum Use {
        case search
        case copyTo
    }

    let title: String
    let use: Use
    /// Shown in the list while it is empty.
    let prompt: String
    /// Shown at the top of the panel for adding folders.
    let panelMessage: String
    let folders: [URL]
    let add: ([URL]) -> Void
    let remove: (Set<URL>) -> Void

    @State private var selection: Set<URL> = []
    @State private var isDropTarget = false
    @State private var watch = FolderWatch()
    // The lists are switched off during a run
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            List(folders, id: \.self, selection: $selection) { folder in
                FolderRow(folder: folder, use: use, reach: watch.reach(of: folder))
            }
            .listStyle(.bordered)
            .environment(\.defaultMinListRowHeight, 22)
            .frame(height: 94)
            .overlay {
                if folders.isEmpty {
                    Text(prompt)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .opacity(isDropTarget ? 1 : 0)
            }
            .dropDestination(for: URL.self) { urls, _ in
                add(urls)
                return true
            } isTargeted: { isDropTarget = $0 }
            .onDeleteCommand(perform: removeSelection)

            HStack(spacing: 2) {
                Button {
                    add(Panels.folders(message: panelMessage))
                } label: {
                    Image(systemName: "plus").frame(width: 22, height: 18)
                }
                .help("Add folders")
                Button(action: removeSelection) {
                    Image(systemName: "minus").frame(width: 22, height: 18)
                }
                .disabled(selection.isEmpty)
                .help("Remove the selected folders")
            }
            .buttonStyle(.borderless)
        }
        .onChange(of: folders, initial: true) { look() }
        // The end of a run, which may have made a folder
        .onChange(of: isEnabled) { look() }
        // A drive plugged in or pulled out, or the user coming back from the Finder
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in look() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() { watch.look(at: folders) }

    private func removeSelection() {
        remove(selection)
        selection = []
    }
}

/// One folder: its icon, its name, and where it is. A folder that cannot be used as it is says
/// why: its drive is not plugged in, or the folder itself is not there.
private struct FolderRow: View {
    let folder: URL
    let use: FolderList.Use
    /// `nil` until the folder has been looked at.
    let reach: FolderReach?

    var body: some View {
        let note = reach.flatMap { Self.note(for: $0, use: use) }
        HStack(spacing: 6) {
            icon(warns: note?.warns)
            Text(folder.lastPathComponent)
                .lineLimit(1)
                .layoutPriority(1)
            Text(folder.deletingLastPathComponent().displayPath)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let note {
                Text(note.text)
                    .font(.caption)
                    .foregroundStyle(note.warns ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .layoutPriority(1)
            }
        }
        .help(folder.path)
    }

    private var isDrive: Bool { folder.pathComponents.count == 3 && folder.pathComponents[1] == "Volumes" }

    /// What to say beside a folder that is not there, and whether a run would be stopped by it.
    private static func note(for reach: FolderReach, use: FolderList.Use) -> (text: String, warns: Bool)? {
        switch (reach, use) {
        case (.there, _): nil
        case (.driveNotConnected, _): ("Not connected", true)
        case (.missing, .search): ("Not found", true)
        // A run makes the folders it copies to
        case (.missing, .copyTo): ("Will be created", false)
        }
    }

    /// A folder or a drive, a warning for one a run cannot use, or a faint folder for one that
    /// is yet to be made.
    @ViewBuilder
    private func icon(warns: Bool?) -> some View {
        switch warns {
        case nil:
            // Not the folder's own icon: fetching that waits for the drive it is on
            Image(nsImage: NSWorkspace.shared.icon(for: isDrive ? .volume : .folder))
                .resizable()
                .frame(width: 16, height: 16)
        case true?:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .frame(width: 16, height: 16)
        case false?:
            Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                .resizable()
                .frame(width: 16, height: 16)
                .opacity(0.45)
        }
    }
}
