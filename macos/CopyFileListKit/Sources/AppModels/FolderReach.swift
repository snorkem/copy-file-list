import Foundation

/// Whether a folder in one of the window's lists can be used right now.
///
/// The lists are remembered between launches, so a folder in them may be on a drive that is not
/// plugged in today, or may have been moved or removed since.
nonisolated public enum FolderReach: Equatable, Sendable {
    case there
    /// The drive the folder is on is not connected.
    case driveNotConnected
    /// The drive is there and the folder is not. A run makes a folder to copy to, and cannot
    /// start without a folder to search.
    case missing

    public static func of(_ folder: URL) -> FolderReach {
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        if manager.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue { return .there }

        // Drives other than the startup disk appear in /Volumes under their names
        let parts = folder.standardizedFileURL.pathComponents
        if parts.count >= 3, parts[1] == "Volumes", !manager.fileExists(atPath: "/Volumes/" + parts[2]) {
            return .driveNotConnected
        }
        return .missing
    }
}
