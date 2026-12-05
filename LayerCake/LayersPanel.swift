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
    @State private var hoveredRow: UUID?
    /// Where ⇧-click selects from: the row last clicked.
    @State private var selectionAnchor: UUID?
    /// The items being dragged in the list.
    @State private var dragging: Set<UUID> = []
    /// The row a drag is over, and which part of it.
    @State private var dropTarget: (row: UUID, zone: LayerRow.DropZone)?
    @Environment(\.undoManager) private var undoManager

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
        let rows = artboard.map { LayerRowItem.rows(for: $0.tree, expanded: expandedGroups) } ?? []
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    LayerRow(
                        row: row,
                        isSelected: document.selectedItemIDs.contains(row.id),
                        isInSelectedGroup: artboard.map { a in
                            a.ancestors(of: row.id).contains(where: document.selectedItemIDs.contains)
                        } ?? false,
                        isHidden: artboard?.isHidden(row.id) ?? false,
                        hidesItself: artboard?.layerOrGroupHidden(row.id) ?? false,
                        locksItself: artboard?.layerOrGroupLocked(row.id) ?? false,
                        isExpanded: expandedGroups.contains(row.id),
                        isHovered: hoveredRow == row.id,
                        dropZone: dropTarget?.row == row.id ? dropTarget?.zone : nil,
                        actions: actions(for: row, in: rows)
                    )
                    .onHover { inside in
                        if inside { hoveredRow = row.id } else if hoveredRow == row.id { hoveredRow = nil }
                    }
                    .onDrag {
                        dragging = document.selectedItemIDs.contains(row.id) ? document.selectedItemIDs : [row.id]
                        return NSItemProvider(object: row.id.uuidString as NSString)
                    }
                    .onDrop(of: [.text], delegate: LayerRowDropDelegate(
                        row: row,
                        isExpanded: expandedGroups.contains(row.id),
                        target: $dropTarget,
                        perform: { zone in drop(on: row, zone: zone) }
                    ))
                    // Outside the drag source, which would otherwise swallow the click.
                    .onTapGesture { select(row, in: rows) }
                }
            }
            .padding(.vertical, 4)
            // Clicking below the rows clears the selection.
            Color.clear
                .frame(height: 80)
                .contentShape(Rectangle())
                .onTapGesture { document.selectedItemIDs = [] }
        }
        .overlay {
            if artboard == nil || artboard?.layers.isEmpty == true {
                Text(artboard == nil ? "No frames on this page." : "No layers in this frame.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    private func actions(for row: LayerRowItem, in rows: [LayerRowItem]) -> LayerRow.Actions {
        LayerRow.Actions(
            toggleExpanded: {
                if expandedGroups.contains(row.id) { expandedGroups.remove(row.id) } else { expandedGroups.insert(row.id) }
            },
            toggleHidden: {
                let hidden = document.artboard(withID: document.focusedArtboardID ?? UUID())?.layerOrGroupHidden(row.id) ?? false
                document.setHidden(row.id, !hidden, undoManager: undoManager)
            },
            toggleLocked: {
                let locked = document.artboard(withID: document.focusedArtboardID ?? UUID())?.layerOrGroupLocked(row.id) ?? false
                document.setLocked(row.id, !locked, undoManager: undoManager)
            }
        )
    }

    /// A click selects the row. ⌘-click adds or removes it; ⇧-click selects
    /// every row from the last one clicked.
    private func select(_ row: LayerRowItem, in rows: [LayerRowItem]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            var items = document.selectedItemIDs
            if items.contains(row.id) { items.remove(row.id) } else { items.insert(row.id) }
            document.selectedItemIDs = items
            selectionAnchor = row.id
        } else if flags.contains(.shift),
                  let anchor = selectionAnchor,
                  let from = rows.firstIndex(where: { $0.id == anchor }),
                  let to = rows.firstIndex(where: { $0.id == row.id }) {
            document.selectedItemIDs = Set(rows[min(from, to)...max(from, to)].map(\.id))
        } else {
            document.selectedItemIDs = [row.id]
            selectionAnchor = row.id
        }
    }

    /// Moves the dragged rows to where they were dropped. Dragging a selected row
    /// brings the rest of the selection with it.
    private func drop(on row: LayerRowItem, zone: LayerRow.DropZone) -> Bool {
        defer { dragging = []; dropTarget = nil }
        guard !dragging.isEmpty else { return false }
        let (parent, index): (LayerGroup.ID?, Int)
        switch zone {
        // The list runs topmost first, so above a row is one higher in its group.
        case .above: (parent, index) = (row.parent, row.index + 1)
        case .below where row.childCount != nil && expandedGroups.contains(row.id):
            // Just below an open folder's row is the top of that folder.
            (parent, index) = (row.id, row.childCount ?? 0)
        case .below: (parent, index) = (row.parent, row.index)
        case .into: (parent, index) = (row.id, row.childCount ?? 0)
        }
        document.moveItems(dragging, into: parent, at: index, undoManager: undoManager)
        if let parent { expandedGroups.insert(parent) }
        return true
    }
}

/// One row of the Layers list: a shape or group, how deep it is, and where it sits.
struct LayerRowItem: Identifiable {
    let node: LayerNode
    let depth: Int
    /// The group it's in, or nil at the top level.
    let parent: LayerGroup.ID?
    /// Its position among its group's members, counted from the bottom.
    let index: Int
    /// How many members a group has; nil for a shape.
    let childCount: Int?

    var id: UUID { node.id }

    /// The rows to show, topmost first, with the members of open groups under them.
    static func rows(for nodes: [LayerNode], expanded: Set<LayerGroup.ID>,
                     depth: Int = 0, parent: LayerGroup.ID? = nil) -> [LayerRowItem] {
        var result: [LayerRowItem] = []
        for (index, node) in nodes.enumerated().reversed() {
            let children = node.outlineChildren
            result.append(LayerRowItem(node: node, depth: depth, parent: parent, index: index, childCount: children?.count))
            if children != nil, expanded.contains(node.id) {
                result += rows(for: node.members, expanded: expanded, depth: depth + 1, parent: node.id)
            }
        }
        return result
    }
}

/// A Layers row drawn like Figma's: 32 points tall with a 24-point rounded highlight,
/// 11-point type, 24 points of indent per level, and a padlock and eye that show
/// on hover, or all the time once the item is locked or hidden.
struct LayerRow: View {
    let row: LayerRowItem
    let isSelected: Bool
    /// Inside a selected group, which gets a lighter highlight.
    let isInSelectedGroup: Bool
    /// Hidden by itself or by a group it's in, which fades the row.
    let isHidden: Bool
    /// Its own settings, which the padlock and eye show.
    let hidesItself: Bool
    let locksItself: Bool
    let isExpanded: Bool
    let isHovered: Bool
    let dropZone: DropZone?
    let actions: Actions

    struct Actions {
        let toggleExpanded: () -> Void
        let toggleHidden: () -> Void
        let toggleLocked: () -> Void
    }

    enum DropZone {
        case above, below, into
    }

    static let height: CGFloat = 32
    static let indent: CGFloat = 24
    static let fontSize: CGFloat = 11

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 15 + CGFloat(row.depth) * Self.indent, height: 1)
            disclosure
            Image(systemName: icon)
                .font(.system(size: Self.fontSize))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(row.node.name)
                .font(.system(size: Self.fontSize))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 8)
            Spacer(minLength: 4)
            // Only take room when showing, so names use the full width otherwise.
            if isHovered || locksItself || hidesItself {
                rowButton(locksItself ? "lock.fill" : "lock.open",
                          help: locksItself ? "Unlock" : "Lock",
                          shown: isHovered || locksItself, action: actions.toggleLocked)
                rowButton(hidesItself ? "eye.slash" : "eye",
                          help: hidesItself ? "Show" : "Hide",
                          shown: isHovered || hidesItself, action: actions.toggleHidden)
            }
        }
        .padding(.trailing, 8)
        .opacity(isHidden ? 0.45 : 1)
        .frame(height: Self.height)
        .background { highlight }
        .overlay(alignment: dropZone == .below ? .bottom : .top) { dropIndicator }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.childCount != nil {
            Button(action: actions.toggleExpanded) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16, height: Self.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(width: 16, height: 1)
        }
    }

    private func rowButton(_ symbol: String, help: String, shown: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
    }

    private var highlight: some View {
        let fill: Color = if isSelected {
            Color.frameHighlight.opacity(0.35)
        } else if isInSelectedGroup {
            Color.frameHighlight.opacity(0.14)
        } else if isHovered {
            Color.primary.opacity(0.07)
        } else {
            Color.clear
        }
        return RoundedRectangle(cornerRadius: 5)
            .fill(fill)
            .strokeBorder(dropZone == .into ? Color.frameHighlight : .clear, lineWidth: 2)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private var dropIndicator: some View {
        if dropZone == .above || dropZone == .below {
            Rectangle()
                .fill(Color.frameHighlight)
                .frame(height: 2)
                .padding(.leading, 15 + CGFloat(row.depth) * Self.indent + 16)
                .padding(.trailing, 8)
        }
    }

    private var icon: String {
        switch row.node {
        case .group: "square.dashed"
        case .shape(let layer): layer.kind == .rectangle ? "rectangle" : "circle"
        }
    }
}

/// Works out where over a row a drag is: the top or bottom part for between rows,
/// or the middle of a group's row for inside it.
struct LayerRowDropDelegate: DropDelegate {
    let row: LayerRowItem
    let isExpanded: Bool
    @Binding var target: (row: UUID, zone: LayerRow.DropZone)?
    let perform: (LayerRow.DropZone) -> Bool

    private func zone(at y: CGFloat) -> LayerRow.DropZone {
        let h = LayerRow.height
        if row.childCount != nil {
            // Groups take drops in their middle third.
            return y < h / 3 ? .above : (y > h * 2 / 3 ? .below : .into)
        }
        return y < h / 2 ? .above : .below
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        target = (row.id, zone(at: info.location.y))
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if target?.row == row.id { target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        perform(zone(at: info.location.y))
    }
}
