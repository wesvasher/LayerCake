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

/// The inspector's Appearance section for one shape: a button to hide or show it, its
/// opacity in percent, and for rectangles and images, how round its corners are.
struct AppearanceSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager
    @State private var scrubOrigin: Layer?

    var body: some View {
        Section {
            HStack(spacing: 8) {
                layerBox(systemImage: "checkerboard.rectangle", suffix: "%", help: "Opacity",
                         \.opacity, action: "Change Opacity", minimum: 0, maximum: 100,
                         toShown: { $0 * 100 }, fromShown: { $0 / 100 })
                if layer.hasCorners {
                    layerBox(systemImage: "viewfinder", suffix: nil, help: "Corner radius",
                             \.cornerRadius, action: "Change Corner Radius", minimum: 0,
                             maximum: document.layer(withID: layer.id)?.maxCornerRadius)
                } else {
                    Color.clear.frame(maxWidth: .infinity, minHeight: 28)
                }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Appearance")
                Spacer()
                let hidden = document.layer(withID: layer.id)?.isHidden ?? false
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

    /// A box editing one of the layer's numbers, shown as `toShown` of the stored value.
    private func layerBox(
        systemImage: String, suffix: String?, help: String,
        _ keyPath: WritableKeyPath<Layer, CGFloat>, action: String,
        minimum: CGFloat, maximum: CGFloat? = nil,
        toShown: @escaping (CGFloat) -> CGFloat = { $0 }, fromShown: @escaping (CGFloat) -> CGFloat = { $0 }
    ) -> some View {
        let id = layer.id
        return NumberBox(
            label: help, systemImage: systemImage, suffix: suffix,
            value: Binding(
                get: { toShown(document.layer(withID: id)?[keyPath: keyPath] ?? 0) },
                set: { shown in
                    document.updateLayer(id, actionName: action, undoManager: undoManager) {
                        $0[keyPath: keyPath] = fromShown(shown)
                    }
                }
            ),
            minimum: minimum,
            maximum: maximum,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { shown in document.updateLayerLive(id) { $0[keyPath: keyPath] = fromShown(shown) } },
            onScrubEnded: {
                if let start = scrubOrigin {
                    document.commitLiveEdit(from: start, actionName: action, undoManager: undoManager)
                }
                scrubOrigin = nil
            }
        )
        .help(help)
    }
}

/// A rounded box holding a label and a number you can type, or change by dragging
/// sideways anywhere on the box with the middle button (⇧ for slow, precise changes).
struct NumberBox: View {
    var label: String
    var systemImage: String? = nil
    var suffix: String? = nil
    @Binding var value: CGFloat
    var minimum: CGFloat? = nil
    var maximum: CGFloat? = nil
    var onScrubBegan: () -> Void
    var onScrubChanged: (CGFloat) -> Void
    var onScrubEnded: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(.secondary)
            } else {
                Text(label).foregroundStyle(.secondary)
            }
            ScrubbableNumberField(
                label: label, value: $value, minimum: minimum, maximum: maximum, scrubs: false,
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
