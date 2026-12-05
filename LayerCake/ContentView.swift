import SwiftUI

struct ContentView: View {
    @State private var document = DesignDocument()

    var body: some View {
        NavigationSplitView {
            LayersSidebar(document: document)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            CanvasView(document: document)
                .inspector(isPresented: .constant(true)) {
                    InspectorView(document: document)
                        .inspectorColumnWidth(min: 220, ideal: 260)
                }
        }
    }
}

struct LayersSidebar: View {
    @Bindable var document: DesignDocument

    var body: some View {
        List(selection: $document.selectedLayerID) {
            ForEach(document.artboards) { artboard in
                Section(artboard.name) {
                    ForEach(artboard.layers.reversed()) { layer in
                        Label(layer.name, systemImage: layer.kind == .rectangle ? "rectangle" : "circle")
                            .tag(layer.id)
                    }
                }
            }
        }
        .navigationTitle("Layers")
    }
}

/// An endless canvas. Middle-drag or a trackpad scroll pans; the mouse wheel or a pinch zooms.
struct CanvasView: View {
    @Bindable var document: DesignDocument

    @State private var viewport = CanvasViewport()
    /// The pan when the current middle-button drag began.
    @State private var panStart: CGSize?

    var body: some View {
        Color(nsColor: .underPageBackgroundColor)
            .contentShape(Rectangle())
            .onTapGesture { document.selection = nil }
            // An overlay doesn't take part in layout, so artboards can sit
            // anywhere, including off screen, without resizing the canvas.
            .overlay(alignment: .topLeading) {
                artboards
                    .fixedSize()
                    .scaleEffect(viewport.zoom, anchor: .topLeading)
                    .offset(viewport.pan)
            }
            .clipped()
            // Keep clicks on artboards panned past the edge from reaching neighbouring panes.
            .contentShape(Rectangle())
            .overlay(alignment: .bottomTrailing) {
                Text(viewport.zoom, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(10)
                    .allowsHitTesting(false)
            }
            .background {
                CanvasEventReader(
                    onDragBegan: { panStart = viewport.pan },
                    onDragChanged: { translation in
                        if let panStart { viewport = viewport.dragged(from: panStart, by: translation) }
                    },
                    onDragEnded: { panStart = nil },
                    onScroll: { scroll in viewport = viewport.scrolled(scroll) },
                    onMagnify: { magnification, location in
                        viewport = viewport.zoomed(by: 1 + magnification, around: location)
                    }
                )
            }
    }

    private var artboards: some View {
        VStack(alignment: .leading, spacing: 40) {
            ForEach(document.artboards) { artboard in
                VStack(alignment: .leading, spacing: 6) {
                    Text(artboard.name)
                        .font(.caption)
                        .foregroundStyle(document.selectedArtboardID == artboard.id ? Color.accentColor : .secondary)
                        .contentShape(Rectangle())
                        .onTapGesture { document.selectedArtboardID = artboard.id }
                    ArtboardView(artboard: artboard, document: document, zoom: viewport.zoom)
                }
            }
        }
        .padding(60)
    }
}

struct ArtboardView: View {
    let artboard: Artboard
    let document: DesignDocument
    /// The canvas magnification, so pointer movement can be turned into artboard points.
    let zoom: CGFloat
    @Environment(\.undoManager) private var undoManager

    /// The layer as it was when the current drag began.
    @State private var dragOrigin: Layer?
    /// How far the pointer has moved in the current drag, in screen points.
    @State private var dragTranslation: CGSize = .zero
    /// Lines the dragged layer has snapped to (any drag without ⌘).
    @State private var guides: [SnapGuide] = []
    /// Gaps around the dragged layer (⇧-drag).
    @State private var distances: [DistanceMeasurement] = []

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(artboard.background)
            ForEach(artboard.layers) { layer in
                shape(for: layer)
                    .frame(width: layer.frame.width, height: layer.frame.height)
                    .overlay {
                        if layer.id == document.selectedLayerID {
                            // Divide by zoom so the outline stays the same thickness on screen.
                            Rectangle().stroke(Color.accentColor, lineWidth: 1.5 / zoom)
                        }
                    }
                    .contentShape(Rectangle())
                    .offset(x: layer.frame.minX, y: layer.frame.minY)
                    .onTapGesture { document.selectedLayerID = layer.id }
                    .gesture(moveGesture(for: layer))
            }
            DragOverlay(size: artboard.size, zoom: zoom, guides: guides, distances: distances)
        }
        .frame(width: artboard.size.width, height: artboard.size.height)
        .clipped()
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
        .overlay {
            if document.selectedArtboardID == artboard.id {
                // After the clip, so the whole border shows; divided by zoom to keep it the same on screen.
                Rectangle().stroke(Color.accentColor, lineWidth: 1.5 / zoom)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { document.selection = nil }
        // Pressing or releasing ⌘ or ⇧ mid-drag takes effect without waiting for the mouse to move.
        .onModifierKeysChanged(mask: [.command, .shift]) { _, _ in
            if dragOrigin != nil { applyDrag() }
        }
    }

    /// Drags a layer, updating it live and recording a single undo step on release.
    /// Snaps by default; hold ⌘ to move freely, and ⇧ to see the distances around it.
    private func moveGesture(for layer: Layer) -> some Gesture {
        // Global space: the layer moves under the pointer, so its local space would shift mid-drag.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragOrigin?.id != layer.id {
                    dragOrigin = layer
                    document.selectedLayerID = layer.id
                }
                dragTranslation = value.translation
                applyDrag()
            }
            .onEnded { _ in
                if let start = dragOrigin {
                    document.commitLiveEdit(from: start, actionName: "Move Layer", undoManager: undoManager)
                }
                dragOrigin = nil
                guides = []
                distances = []
            }
    }

    /// Moves the dragged layer to follow the pointer, snapping and measuring
    /// according to the modifier keys held right now.
    private func applyDrag() {
        guard let start = dragOrigin else { return }
        let flags = NSEvent.modifierFlags
        let snapping = !flags.contains(.command)
        let measuring = flags.contains(.shift)

        var frame = start.frame
        frame.origin = CGPoint(
            x: (start.frame.minX + dragTranslation.width / zoom).rounded(),
            y: (start.frame.minY + dragTranslation.height / zoom).rounded()
        )
        if snapping {
            let snapped = Snapping.snap(
                frame, moving: start.id, in: artboard, threshold: Snapping.screenThreshold / zoom
            )
            frame = snapped.frame
            guides = snapped.guides
        } else {
            guides = []
        }
        distances = measuring ? Snapping.distances(from: frame, moving: start.id, in: artboard) : []

        document.updateLayerLive(start.id) { $0.frame.origin = frame.origin }
    }

    @ViewBuilder
    private func shape(for layer: Layer) -> some View {
        switch layer.kind {
        case .rectangle: Rectangle().fill(layer.fill)
        case .ellipse: Ellipse().fill(layer.fill)
        }
    }
}

/// Snap guides and distance labels drawn over an artboard while a layer is dragged.
/// Lines and labels are scaled against the zoom so they look the same at every zoom level.
struct DragOverlay: View {
    let size: CGSize
    let zoom: CGFloat
    let guides: [SnapGuide]
    let distances: [DistanceMeasurement]

    private let guideColor = Color.pink

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for guide in guides {
                    switch guide.orientation {
                    case .vertical:
                        path.move(to: CGPoint(x: guide.position, y: 0))
                        path.addLine(to: CGPoint(x: guide.position, y: size.height))
                    case .horizontal:
                        path.move(to: CGPoint(x: 0, y: guide.position))
                        path.addLine(to: CGPoint(x: size.width, y: guide.position))
                    }
                }
            }
            .stroke(guideColor, lineWidth: 1 / zoom)

            Path { path in
                let tick = 4 / zoom
                for distance in distances {
                    path.move(to: distance.from)
                    path.addLine(to: distance.to)
                    // Short end caps across the line, so it reads as a measurement.
                    let across = distance.from.x == distance.to.x ? CGSize(width: tick, height: 0) : CGSize(width: 0, height: tick)
                    for end in [distance.from, distance.to] {
                        path.move(to: CGPoint(x: end.x - across.width, y: end.y - across.height))
                        path.addLine(to: CGPoint(x: end.x + across.width, y: end.y + across.height))
                    }
                }
            }
            .stroke(guideColor, lineWidth: 1 / zoom)

            ForEach(distances, id: \.self) { distance in
                Text(distance.length, format: .number.precision(.fractionLength(0...1)))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(guideColor, in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
                    .scaleEffect(1 / zoom)
                    .position(x: (distance.from.x + distance.to.x) / 2, y: (distance.from.y + distance.to.y) / 2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct InspectorView: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Form {
            if let layer = document.selectedLayer {
                layerSettings(layer)
            } else if let artboard = document.selectedArtboard {
                artboardSettings(artboard)
            } else {
                Text("No selection")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // Fresh fields per selection, so a half-typed value never lands on the next one.
        .id(document.selection)
    }

    @ViewBuilder
    private func layerSettings(_ layer: Layer) -> some View {
        Section("Layer") {
            TextField("Name", text: binding(layer, \.name, action: "Rename Layer", coalesce: true))
            LabeledContent("Type", value: layer.kind.rawValue.capitalized)
            ColorPicker("Fill", selection: binding(layer, \.fill, action: "Change Fill", coalesce: true))
        }
        Section("Position and Size") {
            numberField("X", binding(layer, \.frame.origin.x, action: "Move Layer"))
            numberField("Y", binding(layer, \.frame.origin.y, action: "Move Layer"))
            numberField("W", binding(layer, \.frame.size.width, action: "Resize Layer"), minimum: 1)
            numberField("H", binding(layer, \.frame.size.height, action: "Resize Layer"), minimum: 1)
        }
    }

    @ViewBuilder
    private func artboardSettings(_ artboard: Artboard) -> some View {
        Section("Frame") {
            TextField("Name", text: binding(artboard, \.name, action: "Rename Frame", coalesce: true))
            ColorPicker("Background", selection: binding(artboard, \.background, action: "Change Background", coalesce: true))
        }
        Section("Size") {
            numberField("W", binding(artboard, \.size.width, action: "Resize Frame"), minimum: 1)
            numberField("H", binding(artboard, \.size.height, action: "Resize Frame"), minimum: 1)
        }
    }

    /// A binding that edits the live layer through the document, so each change is undoable.
    /// Coalesced bindings fold a burst of changes (typing, dragging a color) into one undo step.
    private func binding<Value: Equatable>(
        _ layer: Layer,
        _ keyPath: WritableKeyPath<Layer, Value>,
        action: String,
        coalesce: Bool = false
    ) -> Binding<Value> {
        let id = layer.id
        return Binding(
            get: { document.layer(withID: id)?[keyPath: keyPath] ?? layer[keyPath: keyPath] },
            set: { newValue in
                document.updateLayer(
                    id, actionName: action, undoManager: undoManager,
                    coalesceKey: coalesce ? "\(action)-\(id)" : nil
                ) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    /// The same as the layer binding above, for an artboard's own settings.
    private func binding<Value: Equatable>(
        _ artboard: Artboard,
        _ keyPath: WritableKeyPath<Artboard, Value>,
        action: String,
        coalesce: Bool = false
    ) -> Binding<Value> {
        let id = artboard.id
        return Binding(
            get: { document.artboard(withID: id)?[keyPath: keyPath] ?? artboard[keyPath: keyPath] },
            set: { newValue in
                document.updateArtboard(
                    id, actionName: action, undoManager: undoManager,
                    coalesceKey: coalesce ? "\(action)-\(id)" : nil
                ) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    /// A numeric field that commits on Return or when focus leaves it.
    private func numberField(_ label: String, _ value: Binding<CGFloat>, minimum: CGFloat? = nil) -> some View {
        let clamped = Binding<Double>(
            get: { Double(value.wrappedValue) },
            set: { value.wrappedValue = max(CGFloat($0), minimum ?? -.infinity) }
        )
        return TextField(label, value: clamped, format: .number.precision(.fractionLength(0...2)))
    }
}

#Preview {
    ContentView()
        .frame(width: 1280, height: 800)
}
