import AppModels
import CopyFileListKit
import Foundation

/// Connects the window to the engine.
enum Engine {
    /// What the first line of a run log calls the program that wrote it.
    nonisolated static let toolName: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version.map { "Copy File List for macOS \($0)" } ?? "Copy File List for macOS"
    }()

    /// Starts a run in the background and hands back its events.
    static let start: RunStarter = { options in
        CopyRun(options: options, tool: toolName).start()
    }
}
