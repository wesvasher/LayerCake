import SwiftUI

/// A single shape, vector drawing or image on an artboard. Shapes and vectors are drawn
/// sharp at any zoom; images are bitmaps kept at their full resolution.
struct Layer: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Codable {
        case rectangle, ellipse, line, arrow, vector, image, text
        /// A use of a component: draws the component's contents, kept in step with it.
        case instance

        /// The kinds the Add menu makes. Vectors and images come from files instead.
        static let shapes: [Kind] = [.rectangle, .ellipse, .line, .arrow]

        /// The name new shapes of this kind get, before their number.
        var title: String {
            switch self {
            case .rectangle: "Rectangle"
            case .ellipse: "Ellipse"
            case .line: "Line"
            case .arrow: "Arrow"
            case .vector: "Vector"
            case .image: "Image"
            case .text: "Text"
            case .instance: "Instance"
            }
        }

        /// The SF Symbol for this kind, in menus and the Layers panel.
        var systemImage: String {
            switch self {
            case .rectangle: "rectangle"
            case .ellipse: "circle"
            case .line: "line.diagonal"
            case .arrow: "arrow.right"
            case .vector: "point.bottomleft.forward.to.point.topright.scurvepath"
            case .image: "photo"
            case .text: "textformat"
            case .instance: Self.componentSymbol
            }
        }

        /// The symbol for components and their instances, like Figma's diamond.
        static let componentSymbol = "diamond"

        /// A new shape's size, like Figma's defaults. Lines and arrows are thin and wide.
        var defaultSize: CGSize {
            switch self {
            case .rectangle, .ellipse, .vector, .image, .instance: CGSize(width: 100, height: 100)
            case .line: CGSize(width: 200, height: 2)
            case .arrow: CGSize(width: 200, height: 16)
            case .text: CGSize(width: 1, height: 1)
            }
        }

        /// A new shape's color: Figma's light grey for shapes, black for lines and arrows.
        var defaultFill: Color {
            switch self {
            case .rectangle, .ellipse: Color(red: 217 / 255, green: 217 / 255, blue: 217 / 255)
            case .line, .arrow, .vector, .text: .black
            case .image, .instance: .clear
            }
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var frame: CGRect
    var fill: Color
    /// The group this shape sits in, or nil when it isn't grouped.
    var groupID: LayerGroup.ID? = nil
    /// Hidden shapes aren't drawn, and can't be clicked or snapped to.
    var isHidden = false
    /// Locked shapes are drawn but can't be clicked or dragged on the canvas.
    var isLocked = false
    /// For an image, which of the document's images it shows. Copies share it.
    var imageID: UUID? = nil
    /// Turned clockwise around its middle, in degrees from -180 to 180. `frame` is the
    /// box before turning.
    var rotation: CGFloat = 0
    /// Mirrored left to right, or top to bottom, inside its box, before it's turned.
    var flipX = false
    var flipY = false
    /// How see-through it is, from 0 (invisible) to 1 (solid).
    var opacity: CGFloat = 1
    /// How round each corner is, in points, as it appears. Only rectangles and images have corners.
    var cornerRadii: CornerRadii = .zero
    /// Whether the inspector edits each corner on its own, or all four together.
    var separateCorners = false
    /// Whether corners ease into the sides, like iOS icons, instead of being quarter circles.
    var smoothCorners = false
    /// How smooth the corners are when `smoothCorners` is on, from 0 to 1. Kept while it's
    /// off, so turning it back on brings the same amount back.
    var cornerSmoothing: CGFloat = Layer.iOSCornerSmoothing
    /// For a vector layer, its drawing, stretched to fill `frame`.
    var vector: VectorGraphic? = nil
    /// For a text layer, its words and how they're set.
    var text: TextStyle? = nil
    /// For an instance, the component it shows: an artboard on the Components canvas.
    var componentID: Artboard.ID? = nil
    /// For an instance, what it changes in its component's layers, by the path of layer
    /// IDs that leads to each (see `ComponentLibrary`).
    var overrides: [String: LayerOverride] = [:]
    /// A gradient painted in place of `fill`, for the shapes that can have one (see
    /// `canHaveGradient`). `fill` is kept, so going back to a solid fill brings it back.
    var gradient: LayerGradient? = nil
    /// Set when the fill was switched back to Solid: `gradient` is kept, unused, so
    /// switching to Gradient again brings it back as it was.
    var solidFill = false

    /// The smoothing that looks like iOS app icons.
    static let iOSCornerSmoothing: CGFloat = 0.6

    /// Named amounts of smoothing to pick from, lightest first.
    static let cornerSmoothingPresets: [CornerSmoothingPreset] = [
        .init(name: "Subtle", amount: 0.3),
        .init(name: "iOS", amount: iOSCornerSmoothing),
        .init(name: "Full", amount: 1),
    ]

    /// The preset its smoothing matches, if smoothing is on and it matches one.
    var cornerSmoothingPreset: CornerSmoothingPreset? {
        guard smoothCorners else { return nil }
        return Self.cornerSmoothingPresets.first { abs($0.amount - cornerSmoothing) < 0.005 }
    }

    /// Turns smoothing on at a preset's amount.
    mutating func applyCornerSmoothing(_ preset: CornerSmoothingPreset) {
        smoothCorners = true
        cornerSmoothing = preset.amount
    }

    /// One radius for every corner: reading it gives the largest; setting it rounds all four.
    var cornerRadius: CGFloat {
        get { cornerRadii.largest }
        set { cornerRadii = CornerRadii(all: newValue) }
    }

    /// Switches between one radius for all corners and a radius per corner. Going back to
    /// one radius rounds every corner like the roundest one.
    mutating func setSeparateCorners(_ separate: Bool) {
        separateCorners = separate
        if !separate { cornerRadius = cornerRadii.largest }
    }

    /// Whether it has corners to round.
    var hasCorners: Bool { kind == .rectangle || kind == .image }

    /// The largest radius its corners can take: half its shorter side.
    var maxCornerRadius: CGFloat { max(min(frame.width, frame.height) / 2, 0) }

    /// The radii it's drawn with: the ones set, but none more than half its shorter side.
    var drawnCornerRadii: CornerRadii { hasCorners ? cornerRadii.clamped(to: maxCornerRadius) : .zero }

    /// The roundest corner as drawn.
    var drawnCornerRadius: CGFloat { drawnCornerRadii.largest }

    /// The smoothing it's drawn with.
    var drawnCornerSmoothing: CGFloat { smoothCorners ? min(max(cornerSmoothing, 0), 1) : 0 }

    /// The outline its fill or image is clipped to, in its own unflipped box. A flipped
    /// shape is drawn mirrored, so its radii are mirrored first to land where they're seen.
    var cornerShape: SmoothRoundedRectangle {
        SmoothRoundedRectangle(radii: drawnCornerRadii.mirrored(horizontally: flipX, vertically: flipY),
                               smoothing: drawnCornerSmoothing)
    }

    /// Where this layer appears: its box turned by `rotation` around its middle.
    var corners: [CGPoint] {
        let f = frame
        let points = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY),
                      CGPoint(x: f.maxX, y: f.maxY), CGPoint(x: f.minX, y: f.maxY)]
        return points.map { $0.rotated(by: rotation, around: CGPoint(x: f.midX, y: f.midY)) }
    }

    /// The smallest upright rectangle around the layer as it appears, turned or not.
    /// Aligning, snapping and selection boxes use this.
    var visualBounds: CGRect {
        guard rotation.truncatingRemainder(dividingBy: 360) != 0 else { return frame }
        let points = corners
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// `degrees` brought into -180 to 180, so turning stays readable.
    static func normalizedRotation(_ degrees: CGFloat) -> CGFloat {
        var result = degrees.truncatingRemainder(dividingBy: 360)
        if result > 180 { result -= 360 }
        if result <= -180 { result += 360 }
        // Clear rounding noise such as 89.99999999.
        return (result * 1_000_000).rounded() / 1_000_000
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

extension CGPoint {
    /// This point turned clockwise (on screen, where y grows downward) around `center`.
    func rotated(by degrees: CGFloat, around center: CGPoint) -> CGPoint {
        guard degrees != 0 else { return self }
        let radians = degrees * .pi / 180
        let c = cos(radians), s = sin(radians)
        let dx = x - center.x, dy = y - center.y
        return CGPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
    }
}

/// A fixed-size canvas that holds layers, like a Figma frame or Sketch artboard.
struct Artboard: Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// The top-left corner's position on the canvas.
    var origin: CGPoint = .zero
    var size: CGSize
    var background: Color = .white
    /// Its shapes, drawn in order, so later ones are on top. A group's members are always
    /// next to each other; see `LayerNode`.
    var layers: [Layer]
    var groups: [LayerGroup] = []
    /// The page's canvas itself rather than a frame: it holds the shapes and images that
    /// sit loose on the canvas, outside every frame. Each page has at most one. It sits
    /// at the canvas's origin, so its shapes' positions are canvas positions, and it has
    /// no edges, background or name on screen. See `DesignDocument.canvasBoard`.
    var isCanvas = false

    /// The name the canvas's loose shapes go by in the Layers panel.
    static let canvasName = "Canvas"

    /// The artboard's rectangle on the canvas.
    var canvasFrame: CGRect { CGRect(origin: origin, size: size) }

    /// The box around everything showing in it, turned shapes included, in its own
    /// points; nil when nothing is showing. At least a point wide and high.
    var contentBounds: CGRect? {
        let boxes = visibleLayers.map(\.visualBounds)
        guard let first = boxes.first else { return nil }
        let box = boxes.dropFirst().reduce(first) { $0.union($1) }
        return CGRect(x: box.minX, y: box.minY, width: max(box.width, 1), height: max(box.height, 1))
    }

    /// This artboard moved and resized to `rect` on the canvas, with its layers
    /// staying where they are on the canvas. Layer positions are relative to the
    /// artboard's top-left corner, so moving that corner shifts them the other way.
    func reframed(to rect: CGRect) -> Artboard {
        var result = self
        let shift = CGSize(width: origin.x - rect.minX, height: origin.y - rect.minY)
        result.origin = rect.origin
        result.size = rect.size
        for i in result.layers.indices {
            result.layers[i].frame.origin.x += shift.width
            result.layers[i].frame.origin.y += shift.height
        }
        return result
    }
}

/// One infinite canvas holding any number of artboards.
struct Page: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    /// Its frames, and its canvas board (if it has loose shapes) last, drawn on top.
    var artboards: [Artboard]
    /// The canvas color behind everything, or nil for the app's own light or dark grey.
    /// Missing in older files.
    var background: Color.Resolved? = nil
    /// Set on the Components canvas, whose frames are the document's components. Every
    /// document has one; nil (not saved) on every other canvas.
    var isComponentLibrary: Bool? = nil

    /// Whether this is the Components canvas.
    var holdsComponents: Bool { isComponentLibrary == true }

    /// Its frames, without the canvas board.
    var frames: [Artboard] { artboards.filter { !$0.isCanvas } }

    /// The box around every artboard and everything loose on the canvas, in canvas
    /// points, or nil for an empty canvas.
    var contentBounds: CGRect? {
        let boxes = artboards.compactMap { board in board.isCanvas ? board.contentBounds : board.canvasFrame }
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    /// In the app a page is called a canvas: "Canvas 1", "Canvas 2" and so on.
    static let namePrefix = "Canvas"
    static func defaultName(_ number: Int) -> String { "\(namePrefix) \(number)" }
}

/// An edge or middle line to align shapes to.
enum AlignEdge: CaseIterable {
    case left, centerX, right, top, centerY, bottom

    /// How far `box` moves to line up with the same line of `target`.
    func shift(moving box: CGRect, to target: CGRect) -> CGSize {
        switch self {
        case .left: CGSize(width: target.minX - box.minX, height: 0)
        case .centerX: CGSize(width: target.midX - box.midX, height: 0)
        case .right: CGSize(width: target.maxX - box.maxX, height: 0)
        case .top: CGSize(width: 0, height: target.minY - box.minY)
        case .centerY: CGSize(width: 0, height: target.midY - box.midY)
        case .bottom: CGSize(width: 0, height: target.maxY - box.maxY)
        }
    }
}

/// What's selected: shapes and groups on one artboard, one whole artboard, or a mix of
/// frames and loose shapes picked together on the canvas.
enum Selection: Hashable {
    /// The IDs of selected shapes and groups. Never empty.
    case items(Set<UUID>)
    case artboard(Artboard.ID)
    /// Frames and loose shapes and groups on the canvas, chosen together by dragging a box
    /// on the canvas or with Select All. Always more than one thing, with at least one frame;
    /// see `init(frames:items:)`.
    case multiple(frames: Set<Artboard.ID>, items: Set<UUID>)

    /// The selection for these frames and loose canvas items: nil for nothing, the items
    /// alone, a lone frame, or else both together.
    init?(frames: Set<Artboard.ID>, items: Set<UUID>) {
        switch (frames.count, items.isEmpty) {
        case (0, true): return nil
        case (0, false): self = .items(items)
        case (1, true): self = .artboard(frames.first!)
        default: self = .multiple(frames: frames, items: items)
        }
    }
}

/// The open design: its pages, which page is showing, and what's selected.
@MainActor
@Observable
final class DesignDocument {
    var pages: [Page]
    /// Every image's bytes, by ID. Image layers point here. Images are only ever added,
    /// so undoing and redoing never lose one; unused ones are left out when saving.
    var images: [UUID: ImageAsset] = [:]
    /// Gradients saved in the file to use again, in the order they were saved.
    var savedGradients: [SavedGradient] = []
    /// The page shown on the canvas. Change it with `showPage(_:)`, which also clears the selection.
    private(set) var currentPageID: Page.ID
    var selection: Selection? {
        didSet {
            // Selecting anything else, or nothing, finishes editing a vector's points.
            if let editing = editingVectorID, selection != .items([editing]) { endEditingVector() }
            // And typing into a text layer.
            if let editing = editingTextID, selection != .items([editing]) { endEditingText() }
            // And moving a gradient's handles.
            if let editing = editingGradientID, selection != .items([editing]) { editingGradientID = nil }
        }
    }

    /// Where the component browser will put the instance it inserts, while it's open:
    /// a point in canvas points on the current page.
    var componentInsertSpot: ComponentInsertSpot?

    /// The canvas, artboard, group or layer whose name is being typed in a panel, if any.
    var renamingID: UUID?

    /// Stops renaming `id`, unless something else has started being renamed since.
    func endRenaming(_ id: UUID) {
        if renamingID == id { renamingID = nil }
    }

    /// Renames an artboard, a group or a layer, as one undo step.
    func renameItem(_ id: UUID, to name: String, undoManager: UndoManager?) {
        if artboard(withID: id) != nil {
            updateArtboard(id, actionName: "Rename Artboard", undoManager: undoManager) { $0.name = name }
        } else if layer(withID: id) != nil {
            updateLayer(id, actionName: "Rename Layer", undoManager: undoManager) { $0.name = name }
        } else {
            renameGroup(id, to: name, undoManager: undoManager)
        }
    }

    /// The shape whose gradient handles show on the canvas, in place of its resize handles,
    /// while its fill is set to a gradient in the fill palette. Escape or selecting
    /// anything else puts them away.
    var editingGradientID: Layer.ID?

    /// The vector layer whose points are being edited on the canvas, if any.
    private(set) var editingVectorID: Layer.ID?
    /// The points selected while editing a vector.
    var selectedVectorNodes: Set<VectorNodeRef> = []

    /// Selects a vector layer and starts editing its points.
    func beginEditingVector(_ id: Layer.ID) {
        guard layer(withID: id)?.kind == .vector else { return }
        selection = .items([id])
        editingVectorID = id
        selectedVectorNodes = []
    }

    /// The text layer being typed into on the canvas, if any.
    private(set) var editingTextID: Layer.ID?
    /// How things were when typing began: the layer before, and for a new text layer,
    /// everything before it was added. Typing becomes one undo step when it ends.
    private var textEditOrigin: (layer: Layer, before: StructureSnapshot?)?
    /// Where typing's undo step is recorded.
    private weak var textUndoManager: UndoManager?

    /// Adds an empty text layer with its top-left corner at `point`, in canvas points, and
    /// starts typing into it: on the topmost artboard under the point, or loose on the
    /// canvas. With a `width` its text wraps at that width; without one the box follows
    /// the text. Typing nothing takes it away again, leaving nothing to undo.
    @discardableResult
    func addText(at point: CGPoint, width: CGFloat? = nil, undoManager: UndoManager?) -> Layer.ID? {
        endEditingText()
        let before = snapshot
        let a = artboards.lastIndex(where: { !$0.isCanvas && $0.canvasFrame.contains(point) }) ?? canvasBoardIndex()
        // The canvas board sits at the canvas's origin, so this works for it too.
        let origin = artboards[a].origin
        var style = TextStyle()
        if let width { style.sizing = .autoHeight }
        var layer = Layer(
            name: Self.nextName("Text", existing: artboards[a].layers.map(\.name)),
            kind: .text,
            frame: CGRect(x: (point.x - origin.x).rounded(), y: (point.y - origin.y).rounded(),
                          width: max(width?.rounded() ?? 1, 1), height: 1),
            fill: artboards[a].isCanvas && canvasIsDark ? .white : Layer.Kind.text.defaultFill,
            text: style
        )
        layer.fitText()
        artboards[a].layers.append(layer)
        selectedLayerID = layer.id
        editingTextID = layer.id
        textEditOrigin = (layer, before)
        textUndoManager = undoManager
        return layer.id
    }

    /// Whether the current page's canvas looks dark, so text loose on it starts white.
    /// An automatic canvas follows the app's appearance.
    private var canvasIsDark: Bool {
        if let scheme = CanvasBackground.colorScheme(for: currentPage.background) { return scheme == .dark }
        return NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Selects a text layer and starts typing into it.
    func beginEditingText(_ id: Layer.ID, undoManager: UndoManager?) {
        guard let layer = layer(withID: id), layer.kind == .text else { return }
        if editingTextID == id { return }
        endEditingText()
        selection = .items([id])
        editingTextID = id
        textEditOrigin = (layer, nil)
        textUndoManager = undoManager
    }

    /// Puts what's been typed into the text layer being edited, fitting its box to it.
    func setEditingText(_ string: String) {
        guard let id = editingTextID else { return }
        updateLayerLive(id) { layer in
            layer.updateText { $0.string = string }
        }
    }

    /// Stops typing. The typing is one undo step: "Add Text" for a new layer, or "Edit
    /// Text". A layer left empty is taken away: a new one without a trace, one that had
    /// text as an undoable delete.
    func endEditingText() {
        guard let id = editingTextID, let origin = textEditOrigin else { return }
        let undoManager = textUndoManager
        editingTextID = nil
        textEditOrigin = nil
        textUndoManager = nil
        let isEmpty = layer(withID: id)?.text?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        if let before = origin.before {
            if isEmpty {
                // Nothing was typed: as if the text tool had never been used.
                let selectionAfter = selection == .items([id]) ? nil : selection
                restore(before)
                selection = selectionAfter
            } else {
                lastCoalesceKey = nil
                registerUndo(restoringStructure: before, actionName: "Add Text", undoManager: undoManager)
            }
        } else if isEmpty {
            // Deleting puts back the text it had before, not the emptied box.
            updateLayerLive(id) { $0 = origin.layer }
            delete([id], undoManager: undoManager)
        } else {
            commitLiveEdit(from: origin.layer, actionName: "Edit Text", undoManager: undoManager)
        }
    }

    /// Stops editing a vector's points; the layer stays selected.
    func endEditingVector() {
        editingVectorID = nil
        selectedVectorNodes = []
    }

    /// Takes the selected points out of the vector being edited. A vector left with no
    /// points is deleted.
    func deleteSelectedVectorNodes(undoManager: UndoManager?) {
        guard let id = editingVectorID, !selectedVectorNodes.isEmpty,
              let graphic = layer(withID: id)?.vector else { return }
        let remaining = graphic.removingNodes(selectedVectorNodes)
        let actionName = selectedVectorNodes.count == 1 ? "Delete Point" : "Delete Points"
        selectedVectorNodes = []
        if remaining.shapes.isEmpty {
            endEditingVector()
            delete([id], undoManager: undoManager)
            return
        }
        updateLayer(id, actionName: actionName, undoManager: undoManager) {
            $0.vector = remaining
            $0.fitFrameToVector()
        }
    }

    /// Moves the selected points of the vector being edited by `offset`, in the layer's
    /// own points, as one undo step.
    func nudgeSelectedVectorNodes(by offset: CGSize, undoManager: UndoManager?) {
        guard let id = editingVectorID, !selectedVectorNodes.isEmpty, let layer = layer(withID: id),
              var graphic = layer.vector else { return }
        let scale = layer.vectorScale
        let step = CGSize(width: offset.width / scale.width, height: offset.height / scale.height)
        for ref in selectedVectorNodes { graphic[ref] = graphic[ref]?.offset(by: step) }
        updateLayer(id, actionName: "Move Points", undoManager: undoManager, coalesceKey: "nudgePoints") {
            $0.vector = graphic
            $0.fitFrameToVector()
        }
    }

    /// The current page's artboards.
    var artboards: [Artboard] {
        get { pages[currentPageIndex].artboards }
        set { pages[currentPageIndex].artboards = newValue }
    }

    var currentPage: Page { pages[currentPageIndex] }

    var currentPageIndex: Int {
        pages.firstIndex { $0.id == currentPageID } ?? 0
    }

    /// The selected shapes and groups; empty when nothing or an artboard is selected.
    /// Setting it selects those items, or nothing for an empty set.
    var selectedItemIDs: Set<UUID> {
        get { if case .items(let ids) = selection { ids } else { [] } }
        set { selection = newValue.isEmpty ? nil : .items(newValue) }
    }

    /// The selected shape's ID when exactly one shape and nothing else is selected.
    /// Setting it selects that shape alone.
    var selectedLayerID: Layer.ID? {
        get {
            guard case .items(let ids) = selection, ids.count == 1, let id = ids.first,
                  locate(layer: id) != nil else { return nil }
            return id
        }
        set { selection = newValue.map { .items([$0]) } }
    }

    /// The selected group's ID when exactly one group and nothing else is selected.
    var selectedGroupID: LayerGroup.ID? {
        guard case .items(let ids) = selection, ids.count == 1, let id = ids.first,
              group(withID: id) != nil else { return nil }
        return id
    }

    /// The last request to show an item in the Layers panel, which opens the groups
    /// around it, scrolls to its row and sets off sparks there.
    private(set) var layerReveal: LayerReveal?

    /// Selects an item and asks the Layers panel to show it, however deep in groups it is.
    func reveal(_ item: UUID) {
        guard locate(item: item) != nil else { return }
        selectedItemIDs = [item]
        layerReveal = LayerReveal(item: item)
    }

    /// The last request to zoom the canvas to fit something.
    private(set) var canvasZoom: CanvasZoom?

    /// Selects a frame and asks the canvas to zoom to fit it. For the canvas board, clears
    /// the selection, which puts the Layers panel on the canvas, and fits everything loose.
    func zoom(toArtboard id: Artboard.ID) {
        guard let artboard = artboard(withID: id) else { return }
        selection = artboard.isCanvas ? nil : .artboard(id)
        let rect = artboard.isCanvas
            ? artboard.contentBounds?.offsetBy(dx: artboard.origin.x, dy: artboard.origin.y)
            : artboard.canvasFrame
        if let rect { canvasZoom = CanvasZoom(rect: rect) }
    }

    /// Asks the canvas to zoom to fit everything on the current page: every artboard and
    /// every shape loose on the canvas. Does nothing on an empty page.
    func zoomToFitPage() {
        if let rect = currentPage.contentBounds { canvasZoom = CanvasZoom(rect: rect) }
    }

    /// Asks the canvas to zoom to fit a shape or group, as it looks, turned or not.
    func zoom(toItem item: UUID) {
        guard let (p, a) = locate(item: item) else { return }
        let board = pages[p].artboards[a]
        guard let bounds = board.bounds(of: item) else { return }
        canvasZoom = CanvasZoom(rect: bounds.offsetBy(dx: board.origin.x, dy: board.origin.y))
    }

    /// The selected artboard's ID, or nil when nothing or a layer is selected.
    /// Setting it selects that artboard.
    var selectedArtboardID: Artboard.ID? {
        get { if case .artboard(let id) = selection { id } else { nil } }
        set { selection = newValue.map(Selection.artboard) }
    }

    /// Every selected frame: the selected one, or those in a mixed selection.
    var selectedFrameIDs: Set<Artboard.ID> {
        switch selection {
        case .artboard(let id): [id]
        case .multiple(let frames, _): frames
        default: []
        }
    }

    /// The shapes and groups drawn as selected: the selected items, or the loose ones in a
    /// mixed selection.
    var highlightedItemIDs: Set<UUID> {
        switch selection {
        case .items(let ids): ids
        case .multiple(_, let items): items
        default: []
        }
    }

    /// The artboard the Layers panel lists: the selected artboard, else the one holding
    /// the selected layer. With nothing selected it's the canvas: its canvas board, or nil
    /// when nothing is loose on it yet (see `isCanvasFocused`).
    var focusedArtboardID: Artboard.ID? {
        switch selection {
        case .artboard(let id): return id
        case .items(let ids):
            return ids.lazy.compactMap { self.locate(item: $0) }.first.map { pages[$0.page].artboards[$0.artboard].id }
        case .multiple, nil: return canvasBoard?.id
        }
    }

    /// The one artboard open for editing, drawn with live layers to click and drag: the
    /// selected frame, the frame holding the selected shapes, or the canvas's loose shapes
    /// when one of them is selected. Every other artboard is drawn as a flat picture, and
    /// selecting something in it opens it instead.
    var editingArtboardID: Artboard.ID? {
        switch selection {
        case .artboard(let id): id
        case .items: focusedArtboardID
        case .multiple(_, let items): items.isEmpty ? nil : canvasBoard?.id
        case nil: nil
        }
    }

    /// A click on the canvas at `point` that no live layer took: selects the loose shape
    /// there, which opens the canvas's loose shapes for editing (⇧ adds it to the selected
    /// loose shapes or takes it out), or clears the selection on empty canvas.
    func clickCanvas(at point: CGPoint, extending: Bool) {
        guard let board = canvasBoard, let layer = board.layer(at: point) else {
            if !extending { selection = nil }
            return
        }
        guard extending else {
            selectedItemIDs = [layer.id]
            return
        }
        var items = selectedItemIDs.filter(board.contains(item:))
        if items.contains(layer.id) { items.remove(layer.id) } else { items.insert(layer.id) }
        selectedItemIDs = items
    }

    /// Whether the Layers panel is on the canvas rather than a frame: with nothing
    /// selected, or with loose shapes selected.
    var isCanvasFocused: Bool {
        focusedArtboardID.flatMap(artboard(withID:)).map(\.isCanvas) ?? true
    }

    /// The current page's frames, without its canvas board.
    var frames: [Artboard] { currentPage.frames }

    /// The current page's canvas board, holding its loose shapes, if it has one.
    var canvasBoard: Artboard? { artboards.first(where: \.isCanvas) }

    /// The current page's canvas board's index, adding an empty one on top if there's none.
    /// Call inside a change that records undo.
    func canvasBoardIndex() -> Int {
        if let index = artboards.firstIndex(where: \.isCanvas) { return index }
        artboards.append(Artboard(name: Artboard.canvasName, size: CGSize(width: 1, height: 1),
                                  background: .clear, layers: [], isCanvas: true))
        return artboards.count - 1
    }

    /// The current page's canvas board's ID, adding one if there's none, without recording
    /// undo. For a drag that ends on empty canvas; the drag's `commitMove` records it.
    func canvasBoardIDLive() -> Artboard.ID {
        artboards[canvasBoardIndex()].id
    }

    /// Edits sharing a key within this window collapse into one undo step,
    /// so dragging a color picker or a slider is undone in one go.
    @ObservationIgnored private var lastCoalesceKey: String?
    /// See `LocationHint`.
    @ObservationIgnored fileprivate var locationHints: [UUID: LocationHint] = [:]

    /// Identifies the file across saves, so its layout can be remembered on this Mac.
    /// Copies of a file share it.
    @ObservationIgnored private(set) var documentID = UUID()
    /// The window's layout. Views read it when they appear and report changes with
    /// `updateViewState`; it isn't observed, so scrolling the canvas redraws nothing else.
    @ObservationIgnored private(set) var viewState = ViewState()
    /// Goes up each time a file is loaded, so the window can rebuild with its layout.
    private(set) var loadGeneration = 0
    /// Where layouts are remembered: the app's settings, or a scratch store in tests.
    @ObservationIgnored let settings: UserDefaults
    @ObservationIgnored private var rememberTask: Task<Void, Never>?
    @ObservationIgnored private var lastCoalesceTime: Date = .distantPast
    static let coalesceWindow: TimeInterval = 1.0

    init(artboards: [Artboard] = [.sample], settings: UserDefaults = .standard) {
        self.settings = settings
        let page = Page(name: Page.defaultName(1), artboards: artboards)
        pages = [page]
        currentPageID = page.id
        ensureComponentsPage()
    }

    /// A new, untitled design: one page with one empty frame, laid out like the last
    /// layout set by hand.
    static func untitled(settings: UserDefaults = .standard) -> DesignDocument {
        let document = DesignDocument(artboards: [
            Artboard(name: "Artboard 1", origin: CGPoint(x: 60, y: 80), size: CGSize(width: 800, height: 600), layers: [])
        ], settings: settings)
        document.viewState = ViewState.newFileDefault(in: settings)
        return document
    }

    /// Changes the window's layout and remembers it for this file. With `makeDefault`,
    /// for a change made by hand, the settings that changed also become new files' layout.
    func updateViewState(makeDefault: Bool, _ change: (inout ViewState) -> Void) {
        var new = viewState
        change(&new)
        guard new != viewState else { return }
        let old = viewState
        viewState = new
        if makeDefault {
            new.copyingLayoutChanges(from: old, into: .newFileDefault(in: settings))
                .saveAsNewFileDefault(in: settings)
        }
        // Scrolling changes it many times a second, so it's written once things settle.
        rememberTask?.cancel()
        rememberTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.rememberViewState()
        }
    }

    /// Writes this file's layout to the app's settings now.
    func rememberViewState() {
        viewState.remember(for: documentID, in: settings)
    }

    /// Replaces everything with a saved file's contents and clears the selection.
    func load(_ file: DesignFile) {
        guard !file.pages.isEmpty else { return }
        pages = file.pages
        ensureComponentsPage()
        images = Dictionary(uniqueKeysWithValues: (file.images ?? [:]).compactMap { key, asset in
            UUID(uuidString: key).map { ($0, asset) }
        })
        currentPageID = file.pages.contains { $0.id == file.currentPageID } ? file.currentPageID : file.pages[0].id
        savedGradients = file.gradients ?? []
        // The layout last used on this Mac, else the one saved in the file, else the default.
        // Files from before layouts were saved get an ID when they're next saved.
        documentID = file.documentID ?? UUID()
        viewState = ViewState.remembered(for: documentID, in: settings)
            ?? file.viewState
            ?? ViewState.newFileDefault(in: settings)
        loadGeneration += 1
        selection = nil
        lastCoalesceKey = nil
    }

    var selectedLayer: Layer? {
        selectedLayerID.flatMap(layer(withID:))
    }

    /// The selected frame. Nil when it's the canvas board, which has no settings of its own.
    var selectedArtboard: Artboard? {
        selectedArtboardID.flatMap(artboard(withID:)).flatMap { $0.isCanvas ? nil : $0 }
    }

    /// The artboard a layer is on, on any page.
    func artboard(containing id: Layer.ID) -> Artboard? {
        guard let (p, a, _) = locate(layer: id) else { return nil }
        return pages[p].artboards[a]
    }

    func artboard(withID id: Artboard.ID) -> Artboard? {
        locate(artboard: id).map { pages[$0.page].artboards[$0.artboard] }
    }

    func layer(withID id: Layer.ID) -> Layer? {
        locate(layer: id).map { pages[$0.page].artboards[$0.artboard].layers[$0.layer] }
    }

    /// Found through the artboard holding the item, so asking about a shape (not a group)
    /// on the current page doesn't search every other page before saying no.
    func group(withID id: LayerGroup.ID) -> LayerGroup? {
        locate(item: id).flatMap { pages[$0.page].artboards[$0.artboard].group(withID: id) }
    }

    // MARK: - Pages and artboards

    /// Shows a page on the canvas and clears the selection, which belonged to the old page.
    func showPage(_ id: Page.ID) {
        guard id != currentPageID, pages.contains(where: { $0.id == id }) else { return }
        currentPageID = id
        selection = nil
    }

    /// Adds an empty page after the others and shows it.
    @discardableResult
    func addPage(undoManager: UndoManager?) -> Page.ID {
        let page = Page(name: Self.nextName(Page.namePrefix, existing: pages.map(\.name)), artboards: [])
        changeStructure(actionName: "New Canvas", undoManager: undoManager) {
            // Before the Components canvas, which stays last.
            pages.insert(page, at: componentsPageIndex ?? pages.count)
            currentPageID = page.id
            selection = nil
        }
        return page.id
    }

    /// Adds the canvases made from a Figma file after the others, its components to the
    /// Components canvas and its images, as one undo step, and shows the first canvas.
    func addImportedPages(_ imported: [Page], components: [Artboard] = [], images newImages: [UUID: ImageAsset],
                          undoManager: UndoManager?) {
        guard !imported.isEmpty || !components.isEmpty else { return }
        images.merge(newImages) { existing, _ in existing }
        changeStructure(actionName: "Import Figma File", undoManager: undoManager) {
            for component in components { insertComponent(component) }
            pages.insert(contentsOf: imported, at: componentsPageIndex ?? pages.count)
            if let first = imported.first {
                currentPageID = first.id
            } else if let c = componentsPage {
                currentPageID = c.id
            }
            selection = nil
        }
    }

    /// Sets the current page's canvas color, or nil for the app's own grey.
    func setCanvasBackground(_ color: Color.Resolved?, undoManager: UndoManager?) {
        guard currentPage.background != color else { return }
        let p = currentPageIndex
        changeStructure(actionName: "Change Canvas Color", undoManager: undoManager) {
            pages[p].background = color
        }
    }

    func renamePage(_ id: Page.ID, to name: String, undoManager: UndoManager?) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let p = pages.firstIndex(where: { $0.id == id }), pages[p].name != name,
              !pages[p].holdsComponents else { return }
        changeStructure(actionName: "Rename Canvas", undoManager: undoManager) {
            pages[p].name = name
        }
    }

    /// Deletes a page and everything on it. The last page can't be deleted, nor can the
    /// Components canvas.
    func deletePage(_ id: Page.ID, undoManager: UndoManager?) {
        guard pages.filter({ !$0.holdsComponents }).count > 1, let p = pages.firstIndex(where: { $0.id == id }),
              !pages[p].holdsComponents else { return }
        changeStructure(actionName: "Delete Canvas", undoManager: undoManager) {
            pages.remove(at: p)
            if currentPageID == id {
                // The canvas that took its place, or the one before; not the Components canvas.
                let regular = pages.indices.filter { !pages[$0].holdsComponents }
                currentPageID = pages[regular.first { $0 >= p } ?? regular.last ?? 0].id
                selection = nil
            }
        }
    }

    /// Adds an 800×600 artboard to the current page, to the right of the others, and selects it.
    @discardableResult
    func addArtboard(undoManager: UndoManager?) -> Artboard.ID {
        let gap: CGFloat = 100
        let frames = frames
        let origin = frames.isEmpty
            ? CGPoint(x: 60, y: 80)
            : CGPoint(x: frames.map(\.canvasFrame.maxX).max()! + gap, y: frames.map(\.origin.y).min()!)
        return addArtboard(at: CGRect(origin: origin, size: CGSize(width: 800, height: 600)), undoManager: undoManager)
    }

    /// Adds an empty frame covering `rect` on the canvas, on top of the page's other frames,
    /// and selects it. Its edges are rounded to whole points, and it's at least 1×1.
    @discardableResult
    func addArtboard(at rect: CGRect, undoManager: UndoManager?) -> Artboard.ID {
        let rect = rect.standardized
        let artboard = Artboard(
            name: Self.nextName("Artboard", existing: artboards.map(\.name)),
            origin: CGPoint(x: rect.minX.rounded(), y: rect.minY.rounded()),
            size: CGSize(width: max(rect.width.rounded(), 1), height: max(rect.height.rounded(), 1)),
            layers: []
        )
        changeStructure(actionName: "New Artboard", undoManager: undoManager) {
            // Below the canvas board, so loose shapes stay on top.
            artboards.insert(artboard, at: artboards.firstIndex(where: \.isCanvas) ?? artboards.endIndex)
            selectedArtboardID = artboard.id
        }
        return artboard.id
    }

    /// Adds a new shape of `kind` on top of everything else and selects it: in the middle
    /// of the focused frame, or loose on the canvas centred on `canvasMiddle` (the middle
    /// of the view) when the canvas is focused.
    @discardableResult
    func addShape(_ kind: Layer.Kind, canvasMiddle: CGPoint, undoManager: UndoManager?) -> Layer.ID? {
        let size = kind.defaultSize
        var added: Layer.ID?
        changeStructure(actionName: "Add \(kind.title)", undoManager: undoManager) {
            let a: Int
            let middle: CGPoint
            if !isCanvasFocused, let id = focusedArtboardID, let (_, index) = locate(artboard: id) {
                a = index
                middle = CGPoint(x: artboards[a].size.width / 2, y: artboards[a].size.height / 2)
            } else {
                // The canvas board sits at the canvas's origin, so this is a canvas position.
                a = canvasBoardIndex()
                middle = canvasMiddle
            }
            let layer = Layer(
                name: Self.nextName(kind.title, existing: artboards[a].layers.map(\.name)),
                kind: kind,
                frame: CGRect(x: (middle.x - size.width / 2).rounded(), y: (middle.y - size.height / 2).rounded(),
                              width: size.width, height: size.height),
                fill: kind.defaultFill
            )
            artboards[a].layers.append(layer)
            selectedLayerID = layer.id
            added = layer.id
        }
        return added
    }

    /// How far apart images dropped together are placed, down and to the right.
    static let dropCascade: CGFloat = 20

    /// Places images dropped at `point` on the canvas. See `addImports(_:at:undoManager:)`.
    @discardableResult
    func addImages(_ imported: [ImportedImage], at point: CGPoint, undoManager: UndoManager?) -> [Layer.ID] {
        addImports(imported.map(ImportedItem.image), at: point, undoManager: undoManager)
    }

    /// Places images and SVG drawings dropped or imported at `point` on the canvas. Over a
    /// frame they go in that frame, on top, centred on the point. Over empty canvas they
    /// sit loose on the canvas, side by side from the point.
    /// Selects the last one. Returns the new layers' IDs.
    @discardableResult
    func addImports(_ imported: [ImportedItem], at point: CGPoint, undoManager: UndoManager?) -> [Layer.ID] {
        guard !imported.isEmpty else { return [] }
        var added: [Layer.ID] = []
        changeStructure(actionName: ImportedItem.actionName(for: imported), undoManager: undoManager) {
            // The topmost frame under the point.
            if let a = artboards.lastIndex(where: { !$0.isCanvas && $0.canvasFrame.contains(point) }) {
                let local = CGPoint(x: point.x - artboards[a].origin.x, y: point.y - artboards[a].origin.y)
                for (i, item) in imported.enumerated() {
                    let step = CGFloat(i) * Self.dropCascade
                    let layer = importedLayer(item, at: CGPoint(
                        x: (local.x - item.pointSize.width / 2 + step).rounded(),
                        y: (local.y - item.pointSize.height / 2 + step).rounded()
                    ))
                    artboards[a].layers.append(layer)
                    added.append(layer.id)
                }
            } else {
                let gap: CGFloat = 40
                var x = (point.x - imported[0].pointSize.width / 2).rounded()
                for item in imported {
                    // The canvas board sits at the canvas's origin, so these are canvas positions.
                    let layer = importedLayer(item, at: CGPoint(x: x, y: (point.y - item.pointSize.height / 2).rounded()))
                    let c = canvasBoardIndex()
                    artboards[c].layers.append(layer)
                    added.append(layer.id)
                    x += item.pointSize.width.rounded() + gap
                }
            }
            selectedLayerID = added.last
        }
        return added
    }

    /// Adds a shape of `kind` filling `rect`, drawn with the rectangle or oval tool, on
    /// top of everything, and selects it: on the topmost artboard under `start`, where the
    /// drag began, or loose on the canvas. Both are in canvas points; the shape is at least
    /// a point across.
    @discardableResult
    func addShape(_ kind: Layer.Kind, in rect: CGRect, startingAt start: CGPoint, undoManager: UndoManager?) -> Layer.ID? {
        let rect = rect.standardized
        var added: Layer.ID?
        changeStructure(actionName: "Add \(kind.title)", undoManager: undoManager) {
            let a = artboards.lastIndex(where: { !$0.isCanvas && $0.canvasFrame.contains(start) }) ?? canvasBoardIndex()
            // The canvas board sits at the canvas's origin, so this works for it too.
            let origin = artboards[a].origin
            let layer = Layer(
                name: Self.nextName(kind.title, existing: artboards[a].layers.map(\.name)),
                kind: kind,
                frame: CGRect(x: (rect.minX - origin.x).rounded(), y: (rect.minY - origin.y).rounded(),
                              width: max(rect.width.rounded(), 1), height: max(rect.height.rounded(), 1)),
                fill: kind.defaultFill
            )
            artboards[a].layers.append(layer)
            selectedLayerID = layer.id
            added = layer.id
        }
        return added
    }

    /// Adds a path drawn with the pen tool as a new vector layer on top of everything and
    /// selects it: on the topmost artboard under its first point, or loose on the canvas.
    /// `subpath` is in canvas points. A path of fewer than two points adds nothing.
    @discardableResult
    func addPenPath(_ subpath: VectorSubpath, undoManager: UndoManager?) -> Layer.ID? {
        guard subpath.nodes.count >= 2, let start = subpath.nodes.first?.point else { return nil }
        var added: Layer.ID?
        changeStructure(actionName: "Add Vector", undoManager: undoManager) {
            let a = artboards.lastIndex(where: { !$0.isCanvas && $0.canvasFrame.contains(start) }) ?? canvasBoardIndex()
            // The canvas board sits at the canvas's origin, so this works for it too.
            let origin = artboards[a].origin
            let local = VectorSubpath(nodes: subpath.nodes.map { $0.offset(by: CGSize(width: -origin.x, height: -origin.y)) },
                                      isClosed: subpath.isClosed)
            let (graphic, corner) = VectorGraphic.penShape(local)
            let layer = Layer(
                name: Self.nextName("Vector", existing: artboards[a].layers.map(\.name)),
                kind: .vector,
                frame: CGRect(origin: corner, size: graphic.size),
                fill: Layer.Kind.vector.defaultFill,
                vector: graphic
            )
            artboards[a].layers.append(layer)
            selectedLayerID = layer.id
            added = layer.id
        }
        return added
    }

    /// The box around `items` as they appear, turned or not, in their frame's points.
    /// Nil unless they're all on one frame.
    func selectionBounds(_ items: Set<UUID>) -> CGRect? {
        guard let (p, a) = locate(items: items) else { return nil }
        let board = pages[p].artboards[a]
        let boxes = board.normalized(items).compactMap(board.bounds(of:))
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Lines up shapes and groups. One item lines up with its frame; several line up with
    /// the box around them all, each moving as a whole. Turned shapes line up by how they look.
    func align(_ items: Set<UUID>, _ edge: AlignEdge, undoManager: UndoManager?) {
        guard let (p, a) = locate(items: items) else { return }
        let board = pages[p].artboards[a]
        let boxes = board.normalized(items).compactMap { id in board.bounds(of: id).map { (id, $0) } }
        guard let first = boxes.first?.1 else { return }
        // A loose shape has no frame to line up with.
        guard boxes.count > 1 || !board.isCanvas else { return }
        let target = boxes.count == 1
            ? CGRect(origin: .zero, size: board.size)
            : boxes.dropFirst().reduce(first) { $0.union($1.1) }
        var shifts: [UUID: CGSize] = [:]
        for (id, box) in boxes { shifts[id] = edge.shift(moving: box, to: target) }
        shiftItems(shifts, actionName: "Align", undoManager: undoManager)
    }

    /// Moves `items` together so the box around them starts at `x` and `y`; nil leaves that axis.
    func moveSelection(_ items: Set<UUID>, x: CGFloat?, y: CGFloat?, undoManager: UndoManager?) {
        guard let (p, a) = locate(items: items), let box = selectionBounds(items) else { return }
        let shift = CGSize(width: x.map { $0 - box.minX } ?? 0, height: y.map { $0 - box.minY } ?? 0)
        let board = pages[p].artboards[a]
        shiftItems(Dictionary(uniqueKeysWithValues: board.normalized(items).map { ($0, shift) }),
                   actionName: "Move", undoManager: undoManager)
    }

    /// Moves each item, every shape in a group alike, as one undo step.
    private func shiftItems(_ shifts: [UUID: CGSize], actionName: String, undoManager: UndoManager?) {
        let moving = shifts.filter { $0.value != .zero }
        guard let any = moving.keys.first, let (p, a) = locate(item: any) else { return }
        let board = pages[p].artboards[a]
        var layerShifts: [Layer.ID: CGSize] = [:]
        for (item, shift) in moving {
            for layer in board.layers(in: item) { layerShifts[layer.id] = shift }
        }
        changeStructure(actionName: actionName, undoManager: undoManager) {
            for i in pages[p].artboards[a].layers.indices {
                if let shift = layerShifts[pages[p].artboards[a].layers[i].id] {
                    pages[p].artboards[a].layers[i].frame.origin.x += shift.width
                    pages[p].artboards[a].layers[i].frame.origin.y += shift.height
                }
            }
        }
    }

    /// Turns `items` clockwise by `degrees` around the middle of the box around them.
    func rotate(_ items: Set<UUID>, by degrees: CGFloat, undoManager: UndoManager?) {
        transform(items, actionName: "Rotate", undoManager: undoManager) { layer, pivot in
            let middle = CGPoint(x: layer.frame.midX, y: layer.frame.midY).rotated(by: degrees, around: pivot)
            layer.frame.origin = CGPoint(x: middle.x - layer.frame.width / 2, y: middle.y - layer.frame.height / 2)
            layer.rotation = Layer.normalizedRotation(layer.rotation + degrees)
        }
    }

    /// Mirrors `items` left to right (or top to bottom) across the middle of the box around them.
    func flip(_ items: Set<UUID>, horizontally: Bool, undoManager: UndoManager?) {
        let name = horizontally ? "Flip Horizontal" : "Flip Vertical"
        transform(items, actionName: name, undoManager: undoManager) { layer, pivot in
            if horizontally {
                layer.frame.origin.x = 2 * pivot.x - layer.frame.maxX
                layer.flipX.toggle()
                layer.cornerRadii = layer.cornerRadii.mirrored(horizontally: true, vertically: false)
            } else {
                layer.frame.origin.y = 2 * pivot.y - layer.frame.maxY
                layer.flipY.toggle()
                layer.cornerRadii = layer.cornerRadii.mirrored(horizontally: false, vertically: true)
            }
            // A mirror turns the other way: mirroring after turning by θ is turning by -θ after mirroring.
            layer.rotation = Layer.normalizedRotation(-layer.rotation)
        }
    }

    /// Changes every shape in `items` in one undo step, given the middle of the box around them.
    private func transform(_ items: Set<UUID>, actionName: String, undoManager: UndoManager?,
                           _ change: (inout Layer, CGPoint) -> Void) {
        guard let (p, a) = locate(items: items), let box = selectionBounds(items) else { return }
        let board = pages[p].artboards[a]
        let ids = Set(board.normalized(items).flatMap { board.layers(in: $0).map(\.id) })
        let pivot = CGPoint(x: box.midX, y: box.midY)
        changeStructure(actionName: actionName, undoManager: undoManager) {
            for i in pages[p].artboards[a].layers.indices where ids.contains(pages[p].artboards[a].layers[i].id) {
                change(&pages[p].artboards[a].layers[i], pivot)
            }
        }
    }

    /// Resizes an image layer to its picture's pixel size divided by `divisor`: 1 for one
    /// point per pixel, 2 for half, 3 for a third. Its top-left corner stays put.
    func setImageSize(_ id: Layer.ID, divisor: CGFloat, undoManager: UndoManager?) {
        guard divisor > 0, let pixels = layer(withID: id)?.imageID.flatMap({ images[$0] })?.pixelSize else { return }
        updateLayer(id, actionName: "Resize Image", undoManager: undoManager) {
            $0.frame.size = CGSize(width: pixels.width / divisor, height: pixels.height / divisor)
        }
    }

    /// A new layer for an imported file, its top-left corner at `origin`.
    private func importedLayer(_ item: ImportedItem, at origin: CGPoint) -> Layer {
        switch item {
        case .image(let image):
            return imageLayer(image, at: origin)
        case .vector(let vector):
            return Layer(
                name: vector.name,
                kind: .vector,
                frame: CGRect(origin: origin, size: vector.pointSize),
                fill: Layer.Kind.vector.defaultFill,
                vector: vector.graphic
            )
        }
    }

    /// A new image layer at `origin`, its picture stored with the document.
    private func imageLayer(_ image: ImportedImage, at origin: CGPoint) -> Layer {
        let imageID = UUID()
        images[imageID] = image.asset
        return Layer(
            name: image.name,
            kind: .image,
            frame: CGRect(origin: origin, size: image.pointSize),
            fill: Layer.Kind.image.defaultFill,
            imageID: imageID
        )
    }

    /// How far a duplicate sits from its original, down and to the right.
    static let duplicateOffset = CGSize(width: 10, height: 10)

    /// Copies a layer onto the same artboard, offset by `duplicateOffset`, directly
    /// above the original in the stacking order, and selects the copy.
    @discardableResult
    func duplicateLayer(_ id: Layer.ID, undoManager: UndoManager?) -> Layer.ID? {
        duplicate([id], undoManager: undoManager).first
    }

    /// Copies shapes and groups, each directly above its original and offset by
    /// `duplicateOffset`, and selects the copies. Returns the copies' IDs.
    @discardableResult
    func duplicate(_ items: Set<UUID>, undoManager: UndoManager?) -> [UUID] {
        guard let (p, a) = locate(items: items) else { return [] }
        var artboard = pages[p].artboards[a]
        let copies = artboard.duplicate(items, offset: Self.duplicateOffset)
        guard !copies.isEmpty else { return [] }
        changeStructure(actionName: "Duplicate", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            selectedItemIDs = Set(copies)
        }
        return copies
    }

    /// Starts an ⌥-drag: puts an exact copy of a layer directly above it and selects
    /// the copy, without recording undo, so the drag can move the copy. Finish with
    /// `commitDuplicateDrag(restoring:undoManager:)`, which makes the whole thing one undo step.
    func beginDuplicateDrag(_ id: Layer.ID) -> (copy: Layer, before: StructureSnapshot)? {
        guard let (copies, before) = beginDuplicateDrag(items: [id]),
              let copy = copies.first.flatMap(layer(withID:)) else { return nil }
        return (copy, before)
    }

    /// `beginDuplicateDrag(_:)` for any number of shapes and groups.
    func beginDuplicateDrag(items: Set<UUID>) -> (copies: [UUID], before: StructureSnapshot)? {
        guard let (p, a) = locate(items: items) else { return nil }
        let before = snapshot
        let copies = pages[p].artboards[a].duplicate(items, offset: .zero)
        guard !copies.isEmpty else { return nil }
        selectedItemIDs = Set(copies)
        return (copies, before)
    }

    /// Records one undo step that removes the copy an ⌥-drag made, wherever it was dragged.
    func commitDuplicateDrag(restoring before: StructureSnapshot, undoManager: UndoManager?) {
        lastCoalesceKey = nil
        registerUndo(restoringStructure: before, actionName: "Duplicate", undoManager: undoManager)
    }

    /// Puts shapes and groups on one artboard into a new group and selects it.
    /// Returns the group's ID, or nil when the items aren't all on one artboard.
    @discardableResult
    func group(_ items: Set<UUID>, undoManager: UndoManager?) -> LayerGroup.ID? {
        guard let (p, a) = locate(items: items) else { return nil }
        var artboard = pages[p].artboards[a]
        let name = Self.nextName("Group", existing: artboard.groups.map(\.name))
        guard let id = artboard.group(items, name: name) else { return nil }
        changeStructure(actionName: "Group", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            selectedItemIDs = [id]
        }
        return id
    }

    /// Moves shapes and groups on one artboard into a new frame just big enough to hold
    /// them, where they already are on the canvas, and selects the frame. Groups come
    /// along whole and keep their drawing order; groups the items were in stay behind.
    /// The frame goes on top of the page's other frames. Returns its ID, or nil when the
    /// items aren't all on one artboard of the current page.
    @discardableResult
    func frameSelection(_ items: Set<UUID>, undoManager: UndoManager?) -> Artboard.ID? {
        guard let (p, a) = locate(items: items), p == currentPageIndex else { return nil }
        var source = pages[p].artboards[a]
        let items = source.normalized(items)
        let boxes = items.compactMap(source.bounds(of:))
        guard let first = boxes.first else { return nil }
        let box = boxes.dropFirst().reduce(first) { $0.union($1) }
            .offsetBy(dx: source.origin.x, dy: source.origin.y)
        // Whole points, out to cover every edge.
        let minX = box.minX.rounded(.down), minY = box.minY.rounded(.down)
        let size = CGSize(width: max(box.maxX.rounded(.up) - minX, 1), height: max(box.maxY.rounded(.up) - minY, 1))

        let (remaining, removed) = source.tree.removing(items)
        source.setTree(remaining)
        var frame = Artboard(name: Self.nextName("Artboard", existing: pages[p].artboards.map(\.name)),
                             origin: CGPoint(x: minX, y: minY), size: size, layers: [])
        // Layer positions are relative to their artboard's corner.
        let offset = CGSize(width: source.origin.x - minX, height: source.origin.y - minY)
        frame.setTree(removed.map { $0.moved(by: offset) })

        changeStructure(actionName: "Frame Selection", undoManager: undoManager) {
            artboards[a] = source
            // Below the canvas board, so loose shapes stay on top.
            artboards.insert(frame, at: artboards.firstIndex(where: \.isCanvas) ?? artboards.endIndex)
            selectedArtboardID = frame.id
        }
        return frame.id
    }

    /// Breaks up every group among the items, selecting what was in them
    /// along with any other items. Does nothing when no group is among them.
    func ungroup(_ items: Set<UUID>, undoManager: UndoManager?) {
        guard let (p, a) = locate(items: items) else { return }
        var artboard = pages[p].artboards[a]
        var newSelection = items
        for id in items where artboard.group(withID: id) != nil {
            newSelection.remove(id)
            newSelection.formUnion(artboard.ungroup(id))
        }
        guard newSelection != items else { return }
        changeStructure(actionName: "Ungroup", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            selectedItemIDs = newSelection
        }
    }

    /// Deletes shapes and groups, groups with everything in them, as one undo step.
    /// A group left with nothing in it goes too. Deleted items leave the selection.
    func delete(_ items: Set<UUID>, undoManager: UndoManager?) {
        guard let (p, a) = locate(items: items) else { return }
        var artboard = pages[p].artboards[a]
        let (remaining, removed) = artboard.tree.removing(artboard.normalized(items))
        guard !removed.isEmpty else { return }
        artboard.setTree(remaining)
        let actionName = items.count == 1 ? "Delete Layer" : "Delete Layers"
        changeStructure(actionName: actionName, undoManager: undoManager) {
            pages[p].artboards[a] = artboard
            selectedItemIDs = selectedItemIDs.filter(artboard.contains(item:))
        }
    }

    /// Steps the selection out one level, as Escape does: each selected shape or group
    /// becomes the group it's directly in. Items already at the top level select their
    /// frame instead, and a selected frame clears the selection.
    func selectParent() {
        switch selection {
        case .items(let ids):
            guard let (p, a) = locate(items: ids) else { selection = nil; return }
            let artboard = pages[p].artboards[a]
            if ids.allSatisfy({ artboard.parentID(of: $0) == nil }) {
                // Loose shapes have no frame to step out to.
                selection = artboard.isCanvas ? nil : .artboard(artboard.id)
            } else {
                selectedItemIDs = artboard.normalized(Set(ids.map { artboard.parentID(of: $0) ?? $0 }))
            }
        case .artboard, .multiple:
            selection = nil
        case nil:
            break
        }
    }

    /// Moves shapes and groups to a new place in the stacking order, into group `parent`
    /// (or the top level) at `index` among its children, counted bottom to top.
    /// The selection stays as it is.
    func moveItems(_ items: Set<UUID>, into parent: LayerGroup.ID?, at index: Int, undoManager: UndoManager?) {
        guard let (p, a) = locate(items: items) else { return }
        var artboard = pages[p].artboards[a]
        guard artboard.move(items, into: parent, at: index) else { return }
        changeStructure(actionName: "Reorder Layers", undoManager: undoManager) {
            pages[p].artboards[a] = artboard
        }
    }

    /// Hides or shows a shape or group. A group hides everything inside it.
    func setHidden(_ id: UUID, _ hidden: Bool, undoManager: UndoManager?) {
        changeFlag(of: id, actionName: hidden ? "Hide" : "Show", undoManager: undoManager,
                   layer: { $0.isHidden = hidden }, group: { $0.isHidden = hidden })
    }

    /// Locks or unlocks a shape or group. A group locks everything inside it.
    func setLocked(_ id: UUID, _ locked: Bool, undoManager: UndoManager?) {
        changeFlag(of: id, actionName: locked ? "Lock" : "Unlock", undoManager: undoManager,
                   layer: { $0.isLocked = locked }, group: { $0.isLocked = locked })
    }

    private func changeFlag(
        of id: UUID, actionName: String, undoManager: UndoManager?,
        layer changeLayer: (inout Layer) -> Void, group changeGroup: (inout LayerGroup) -> Void
    ) {
        guard let (p, a) = locate(item: id) else { return }
        var artboard = pages[p].artboards[a]
        if let l = artboard.layers.firstIndex(where: { $0.id == id }) {
            changeLayer(&artboard.layers[l])
        } else if let g = artboard.groups.firstIndex(where: { $0.id == id }) {
            changeGroup(&artboard.groups[g])
        }
        guard artboard != pages[p].artboards[a] else { return }
        changeStructure(actionName: actionName, undoManager: undoManager) {
            pages[p].artboards[a] = artboard
        }
    }

    func renameGroup(_ id: LayerGroup.ID, to name: String, undoManager: UndoManager?) {
        guard let (p, a) = locate(item: id),
              let g = pages[p].artboards[a].groups.firstIndex(where: { $0.id == id }),
              pages[p].artboards[a].groups[g].name != name else { return }
        changeStructure(actionName: "Rename Group", undoManager: undoManager) {
            pages[p].artboards[a].groups[g].name = name
        }
    }

    /// Moves shapes and groups to the top of another frame on the same page, keeping
    /// them where they are on the canvas, without recording undo. For a drag that ends
    /// over another frame; the drag's `commitMove` records it with the move.
    /// Returns whether they moved.
    @discardableResult
    func transferItemsLive(_ items: Set<UUID>, to targetID: Artboard.ID) -> Bool {
        guard let (p, a) = locate(items: items), let (tp, t) = locate(artboard: targetID),
              tp == p, t != a else { return false }
        var source = pages[p].artboards[a]
        var target = pages[p].artboards[t]
        let (remaining, removed) = source.tree.removing(source.normalized(items))
        guard !removed.isEmpty else { return false }
        // Positions are relative to each frame's corner.
        let shift = CGSize(width: source.origin.x - target.origin.x, height: source.origin.y - target.origin.y)
        source.setTree(remaining)
        target.setTree(target.tree + removed.map { $0.moved(by: shift) })
        pages[p].artboards[a] = source
        pages[p].artboards[t] = target
        return true
    }

    /// Moves shapes by `delta` from where they were in `originals`, without recording undo,
    /// for live feedback while a selection is dragged. Follow with `commitMove(restoring:undoManager:)`.
    func moveLayersLive(_ originals: [Layer], by delta: CGSize) {
        for original in originals {
            guard let (p, a, l) = locate(layer: original.id) else { continue }
            pages[p].artboards[a].layers[l].frame.origin = CGPoint(
                x: original.frame.minX + delta.width,
                y: original.frame.minY + delta.height
            )
        }
    }

    /// Records one undo step that puts everything back as it was in `before`, if anything moved.
    func commitMove(restoring before: StructureSnapshot, undoManager: UndoManager?) {
        guard pages != before.pages else { return }
        lastCoalesceKey = nil
        registerUndo(restoringStructure: before, actionName: "Move", undoManager: undoManager)
    }

    /// "Canvas 3" when "Canvas 1" and "Canvas 2" exist: one more than the highest number in use.
    static func nextName(_ base: String, existing: [String]) -> String {
        let numbers = existing.compactMap { name -> Int? in
            guard name.hasPrefix(base + " ") else { return nil }
            return Int(name.dropFirst(base.count + 1))
        }
        return "\(base) \((numbers.max() ?? 0) + 1)"
    }

    /// Makes a change to pages or artboards as one undo step that puts back every page,
    /// the current page and the selection exactly as they were.
    func changeStructure(actionName: String, undoManager: UndoManager?, _ change: () -> Void) {
        let before = snapshot
        change()
        lastCoalesceKey = nil
        registerUndo(restoringStructure: before, actionName: actionName, undoManager: undoManager)
    }

    /// Every page, the current page and the selection, for undoing structural changes.
    struct StructureSnapshot {
        var pages: [Page]
        var currentPageID: Page.ID
        var selection: Selection?
    }

    var snapshot: StructureSnapshot {
        StructureSnapshot(pages: pages, currentPageID: currentPageID, selection: selection)
    }

    private func restore(_ state: StructureSnapshot) {
        pages = state.pages
        currentPageID = state.currentPageID
        selection = state.selection
    }

    private func registerUndo(
        restoringStructure state: StructureSnapshot,
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.lastCoalesceKey = nil
                let current = document.snapshot
                document.restore(state)
                document.registerUndo(restoringStructure: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    // MARK: - Editing layers and artboards

    /// Changes one layer and registers the reverse change with `undoManager`.
    ///
    /// - Parameter coalesceKey: Repeated edits with the same key less than
    ///   `coalesceWindow` apart share a single undo step.
    func updateLayer(
        _ id: Layer.ID,
        actionName: String,
        undoManager: UndoManager?,
        coalesceKey: String? = nil,
        now: Date = .now,
        _ change: (inout Layer) -> Void
    ) {
        guard let (p, a, l) = locate(layer: id) else { return }
        let old = pages[p].artboards[a].layers[l]
        var new = old
        change(&new)
        guard new != old else { return }
        pages[p].artboards[a].layers[l] = new

        // The undo step registered by the run's first edit already restores
        // the layer as it was before the run started.
        if continuesRun(coalesceKey, at: now) { return }

        registerUndo(restoring: old, actionName: actionName, undoManager: undoManager)
    }

    /// Changes an artboard's own settings (name, size, background) and registers
    /// the reverse change with `undoManager`. Its layers are left alone; use
    /// `updateLayer` for those.
    ///
    /// - Parameter coalesceKey: Repeated edits with the same key less than
    ///   `coalesceWindow` apart share a single undo step.
    func updateArtboard(
        _ id: Artboard.ID,
        actionName: String,
        undoManager: UndoManager?,
        coalesceKey: String? = nil,
        now: Date = .now,
        _ change: (inout Artboard) -> Void
    ) {
        guard let (p, a) = locate(artboard: id) else { return }
        let old = pages[p].artboards[a]
        var new = old
        change(&new)
        new.layers = old.layers
        new.groups = old.groups
        guard new != old else { return }
        pages[p].artboards[a] = new

        if continuesRun(coalesceKey, at: now) { return }

        registerUndo(restoring: old, actionName: actionName, undoManager: undoManager)
    }

    /// Resizes a frame to just fit its visible contents, like Figma's Resize to Fit. The
    /// frame's edges move; its contents stay where they are on the canvas. Does nothing
    /// for a frame with nothing showing in it.
    func resizeToFit(_ id: Artboard.ID, undoManager: UndoManager?) {
        guard let (p, a) = locate(artboard: id), !pages[p].artboards[a].isCanvas,
              let fit = pages[p].artboards[a].contentBounds,
              fit != CGRect(origin: .zero, size: pages[p].artboards[a].size)
        else { return }
        changeStructure(actionName: "Resize to Fit", undoManager: undoManager) {
            pages[p].artboards[a].origin.x += fit.minX
            pages[p].artboards[a].origin.y += fit.minY
            pages[p].artboards[a].size = fit.size
            for i in pages[p].artboards[a].layers.indices {
                pages[p].artboards[a].layers[i].frame = pages[p].artboards[a].layers[i].frame.offsetBy(dx: -fit.minX, dy: -fit.minY)
            }
        }
    }

    /// Changes an artboard's own settings without recording undo, for live feedback
    /// during a drag. Follow with `commitLiveEdit(from:actionName:undoManager:)`.
    func updateArtboardLive(_ id: Artboard.ID, _ change: (inout Artboard) -> Void) {
        guard let (p, a) = locate(artboard: id) else { return }
        var new = pages[p].artboards[a]
        change(&new)
        new.layers = pages[p].artboards[a].layers
        new.groups = pages[p].artboards[a].groups
        pages[p].artboards[a] = new
    }

    /// Records one undo step that returns the artboard's own settings to `original`,
    /// covering every live edit since it was captured.
    func commitLiveEdit(from original: Artboard, actionName: String, undoManager: UndoManager?) {
        guard var current = artboard(withID: original.id) else { return }
        current.layers = original.layers
        current.groups = original.groups
        guard current != original else { return }
        lastCoalesceKey = nil
        registerUndo(restoring: original, actionName: actionName, undoManager: undoManager)
    }

    /// Moves and resizes an artboard on the canvas without recording undo, for live
    /// feedback while a corner handle is dragged. Its layers stay put on the canvas.
    /// Follow with `commitReframe(from:actionName:undoManager:)`.
    func reframeArtboardLive(_ id: Artboard.ID, to rect: CGRect) {
        guard let (p, a) = locate(artboard: id) else { return }
        pages[p].artboards[a] = pages[p].artboards[a].reframed(to: rect)
    }

    /// Records one undo step that returns the artboard, layers included, to `original`.
    func commitReframe(from original: Artboard, actionName: String, undoManager: UndoManager?) {
        guard let current = artboard(withID: original.id), current != original else { return }
        lastCoalesceKey = nil
        registerUndo(restoringWhole: original, actionName: actionName, undoManager: undoManager)
    }

    /// Whether an edit with `key` at `now` belongs to the same run as the previous
    /// edit, so it shares that edit's undo step. Also starts tracking a new run.
    private func continuesRun(_ key: String?, at now: Date) -> Bool {
        let continues = key != nil
            && key == lastCoalesceKey
            && now.timeIntervalSince(lastCoalesceTime) < Self.coalesceWindow
        lastCoalesceKey = key
        lastCoalesceTime = now
        return continues
    }

    /// Changes a layer without recording undo, for live feedback during a drag.
    /// Follow with `commitLiveEdit(from:actionName:undoManager:)` when the drag ends.
    func updateLayerLive(_ id: Layer.ID, _ change: (inout Layer) -> Void) {
        guard let (p, a, l) = locate(layer: id) else { return }
        change(&pages[p].artboards[a].layers[l])
    }

    /// Records one undo step that returns the layer to `original`,
    /// covering every live edit since it was captured.
    func commitLiveEdit(from original: Layer, actionName: String, undoManager: UndoManager?) {
        guard let current = layer(withID: original.id), current != original else { return }
        lastCoalesceKey = nil
        registerUndo(restoring: original, actionName: actionName, undoManager: undoManager)
    }

    private func registerUndo(restoring layer: Layer, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.lastCoalesceKey = nil
                guard let (p, a, l) = document.locate(layer: layer.id) else { return }
                document.reveal(page: p)
                let current = document.pages[p].artboards[a].layers[l]
                document.pages[p].artboards[a].layers[l] = layer
                document.registerUndo(restoring: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Restores an artboard's own settings; its layers stay as they are now.
    private func registerUndo(restoring artboard: Artboard, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.lastCoalesceKey = nil
                guard let (p, a) = document.locate(artboard: artboard.id) else { return }
                document.reveal(page: p)
                let current = document.pages[p].artboards[a]
                var restored = artboard
                restored.layers = current.layers
                restored.groups = current.groups
                document.pages[p].artboards[a] = restored
                document.registerUndo(restoring: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Restores an artboard completely, layers included. Only for edits that change
    /// the layers too, such as resizing from the top or left, which shifts them.
    private func registerUndo(restoringWhole artboard: Artboard, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.lastCoalesceKey = nil
                guard let (p, a) = document.locate(artboard: artboard.id) else { return }
                document.reveal(page: p)
                let current = document.pages[p].artboards[a]
                document.pages[p].artboards[a] = artboard
                document.registerUndo(restoringWhole: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Undoing a change on another page shows that page, so the change is visible.
    private func reveal(page p: Int) {
        showPage(pages[p].id)
    }

    /// Where an artboard is, on any page.
    func locate(artboard id: Artboard.ID) -> (page: Int, artboard: Int)? {
        for p in pageSearchOrder {
            if let a = pages[p].artboards.firstIndex(where: { $0.id == id }) { return (p, a) }
        }
        return nil
    }

    /// The pages' indices, the current page first. What's looked up is nearly always on
    /// the page being worked on, and the canvas looks things up many times a frame, so
    /// it shouldn't wade through every layer of the pages listed before it.
    var pageSearchOrder: [Int] {
        let current = currentPageIndex
        return [current] + pages.indices.filter { $0 != current }
    }

    /// Where a shape or group is, on any page.
    func locate(item id: UUID) -> (page: Int, artboard: Int)? {
        if let hint = checkedHint(for: id) { return (hint.page, hint.artboard) }
        for p in pageSearchOrder {
            for (a, artboard) in pages[p].artboards.enumerated() {
                if let l = artboard.layers.firstIndex(where: { $0.id == id }) {
                    locationHints[id] = LocationHint(page: p, artboard: a, index: l, isGroup: false)
                    return (p, a)
                }
                if let g = artboard.groups.firstIndex(where: { $0.id == id }) {
                    locationHints[id] = LocationHint(page: p, artboard: a, index: g, isGroup: true)
                    return (p, a)
                }
            }
        }
        return nil
    }

    /// Where a shape or group was last found. Panels and the canvas ask where the selection
    /// is many times each update, and searching thousands of layers every time adds up;
    /// a hint is checked before it's trusted, so edits that move things can't mislead it.
    struct LocationHint {
        var page: Int
        var artboard: Int
        /// In the artboard's layers, or its groups.
        var index: Int
        var isGroup: Bool
    }

    /// The hint for `id`, if it still points at it.
    private func checkedHint(for id: UUID) -> LocationHint? {
        guard let hint = locationHints[id], pages.indices.contains(hint.page),
              pages[hint.page].artboards.indices.contains(hint.artboard) else { return nil }
        let artboard = pages[hint.page].artboards[hint.artboard]
        let found = hint.isGroup
            ? artboard.groups.indices.contains(hint.index) && artboard.groups[hint.index].id == id
            : artboard.layers.indices.contains(hint.index) && artboard.layers[hint.index].id == id
        return found ? hint : nil
    }

    /// The artboard holding all of these items, or nil when there are none or they're spread out.
    func locate(items: Set<UUID>) -> (page: Int, artboard: Int)? {
        guard let first = items.first, let (p, a) = locate(item: first),
              items.allSatisfy({ pages[p].artboards[a].contains(item: $0) }) else { return nil }
        return (p, a)
    }

    /// Where a layer is, on any page.
    func locate(layer id: Layer.ID) -> (page: Int, artboard: Int, layer: Int)? {
        if let hint = checkedHint(for: id) {
            return hint.isGroup ? nil : (hint.page, hint.artboard, hint.index)
        }
        for p in pageSearchOrder {
            for (a, artboard) in pages[p].artboards.enumerated() {
                if let l = artboard.layers.firstIndex(where: { $0.id == id }) {
                    locationHints[id] = LocationHint(page: p, artboard: a, index: l, isGroup: false)
                    return (p, a, l)
                }
            }
        }
        return nil
    }
}

extension Artboard {
    static let sample = Artboard(
        name: "Desktop",
        origin: CGPoint(x: 60, y: 80),
        size: CGSize(width: 800, height: 600),
        layers: [
            Layer(name: "Background Card", kind: .rectangle,
                  frame: CGRect(x: 80, y: 80, width: 400, height: 260), fill: .blue),
            Layer(name: "Circle", kind: .ellipse,
                  frame: CGRect(x: 420, y: 260, width: 200, height: 200), fill: .orange),
        ]
    )
}

/// A request to show an item in the Layers panel. Each request is new, so asking
/// again for the same item shows it again.
struct LayerReveal: Equatable {
    let item: UUID
    let id = UUID()
}

/// A request to zoom the canvas to fit `rect`, in canvas points. Each request is new,
/// so asking for the same thing again zooms to it again.
struct CanvasZoom: Equatable {
    let rect: CGRect
    let id = UUID()
}
