import AppKit

/// The standard panels for choosing folders and files.
enum Panels {
    static func folders(message: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func file(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func logFile(current: URL?) -> URL? {
        let panel = NSSavePanel()
        // The save panel always asks about replacing a file that exists, which is not what happens to a log
        panel.message = "Choose where to save the log. A log that is already there is added to, not replaced."
        panel.prompt = "Choose"
        panel.nameFieldStringValue = current?.lastPathComponent ?? "pull.log"
        panel.directoryURL = current?.deletingLastPathComponent()
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func showInFinder(_ files: [URL]) {
        let present = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !present.isEmpty else { return NSSound.beep() }
        NSWorkspace.shared.activateFileViewerSelecting(present)
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension URL {
    /// The path with the home folder written as `~`, as it is shown in the window.
    var displayPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
