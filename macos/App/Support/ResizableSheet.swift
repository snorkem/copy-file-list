import SwiftUI

extension View {
    /// Lets the sheet this view fills be resized by its edges, which sheets normally cannot be.
    ///
    /// - Parameters:
    ///   - minimum: The smallest size the sheet can be given.
    ///   - opening: The size it opens at, or as near to it as fits on the screen.
    func resizableSheet(minimum: CGSize, opening: CGSize) -> some View {
        modifier(ResizableSheet(minimum: minimum, opening: opening))
    }
}

private struct ResizableSheet: ViewModifier {
    let minimum: CGSize
    let opening: CGSize

    func body(content: Content) -> some View {
        let size = openingSize
        let framed = content
            .frame(minWidth: minimum.width, idealWidth: size.width, maxWidth: .infinity,
                   minHeight: minimum.height, idealHeight: size.height, maxHeight: .infinity)
        if #available(macOS 15, *), !Self.usesWindow {
            framed.presentationSizing(.fitted)
        } else {
            // macOS 14 opens a sheet at its smallest size and has no setting for this
            framed.background(WindowReader { window in
                window.styleMask.insert(.resizable)
                // Not the window's own minimum size, which SwiftUI takes back
                window.contentView?.widthAnchor.constraint(greaterThanOrEqualToConstant: minimum.width).isActive = true
                window.contentView?.heightAnchor.constraint(greaterThanOrEqualToConstant: minimum.height).isActive = true
                window.setContentSize(size)
            })
        }
    }

    /// Debug builds can try the way of macOS 14 on a later system, with `-sheetsAsOnMacOS14 YES`.
    private static var usesWindow: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "sheetsAsOnMacOS14")
        #else
        false
        #endif
    }

    private var openingSize: CGSize {
        let room = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame.size ?? opening
        return CGSize(width: max(minimum.width, min(opening.width, room.width - 40)),
                      height: max(minimum.height, min(opening.height, room.height - 60)))
    }
}

/// Hands over the window a view has been put in, once, when the window is on screen.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { [weak view] in
            // Gives up when the sheet is gone before it was ever shown
            while let waiting = view, waiting.window?.isVisible != true {
                try? await Task.sleep(for: .milliseconds(20))
            }
            if let window = view?.window { found(window) }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
