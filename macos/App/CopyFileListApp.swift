import AppModels
import SwiftUI

@main
struct CopyFileListApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Copy File List", id: "main") {
            MainWindow(model: delegate.model)
        }
        .defaultSize(width: 900, height: 760)
        .commands {
            RunCommands(model: delegate.model)
        }
    }
}

/// The Run menu: the same actions as the buttons in the window, with keyboard shortcuts.
struct RunCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Run") {
            Button("Copy") { model.start(.copy) }
                .keyboardShortcut("r")
                .disabled(model.monitor.isRunning)
            Button("Dry Run") { model.start(.dryRun) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.monitor.isRunning)
            Button("Scan Only") { model.start(.scanOnly) }
                .disabled(model.monitor.isRunning || !model.canScanOnly)
            Divider()
            Button("Cancel") { model.monitor.cancel() }
                .keyboardShortcut(".")
                .disabled(!model.monitor.isRunning || model.monitor.isCancelling)
        }
    }
}
