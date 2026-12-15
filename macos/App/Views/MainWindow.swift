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
            SetupView(model: model)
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
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .typedNames: typedNames
            case .typedExcludes: typedExcludes
            case .boxes(let boxes): BurnInBoxesSheet(boxes: boxes, close: model.closeBoxes)
            case .review(let review): ReviewNamesSheet(review: review) { model.endReview(searching: $0) }
            }
        }
    }

    private var typedNames: some View {
        TypedListSheet(
            title: "Names to Find",
            instructions: "One name or pattern per line, such as A001_C002*.mov. Lines that start with # are ignored.",
            text: model.form.typedNames
        ) { text in
            model.form.typedNames = text
            model.form.usesTypedNames = true
        }
    }

    private var typedExcludes: some View {
        TypedListSheet(
            title: "Files to Leave Out",
            instructions: "One pattern per line, such as *.tmp. Files whose names match are not copied.",
            text: model.form.typedExcludes
        ) { text in
            model.form.typedExcludes = text
            model.form.usesTypedExcludes = !model.form.typedExcludeList.isEmpty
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
