import SwiftUI

/// A panel floating over the left edge of the canvas, the full height of the window,
/// listing the layers in the focused frame: the selected frame, or the one holding the
/// selected layer, or else the page's first frame. Click its title bar to collapse it
/// down to just the title bar, and again to open it. It stays over the canvas even
/// when both sidebars are hidden.
struct LayersPanel: View {
    @Bindable var document: DesignDocument
    @AppStorage("layersPanelCollapsed") private var isCollapsed = false

    static let width: CGFloat = 240

    var body: some View {
        let artboard = document.focusedArtboardID.flatMap(document.artboard(withID:))
        VStack(spacing: 0) {
            titleBar(frameName: artboard?.name)
            if !isCollapsed {
                Divider()
                layerList(artboard)
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: isCollapsed ? nil : .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }

    private func titleBar(frameName: String?) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                Text("Layers")
                    .font(.subheadline.weight(.semibold))
                if let frameName {
                    Text(frameName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show Layers" : "Collapse Layers")
    }

    private func layerList(_ artboard: Artboard?) -> some View {
        List(selection: $document.selectedLayerID) {
            // Topmost first, like the canvas's stacking order read from the top.
            ForEach(artboard?.layers.reversed() ?? []) { layer in
                Label(layer.name, systemImage: layer.kind == .rectangle ? "rectangle" : "circle")
                    .tag(layer.id)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlay {
            if artboard == nil || artboard?.layers.isEmpty == true {
                Text(artboard == nil ? "No frames on this page." : "No layers in this frame.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }
}
