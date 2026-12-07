import SwiftUI

/// What an instance changes in one of its component's layers. Anything left nil comes
/// from the component, so editing the component still changes it in the instance.
struct LayerOverride: Hashable, Codable, Sendable {
    var isHidden: Bool?
    /// Where the layer sits in the instance, in the instance's own points.
    var frame: CGRect?
    var fill: Color.Resolved?
    var text: TextStyle?
    var imageID: UUID?
    var vector: VectorGraphic?
    var opacity: CGFloat?
    /// For a component instance inside the component: the component it's swapped for.
    var componentID: Artboard.ID?

    var isEmpty: Bool { self == LayerOverride() }

    func apply(to layer: inout Layer) {
        if let isHidden { layer.isHidden = isHidden }
        if let frame { layer.frame = frame }
        if let fill { layer.fill = Color(fill) }
        if let text { layer.text = text }
        if let imageID { layer.imageID = imageID }
        if let vector { layer.vector = vector }
        if let opacity { layer.opacity = opacity }
        if let componentID { layer.componentID = componentID }
    }
}

/// The document's components, by ID: the frames on its Components canvas. Instances
/// anywhere draw from here, so a change to a component shows in every instance at once.
///
/// An instance's overrides are keyed by the path of layer IDs from the instance down to
/// the layer they change: a layer's own ID for one in the component itself, and
/// "instance ID/layer ID" for one inside a component instance within it, and so on.
struct ComponentLibrary: Equatable {
    var boards: [Artboard.ID: Artboard] = [:]

    static let empty = ComponentLibrary()

    init(boards: [Artboard.ID: Artboard] = [:]) {
        self.boards = boards
    }

    /// The components on whichever of `pages` is the Components canvas.
    init(pages: [Page]) {
        let frames = pages.first(where: \.holdsComponents)?.frames ?? []
        boards = Dictionary(frames.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// How deep instances inside components are followed, so a component that somehow
    /// contains itself can't go on forever.
    static let maxDepth = 12

    /// An instance's contents as an artboard the instance's size: the component's layers
    /// stretched to fit, with the instance's overrides applied. Hidden layers are marked
    /// on themselves (groups no longer hide anything), so an override can show a layer a
    /// hidden group would hide. Instances inside keep the overrides meant for them.
    /// Nil when the component is missing.
    func contents(of instance: Layer) -> Artboard? {
        guard let id = instance.componentID, let board = boards[id] else { return nil }
        let size = instance.frame.size
        let sx = board.size.width > 0 ? size.width / board.size.width : 1
        let sy = board.size.height > 0 ? size.height / board.size.height : 1
        let overrides = instance.overrides

        // Groups hidden by themselves or a group they're in, overrides included.
        let groupsByID = Dictionary(board.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var groupHidden: [LayerGroup.ID: Bool] = [:]
        func isHidden(group id: LayerGroup.ID, depth: Int = 0) -> Bool {
            if let known = groupHidden[id] { return known }
            guard let group = groupsByID[id], depth < 100 else { return false }
            let own = overrides[id.uuidString]?.isHidden ?? group.isHidden
            let answer = own || (group.parentID.map { isHidden(group: $0, depth: depth + 1) } ?? false)
            groupHidden[id] = answer
            return answer
        }

        var result = Artboard(name: board.name, size: size, background: board.background, layers: [],
                              groups: board.groups.map { var group = $0; group.isHidden = false; return group })
        result.layers.reserveCapacity(board.layers.count)
        for layer in board.layers {
            var layer = layer
            let key = layer.id.uuidString
            let hiddenByGroup = layer.groupID.map { isHidden(group: $0) } ?? false
            layer.frame = CGRect(x: layer.frame.minX * sx, y: layer.frame.minY * sy,
                                 width: layer.frame.width * sx, height: layer.frame.height * sy)
            let override = overrides[key]
            override?.apply(to: &layer)
            layer.isHidden = override?.isHidden ?? (layer.isHidden || hiddenByGroup)
            if layer.kind == .instance {
                // Changes for layers inside this instance, which win over its own.
                let prefix = key + "/"
                for (path, change) in overrides where path.hasPrefix(prefix) {
                    layer.overrides[String(path.dropFirst(prefix.count))] = change
                }
            }
            result.layers.append(layer)
        }
        return result
    }

    /// Every layer an instance shows, at any depth, by its override path, in the instance's
    /// points. Instances inside are listed themselves and then their contents; turns of
    /// instances inside aren't followed. Hidden layers are included, marked hidden.
    func flattened(_ instance: Layer, prefix: String = "", offset: CGPoint = .zero, hiddenAbove: Bool = false,
                   depth: Int = 0) -> [(path: String, layer: Layer)] {
        guard depth < Self.maxDepth, let board = contents(of: instance) else { return [] }
        var result: [(String, Layer)] = []
        for layer in board.layers {
            let path = prefix + layer.id.uuidString
            var placed = layer
            placed.isHidden = hiddenAbove || layer.isHidden
            placed.frame = layer.frame.offsetBy(dx: offset.x, dy: offset.y)
            result.append((path, placed))
            if layer.kind == .instance {
                result += flattened(layer, prefix: path + "/", offset: placed.frame.origin,
                                    hiddenAbove: placed.isHidden, depth: depth + 1)
            }
        }
        return result
    }

    /// Whether the component `id`, or a component used inside it, is `target`: an instance
    /// of `target` placed in it would contain itself.
    func component(_ id: Artboard.ID, uses target: Artboard.ID, depth: Int = 0) -> Bool {
        if id == target { return true }
        guard depth < Self.maxDepth, let board = boards[id] else { return false }
        return board.layers.contains { layer in
            layer.kind == .instance && layer.componentID.map { component($0, uses: target, depth: depth + 1) } == true
        }
    }
}

extension DesignDocument {
    static let componentsPageName = "Components"

    /// The Components canvas's index in `pages`.
    var componentsPageIndex: Int? { pages.firstIndex(where: \.holdsComponents) }

    /// The Components canvas, which every document has.
    var componentsPage: Page? { componentsPageIndex.map { pages[$0] } }

    /// Adds the Components canvas when the document doesn't have one yet. It's kept last,
    /// and the sidebar shows it first. Not undoable: it's part of every document, not an edit.
    func ensureComponentsPage() {
        guard componentsPageIndex == nil else { return }
        pages.append(Page(name: Self.componentsPageName, artboards: [], isComponentLibrary: true))
    }

    /// The pages in the order the sidebar lists them: the Components canvas first.
    var pagesForSidebar: [Page] {
        pages.filter(\.holdsComponents) + pages.filter { !$0.holdsComponents }
    }

    /// The document's components: every frame on the Components canvas.
    var componentLibrary: ComponentLibrary { ComponentLibrary(pages: pages) }

    /// The components in name order, for menus.
    var componentsByName: [Artboard] {
        (componentsPage?.frames ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Whether a frame is a component: one of the Components canvas's frames.
    func isComponent(_ id: Artboard.ID) -> Bool {
        componentsPage?.frames.contains { $0.id == id } ?? false
    }

    /// Where a new component of `size` goes on the Components canvas: to the right of the
    /// last row of components, or starting a new row below them once a row is wide enough.
    static func componentSpot(for size: CGSize, among frames: [Artboard]) -> CGPoint {
        let gap: CGFloat = 80
        let rowWidth: CGFloat = 3200
        guard let lastRowY = frames.map(\.origin.y).max() else { return .zero }
        let lastRow = frames.filter { $0.origin.y == lastRowY }
        let right = lastRow.map(\.canvasFrame.maxX).max() ?? 0
        let left = frames.map(\.origin.x).min() ?? 0
        if right + gap + size.width - left <= rowWidth {
            return CGPoint(x: right + gap, y: lastRowY)
        }
        return CGPoint(x: left, y: (frames.map(\.canvasFrame.maxY).max() ?? 0) + gap)
    }

    /// Puts a new component on the Components canvas, before its canvas board.
    func insertComponent(_ board: Artboard) {
        ensureComponentsPage()
        guard let c = componentsPageIndex else { return }
        var board = board
        board.origin = Self.componentSpot(for: board.size, among: pages[c].frames)
        let index = pages[c].artboards.firstIndex(where: \.isCanvas) ?? pages[c].artboards.count
        pages[c].artboards.insert(board, at: index)
    }

    /// Turns shapes and groups into a component: they move to a new frame on the Components
    /// canvas, and an instance of it takes their place. A single group keeps its name.
    /// Returns the new component's ID.
    @discardableResult
    func createComponent(from items: Set<UUID>, undoManager: UndoManager?) -> Artboard.ID? {
        guard let (p, a) = locate(items: items) else { return nil }
        var artboard = pages[p].artboards[a]
        let items = artboard.normalized(items)
        guard !items.isEmpty else { return nil }
        let existing = componentsPage?.frames.map(\.name) ?? []
        let single = items.count == 1 ? items.first : nil
        let name = single.flatMap { id in artboard.layers.first { $0.id == id }?.name ?? artboard.group(withID: id)?.name }
            ?? Self.nextName("Component", existing: existing)
        // One group to turn into the component: the selected group, or one made around the items.
        let groupID: LayerGroup.ID
        if let single, artboard.group(withID: single) != nil {
            groupID = single
        } else {
            guard let id = artboard.group(items, name: name) else { return nil }
            groupID = id
        }
        guard let bounds = artboard.bounds(of: groupID),
              case .group(_, let children)? = artboard.tree.node(withID: groupID) else { return nil }

        var component = Artboard(name: name, size: CGSize(width: max(bounds.width, 1), height: max(bounds.height, 1)),
                                 background: .clear, layers: [])
        component.setTree(children.map { $0.moved(by: CGSize(width: -bounds.minX, height: -bounds.minY)) })
        var instance = Layer(name: name, kind: .instance, frame: bounds, fill: .clear)
        instance.componentID = component.id
        artboard.setTree(artboard.tree.replacing(groupID, with: .shape(instance)))

        changeStructure(actionName: "Create Component", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            insertComponent(component)
            selectedItemIDs = [instance.id]
        }
        return component.id
    }

    /// Turns a frame into a component: it moves to the Components canvas, and an instance
    /// of it is left loose on the canvas where the frame was.
    @discardableResult
    func createComponent(fromArtboard id: Artboard.ID, undoManager: UndoManager?) -> Artboard.ID? {
        guard let (p, a) = locate(artboard: id), !pages[p].holdsComponents, !pages[p].artboards[a].isCanvas else { return nil }
        changeStructure(actionName: "Create Component", undoManager: undoManager) {
            let board = pages[p].artboards.remove(at: a)
            var instance = Layer(name: board.name, kind: .instance, frame: board.canvasFrame, fill: .clear)
            instance.componentID = board.id
            if let canvas = pages[p].artboards.firstIndex(where: \.isCanvas) {
                pages[p].artboards[canvas].layers.append(instance)
            } else {
                pages[p].artboards.append(Artboard(name: Artboard.canvasName, size: CGSize(width: 1, height: 1),
                                                   background: .clear, layers: [instance], isCanvas: true))
            }
            insertComponent(board)
            if pages[p].id == currentPageID { selectedItemIDs = [instance.id] }
        }
        return id
    }

    /// Adds an instance of a component in the middle of the frame the Layers panel shows,
    /// or loose in the middle of the view, and selects it. A component can't go inside
    /// itself, so there it goes loose on the canvas instead.
    @discardableResult
    func insertInstance(of componentID: Artboard.ID, canvasMiddle: CGPoint, undoManager: UndoManager?) -> Layer.ID? {
        let library = componentLibrary
        guard let component = library.boards[componentID] else { return nil }
        var added: Layer.ID?
        changeStructure(actionName: "Insert Component", undoManager: undoManager) {
            var target: Int?
            if !isCanvasFocused, let id = focusedArtboardID, let (_, index) = locate(artboard: id),
               !library.component(componentID, uses: id) {
                target = index
            }
            let a: Int
            let middle: CGPoint
            if let target {
                a = target
                middle = CGPoint(x: artboards[a].size.width / 2, y: artboards[a].size.height / 2)
            } else {
                a = canvasBoardIndex()
                middle = canvasMiddle
            }
            var layer = Layer(
                name: component.name, kind: .instance,
                frame: CGRect(x: (middle.x - component.size.width / 2).rounded(), y: (middle.y - component.size.height / 2).rounded(),
                              width: component.size.width, height: component.size.height),
                fill: .clear
            )
            layer.componentID = componentID
            artboards[a].layers.append(layer)
            selectedLayerID = layer.id
            added = layer.id
        }
        return added
    }

    /// Adds an instance centred on `point`, in canvas points on the current page: inside
    /// the topmost frame there, or loose on the canvas when there's no frame or the
    /// component would end up inside itself. Selects it.
    @discardableResult
    func insertInstance(of componentID: Artboard.ID, at point: CGPoint, undoManager: UndoManager?) -> Layer.ID? {
        let library = componentLibrary
        guard let component = library.boards[componentID] else { return nil }
        let frame = artboards.indices.last { index in
            let board = artboards[index]
            return !board.isCanvas && board.canvasFrame.contains(point) && !library.component(componentID, uses: board.id)
        }
        var added: Layer.ID?
        changeStructure(actionName: "Insert Component", undoManager: undoManager) {
            let a = frame ?? canvasBoardIndex()
            let origin = frame == nil ? .zero : artboards[a].origin
            var layer = Layer(
                name: component.name, kind: .instance,
                frame: CGRect(x: (point.x - origin.x - component.size.width / 2).rounded(),
                              y: (point.y - origin.y - component.size.height / 2).rounded(),
                              width: component.size.width, height: component.size.height),
                fill: .clear
            )
            layer.componentID = componentID
            artboards[a].layers.append(layer)
            selectedLayerID = layer.id
            added = layer.id
        }
        return added
    }

    /// Replaces an instance with a group of what it shows, overrides and all, no longer
    /// linked to the component. Instances inside stay instances. Returns the group's ID.
    @discardableResult
    func detachInstance(_ id: Layer.ID, undoManager: UndoManager?) -> LayerGroup.ID? {
        guard let (p, a, l) = locate(layer: id) else { return nil }
        var artboard = pages[p].artboards[a]
        let instance = artboard.layers[l]
        guard instance.kind == .instance, var contents = componentLibrary.contents(of: instance) else { return nil }

        // The component's background, as a rectangle at the bottom.
        if contents.background.resolve(in: EnvironmentValues()).opacity > 0 {
            contents.layers.insert(Layer(name: "Background", kind: .rectangle, frame: CGRect(origin: .zero, size: contents.size),
                                         fill: contents.background), at: 0)
        }
        // New IDs throughout, so the copies are their own layers.
        let wrapper = LayerGroup(name: instance.name, parentID: nil, isHidden: instance.isHidden, isLocked: instance.isLocked)
        var groupIDs: [LayerGroup.ID: LayerGroup.ID] = [:]
        for group in contents.groups { groupIDs[group.id] = UUID() }
        let groups = contents.groups.map { group in
            LayerGroup(id: groupIDs[group.id]!, name: group.name,
                       parentID: group.parentID.flatMap { groupIDs[$0] } ?? wrapper.id, isLocked: group.isLocked)
        }
        let center = instance.frame.center
        let layers = contents.layers.map { layer in
            var copy = layer
            copy.id = UUID()
            copy.groupID = layer.groupID.flatMap { groupIDs[$0] } ?? wrapper.id
            copy.opacity *= instance.opacity
            var frame = layer.frame.offsetBy(dx: instance.frame.minX, dy: instance.frame.minY)
            if instance.rotation != 0 {
                let turned = frame.center.rotated(by: instance.rotation, around: center)
                frame.origin = CGPoint(x: turned.x - frame.width / 2, y: turned.y - frame.height / 2)
                copy.rotation = Layer.normalizedRotation(copy.rotation + instance.rotation)
            }
            copy.frame = frame
            return copy
        }
        let detached = Artboard(name: "", size: .zero, layers: layers, groups: [wrapper] + groups)
        guard case .group(let group, let children)? = detached.tree.node(withID: wrapper.id) else { return nil }
        artboard.setTree(artboard.tree.replacing(instance.id, with: .group(group, children: children)))
        changeStructure(actionName: "Detach Instance", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            if pages[p].id == currentPageID { selectedItemIDs = [wrapper.id] }
        }
        return wrapper.id
    }

    /// Takes away everything an instance changes, so it shows its component as it is.
    func resetOverrides(_ id: Layer.ID, undoManager: UndoManager?) {
        guard let layer = layer(withID: id), !layer.overrides.isEmpty else { return }
        updateLayer(id, actionName: "Reset Instance", undoManager: undoManager) { $0.overrides = [:] }
    }

    /// Shows a component on the Components canvas, selected and zoomed to.
    func showComponent(_ id: Artboard.ID) {
        guard let page = componentsPage, page.frames.contains(where: { $0.id == id }) else { return }
        showPage(page.id)
        zoom(toArtboard: id)
    }
}

extension Array where Element == LayerNode {
    /// The same tree with the node `id`, at any depth, swapped for `replacement`.
    func replacing(_ id: UUID, with replacement: LayerNode) -> [LayerNode] {
        map { node in
            if node.id == id { return replacement }
            guard case .group(let group, let children) = node else { return node }
            return .group(group, children: children.replacing(id, with: replacement))
        }
    }
}
