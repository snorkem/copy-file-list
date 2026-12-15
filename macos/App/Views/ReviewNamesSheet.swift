import AppModels
import SwiftUI

/// The names read from a burn-in, to tick, correct, add to or remove from before they are searched for.
struct ReviewNamesSheet: View {
    @Bindable var review: NameReview
    /// Closes the sheet: true to go on and search for the names, false to stop.
    let end: (Bool) -> Void

    @State private var selection: Set<NameReview.Row.ID> = []
    @State private var asksToDiscard = false
    @FocusState private var editing: NameReview.Row.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.related) {
            Text(review.heading)
                .font(.headline)
            Text("Only ticked names are searched for. Double-click a name to correct it. Spellings merged into another name are listed "
                + "unticked: tick one if it is really a different file. Readings rejected as misreads are unticked too.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if review.carriesChangesOver {
                Label("Your changes from the last review of this video are filled in.", systemImage: "arrow.uturn.backward.circle")
                    .font(.callout)
            }

            ScrollViewReader { scroller in
                table
                HStack(spacing: Spacing.related) {
                    Button("Add Name") {
                        let added = review.addName()
                        selection = [added]
                        // The row has to be on screen before its field can take the keyboard
                        DispatchQueue.main.async {
                            scroller.scrollTo(added)
                            editing = added
                        }
                    }
                    .help("Add a name the scan missed")
                    Button("Remove") {
                        editing = nil
                        review.remove(selection)
                        selection = []
                    }
                    .disabled(selection.isEmpty)
                    .help("Take the selected names off the list")
                    Button("Tick All") { review.tickAll(true) }
                    Button("Untick All") { review.tickAll(false) }
                    Spacer()
                    Text(review.countText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if let problem = review.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    // Correcting a long list is work, and Escape is easily pressed once too often
                    if review.hasChanges { asksToDiscard = true } else { end(false) }
                }
                    .keyboardShortcut(.cancelAction)
                // Return belongs to a name that is selected or being edited. Someone who believes
                // they are correcting a name must not start the copy with it.
                Button("Continue") { end(true) }
                    .keyboardShortcut(editing == nil && selection.isEmpty ? .defaultAction : nil)
                    .disabled(!review.canContinue)
            }
            .padding(.top, 4)
        }
        .padding(Spacing.margin)
        .onChange(of: editing) { _, row in
            if let row { review.beginEdit(of: row) } else { review.endEdit() }
        }
        .alert("Discard your changes to the names?", isPresented: $asksToDiscard) {
            Button("Keep Reviewing", role: .cancel) {}
            Button("Discard", role: .destructive) { end(false) }
        } message: {
            Text("Nothing has been copied. The names you changed in this window will be lost.")
        }
        .resizableSheet(minimum: CGSize(width: 760, height: 420), opening: CGSize(width: 980, height: 620))
    }

    private var table: some View {
        Table($review.rows, selection: $selection) {
            TableColumn("Name") { $row in
                HStack(spacing: 6) {
                    Toggle("Search for this name", isOn: $row.isTicked)
                        .labelsHidden()
                    TextField("Name", text: $row.name)
                        .font(.body.monospaced())
                        .foregroundStyle(row.isSetAside && !row.isTicked ? .secondary : .primary)
                        .focused($editing, equals: row.id)
                        .onSubmit {
                            editing = nil
                            selection = []
                        }
                        .onExitCommand {
                            review.cancelEdit()
                            editing = nil
                        }
                }
            }
            .width(min: 220, ideal: 330)
            TableColumn("Box") { $row in
                detail(row.box, of: row)
            }
            .width(36)
            TableColumn("First Seen") { $row in
                detail(row.firstSeen, of: row)
            }
            .width(min: 82, ideal: 86, max: 110)
            TableColumn("Frames") { $row in
                detail(row.framesSeen, of: row)
            }
            .width(min: 50, ideal: 56, max: 80)
            TableColumn("Confidence") { $row in
                detail(row.confidence, of: row)
            }
            .width(min: 70, ideal: 76, max: 90)
            TableColumn("Note") { $row in
                if row.isLowConfidence && !row.isSetAside {
                    Label(row.note, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("Read with low confidence: check this name")
                } else {
                    Text(row.note)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.note)
                }
            }
            .width(min: 130, ideal: 240)
        }
        .onKeyPress(.return) {
            guard editing == nil, selection.count == 1, let selected = selection.first else { return .ignored }
            editing = selected
            return .handled
        }
    }

    private func detail(_ text: String, of row: NameReview.Row) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(row.isSetAside ? .secondary : .primary)
    }
}
