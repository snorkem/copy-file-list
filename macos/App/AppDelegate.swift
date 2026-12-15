import AppKit
import AppModels

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The one model of the app, made when the window first asks for it.
    lazy var model: AppModel = {
        #if DEBUG
        if let demo = Demo.requested { return demo.makeModel() }
        #endif
        return AppModel(starter: Engine.start)
    }()

    /// Names and patterns are typed here, and every character counts. With the Mac's typing helpers
    /// on, `*--proxy*` turns into `*—proxy*` and straight quotes into curly ones, and nothing matches.
    func applicationWillFinishLaunching(_ notification: Notification) {
        for helper in ["QuoteSubstitution", "DashSubstitution", "PeriodSubstitution", "Capitalization", "SpellingCorrection", "TextReplacement"] {
            UserDefaults.standard.set(false, forKey: "NSAutomatic\(helper)Enabled")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        Snapshot.applyAppearanceIfRequested()
        Demo.requested?.play(on: model)
        Snapshot.takeIfRequested()
        Script.runIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Quitting in the middle of a run stops the run first, so no half-written file is left behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.monitor.isRunning else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = "A run is still going on."
        alert.informativeText = "Quitting stops it. Files already copied stay where they are, and the file being copied is removed."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Stop and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }

        model.monitor.cancel()
        Task {
            await model.currentRun?.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveSettings()
    }
}
