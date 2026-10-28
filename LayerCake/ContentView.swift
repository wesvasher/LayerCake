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

struct CanvasView: View {
    @Bindable var document: DesignDocument

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 40) {
                ForEach(document.artboards) { artboard in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(artboard.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ArtboardView(artboard: artboard, selectedLayerID: $document.selectedLayerID)
                    }
                }
            }
            .padding(60)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

struct ArtboardView: View {
    let artboard: Artboard
    @Binding var selectedLayerID: Layer.ID?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white)
            ForEach(artboard.layers) { layer in
                shape(for: layer)
                    .frame(width: layer.frame.width, height: layer.frame.height)
                    .overlay {
                        if layer.id == selectedLayerID {
                            Rectangle().stroke(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .offset(x: layer.frame.minX, y: layer.frame.minY)
                    .onTapGesture { selectedLayerID = layer.id }
            }
        }
        .frame(width: artboard.size.width, height: artboard.size.height)
        .clipped()
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { selectedLayerID = nil }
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

    private var selectedLayer: Layer? {
        document.artboards.flatMap(\.layers).first { $0.id == document.selectedLayerID }
    }

    var body: some View {
        Form {
            if let layer = selectedLayer {
                Section("Layer") {
                    LabeledContent("Name", value: layer.name)
                    LabeledContent("Type", value: layer.kind.rawValue.capitalized)
                }
                Section("Frame") {
                    LabeledContent("X", value: layer.frame.minX.formatted())
                    LabeledContent("Y", value: layer.frame.minY.formatted())
                    LabeledContent("W", value: layer.frame.width.formatted())
                    LabeledContent("H", value: layer.frame.height.formatted())
                }
            } else {
                Text("No selection")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

#Preview {
    ContentView()
        .frame(width: 1280, height: 800)
}
