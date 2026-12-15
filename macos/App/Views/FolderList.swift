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
    /// Goes up whenever the folders should be looked at again: a drive may have come or gone.
    @State private var looks = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            List(folders, id: \.self, selection: $selection) { folder in
                FolderRow(folder: folder, use: use, looks: looks)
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
        // A drive plugged in or pulled out, or the user coming back from the Finder
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in looks += 1 }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in looks += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in looks += 1 }
    }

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
    /// Not used for anything but to have the row look at the folder again when it changes.
    let looks: Int

    // The lists are switched off during a run, so this changes when a run ends, and the row
    // looks again: the run may have made the folder.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let _ = isEnabled
        let note = Self.note(for: FolderReach.of(folder), use: use)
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

    /// The folder's own icon, a warning for one a run cannot use, or a faint folder for one that
    /// is yet to be made.
    @ViewBuilder
    private func icon(warns: Bool?) -> some View {
        switch warns {
        case nil:
            Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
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
