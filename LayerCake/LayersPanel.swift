import SwiftUI

/// A panel floating over the left edge of the canvas, the full height of the window,
/// listing the layers in the focused frame: the selected frame, or the one holding the
/// selection, or else the page's first frame. Groups show as folders that open and close.
/// Click its title bar to collapse it down to just the title bar, and again to open it.
/// It stays over the canvas even when both sidebars are hidden.
struct LayersPanel: View {
    @Bindable var document: DesignDocument
    @AppStorage("layersPanelCollapsed") private var isCollapsed = false
    /// The groups whose folders are open.
    @State private var expandedGroups: Set<LayerGroup.ID> = []
    @Environment(\.undoManager) private var undoManager

    static let width: CGFloat = 240
    /// The rows' type size, a little smaller than the system's 13-point sidebar rows.
    static let rowFontSize: CGFloat = 11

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
        // ⇧- or ⌘-click rows to select several. Drag rows up or down to restack them.
        List(selection: $document.selectedItemIDs) {
            LayerRows(nodes: artboard?.tree ?? [], parent: nil, expanded: $expandedGroups, onDrop: drop)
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

    /// Moves dropped rows. Dragging a selected row brings the rest of the selection with it.
    private func drop(_ ids: [UUID], into parent: LayerGroup.ID?, at index: Int) {
        var items = Set(ids)
        if !items.isDisjoint(with: document.selectedItemIDs) {
            items.formUnion(document.selectedItemIDs)
        }
        document.moveItems(items, into: parent, at: index, undoManager: undoManager)
        // Open the folder something was dropped into, so it stays in view.
        if let parent { expandedGroups.insert(parent) }
    }
}

/// One level of the Layers list, topmost first: shapes, and groups as folders holding
/// the next level down. Rows can be dragged, and dropped between the rows of any level.
private struct LayerRows: View {
    /// This level's nodes, bottom to top.
    let nodes: [LayerNode]
    /// The group these rows are in, or nil for the top level.
    let parent: LayerGroup.ID?
    @Binding var expanded: Set<LayerGroup.ID>
    /// Dropped IDs, the group they were dropped in, and the drop position among its children, bottom to top.
    let onDrop: ([UUID], LayerGroup.ID?, Int) -> Void

    /// The folder rows are being dragged over, to highlight it.
    @State private var targetedGroup: LayerGroup.ID?

    var body: some View {
        ForEach(nodes.reversed()) { node in
            row(for: node)
        }
        // Rows show topmost first, so a drop at row position i is at count - i from the bottom.
        .dropDestination(for: String.self) { strings, index in
            onDrop(strings.compactMap(UUID.init(uuidString:)), parent, nodes.count - index)
        }
    }

    @ViewBuilder
    private func row(for node: LayerNode) -> some View {
        switch node {
        case .shape:
            label(for: node)
        case .group(let group, let children):
            DisclosureGroup(isExpanded: Binding(
                get: { expanded.contains(group.id) },
                set: { isOpen in
                    if isOpen { expanded.insert(group.id) } else { expanded.remove(group.id) }
                }
            )) {
                LayerRows(nodes: children, parent: group.id, expanded: $expanded, onDrop: onDrop)
            } label: {
                label(for: node)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Dropping right on a folder puts what's dropped inside it, on top,
                    // even while the folder is closed.
                    .dropDestination(for: String.self) { strings, _ in
                        onDrop(strings.compactMap(UUID.init(uuidString:)), group.id, children.count)
                        return true
                    } isTargeted: { isOver in
                        if isOver {
                            targetedGroup = group.id
                        } else if targetedGroup == group.id {
                            targetedGroup = nil
                        }
                    }
                    .background {
                        if targetedGroup == group.id {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .padding(-2)
                        }
                    }
            }
        }
    }

    private func label(for node: LayerNode) -> some View {
        Label(node.name, systemImage: icon(for: node))
            .font(.system(size: LayersPanel.rowFontSize))
            .tag(node.id)
            .draggable(node.id.uuidString) {
                Label(node.name, systemImage: icon(for: node))
                    .font(.system(size: LayersPanel.rowFontSize))
            }
    }

    private func icon(for node: LayerNode) -> String {
        switch node {
        case .group: "folder"
        case .shape(let layer): layer.kind == .rectangle ? "rectangle" : "circle"
        }
    }
}
