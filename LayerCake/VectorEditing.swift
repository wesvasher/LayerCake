import SwiftUI

/// The points and handles of the vector being edited, drawn over it on the canvas.
///
/// Click a point to select it, ⇧-click to add or remove it, and drag to move the selected
/// points. A selected point shows its handles, which drag to reshape the curves either
/// side; a smooth point's other handle follows, unless ⌥ is held. Double-click a point
/// to switch it between a sharp corner and a smooth curve, and double-click the outline
/// to add a point there. Delete removes the selected points, arrow keys nudge them, and
/// Escape or Return finishes.
struct VectorEditOverlay: View {
    let layer: Layer
    let document: DesignDocument
    let zoom: CGFloat
    @Environment(\.undoManager) private var undoManager

    /// The layer as it was when the current drag began.
    @State private var dragOrigin: Layer?
    /// The points selected before the current press, for ⇧-click to take one out again.
    @State private var wasSelected = false

    private static let space = "vectorEdit"

    var body: some View {
        let graphic = layer.vector ?? VectorGraphic(shapes: [], size: .zero)
        let scale = layer.vectorScale
        let selected = document.selectedVectorNodes
        ZStack(alignment: .topLeading) {
            outline(graphic, scale: scale)
            ForEach(Array(selected), id: \.self) { ref in
                if let node = graphic[ref] { handles(node, ref: ref, scale: scale) }
            }
            ForEach(graphic.allNodes, id: \.ref) { item in
                anchor(item.node, ref: item.ref, isSelected: selected.contains(item.ref), scale: scale)
            }
        }
        .frame(width: layer.frame.width, height: layer.frame.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        // Drawn and clicked the way the layer is: mirrored, then turned around its middle.
        .scaleEffect(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1)
        .rotationEffect(.degrees(layer.rotation))
        .offset(x: layer.frame.minX, y: layer.frame.minY)
    }

    private func scaled(_ p: CGPoint, _ scale: CGSize) -> CGPoint {
        CGPoint(x: p.x * scale.width, y: p.y * scale.height)
    }

    /// The outline in a thin line, which takes double-clicks to add a point.
    private func outline(_ graphic: VectorGraphic, scale: CGSize) -> some View {
        let path = graphic.shapes.reduce(into: Path()) { $0.addPath($1.path(scale: scale)) }
        return path
            .stroke(Color.accentColor, lineWidth: 1 / zoom)
            .contentShape(path.strokedPath(StrokeStyle(lineWidth: 10 / zoom)))
            .onTapGesture(coordinateSpace: .named(Self.space)) { location in
                guard NSApp.currentEvent?.clickCount == 2 else {
                    document.selectedVectorNodes = []
                    return
                }
                addPoint(at: location, scale: scale)
            }
            .frame(width: layer.frame.width, height: layer.frame.height, alignment: .topLeading)
    }

    private func addPoint(at location: CGPoint, scale: CGSize) {
        guard let graphic = document.layer(withID: layer.id)?.vector else { return }
        let target = CGPoint(x: location.x / scale.width, y: location.y / scale.height)
        let tolerance = 10 / zoom / min(scale.width, scale.height)
        guard let hit = graphic.nearestSegmentPoint(to: target, tolerance: tolerance),
              let (updated, ref) = graphic.insertingNode(shape: hit.shape, subpath: hit.subpath, segment: hit.segment, t: hit.t)
        else { return }
        document.updateLayer(layer.id, actionName: "Add Point", undoManager: undoManager) { $0.vector = updated }
        document.selectedVectorNodes = [ref]
    }

    /// A point's circle: white, or filled blue when selected.
    private func anchor(_ node: VectorNode, ref: VectorNodeRef, isSelected: Bool, scale: CGSize) -> some View {
        VectorMarker.point(selected: isSelected, unit: 1 / zoom)
            // A bigger target than the circle itself.
            .padding(4 / zoom)
            .contentShape(Rectangle())
            .position(scaled(node.point, scale))
            .gesture(anchorDrag(ref, scale: scale))
    }

    /// A selected point's handles: a line out to a small diamond on each side that has one.
    @ViewBuilder
    private func handles(_ node: VectorNode, ref: VectorNodeRef, scale: CGSize) -> some View {
        let anchor = scaled(node.point, scale)
        ForEach([HandleSide.in, .out], id: \.self) { side in
            if let handle = side == .in ? node.handleIn : node.handleOut {
                let end = scaled(handle, scale)
                VectorMarker.handleLine(from: anchor, to: end, unit: 1 / zoom)
                VectorMarker.handle(unit: 1 / zoom)
                    .padding(5 / zoom)
                    .contentShape(Rectangle())
                    .position(end)
                    .gesture(handleDrag(ref, side: side, scale: scale))
            }
        }
    }

    enum HandleSide: Hashable { case `in`, out }

    // MARK: - Dragging

    private func delta(_ value: DragGesture.Value, _ scale: CGSize) -> CGSize {
        CGSize(width: (value.location.x - value.startLocation.x) / scale.width,
               height: (value.location.y - value.startLocation.y) / scale.height)
    }

    private func moved(_ value: DragGesture.Value) -> Bool {
        hypot(value.translation.width, value.translation.height) >= 2
    }

    /// Selects a point when pressed and moves every selected point while dragged.
    private func anchorDrag(_ ref: VectorNodeRef, scale: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragOrigin == nil {
                    dragOrigin = document.layer(withID: layer.id)
                    wasSelected = document.selectedVectorNodes.contains(ref)
                    if !wasSelected {
                        if NSEvent.modifierFlags.contains(.shift) {
                            document.selectedVectorNodes.insert(ref)
                        } else {
                            document.selectedVectorNodes = [ref]
                        }
                    }
                }
                guard moved(value), let start = dragOrigin, var graphic = start.vector else { return }
                let offset = delta(value, scale)
                for selected in document.selectedVectorNodes {
                    graphic[selected] = start.vector?[selected]?.offset(by: offset)
                }
                document.updateLayerLive(layer.id) { $0.vector = graphic }
            }
            .onEnded { value in
                defer { dragOrigin = nil }
                guard let start = dragOrigin else { return }
                if moved(value) {
                    finish(from: start, actionName: document.selectedVectorNodes.count == 1 ? "Move Point" : "Move Points")
                } else if NSApp.currentEvent?.clickCount == 2, let graphic = start.vector {
                    document.updateLayer(layer.id, actionName: "Change Point", undoManager: undoManager) {
                        $0.vector = graphic.togglingSmooth(ref)
                        $0.fitFrameToVector()
                    }
                    document.selectedVectorNodes = [ref]
                } else if wasSelected {
                    if NSEvent.modifierFlags.contains(.shift) {
                        document.selectedVectorNodes.remove(ref)
                    } else {
                        document.selectedVectorNodes = [ref]
                    }
                }
            }
    }

    /// Moves one handle. On a smooth point the other handle swings round to stay opposite,
    /// keeping its length, unless ⌥ is held to break the curve into a corner.
    private func handleDrag(_ ref: VectorNodeRef, side: HandleSide, scale: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragOrigin == nil { dragOrigin = document.layer(withID: layer.id) }
                guard let start = dragOrigin, var graphic = start.vector, var node = graphic[ref] else { return }
                let offset = delta(value, scale)
                let keepSmooth = node.isSmooth && !NSEvent.modifierFlags.contains(.option)
                let original = side == .in ? node.handleIn : node.handleOut
                guard let original else { return }
                let moved = CGPoint(x: original.x + offset.width, y: original.y + offset.height)
                if side == .in { node.handleIn = moved } else { node.handleOut = moved }
                if keepSmooth, let other = side == .in ? node.handleOut : node.handleIn {
                    let length = hypot(other.x - node.point.x, other.y - node.point.y)
                    let dx = node.point.x - moved.x, dy = node.point.y - moved.y
                    let d = hypot(dx, dy)
                    if d > 0.0001 {
                        let opposite = CGPoint(x: node.point.x + dx / d * length, y: node.point.y + dy / d * length)
                        if side == .in { node.handleOut = opposite } else { node.handleIn = opposite }
                    }
                }
                graphic[ref] = node
                document.updateLayerLive(layer.id) { $0.vector = graphic }
            }
            .onEnded { _ in
                if let start = dragOrigin { finish(from: start, actionName: "Move Handle") }
                dragOrigin = nil
            }
    }

    /// Fits the layer's box to its new outline and records the drag as one undo step.
    private func finish(from start: Layer, actionName: String) {
        document.updateLayerLive(layer.id) { $0.fitFrameToVector() }
        document.commitLiveEdit(from: start, actionName: actionName, undoManager: undoManager)
    }
}

/// The inspector's settings for a vector layer: a button to edit its points, and the
/// color of every fill and stroke in it, changed all together.
struct VectorSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager

    private var current: Layer { document.layer(withID: layer.id) ?? layer }

    var body: some View {
        let graphic = current.vector ?? VectorGraphic(shapes: [], size: .zero)
        let isEditing = document.editingVectorID == layer.id
        InspectorSection("Vector") {
            InspectorRow {
                TextButtonGroup(buttons: [
                    .init(title: isEditing ? "Done Editing" : "Edit Points",
                          help: isEditing ? "Finish editing points (Return)" : "Move, add and delete this vector's points (Return)") {
                        if isEditing { document.endEditingVector() } else { document.beginEditingVector(layer.id) }
                    },
                ])
            }
            if isEditing {
                Text(document.selectedVectorNodes.isEmpty
                     ? "Click a point to select it. Double-click the outline to add a point."
                     : "Drag to move. Double-click a point to make it smooth or sharp. Delete removes it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, InspectorMetrics.leadingMargin - InspectorMetrics.trailingMargin)
            }
        }
        if let fill = graphic.shapes.lazy.compactMap(\.fill).first {
            // A solid color for every filled shape, or one gradient across them all.
            InspectorSection("Fill") {
                InspectorRow {
                    FillBox(fill: paint(current: fill, read: \.fill, action: "Change Fill") { shape, color in
                                if shape.fill != nil { shape.fill = color }
                            },
                            gradient: gradient,
                            savedGradient: { [document, id = layer.id] in document.layer(withID: id)?.gradient },
                            library: GradientLibrary(document: document, undoManager: undoManager)) { [document, id = layer.id] show in
                        document.editingGradientID = show ? id : nil
                    }
                }
            }
        }
        if let stroke = graphic.shapes.lazy.compactMap(\.stroke).first {
            InspectorSection("Stroke") {
                InspectorRow {
                    ColorBox(color: paint(current: stroke, read: \.stroke, action: "Change Stroke") { shape, color in
                        if shape.stroke != nil { shape.stroke = color }
                    })
                }
            }
        }
    }

    /// The layer's gradient, nil while its fill is solid. Changes join the fill color's
    /// undo step while a color is being dragged.
    private var gradient: Binding<LayerGradient?> {
        let id = layer.id
        let document = document
        let undoManager = undoManager
        return Binding(
            get: { document.layer(withID: id)?.activeGradient },
            set: { newValue in
                document.updateLayer(id, actionName: "Change Fill", undoManager: undoManager,
                                     coalesceKey: "Change Fill-\(id)") { $0.activeGradient = newValue }
            }
        )
    }

    /// A color binding that shows the first shape's color, read with `read` (`current`
    /// before there's any), and sets every shape's color through `apply`. It reads the
    /// document each time, so a palette left open keeps up with the layer.
    private func paint(current: VectorColor, read: KeyPath<VectorShape, VectorColor?>, action: String,
                       apply: @escaping (inout VectorShape, VectorColor) -> Void) -> Binding<Color> {
        let id = layer.id
        let document = document
        return Binding(
            get: { (document.layer(withID: id)?.vector?.shapes.lazy.compactMap { $0[keyPath: read] }.first ?? current).color },
            set: { newValue in
                let color = VectorColor(newValue)
                document.updateLayer(id, actionName: action, undoManager: undoManager, coalesceKey: "\(action)-\(id)") { layer in
                    guard var graphic = layer.vector else { return }
                    for i in graphic.shapes.indices { apply(&graphic.shapes[i], color) }
                    layer.vector = graphic
                }
            }
        )
    }
}

/// How points and handles look while a vector is drawn or edited, as in Sketch: a point
/// is a small white circle ringed in blue, or a bigger blue one ringed in white when
/// selected, and a handle is a small white diamond at the end of a thin gray line.
/// `unit` is one screen point in the space it's drawn in: 1 / zoom inside the canvas.
enum VectorMarker {
    static let handleLineColor = Color(white: 0.55)

    static func point(selected: Bool, unit: CGFloat) -> some View {
        let size = (selected ? 9 : 7) * unit
        return Circle()
            .fill(selected ? Color.accentColor : .white)
            .stroke(selected ? Color.white : Color.accentColor, lineWidth: (selected ? 2 : 1.25) * unit)
            .overlay {
                if selected { Circle().stroke(Color.accentColor, lineWidth: 0.75 * unit).padding(-1 * unit) }
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: 0.5 * unit)
    }

    static func handle(unit: CGFloat) -> some View {
        Rectangle()
            .fill(.white)
            .stroke(Color.accentColor, lineWidth: 1 * unit)
            .frame(width: 4.5 * unit, height: 4.5 * unit)
            .rotationEffect(.degrees(45))
    }

    static func handleLine(from anchor: CGPoint, to handle: CGPoint, unit: CGFloat) -> some View {
        Path { path in
            path.move(to: anchor)
            path.addLine(to: handle)
        }
        .stroke(handleLineColor, lineWidth: 1 * unit)
        .allowsHitTesting(false)
    }
}
