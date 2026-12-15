import AppModels
import SwiftUI

/// Spacing used across the window, in multiples of four points.
enum Spacing {
    /// Between the window's edge and its contents.
    static let margin: CGFloat = 20
    /// Between groups of controls.
    static let group: CGFloat = 16
    /// Between a label and its control, and between controls that belong together.
    static let related: CGFloat = 8
}

/// The app's one window: what to do at the top, the run in the middle, what happened at the bottom.
struct MainWindow: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            SetupView(form: model.form)
                .disabled(model.monitor.isRunning)
                .padding(Spacing.margin)
            Divider()
            RunBar(model: model)
                .padding(.horizontal, Spacing.margin)
                .padding(.vertical, Spacing.related)
            Divider()
            ResultsView(model: model)
        }
        .frame(minWidth: 780, minHeight: 660)
        .background(WindowCloseGuard(isRunning: model.monitor.isRunning))
        .alert(model.problem ?? "", isPresented: problemIsShown) {
            Button("OK") {}
        }
    }

    private var problemIsShown: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }
}

/// Keeps the window from being closed in the middle of a run. Quitting still asks first.
private struct WindowCloseGuard: NSViewRepresentable {
    let isRunning: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // The view is not in its window yet when it is first made
        DispatchQueue.main.async {
            view.window?.standardWindowButton(.closeButton)?.isEnabled = !isRunning
        }
    }
}
