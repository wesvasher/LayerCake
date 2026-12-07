import AppKit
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
        InspectorSection("Position") {
                InspectorRow {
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
                InspectorRow {
                    positionBox("X", \.minX) { document.moveSelection(items, x: $0, y: nil, undoManager: undoManager) }
                    positionBox("Y", \.minY) { document.moveSelection(items, x: nil, y: $0, undoManager: undoManager) }
                }
                InspectorRow {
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

    /// Typing a text layer's width makes it wrap there; typing its height fixes its size.
    static func fitText(_ layer: inout Layer, changing keyPath: WritableKeyPath<Layer, CGFloat>) {
        guard layer.kind == .text else { return }
        let isWidth = keyPath == \Layer.frame.size.width
        layer.updateText { $0.sizing = isWidth && $0.sizing != .fixed ? .autoHeight : .fixed }
    }
    @Environment(\.undoManager) private var undoManager
    @State private var scrubOrigin: Layer?

    var body: some View {
        InspectorSection("Size") {
            InspectorRow {
                sizeBox("W", \.frame.size.width)
                sizeBox("H", \.frame.size.height)
            }
        }
    }

    private func sizeBox(_ label: String, _ keyPath: WritableKeyPath<Layer, CGFloat>) -> some View {
        let id = layer.id
        return NumberBox(
            label: label,
            value: Binding(
                get: { document.layer(withID: id)?[keyPath: keyPath] ?? 0 },
                set: { value in
                    document.updateLayer(id, actionName: "Resize Layer", undoManager: undoManager) {
                        $0[keyPath: keyPath] = value
                        Self.fitText(&$0, changing: keyPath)
                    }
                }
            ),
            minimum: 1,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { value in
                document.updateLayerLive(id) {
                    $0[keyPath: keyPath] = value
                    Self.fitText(&$0, changing: keyPath)
                }
            },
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
        InspectorSection("Appearance") {
                InspectorRow {
                    layerBox(help: "Opacity", action: "Change Opacity", suffix: "%", maximum: 100,
                             get: { $0.opacity * 100 }, set: { $0.opacity = $1 / 100 }) {
                        Image(systemName: "checkerboard.rectangle")
                    }
                    Color.clear.frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
                }
                if layer.hasCorners {
                    cornerRows
                }
        } accessory: {
            let hidden = current.isHidden
            Button {
                document.setHidden(layer.id, !hidden, undoManager: undoManager)
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye")
                    .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hidden ? "Show" : "Hide")
        }
    }

    // MARK: - Corners

    @ViewBuilder
    private var cornerRows: some View {
        let shape = current
        let maximum = shape.maxCornerRadius
        InspectorRow {
            layerBox(help: "Corner radius", action: "Change Corner Radius", maximum: maximum,
                     isMixed: !shape.cornerRadii.areEqual,
                     get: { $0.cornerRadius }, set: { $0.cornerRadius = $1 }) {
                CornerGlyph()
            }
            Color.clear.frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
        } trailing: {
            ToggleIconButton(symbol: "viewfinder", isOn: shape.separateCorners,
                             help: shape.separateCorners ? "Use one radius for all corners" : "Set each corner's radius") {
                document.updateLayer(layer.id, actionName: "Change Corner Radius", undoManager: undoManager) {
                    $0.setSeparateCorners(!shape.separateCorners)
                }
            }
        }
        if shape.separateCorners {
            InspectorRow {
                cornerBox(.init(x: -1, y: -1), "Top left", maximum: maximum)
                cornerBox(.init(x: 1, y: -1), "Top right", maximum: maximum)
            }
            InspectorRow {
                cornerBox(.init(x: -1, y: 1), "Bottom left", maximum: maximum)
                cornerBox(.init(x: 1, y: 1), "Bottom right", maximum: maximum)
            }
        }
        smoothingRow(shape)
    }

    /// One corner's own radius.
    private func cornerBox(_ corner: ResizeHandle, _ name: String, maximum: CGFloat) -> some View {
        layerBox(help: "\(name) radius", action: "Change Corner Radius", maximum: maximum,
                 get: { $0.cornerRadii[corner] }, set: { $0.cornerRadii[corner] = $1 }) {
            CornerGlyph(corner: corner)
        }
    }

    /// Corner smoothing, on a row of its own: a labeled switch turning it on and off, and
    /// how much, in percent, with a menu of presets such as iOS's 60%. Changing the amount
    /// turns it on.
    @ViewBuilder
    private func smoothingRow(_ shape: Layer) -> some View {
        let id = layer.id
        let action = "Change Corner Smoothing"
        let isOn = shape.smoothCorners
        let value = Binding<CGFloat>(
            get: { (document.layer(withID: id)?.cornerSmoothing ?? 0) * 100 },
            set: { shown in
                document.updateLayer(id, actionName: action, undoManager: undoManager) {
                    $0.cornerSmoothing = shown / 100
                    $0.smoothCorners = true
                }
            }
        )
        InspectorRow {
            SmoothingSwitch(isOn: isOn) {
                document.updateLayer(id, actionName: isOn ? "Turn Off Corner Smoothing" : "Turn On Corner Smoothing",
                                     undoManager: undoManager) { $0.smoothCorners.toggle() }
            }
            HStack(spacing: 0) {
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
                Text("%").foregroundStyle(.secondary).padding(.leading, 2)
                if let preset = shape.cornerSmoothingPreset {
                    Text(preset.name)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isOn ? .primary : .secondary)
            .opacity(isOn ? 1 : 0.6)
            .inspectorBox()
            .contentShape(Rectangle())
            .scrubbable(value: value.wrappedValue, minimum: 0, maximum: 100,
                        onBegan: { scrubOrigin = document.layer(withID: id) },
                        onChanged: { shown in
                            document.updateLayerLive(id) { $0.cornerSmoothing = shown / 100; $0.smoothCorners = true }
                        },
                        onEnded: { endScrub(action) })
            .help(isOn ? "How smooth the corners are" : "Type an amount to smooth the corners")
        } trailing: {
            SmoothingPresetMenu(current: shape.cornerSmoothingPreset, isOn: isOn) { preset in
                if let preset {
                    document.updateLayer(id, actionName: action, undoManager: undoManager) { $0.applyCornerSmoothing(preset) }
                } else {
                    document.updateLayer(id, actionName: "Turn Off Corner Smoothing", undoManager: undoManager) {
                        $0.smoothCorners = false
                    }
                }
            }
        }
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

/// The switch for corner smoothing: a small switch with "Smooth" beside it, like Sketch's
/// Clip content switch. Clicking the word flips it too.
struct SmoothingSwitch: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Smooth corners", isOn: Binding(get: { isOn }, set: { if $0 != isOn { action() } }))
                .toggleStyle(TinySwitchStyle())
            Text("Smooth")
                .lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight, alignment: .leading)
        .help(isOn ? "Turn off corner smoothing" : "Smooth the corners, like iOS icons")
    }
}

/// A switch about half the size of the smallest standard one, for a dense panel: a pill
/// that fills with the accent color, with a white knob that slides across.
struct TinySwitchStyle: ToggleStyle {
    static let size = CGSize(width: 18, height: 10)

    func makeBody(configuration: Configuration) -> some View {
        let size = Self.size
        let knob = size.height - 2
        Button {
            withAnimation(.snappy(duration: 0.15)) { configuration.isOn.toggle() }
        } label: {
            Capsule()
                .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.2))
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
                        .frame(width: knob, height: knob)
                        .padding(1)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// A menu of named smoothing amounts, such as iOS's 60%, and Off for plain round corners.
struct SmoothingPresetMenu: View {
    let current: CornerSmoothingPreset?
    let isOn: Bool
    /// The preset picked, or nil for Off.
    let pick: (CornerSmoothingPreset?) -> Void

    var body: some View {
        Menu {
            Toggle("Off (Circular)", isOn: Binding(get: { !isOn }, set: { _ in pick(nil) }))
            Divider()
            ForEach(Layer.cornerSmoothingPresets, id: \.self) { preset in
                Toggle(preset.title, isOn: Binding(get: { current == preset }, set: { _ in pick(preset) }))
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Smoothing presets")
        .accessibilityLabel("Smoothing presets")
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
                            .frame(width: 4, height: 4)
                            .rotationEffect(.degrees(Self.angle(for: corner)))
                            .offset(x: CGFloat(corner.x) * 3, y: CGFloat(corner.y) * 3)
                    }
                }
            }
        }
        .frame(width: 10, height: 10)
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
                .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                .background(isOn ? Color.accentColor.opacity(0.18) : isHovered ? Color.primary.opacity(0.1) : .clear,
                            in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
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
        HStack(spacing: 0) {
            // Labels and icons sit in a fixed slot, so numbers line up down the panel.
            Group {
                if let icon {
                    icon
                } else if let systemImage {
                    Image(systemName: systemImage)
                } else {
                    Text(label)
                }
            }
            .foregroundStyle(.secondary)
            .imageScale(.small)
            .frame(width: InspectorMetrics.labelSlot, alignment: .leading)
            ScrubbableNumberField(
                label: label, value: $value, minimum: minimum, maximum: maximum, scrubs: false, isMixed: isMixed,
                onScrubBegan: onScrubBegan, onScrubChanged: onScrubChanged, onScrubEnded: onScrubEnded
            )
            .textFieldStyle(.plain)
            .labelsHidden()
            // A unit sits right after the number, so the field only takes the room it needs.
            .fixedSize(horizontal: suffix != nil, vertical: false)
            if let suffix {
                Text(suffix).foregroundStyle(.secondary).padding(.leading, 2)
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
        .background(Self.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
    }

    static let fill = Color.primary.opacity(0.06)
}

private struct IconButton: View {
    let item: IconButtonGroup.Item
    @State private var isHovered = false

    var body: some View {
        Button(action: item.action) {
            Image(systemName: item.symbol)
                .frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
                .contentShape(Rectangle())
                .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
        }
        .buttonStyle(.plain)
        .help(item.help)
        .onHover { isHovered = $0 }
    }
}

extension View {
    /// The rounded, lightly filled box the inspector's fields sit in.
    func inspectorBox() -> some View {
        padding(.horizontal, InspectorMetrics.boxPadding)
            .frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
            .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
    }
}

/// The inspector's measurements, taken from Figma's 240-point-wide design panel: a
/// 16-point margin, two columns of fields, a 24-point column for icon buttons at the
/// right, 24-point-high fields 8 points apart, and 11-point text.
enum InspectorMetrics {
    static let width: CGFloat = 240
    static let leadingMargin: CGFloat = 16
    static let trailingMargin: CGFloat = 8
    static let spacing: CGFloat = 8
    static let rowHeight: CGFloat = 24
    static let iconColumn: CGFloat = 24
    static let boxRadius: CGFloat = 5
    /// Inside a field: the space before its label, and the label's slot before the number.
    static let boxPadding: CGFloat = 8
    static let labelSlot: CGFloat = 16
    static let fontSize: CGFloat = 11
    /// A section's title sits in a band this tall, a little below the line above it.
    static let headerHeight: CGFloat = 32
    static let headerTop: CGFloat = 4
    static let sectionBottom: CGFloat = 16
}

/// One section of the inspector, Figma style: a title with an optional button at the
/// right, its rows, and a thin line underneath.
struct InspectorSection<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var accessory: Accessory

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.spacing) {
            HStack(spacing: InspectorMetrics.spacing) {
                Text(title)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                accessory
            }
            .frame(height: InspectorMetrics.headerHeight)
            content
        }
        .padding(.top, InspectorMetrics.headerTop)
        .padding(.bottom, InspectorMetrics.sectionBottom)
        .padding(.leading, InspectorMetrics.leadingMargin)
        .padding(.trailing, InspectorMetrics.trailingMargin)
        .overlay(alignment: .bottom) { Divider() }
    }
}

extension InspectorSection where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

/// A row of the inspector's grid: fields sharing the width in equal columns, then the
/// icon column at the right, empty or holding a button.
struct InspectorRow<Content: View, Trailing: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    init(@ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: InspectorMetrics.spacing) {
            HStack(spacing: InspectorMetrics.spacing) { content }
                .frame(maxWidth: .infinity)
            trailing.frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
        }
    }
}

extension InspectorRow where Trailing == Color {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content) { Color.clear }
    }
}

/// The top of the inspector: the selection's name, which you can edit, and what it is,
/// like the layer name across the top of Figma's panel. Or just a title, when there's
/// no one thing to name.
struct NameHeader: View {
    var name: Binding<String>? = nil
    var title: String = ""
    var detail: String? = nil
    var isPlaceholder = false

    var body: some View {
        HStack(spacing: InspectorMetrics.spacing) {
            if let name {
                TextField("Name", text: name)
                    .textFieldStyle(.plain)
                    .labelsHidden()
            } else {
                Text(title)
                    .foregroundStyle(isPlaceholder ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let detail {
                Text(detail).foregroundStyle(.secondary).font(.system(size: InspectorMetrics.fontSize))
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .frame(height: 48)
        .padding(.leading, InspectorMetrics.leadingMargin)
        .padding(.trailing, InspectorMetrics.leadingMargin)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// A color in a field: a swatch you click to pick a color, and its hex code, like
/// Figma's fill row.
struct ColorBox: View {
    @Binding var color: Color
    /// What the palette is titled, here and as a floating window.
    var title = "Color"
    @State private var isPicking = false
    @Environment(\.paletteOpener) private var paletteOpener

    var body: some View {
        HStack(spacing: 8) {
            // A swatch, see-through colors over a checkerboard, that opens the palette.
            Button {
                // Docked under the Design panel, or else a popover.
                if let paletteOpener {
                    paletteOpener.open(OpenPalette(title: title) { [$color] in AnyView(ColorPalette(color: $color)) })
                } else {
                    isPicking.toggle()
                }
            } label: {
                ZStack {
                    Checkerboard(square: 4)
                    Rectangle().fill(color)
                }
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Pick a color")
            .accessibilityLabel("Color")
            .popover(isPresented: $isPicking, arrowEdge: .leading) {
                PaletteContainer(title: title) { [$color] in ColorPalette(color: $color) }
            }
            Text(Self.hex(color))
                .monospacedDigit()
            Spacer(minLength: 0)
            if let alpha = Self.alpha(color), alpha < 1 {
                Text("\(Int((alpha * 100).rounded())) %").foregroundStyle(.secondary)
            }
        }
        .inspectorBox()
    }

    /// The color's sRGB hex code, like D9D9D9.
    static func hex(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "—" }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    static func alpha(_ color: Color) -> CGFloat? {
        NSColor(color).usingColorSpace(.sRGB)?.alphaComponent
    }
}

/// A row of text buttons sharing one box, like `IconButtonGroup` with words.
struct TextButtonGroup: View {
    struct Item {
        var title: String
        var help: String
        var action: () -> Void
    }

    let buttons: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(buttons.indices, id: \.self) { i in
                Button(action: buttons[i].action) {
                    Text(buttons[i].title)
                        .frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(buttons[i].help)
            }
        }
        .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
    }
}
