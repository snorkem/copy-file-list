import Foundation
import Observation

/// Keeps track of whether the folders in a list can be used, without ever making the window wait.
///
/// Looking at a folder on a server that has stopped answering, or on a drive that has to spin up,
/// can take many seconds. Each folder is looked at on a thread of its own, and until the answer is
/// in, the last one stands.
@Observable
public final class FolderWatch {
    private var known: [URL: FolderReach] = [:]

    /// The folders being looked at, and whether each has to be looked at again afterwards. There is
    /// never more than one look at a folder at a time, or a silent server would tie up a thread for
    /// every one.
    @ObservationIgnored private var underway: [URL: Bool] = [:]
    @ObservationIgnored private let look: @Sendable (URL) -> FolderReach

    /// - Parameter look: Looks at a folder. It may take its time.
    public init(look: @escaping @Sendable (URL) -> FolderReach = FolderReach.of) {
        self.look = look
    }

    /// Whether a folder could be used when it was last looked at. `nil` until it has been.
    public func reach(of folder: URL) -> FolderReach? { known[folder] }

    /// Looks at the folders: they are new, or something may have changed.
    public func look(at folders: [URL]) {
        for folder in folders {
            if underway[folder] == nil { begin(folder) } else { underway[folder] = true }
        }
    }

    private func begin(_ folder: URL) {
        underway[folder] = false
        let look = look
        DispatchQueue.global(qos: .userInitiated).async {
            let reach = look(folder)
            Task { @MainActor in self.end(folder, reach) }
        }
    }

    private func end(_ folder: URL, _ reach: FolderReach) {
        if known[folder] != reach { known[folder] = reach }
        let again = underway.removeValue(forKey: folder) ?? false
        if again { begin(folder) }
    }
}
