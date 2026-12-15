import AppModels
import CopyFileListKit
import Foundation

/// Connects the window to the engine.
enum Engine {
    /// Starts a run. Until the engine's run loop is in place this reports that it is missing.
    static let start: RunStarter = { _ in
        struct NotBuilt: LocalizedError {
            var errorDescription: String? { "The engine is not connected yet." }
        }
        return RunHandle(events: AsyncThrowingStream { $0.finish(throwing: NotBuilt()) }, cancel: {})
    }
}
