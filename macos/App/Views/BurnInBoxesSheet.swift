import AppModels
import CopyFileListKit
import SwiftUI

/// The window for marking where the burned-in names are in the frame.
struct BurnInBoxesSheet: View {
    @Bindable var boxes: BurnInBoxes
    /// Closes the sheet: true to keep the boxes set, false to leave them as they were.
    let close: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.related) {
            Text("Burn-in Boxes")
                .font(.headline)
            Text("Drag on the picture to draw a box around each burned-in file name, up to \(Box.maxCount). Leave room for longer names. "
                + "Drag a box to move it, or a corner to resize it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            picture
            Group {
                position
                list
                tools
            }
            .disabled(boxes.state != .ready)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close(false) }
                    .keyboardShortcut(.cancelAction)
                Button("OK") { close(true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(boxes.state != .ready || boxes.isFinding)
            }
            .padding(.top, 4)
        }
        .padding(Spacing.margin)
        .resizableSheet(minimum: CGSize(width: 720, height: 620), opening: CGSize(width: 1080, height: 900))
        .confirmationDialog("Replace the boxes already set with the ones found automatically?", isPresented: $boxes.asksToReplace) {
            Button("Replace") { boxes.findBoxes() }
        }
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            // Dark whatever the appearance, as the surround of a picture is
            Color(white: 0.12)
            switch boxes.state {
            case .opening:
                ProgressView("Opening the video…")
                    .environment(\.colorScheme, .dark)
            case .failed(let reason):
                Text(reason)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .padding(40)
                    .environment(\.colorScheme, .dark)
            case .ready:
                FramePicture(boxes: boxes)
            }
        }
        .frame(minHeight: 270, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    private var position: some View {
        HStack(spacing: Spacing.related) {
            Text("Frame")
                .foregroundStyle(.secondary)
            Button { boxes.step(by: -1) } label: { Image(systemName: "chevron.left") }
                .help("One frame back")
                .accessibilityLabel("One frame back")
            // Without a step, which would draw a tick mark for every frame
            Slider(value: Binding(get: { Double(boxes.frameIndex) }, set: { boxes.show(frame: Int($0.rounded())) }),
                   in: 0...Double(max(1, boxes.frameCount - 1)))
                .disabled(boxes.frameCount < 2)
                .accessibilityLabel("Frame")
            Button { boxes.step(by: 1) } label: { Image(systemName: "chevron.right") }
                .help("One frame forward")
                .accessibilityLabel("One frame forward")
            Text(boxes.positionText)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 250, alignment: .trailing)
        }
    }

    // MARK: The list of boxes

    private struct Row: Identifiable {
        let id: Int
        let position: String
        let reading: BurnInBoxes.Reading
    }

    private var rows: [Row] {
        zip(boxes.boxes, boxes.readings).enumerated().map { Row(id: $0, position: $1.0.formatted, reading: $1.1) }
    }

    private var list: some View {
        Table(rows, selection: Binding(get: { boxes.selected }, set: { boxes.select($0) })) {
            TableColumn("Box") { row in
                Text("\(row.id + 1)")
                    .font(.callout.bold())
                    .foregroundStyle(.black)
                    .frame(width: 26, height: 17)
                    .background(Color(boxNumber: row.id), in: RoundedRectangle(cornerRadius: 3))
            }
            .width(36)
            TableColumn("Position") { row in
                Text(row.position).monospacedDigit()
            }
            .width(190)
            TableColumn("Reads on This Frame") { row in
                switch row.reading {
                case .names(let names) where !names.isEmpty:
                    Text(row.reading.text).monospaced().textSelection(.enabled)
                default:
                    Text(row.reading.text).foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 136)
        .onDeleteCommand { boxes.deleteSelected() }
    }

    private var tools: some View {
        HStack(spacing: Spacing.related) {
            if boxes.isFinding {
                Button("Stop") { boxes.stopFinding() }
                    .help("Stop looking and leave the boxes as they are")
            } else {
                Button("Auto-Detect") { boxes.autoDetect() }
                    .help("Look through the video for text that stays in place and changes like a file name")
            }
            Button("Delete Box") { boxes.deleteSelected() }
                .disabled(boxes.selected == nil || boxes.isFinding)
            Button("Clear All") { boxes.clear() }
                .disabled(boxes.boxes.isEmpty || boxes.isFinding)
            if boxes.isFinding {
                ProgressView().controlSize(.small)
            }
            Text(boxes.status)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(boxes.status)
            Spacer(minLength: 0)
        }
        // Two lines of status fit, so the window does not jump when a longer message comes
        .frame(height: 34)
    }
}

/// The frame with the boxes on it. Pressing and dragging draws, moves and resizes them.
private struct FramePicture: View {
    let boxes: BurnInBoxes

    @FocusState private var isFocused: Bool
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geometry in
            let area = BoxEditor.pictureRect(for: boxes.frameSize, in: geometry.size)
            ZStack(alignment: .topLeading) {
                if let frame = boxes.frame {
                    Image(decorative: frame.picture, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: area.width, height: area.height)
                        .offset(x: area.minX, y: area.minY)
                }
                Canvas { context, _ in
                    for (index, box) in boxes.boxes.enumerated() {
                        draw(box, index: index, isSelected: index == boxes.selected, in: area, context: context)
                    }
                    if let drawing = boxes.drawing {
                        draw(drawing, index: boxes.boxes.count, isSelected: true, in: area, context: context)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            isFocused = true
                            boxes.press(at: drag.startLocation, in: area)
                        }
                        boxes.drag(to: drag.location, in: area)
                    }
                    .onEnded { drag in
                        isDragging = false
                        boxes.release(at: drag.location, in: area)
                    }
            )
            .onContinuousHover { phase in
                guard case .active(let point) = phase, !isDragging else { return }
                pointer(for: boxes.target(at: point, in: area)).set()
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onDeleteCommand { boxes.deleteSelected() }
        .accessibilityLabel("Video frame with the burn-in boxes")
    }

    private func draw(_ box: Box, index: Int, isSelected: Bool, in area: CGRect, context: GraphicsContext) {
        let rect = BoxEditor.rect(of: box, in: area)
        let colour = Color(boxNumber: index)
        context.stroke(Path(rect), with: .color(colour), lineWidth: isSelected ? 3 : 2)

        let tag = BoxEditor.tagRect(for: box, number: index + 1, in: area)
        context.fill(Path(tag), with: .color(colour))
        context.draw(Text("\(index + 1)").font(.callout.bold()).foregroundStyle(.black), at: CGPoint(x: tag.midX, y: tag.midY))

        guard isSelected else { return }
        let size = BoxEditor.handleSize
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                context.fill(Path(CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)), with: .color(colour))
            }
        }
    }

    /// The pointer that says what a press would do.
    private func pointer(for target: BoxEditor.Target) -> NSCursor {
        switch target {
        case .corner(let right, let bottom):
            guard #available(macOS 15, *) else { return .crosshair }
            let corner: NSCursor.FrameResizePosition = bottom ? (right ? .bottomRight : .bottomLeft) : (right ? .topRight : .topLeft)
            return .frameResize(position: corner, directions: .all)
        case .box: return .openHand
        case .picture: return .crosshair
        case .outside: return .arrow
        }
    }
}

private extension Color {
    /// The colour of a box and of its row in the list.
    init(boxNumber index: Int) {
        let value = BoxEditor.colour(ofBox: index)
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
