import SwiftUI

/// A text field for the path of a file. A file dragged onto it from the Finder fills it in.
struct PathField: View {
    let prompt: String
    @Binding var text: String

    @State private var isDropTarget = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.roundedBorder)
            // A disabled empty field shows its prompt at full brightness, as if it had been typed in
            .opacity(!isEnabled && text.isEmpty ? 0.4 : 1)
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .opacity(isDropTarget ? 1 : 0)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let file = urls.first else { return false }
                text = file.displayPath
                return true
            } isTargeted: { isDropTarget = $0 }
    }
}

/// A sheet for typing a list, one entry per line, instead of choosing a file that holds it.
struct TypedListSheet: View {
    let title: String
    let instructions: String
    @State var text: String
    let onDone: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.related) {
            Text(title)
                .font(.headline)
            Text(instructions)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .frame(minWidth: 460, minHeight: 260)
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(.separator)
                }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    onDone(text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(Spacing.margin)
    }
}
