#if DEBUG
import AppKit

/// Presses, drags and types in the app's own windows, in debug builds only.
///
/// Launch with `-script "<step>; <step>; …"`. The steps are carried out on the front window (the
/// sheet, when one is open), without the app coming to the front or the Mac's pointer moving:
///
/// - `wait 2` waits two seconds.
/// - `click 100,200` and `drag 100,200 300,240` work in points from the window's top left corner.
/// - `size` prints the window's size and whether it can be resized, and `size 900,700` sets it.
/// - `type some text` types, and `key return`, `key escape` and `key delete` press a key.
/// - `close` does what Command-W does.
/// - `shot /path/name.png` saves a picture of the window. `quit` ends the app.
enum Script {
    static func runIfRequested() {
        guard let script = UserDefaults.standard.string(forKey: "script") else { return }
        actAsTheFrontWindow()
        let steps = script.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for step in steps {
                let parts = step.split(separator: " ", maxSplits: 1).map(String.init)
                await perform(parts[0], parts.count > 1 ? parts[1] : "")
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// Has every window take itself for the one in front. A press on any other window only brings
    /// it forward, and the script runs with the app in the background.
    private static func actAsTheFrontWindow() {
        for (asked, answer) in [(#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.alwaysInFront)),
                                (#selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.alwaysInFront))] {
            guard let asked = class_getInstanceMethod(NSWindow.self, asked),
                  let answer = class_getInstanceMethod(NSWindow.self, answer) else { continue }
            method_setImplementation(asked, method_getImplementation(answer))
        }
    }

    /// The sheet that is open, or the main window.
    private static var window: NSWindow? {
        let main = NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 50 }
        var front = main
        while let sheet = front?.attachedSheet { front = sheet }
        return front
    }

    private static func perform(_ action: String, _ argument: String) async {
        guard let window else { return report("no window for \(action)") }
        switch action {
        case "wait":
            try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
        case "click", "drag":
            let points = argument.split(separator: " ").compactMap { text -> NSPoint? in
                let numbers = text.split(separator: ",").compactMap { Double($0) }
                guard numbers.count == 2 else { return nil }
                return NSPoint(x: numbers[0], y: window.frame.height - numbers[1])
            }
            guard let start = points.first, let end = points.last else { return report("\(action) needs points") }
            await drag(from: start, to: end, in: window)
        case "size":
            let size = argument.split(separator: ",").compactMap { Double($0) }
            if size.count == 2 { window.setContentSize(CGSize(width: size[0], height: size[1])) }
            report("\(window.frame.size), \(window.styleMask.contains(.resizable) ? "can" : "cannot") be resized, at least \(window.contentMinSize)")
        case "type":
            for character in argument { key(String(character), code: 0, in: window) }
        case "key":
            switch argument {
            case "return": key("\r", code: 36, in: window)
            case "escape": key("\u{1B}", code: 53, in: window)
            case "delete": key("\u{7F}", code: 51, in: window)
            default: report("unknown key \(argument)")
            }
        case "close":
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            let item = menus.flatMap(\.items).first { $0.action == #selector(NSWindow.performClose(_:)) }
            item?.menu?.update()
            report("Close is \(item.map { $0.isEnabled ? "on" : "off" } ?? "not in the menus")")
            window.performClose(nil)
            report("the window is \(window.isVisible ? "open" : "closed")")
        case "shot":
            Snapshot.save(window, to: argument)
        case "quit":
            exit(0)
        default:
            report("unknown step \(action)")
        }
    }

    /// Puts the events of a press, a drag and a release in the app's queue, as the Mac's own
    /// pointer does. Controls that follow the pointer themselves read them from there.
    private static func drag(from start: NSPoint, to end: NSPoint, in window: NSWindow) async {
        func post(_ type: NSEvent.EventType, _ point: NSPoint) async {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        // The first press on a window that is not in front is kept from its views unless they ask for it
        if let hit = window.contentView?.hitTest(start), let asked = class_getInstanceMethod(type(of: hit), #selector(NSView.acceptsFirstMouse(for:))),
           let answer = class_getInstanceMethod(NSView.self, #selector(NSView.alwaysAcceptsFirstMouse(for:))) {
            method_setImplementation(asked, method_getImplementation(answer))
        }
        await post(.leftMouseDown, start)
        if start != end {
            for step in 1...8 {
                let share = Double(step) / 8
                await post(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share))
            }
        }
        await post(.leftMouseUp, end)
    }

    /// Keys go through the app's queue too, so they reach a text field, the default button and the
    /// Cancel button in the order the Mac gives them.
    private static func key(_ characters: String, code: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    private static func report(_ text: String) {
        FileHandle.standardError.write(Data("script: \(text)\n".utf8))
    }
}

private extension NSWindow {
    @objc var alwaysInFront: Bool { true }
}
private extension NSView {
    @objc func alwaysAcceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
#endif
