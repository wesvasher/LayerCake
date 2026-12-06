import SwiftUI

/// The inspector's Position section for any selection of shapes and groups, laid out like
/// Figma's: align buttons, X and Y, then the turn angle with rotate and flip buttons.
///
/// X and Y are the top-left of the box around everything selected, as it appears; typing
/// moves it all. One item aligns with its frame, several with the box around them.
struct PositionSection: View {
    let document: DesignDocument
    let items: Set<UUID>
    @Environment(\.undoManager) private var undoManager

    /// How things were when a middle-button scrub of X or Y began, for its one undo step.
    @State private var scrubBefore: DesignDocument.StructureSnapshot?
    @State private var scrubOrigins: [Layer] = []
    @State private var scrubStart: CGRect = .zero
    /// The shape as it was when a scrub of its angle began.
    @State private var turnOrigin: Layer?

    /// The one shape selected, which has an angle of its own to show.
    private var layer: Layer? {
        guard items.count == 1, let id = items.first else { return nil }
        return document.layer(withID: id)
    }

    var body: some View {
        Section("Position") {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    IconButtonGroup(buttons: [
                        .init(symbol: "align.horizontal.left", help: "Align left") { align(.left) },
                        .init(symbol: "align.horizontal.center", help: "Align horizontal centers") { align(.centerX) },
                        .init(symbol: "align.horizontal.right", help: "Align right") { align(.right) },
                    ])
                    IconButtonGroup(buttons: [
                        .init(symbol: "align.vertical.top", help: "Align top") { align(.top) },
                        .init(symbol: "align.vertical.center", help: "Align vertical centers") { align(.centerY) },
                        .init(symbol: "align.vertical.bottom", help: "Align bottom") { align(.bottom) },
                    ])
                }
                HStack(spacing: 8) {
                    positionBox("X", \.minX) { document.moveSelection(items, x: $0, y: nil, undoManager: undoManager) }
                    positionBox("Y", \.minY) { document.moveSelection(items, x: nil, y: $0, undoManager: undoManager) }
                }
                HStack(spacing: 8) {
                    angleBox
                    IconButtonGroup(buttons: [
                        .init(symbol: "rotate.right", help: "Rotate 90° right") {
                            document.rotate(items, by: 90, undoManager: undoManager)
                        },
                        .init(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Flip horizontal") {
                            document.flip(items, horizontally: true, undoManager: undoManager)
                        },
                        .init(symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", help: "Flip vertical") {
                            document.flip(items, horizontally: false, undoManager: undoManager)
                        },
                    ])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func align(_ edge: AlignEdge) {
        document.align(items, edge, undoManager: undoManager)
    }

    /// X or Y of the box around the selection. A middle-button scrub moves everything live
    /// and is undone in one step.
    private func positionBox(_ label: String, _ edge: KeyPath<CGRect, CGFloat>, set: @escaping (CGFloat) -> Void) -> some View {
        NumberBox(
            label: label,
            value: Binding(get: { document.selectionBounds(items)?[keyPath: edge] ?? 0 }, set: set),
            onScrubBegan: {
                scrubBefore = document.snapshot
                scrubStart = document.selectionBounds(items) ?? .zero
                scrubOrigins = document.focusedArtboardID.flatMap(document.artboard(withID:)).map { board in
                    board.normalized(items).flatMap(board.layers(in:))
                } ?? []
            },
            onScrubChanged: { value in
                let shift = value - scrubStart[keyPath: edge]
                document.moveLayersLive(scrubOrigins, by: edge == \CGRect.minX ? CGSize(width: shift, height: 0) : CGSize(width: 0, height: shift))
            },
            onScrubEnded: {
                if let before = scrubBefore { document.commitMove(restoring: before, undoManager: undoManager) }
                scrubBefore = nil
                scrubOrigins = []
            }
        )
    }

    /// The shape's angle in degrees. Several items, or a group, have no one angle to show;
    /// the buttons beside it still turn and flip them together.
    @ViewBuilder
    private var angleBox: some View {
        if let layer {
            let id = layer.id
            NumberBox(
                label: "", systemImage: "angle", suffix: "°",
                value: Binding(
                    get: { document.layer(withID: id)?.rotation ?? 0 },
                    set: { degrees in
                        document.updateLayer(id, actionName: "Rotate", undoManager: undoManager) {
                            $0.rotation = Layer.normalizedRotation(degrees)
                        }
                    }
                ),
                onScrubBegan: { turnOrigin = document.layer(withID: id) },
                onScrubChanged: { degrees in
                    document.updateLayerLive(id) { $0.rotation = Layer.normalizedRotation(degrees) }
                },
                onScrubEnded: {
                    if let start = turnOrigin {
                        document.commitLiveEdit(from: start, actionName: "Rotate", undoManager: undoManager)
                    }
                    turnOrigin = nil
                }
            )
        } else {
            HStack(spacing: 6) {
                Image(systemName: "angle").foregroundStyle(.secondary)
                Text("Mixed").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .inspectorBox()
            .help("Select a single shape to see its angle")
        }
    }
}

/// The inspector's Size section for one shape: its width and height side by side.
/// A turned shape's size is its own, before turning.
struct SizeSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager
    @State private var scrubOrigin: Layer?

    var body: some View {
        Section("Size") {
            HStack(spacing: 8) {
                sizeBox("W", \.frame.size.width)
                sizeBox("H", \.frame.size.height)
            }
            .padding(.vertical, 4)
        }
    }

    private func sizeBox(_ label: String, _ keyPath: WritableKeyPath<Layer, CGFloat>) -> some View {
        let id = layer.id
        return NumberBox(
            label: label,
            value: Binding(
                get: { document.layer(withID: id)?[keyPath: keyPath] ?? 0 },
                set: { value in
                    document.updateLayer(id, actionName: "Resize Layer", undoManager: undoManager) { $0[keyPath: keyPath] = value }
                }
            ),
            minimum: 1,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { value in document.updateLayerLive(id) { $0[keyPath: keyPath] = value } },
            onScrubEnded: {
                if let start = scrubOrigin {
                    document.commitLiveEdit(from: start, actionName: "Resize Layer", undoManager: undoManager)
                }
                scrubOrigin = nil
            }
        )
    }
}

/// The inspector's Appearance section for one shape: a button to hide or show it and its
/// opacity in percent. Rectangles and images also get a corner row, like Figma's: the
/// radius for all corners, corner smoothing with an on/off button and its percentage, and
/// a button that splits the radius into one box per corner.
struct AppearanceSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager
    @State private var scrubOrigin: Layer?

    /// The shape as it is now, rather than when the inspector last drew.
    private var current: Layer { document.layer(withID: layer.id) ?? layer }

    var body: some View {
        Section {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    layerBox(help: "Opacity", action: "Change Opacity", suffix: "%", maximum: 100,
                             get: { $0.opacity * 100 }, set: { $0.opacity = $1 / 100 }) {
                        Image(systemName: "checkerboard.rectangle")
                    }
                    Color.clear.frame(maxWidth: .infinity, minHeight: 28)
                }
                if layer.hasCorners {
                    cornerRows
                }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Appearance")
                Spacer()
                let hidden = current.isHidden
                Button {
                    document.setHidden(layer.id, !hidden, undoManager: undoManager)
                } label: {
                    Image(systemName: hidden ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                .help(hidden ? "Show" : "Hide")
            }
        }
    }

    // MARK: - Corners

    @ViewBuilder
    private var cornerRows: some View {
        let shape = current
        let maximum = shape.maxCornerRadius
        HStack(spacing: 8) {
            layerBox(help: "Corner radius", action: "Change Corner Radius", maximum: maximum,
                     isMixed: !shape.cornerRadii.areEqual,
                     get: { $0.cornerRadius }, set: { $0.cornerRadius = $1 }) {
                CornerGlyph()
            }
            smoothingBox(shape)
            ToggleIconButton(symbol: "viewfinder", isOn: shape.separateCorners,
                             help: shape.separateCorners ? "Use one radius for all corners" : "Set each corner's radius") {
                document.updateLayer(layer.id, actionName: "Change Corner Radius", undoManager: undoManager) {
                    $0.setSeparateCorners(!shape.separateCorners)
                }
            }
        }
        if shape.separateCorners {
            HStack(spacing: 8) {
                cornerBox(.init(x: -1, y: -1), "Top left", maximum: maximum)
                cornerBox(.init(x: 1, y: -1), "Top right", maximum: maximum)
            }
            HStack(spacing: 8) {
                cornerBox(.init(x: -1, y: 1), "Bottom left", maximum: maximum)
                cornerBox(.init(x: 1, y: 1), "Bottom right", maximum: maximum)
            }
        }
    }

    /// One corner's own radius.
    private func cornerBox(_ corner: ResizeHandle, _ name: String, maximum: CGFloat) -> some View {
        layerBox(help: "\(name) radius", action: "Change Corner Radius", maximum: maximum,
                 get: { $0.cornerRadii[corner] }, set: { $0.cornerRadii[corner] = $1 }) {
            CornerGlyph(corner: corner)
        }
    }

    /// Corner smoothing: a button turning it on and off, and how much, in percent. Changing
    /// the amount turns it on.
    private func smoothingBox(_ shape: Layer) -> some View {
        let id = layer.id
        let action = "Change Corner Smoothing"
        let value = Binding<CGFloat>(
            get: { (document.layer(withID: id)?.cornerSmoothing ?? 0) * 100 },
            set: { shown in
                document.updateLayer(id, actionName: action, undoManager: undoManager) {
                    $0.cornerSmoothing = shown / 100
                    $0.smoothCorners = true
                }
            }
        )
        return HStack(spacing: 6) {
            Button {
                document.updateLayer(id, actionName: shape.smoothCorners ? "Turn Off Corner Smoothing" : "Turn On Corner Smoothing",
                                     undoManager: undoManager) { $0.smoothCorners.toggle() }
            } label: {
                Image(systemName: shape.smoothCorners ? "app.fill" : "app")
                    .foregroundStyle(shape.smoothCorners ? Color.accentColor : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(shape.smoothCorners ? "Turn off corner smoothing" : "Smooth the corners, like iOS icons")
            ScrubbableNumberField(
                label: "Corner smoothing", value: value, minimum: 0, maximum: 100, scrubs: false,
                onScrubBegan: { scrubOrigin = document.layer(withID: id) },
                onScrubChanged: { shown in
                    document.updateLayerLive(id) { $0.cornerSmoothing = shown / 100; $0.smoothCorners = true }
                },
                onScrubEnded: { endScrub(action) }
            )
            .textFieldStyle(.plain)
            .labelsHidden()
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(shape.smoothCorners ? .primary : .secondary)
            Text("%").foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .inspectorBox()
        .contentShape(Rectangle())
        .scrubbable(value: value.wrappedValue, minimum: 0, maximum: 100,
                    onBegan: { scrubOrigin = document.layer(withID: id) },
                    onChanged: { shown in
                        document.updateLayerLive(id) { $0.cornerSmoothing = shown / 100; $0.smoothCorners = true }
                    },
                    onEnded: { endScrub(action) })
        .help("Corner smoothing")
    }

    // MARK: - Boxes

    /// A box editing one of the layer's numbers, as it's shown in the box.
    private func layerBox<Icon: View>(
        help: String, action: String, suffix: String? = nil, maximum: CGFloat? = nil, isMixed: Bool = false,
        get: @escaping (Layer) -> CGFloat, set: @escaping (inout Layer, CGFloat) -> Void,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let id = layer.id
        return NumberBox(
            label: help, icon: AnyView(icon()), suffix: suffix,
            value: Binding(
                get: { document.layer(withID: id).map(get) ?? 0 },
                set: { shown in
                    document.updateLayer(id, actionName: action, undoManager: undoManager) { set(&$0, shown) }
                }
            ),
            minimum: 0,
            maximum: maximum,
            isMixed: isMixed,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { shown in document.updateLayerLive(id) { set(&$0, shown) } },
            onScrubEnded: { endScrub(action) }
        )
        .help(help)
    }

    private func endScrub(_ action: String) {
        if let start = scrubOrigin {
            document.commitLiveEdit(from: start, actionName: action, undoManager: undoManager)
        }
        scrubOrigin = nil
    }
}

/// A small mark for a corner: a rounded corner bracket, turned to face `corner`. With no
/// corner it shows all four, for a radius that rounds every corner.
struct CornerGlyph: View {
    var corner: ResizeHandle? = nil

    var body: some View {
        Group {
            if let corner {
                OneCorner()
                    .stroke(.secondary, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .rotationEffect(.degrees(Self.angle(for: corner)))
            } else {
                ZStack {
                    ForEach(CornerRadii.corners, id: \.self) { corner in
                        OneCorner()
                            .stroke(.secondary, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                            .frame(width: 5, height: 5)
                            .rotationEffect(.degrees(Self.angle(for: corner)))
                            .offset(x: CGFloat(corner.x) * 3.5, y: CGFloat(corner.y) * 3.5)
                    }
                }
            }
        }
        .frame(width: 12, height: 12)
    }

    /// How far the top-left mark turns to face `corner`.
    private static func angle(for corner: ResizeHandle) -> Double {
        switch (corner.x < 0, corner.y < 0) {
        case (true, true): 0
        case (false, true): 90
        case (false, false): 180
        case (true, false): 270
        }
    }

    /// A rounded top-left corner.
    private struct OneCorner: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let r = rect.width * 0.6
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            return path
        }
    }
}

/// A square icon button that stays highlighted while it's on, like Figma's
/// independent-corners button.
struct ToggleIconButton: View {
    let symbol: String
    let isOn: Bool
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(width: 28, height: 28)
                .background(isOn ? Color.accentColor.opacity(0.18) : isHovered ? Color.primary.opacity(0.1) : IconButtonGroup.fill,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovered = $0 }
    }
}

/// A rounded box holding a label and a number you can type, or change by dragging
/// sideways anywhere on the box with the middle button (⇧ for slow, precise changes).
struct NumberBox: View {
    var label: String
    var systemImage: String? = nil
    /// Shown in place of the label or symbol.
    var icon: AnyView? = nil
    var suffix: String? = nil
    @Binding var value: CGFloat
    var minimum: CGFloat? = nil
    var maximum: CGFloat? = nil
    /// Shows "Mixed" in place of the number.
    var isMixed = false
    var onScrubBegan: () -> Void
    var onScrubChanged: (CGFloat) -> Void
    var onScrubEnded: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                icon.foregroundStyle(.secondary)
            } else if let systemImage {
                Image(systemName: systemImage).foregroundStyle(.secondary)
            } else {
                Text(label).foregroundStyle(.secondary)
            }
            ScrubbableNumberField(
                label: label, value: $value, minimum: minimum, maximum: maximum, scrubs: false, isMixed: isMixed,
                onScrubBegan: onScrubBegan, onScrubChanged: onScrubChanged, onScrubEnded: onScrubEnded
            )
            .textFieldStyle(.plain)
            .labelsHidden()
            // A unit sits right after the number, so the field only takes the room it needs.
            .fixedSize(horizontal: suffix != nil, vertical: false)
            if let suffix {
                Text(suffix).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .inspectorBox()
        // The whole box scrubs, label included, not just the number.
        .contentShape(Rectangle())
        .scrubbable(value: value, minimum: minimum, maximum: maximum, onBegan: onScrubBegan,
                    onChanged: onScrubChanged, onEnded: onScrubEnded)
    }
}

/// A row of icon buttons sharing one rounded box, like Figma's align buttons.
struct IconButtonGroup: View {
    struct Item: Identifiable {
        var symbol: String
        var help: String
        var action: () -> Void
        var id: String { symbol }
    }

    let buttons: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(buttons) { item in
                IconButton(item: item)
            }
        }
        .background(Self.fill, in: RoundedRectangle(cornerRadius: 6))
    }

    static let fill = Color.primary.opacity(0.06)
}

private struct IconButton: View {
    let item: IconButtonGroup.Item
    @State private var isHovered = false

    var body: some View {
        Button(action: item.action) {
            Image(systemName: item.symbol)
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
                .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(item.help)
        .onHover { isHovered = $0 }
    }
}

extension View {
    /// The rounded, lightly filled box the inspector's fields sit in.
    func inspectorBox() -> some View {
        padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: 6))
    }
}
