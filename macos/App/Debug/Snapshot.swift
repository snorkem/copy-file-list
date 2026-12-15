#if DEBUG
import AppKit

/// Saves a picture of each open window and quits, in debug builds only.
///
/// Launch with `-snapshot <path.png>`, usually together with `-demo <name>`. The app draws its
/// windows into the pictures itself, so this works when the screen is locked or asleep and cannot
/// be captured. The first window goes to the path given, and any others (a sheet, the burn-in
/// window) to the same name with `-2`, `-3` and so on before the extension.
enum Snapshot {
    static var requestedPath: String? {
        UserDefaults.standard.string(forKey: "snapshot")
    }

    /// How long to let the window settle before it is drawn, from `-snapshotDelay <seconds>`.
    private static var delay: Double {
        let given = UserDefaults.standard.double(forKey: "snapshotDelay")
        return given > 0 ? given : 2
    }

    /// Shows the app in light or dark mode whatever the Mac is set to, from `-appearance dark`
    /// or `-appearance light`.
    static func applyAppearanceIfRequested() {
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    static func takeIfRequested() {
        guard let path = requestedPath else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.width > 50 }
            for (offset, window) in windows.enumerated() {
                save(window, to: offset == 0 ? path : numbered(path, offset + 1))
            }
            if windows.isEmpty { FileHandle.standardError.write(Data("No window to draw\n".utf8)) }
            // Not NSApp.terminate, which would stop to ask about a run that is still going on
            exit(windows.isEmpty ? 1 : 0)
        }
    }

    private static func numbered(_ path: String, _ number: Int) -> String {
        let url = URL(fileURLWithPath: path)
        let name = url.deletingPathExtension().lastPathComponent + "-\(number)"
        return url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension).path
    }

    private static func save(_ window: NSWindow, to path: String) {
        // The frame view, so that the title bar and toolbar are in the picture
        guard let view = window.contentView?.superview ?? window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
