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

/// An endless canvas. Middle-drag or scroll to pan; there are no edges.
struct CanvasView: View {
    @Bindable var document: DesignDocument

    /// How far the content is shifted from its home position.
    @State private var pan: CGSize = .zero
    /// The pan when the current middle-button drag began.
    @State private var panStart: CGSize?

    var body: some View {
        Color(nsColor: .underPageBackgroundColor)
            .contentShape(Rectangle())
            .onTapGesture { document.selectedLayerID = nil }
            // An overlay doesn't take part in layout, so artboards can sit
            // anywhere, including off screen, without resizing the canvas.
            .overlay(alignment: .topLeading) {
                artboards
                    .fixedSize()
                    .offset(pan)
            }
            .clipped()
            // Keep clicks on artboards panned past the edge from reaching neighbouring panes.
            .contentShape(Rectangle())
            .background {
                CanvasEventReader(
                    onDragBegan: { panStart = pan },
                    onDragChanged: { translation in
                        if let panStart { pan = CanvasPan.dragged(from: panStart, by: translation) }
                    },
                    onDragEnded: { panStart = nil },
                    onScroll: { dx, dy, precise in
                        pan = CanvasPan.scrolled(pan, deltaX: dx, deltaY: dy, precise: precise)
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
                        .foregroundStyle(.secondary)
                    ArtboardView(artboard: artboard, document: document)
                }
            }
        }
        .padding(60)
    }
}

struct ArtboardView: View {
    let artboard: Artboard
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    /// The layer as it was when the current drag began.
    @State private var dragOrigin: Layer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white)
            ForEach(artboard.layers) { layer in
                shape(for: layer)
                    .frame(width: layer.frame.width, height: layer.frame.height)
                    .overlay {
                        if layer.id == document.selectedLayerID {
                            Rectangle().stroke(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .offset(x: layer.frame.minX, y: layer.frame.minY)
                    .onTapGesture { document.selectedLayerID = layer.id }
                    .gesture(moveGesture(for: layer))
            }
        }
        .frame(width: artboard.size.width, height: artboard.size.height)
        .clipped()
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { document.selectedLayerID = nil }
    }

    /// Drags a layer, updating it live and recording a single undo step on release.
    private func moveGesture(for layer: Layer) -> some Gesture {
        // Global space: the layer moves under the pointer, so its local space would shift mid-drag.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragOrigin?.id != layer.id {
                    dragOrigin = layer
                    document.selectedLayerID = layer.id
                }
                guard let start = dragOrigin else { return }
                document.updateLayerLive(layer.id) {
                    $0.frame.origin = CGPoint(
                        x: (start.frame.minX + value.translation.width).rounded(),
                        y: (start.frame.minY + value.translation.height).rounded()
                    )
                }
            }
            .onEnded { _ in
                if let start = dragOrigin {
                    document.commitLiveEdit(from: start, actionName: "Move Layer", undoManager: undoManager)
                }
                dragOrigin = nil
            }
    }

    @ViewBuilder
    private func shape(for layer: Layer) -> some View {
        switch layer.kind {
        case .rectangle: Rectangle().fill(layer.fill)
        case .ellipse: Ellipse().fill(layer.fill)
        }
    }
}

struct InspectorView: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Form {
            if let layer = document.selectedLayer {
                Section("Layer") {
                    TextField("Name", text: binding(layer, \.name, action: "Rename Layer", coalesce: true))
                    LabeledContent("Type", value: layer.kind.rawValue.capitalized)
                    ColorPicker("Fill", selection: binding(layer, \.fill, action: "Change Fill", coalesce: true))
                }
                Section("Frame") {
                    numberField("X", layer, \.frame.origin.x, action: "Move Layer")
                    numberField("Y", layer, \.frame.origin.y, action: "Move Layer")
                    numberField("W", layer, \.frame.size.width, action: "Resize Layer", minimum: 1)
                    numberField("H", layer, \.frame.size.height, action: "Resize Layer", minimum: 1)
                }
            } else {
                Text("No selection")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // Fresh fields per layer, so a half-typed value never lands on the next selection.
        .id(document.selectedLayerID)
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

    /// A numeric field that commits on Return or when focus leaves it.
    private func numberField(
        _ label: String,
        _ layer: Layer,
        _ keyPath: WritableKeyPath<Layer, CGFloat>,
        action: String,
        minimum: CGFloat? = nil
    ) -> some View {
        let value = binding(layer, keyPath, action: action)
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
