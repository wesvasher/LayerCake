import SwiftUI

/// A panel floating over the left edge of the canvas, the full height of the window,
/// listing the layers in the focused frame: the selected frame, or the one holding the
/// selection, or else the page's first frame. Groups show as folders that open and close.
/// Click its title bar to collapse it down to just the title bar, and again to open it.
/// It's always over the canvas, whether or not the sidebar shows; ⌘. collapses and
/// opens it together with the Design panel.
struct LayersPanel: View {
    @Bindable var document: DesignDocument
    /// Collapsed to its title bar. Saved with the file, and the default for new files.
    @Binding var isCollapsed: Bool
    /// The groups whose folders are open.
    @State private var expandedGroups: Set<LayerGroup.ID> = []
    @State private var hoveredRow: UUID?
    /// Where ⇧-click selects from: the row last clicked.
    @State private var selectionAnchor: UUID?
    /// The items being dragged in the list.
    @State private var dragging: Set<UUID> = []
    /// Where the pointer is during a row drag, in the list's own points.
    @State private var dragLocation: CGPoint?
    /// The row a drag is over, and which part of it.
    @State private var dropTarget: (row: UUID, zone: LayerRow.DropZone)?
    /// How far the list is scrolled, in points from the top.
    @State private var listScroll: CGFloat = 0
    /// The height of the list's visible part.
    @State private var listHeight: CGFloat = 0
    /// The row giving off sparks after being revealed, and which reveal set them off.
    @State private var sparks: LayerReveal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager

    /// How wide it is; drag its right edge to change it.
    let width: CGFloat

    init(document: DesignDocument, isCollapsed: Binding<Bool>, width: CGFloat = FloatingPanel.width) {
        _document = Bindable(document)
        _isCollapsed = isCollapsed
        self.width = width
    }

    var body: some View {
        let artboard = document.focusedArtboardID.flatMap(document.artboard(withID:))
        VStack(spacing: 0) {
            // Nothing selected and nothing loose yet still shows the (empty) canvas.
            titleBar(frameName: document.isCanvasFocused ? Artboard.canvasName : artboard?.name, isCanvas: document.isCanvasFocused)
                // Above the list, so a row scrolled up under it can't take its clicks.
                .zIndex(1)
            if !isCollapsed {
                Divider()
                layerList(artboard)
            }
        }
        .floatingPanel(width: width, isCollapsed: isCollapsed)
        .onChange(of: document.layerReveal) { _, reveal in
            if let reveal { show(reveal) }
        }
    }

    /// Opens the panel and every group around the revealed item, scrolls its row into
    /// view and sets off sparks from its name.
    private func show(_ reveal: LayerReveal) {
        guard let artboard = document.artboards.first(where: { $0.contains(item: reveal.item) }) else { return }
        isCollapsed = false
        expandedGroups.formUnion(artboard.ancestors(of: reveal.item))
        let rows = LayerRowItem.rows(for: artboard.tree, expanded: expandedGroups)
        if let index = rows.firstIndex(where: { $0.id == reveal.item }) {
            listScroll = Self.scroll(toShow: index, rowCount: rows.count, from: listScroll, visibleHeight: listHeight)
        }
        guard !reduceMotion else { return }
        sparks = reveal
        Task {
            try? await Task.sleep(for: .seconds(SparkBurst.duration))
            if sparks == reveal { sparks = nil }
        }
    }

    /// The scroll position that shows row `index`: unchanged when the row is already
    /// fully in view, else with the row in the middle of the list.
    static func scroll(toShow index: Int, rowCount: Int, from scroll: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        let h = LayerRow.height
        let top = listPadding + CGFloat(index) * h
        let contentHeight = CGFloat(rowCount) * h + listPadding * 2
        let current = clampedScroll(scroll, contentHeight: contentHeight, visibleHeight: visibleHeight)
        if top >= current, top + h <= current + visibleHeight { return current }
        return clampedScroll(top + h / 2 - visibleHeight / 2, contentHeight: contentHeight, visibleHeight: visibleHeight)
    }

    /// "Layers" on the left, which collapses the panel when clicked, and on the right
    /// a menu button naming the frame whose layers are listed, to switch to another.
    private func titleBar(frameName: String?, isCanvas: Bool) -> some View {
        HStack(spacing: 4) {
            PanelCollapseButton(title: "Layers", isCollapsed: $isCollapsed)

            if let frameName {
                frameMenu(frameName, isCanvas: isCanvas)
                    .padding(.trailing, 6)
            }
        }
    }

    /// Lists the canvas, for its loose shapes, then every frame on the page; choosing one
    /// selects it, shows its layers and zooms the canvas to it.
    private func frameMenu(_ frameName: String, isCanvas: Bool) -> some View {
        Menu {
            Picker("Artboard", selection: Binding(
                get: { document.focusedArtboardID },
                // Picking a frame also zooms the canvas to it.
                // Nil is the canvas before anything is loose on it: nothing to zoom to.
                set: { id in
                    if let id { document.zoom(toArtboard: id) } else { document.selection = nil }
                }
            )) {
                // Always there and always first: everything on the canvas outside the frames.
                // With nothing loose yet there's no canvas board, so it goes by nil, which
                // is what the focus is with nothing selected.
                Label(Artboard.canvasName, image: Self.canvasSymbol)
                    .tag(document.canvasBoard?.id)
                Divider()
                ForEach(document.frames) { artboard in
                    Label(artboard.name, systemImage: Self.frameSymbol)
                        .tag(Optional(artboard.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            FrameMenuLabel(name: frameName, icon: isCanvas ? Image(Self.canvasSymbol) : Image(systemName: Self.frameSymbol))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Show another artboard's layers")
    }

    /// The symbol for a frame: a blank page.
    static let frameSymbol = "rectangle.portrait"
    /// The symbol for a canvas and its loose shapes: an easel, one of the app's own symbols.
    static let canvasSymbol = "easel"
    /// The easel as an image the sidebar's list shows; looked up by name there, it shows nothing.
    static let canvasIcon: Image = sidebarIcon(NSImage(named: canvasSymbol))
    /// The frame symbol for the sidebar's artboards, a little smaller than `canvasIcon`.
    /// Made once: a list of hundreds of frames would otherwise make one per row each time it updates.
    static let frameIcon: Image = sidebarIcon(NSImage(systemSymbolName: frameSymbol, accessibilityDescription: nil),
                                              pointSize: 12)
    private static func sidebarIcon(_ symbol: NSImage?, pointSize: CGFloat = 15) -> Image {
        let image = symbol?.withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular, scale: .large))
        return Image(nsImage: image ?? NSImage())
    }

    private func layerList(_ artboard: Artboard?) -> some View {
        let rows = artboard.map { LayerRowItem.rows(for: $0.tree, expanded: expandedGroups) } ?? []
        let h = LayerRow.height
        let contentHeight = CGFloat(rows.count) * h + Self.listPadding * 2
        let scroll = Self.clampedScroll(listScroll, contentHeight: contentHeight, visibleHeight: listHeight)
        // Only the rows in view, plus one each side, so none reach far past the panel's edges.
        let first = min(max(Int(((scroll - Self.listPadding) / h).rounded(.down)) - 1, 0), rows.count)
        let last = min(max(Int(((scroll + listHeight) / h).rounded(.up)) + 1, first), rows.count)
        // A plain stack moved by hand rather than a ScrollView: inside a ScrollView,
        // rows here got no clicks or hover from the real pointer.
        // Clicking below the rows clears the selection. The rows sit in an overlay so
        // however many there are, they never make the panel taller than the window.
        return Color.clear
            .contentShape(Rectangle())
            .onTapGesture { document.selectedItemIDs = [] }
            .overlay(alignment: .topLeading) {
            VStack(spacing: 0) {
                Color.clear.frame(height: CGFloat(first) * h)
                ForEach(rows[first..<last]) { row in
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
                        sparks: sparks?.item == row.id ? sparks?.id : nil,
                        isRenaming: document.renamingID == row.id,
                        actions: actions(for: row, in: rows)
                    )
                    // Over the rows around it, so its sparks aren't covered.
                    .zIndex(sparks?.item == row.id ? 1 : 0)
                    .onHover { inside in
                        if inside { hoveredRow = row.id } else if hoveredRow == row.id { hoveredRow = nil }
                    }
                    .onTapGesture {
                        select(row, in: rows)
                        // A double-click names it right there.
                        if RenamableName.isDoubleClick { document.renamingID = row.id }
                    }
                    // Rows are dragged with a plain gesture rather than system drag and drop,
                    // which would take the mouse from the arrow, padlock and eye buttons.
                    .gesture(rowDrag(for: row, in: rows))
                    .contextMenu { rowMenu(for: row) }
                }
            }
            // Measured from the first row, scrolled or not, so drops land on the right row.
            .coordinateSpace(.named(Self.rowSpace))
            // What's being dragged follows the pointer.
            .overlay(alignment: .topLeading) {
                if !dragging.isEmpty, let location = dragLocation {
                    dragBadge
                        .offset(x: location.x + 12, y: location.y + 6)
                        .allowsHitTesting(false)
                }
            }
            .padding(.vertical, Self.listPadding)
            .offset(y: -scroll)
            }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        // Trackpad and mouse-wheel scrolling over the list.
        .background {
            PointerEventReader(
                onDragBegan: {}, onDragChanged: { _ in }, onDragEnded: {},
                onScroll: { event in
                    listScroll = Self.clampedScroll(
                        Self.scrolled(scroll, by: event), contentHeight: contentHeight, visibleHeight: listHeight
                    )
                }
            )
        }
        .overlay(alignment: .topTrailing) {
            scrollIndicator(scroll: scroll, contentHeight: contentHeight)
        }
        .overlay {
            if artboard == nil || artboard?.layers.isEmpty == true {
                Text(document.isCanvasFocused ? "Nothing on the canvas outside artboards." : "No layers in this artboard.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    static let listPadding: CGFloat = 4

    /// The list's scroll position after one scroll event. Trackpads give points; a mouse
    /// wheel gives notches, each one row. Scrolling up moves the list down.
    static func scrolled(_ offset: CGFloat, by event: CanvasScroll) -> CGFloat {
        offset - event.deltaY * (event.precise ? 1 : LayerRow.height)
    }

    /// `offset` kept between the top of the list and its last row at the bottom of view.
    static func clampedScroll(_ offset: CGFloat, contentHeight: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        min(max(offset, 0), max(contentHeight - visibleHeight, 0))
    }

    /// A thin bar on the right showing where the view is in a list too long to fit.
    @ViewBuilder
    private func scrollIndicator(scroll: CGFloat, contentHeight: CGFloat) -> some View {
        if contentHeight > listHeight, listHeight > 0 {
            let barHeight = max(listHeight * listHeight / contentHeight, 24)
            let travel = listHeight - barHeight
            let position = travel * scroll / (contentHeight - listHeight)
            Capsule()
                .fill(Color.secondary.opacity(0.5))
                .frame(width: 4, height: barHeight)
                .padding(.trailing, 3)
                .offset(y: position)
                .allowsHitTesting(false)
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
            },
            rename: { document.renameItem(row.id, to: $0, undoManager: undoManager) },
            endRenaming: { document.endRenaming(row.id) }
        )
    }

    /// What right-clicking a row offers.
    @ViewBuilder
    private func rowMenu(for row: LayerRowItem) -> some View {
        Button("Rename", systemImage: "character.cursor.ibeam") { document.renamingID = row.id }
        Button("Zoom to Layer", systemImage: "scope") {
            // Selects it too, unless it's already part of the selection.
            if !document.selectedItemIDs.contains(row.id) {
                document.selectedItemIDs = [row.id]
                selectionAnchor = row.id
            }
            document.zoom(toItem: row.id)
        }
        // Built for every row as the list redraws: the row already holds its shape.
        if case .shape(let layer) = row.node, layer.kind == .vector {
            Button("Edit Points", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                document.beginEditingVector(row.id)
            }
            .disabled(document.artboard(withID: document.focusedArtboardID ?? UUID())?.layerOrGroupLocked(row.id) ?? false)
        }
        Divider()
        // The whole selection when the row is part of it, else just this row.
        let items = document.selectedItemIDs.contains(row.id) ? document.selectedItemIDs : [row.id]
        Button(items.count == 1 ? "Delete" : "Delete \(items.count) Layers", systemImage: "trash", role: .destructive) {
            document.delete(items, undoManager: undoManager)
        }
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

    private static let rowSpace = "layerRows"

    /// Drags rows up or down to restack them, or onto a group's row to put them inside.
    /// Dragging a selected row brings the rest of the selection with it.
    private func rowDrag(for row: LayerRowItem, in rows: [LayerRowItem]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.rowSpace))
            .onChanged { value in
                if dragging.isEmpty {
                    dragging = document.selectedItemIDs.contains(row.id) ? document.selectedItemIDs : [row.id]
                }
                dragLocation = value.location
                dropTarget = Self.dropTarget(at: value.location.y, in: rows)
            }
            .onEnded { value in
                if let target = Self.dropTarget(at: value.location.y, in: rows),
                   let over = rows.first(where: { $0.id == target.row }) {
                    drop(on: over, zone: target.zone)
                }
                dragging = []
                dragLocation = nil
                dropTarget = nil
            }
    }

    /// The row under a point `y` points down the list, and which part of it: the top or
    /// bottom part for between rows, or the middle third of a group's row for inside it.
    /// Above the first row counts as above it; below the last, below it.
    static func dropTarget(at y: CGFloat, in rows: [LayerRowItem]) -> (row: UUID, zone: LayerRow.DropZone)? {
        guard !rows.isEmpty else { return nil }
        let h = LayerRow.height
        let index = min(max(Int((y / h).rounded(.down)), 0), rows.count - 1)
        let row = rows[index]
        let within = y - CGFloat(index) * h
        let zone: LayerRow.DropZone
        if row.childCount != nil {
            zone = within < h / 3 ? .above : (within > h * 2 / 3 ? .below : .into)
        } else {
            zone = within < h / 2 ? .above : .below
        }
        return (row.id, zone)
    }

    /// A small label for what's being dragged: its name, or how many items.
    private var dragBadge: some View {
        let artboard = document.focusedArtboardID.flatMap(document.artboard(withID:))
        let name = dragging.count == 1 ? dragging.first.flatMap { artboard?.tree.node(withID: $0)?.name } : nil
        return Text(name ?? "\(dragging.count) layers")
            .font(.system(size: LayerRow.fontSize))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .fixedSize()
    }

    /// Moves the dragged rows to where they were dropped.
    private func drop(on row: LayerRowItem, zone: LayerRow.DropZone) {
        guard !dragging.isEmpty else { return }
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
    /// Set while sparks fly from the name, a new value for each burst.
    var sparks: UUID? = nil
    /// Whether its name is being typed.
    var isRenaming = false
    let actions: Actions

    struct Actions {
        let toggleExpanded: () -> Void
        let toggleHidden: () -> Void
        let toggleLocked: () -> Void
        let rename: (String) -> Void
        let endRenaming: () -> Void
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
            RenamableName(name: row.node.name, isRenaming: isRenaming, font: .system(size: Self.fontSize),
                          rename: actions.rename, finish: actions.endRenaming)
                .overlay {
                    if let sparks {
                        SparkBurst().id(sparks)
                    }
                }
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
        case .shape(let layer): layer.kind.systemImage
        }
    }
}

/// The frame menu's button: a frame symbol, the frame's name and a down arrow,
/// on a light background that darkens under the pointer, so it reads as clickable.
private struct FrameMenuLabel: View {
    let name: String
    var icon = Image(systemName: LayersPanel.frameSymbol)
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            icon
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(name)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 110, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(isHovered ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}
