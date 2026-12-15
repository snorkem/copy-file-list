import SwiftUI

/// A list of folders with add and remove buttons. Folders can also be dragged in from the Finder.
struct FolderList: View {
    let title: String
    /// Shown in the list while it is empty.
    let prompt: String
    /// Shown at the top of the panel for adding folders.
    let panelMessage: String
    let folders: [URL]
    let add: ([URL]) -> Void
    let remove: (Set<URL>) -> Void

    @State private var selection: Set<URL> = []
    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            List(folders, id: \.self, selection: $selection) { folder in
                FolderRow(folder: folder)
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
    }

    private func removeSelection() {
        remove(selection)
        selection = []
    }
}

/// One folder: its icon, its name, and where it is. A folder that cannot be reached, such as one on
/// a drive that is not plugged in, says so.
private struct FolderRow: View {
    let folder: URL

    var body: some View {
        let isThere = FileManager.default.fileExists(atPath: folder.path)
        HStack(spacing: 6) {
            if isThere {
                Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                    .resizable()
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .frame(width: 16, height: 16)
            }
            Text(folder.lastPathComponent)
                .lineLimit(1)
                .layoutPriority(1)
            Text(folder.deletingLastPathComponent().displayPath)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if !isThere {
                Text("Not connected")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .help(folder.path)
    }
}
