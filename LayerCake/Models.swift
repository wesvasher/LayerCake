import SwiftUI

/// A single shape on an artboard.
struct Layer: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case rectangle, ellipse
    }

    let id = UUID()
    var name: String
    var kind: Kind
    var frame: CGRect
    var fill: Color
}

/// A fixed-size canvas that holds layers, like a Figma frame or Sketch artboard.
struct Artboard: Identifiable, Hashable {
    let id = UUID()
    var name: String
    /// The top-left corner's position on the canvas.
    var origin: CGPoint = .zero
    var size: CGSize
    var background: Color = .white
    var layers: [Layer]

    /// The artboard's rectangle on the canvas.
    var canvasFrame: CGRect { CGRect(origin: origin, size: size) }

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
struct Page: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var artboards: [Artboard]
}

/// What's selected: one layer or one whole artboard.
enum Selection: Hashable {
    case layer(Layer.ID)
    case artboard(Artboard.ID)
}

/// The open design: its pages, which page is showing, and what's selected.
@MainActor
@Observable
final class DesignDocument {
    var pages: [Page]
    /// The page shown on the canvas. Change it with `showPage(_:)`, which also clears the selection.
    private(set) var currentPageID: Page.ID
    var selection: Selection?

    /// The current page's artboards.
    var artboards: [Artboard] {
        get { pages[currentPageIndex].artboards }
        set { pages[currentPageIndex].artboards = newValue }
    }

    var currentPage: Page { pages[currentPageIndex] }

    private var currentPageIndex: Int {
        pages.firstIndex { $0.id == currentPageID } ?? 0
    }

    /// The selected layer's ID, or nil when nothing or an artboard is selected.
    /// Setting it selects that layer.
    var selectedLayerID: Layer.ID? {
        get { if case .layer(let id) = selection { id } else { nil } }
        set { selection = newValue.map(Selection.layer) }
    }

    /// The selected artboard's ID, or nil when nothing or a layer is selected.
    /// Setting it selects that artboard.
    var selectedArtboardID: Artboard.ID? {
        get { if case .artboard(let id) = selection { id } else { nil } }
        set { selection = newValue.map(Selection.artboard) }
    }

    /// The artboard the sidebar's Layers column lists: the selected artboard, else the one
    /// holding the selected layer, else the current page's first artboard.
    var focusedArtboardID: Artboard.ID? {
        switch selection {
        case .artboard(let id): return id
        case .layer(let id): return locate(layer: id).map { pages[$0.page].artboards[$0.artboard].id }
        case nil: return artboards.first?.id
        }
    }

    /// Edits sharing a key within this window collapse into one undo step,
    /// so dragging a color picker or a slider is undone in one go.
    @ObservationIgnored private var lastCoalesceKey: String?
    @ObservationIgnored private var lastCoalesceTime: Date = .distantPast
    static let coalesceWindow: TimeInterval = 1.0

    init(artboards: [Artboard] = [.sample]) {
        let page = Page(name: "Page 1", artboards: artboards)
        pages = [page]
        currentPageID = page.id
    }

    var selectedLayer: Layer? {
        selectedLayerID.flatMap(layer(withID:))
    }

    var selectedArtboard: Artboard? {
        selectedArtboardID.flatMap(artboard(withID:))
    }

    func artboard(withID id: Artboard.ID) -> Artboard? {
        locate(artboard: id).map { pages[$0.page].artboards[$0.artboard] }
    }

    func layer(withID id: Layer.ID) -> Layer? {
        locate(layer: id).map { pages[$0.page].artboards[$0.artboard].layers[$0.layer] }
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
        let page = Page(name: Self.nextName("Page", existing: pages.map(\.name)), artboards: [])
        changeStructure(actionName: "New Page", undoManager: undoManager) {
            pages.append(page)
            currentPageID = page.id
            selection = nil
        }
        return page.id
    }

    func renamePage(_ id: Page.ID, to name: String, undoManager: UndoManager?) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let p = pages.firstIndex(where: { $0.id == id }), pages[p].name != name else { return }
        changeStructure(actionName: "Rename Page", undoManager: undoManager) {
            pages[p].name = name
        }
    }

    /// Deletes a page and everything on it. The last page can't be deleted.
    func deletePage(_ id: Page.ID, undoManager: UndoManager?) {
        guard pages.count > 1, let p = pages.firstIndex(where: { $0.id == id }) else { return }
        changeStructure(actionName: "Delete Page", undoManager: undoManager) {
            pages.remove(at: p)
            if currentPageID == id {
                currentPageID = pages[min(p, pages.count - 1)].id
                selection = nil
            }
        }
    }

    /// Adds an 800×600 artboard to the current page, to the right of the others, and selects it.
    @discardableResult
    func addArtboard(undoManager: UndoManager?) -> Artboard.ID {
        let gap: CGFloat = 100
        let origin = artboards.isEmpty
            ? CGPoint(x: 60, y: 80)
            : CGPoint(x: artboards.map(\.canvasFrame.maxX).max()! + gap, y: artboards.map(\.origin.y).min()!)
        let artboard = Artboard(
            name: Self.nextName("Frame", existing: artboards.map(\.name)),
            origin: origin,
            size: CGSize(width: 800, height: 600),
            layers: []
        )
        changeStructure(actionName: "New Frame", undoManager: undoManager) {
            artboards.append(artboard)
            selectedArtboardID = artboard.id
        }
        return artboard.id
    }

    /// How far a duplicate sits from its original, down and to the right.
    static let duplicateOffset = CGSize(width: 10, height: 10)

    /// Copies a layer onto the same artboard, offset by `duplicateOffset`, directly
    /// above the original in the stacking order, and selects the copy.
    @discardableResult
    func duplicateLayer(_ id: Layer.ID, undoManager: UndoManager?) -> Layer.ID? {
        guard let (p, a, l) = locate(layer: id) else { return nil }
        let original = pages[p].artboards[a].layers[l]
        let copy = Layer(
            name: original.name,
            kind: original.kind,
            frame: original.frame.offsetBy(dx: Self.duplicateOffset.width, dy: Self.duplicateOffset.height),
            fill: original.fill
        )
        changeStructure(actionName: "Duplicate", undoManager: undoManager) {
            // Later layers draw on top, so the next index is directly above the original.
            pages[p].artboards[a].layers.insert(copy, at: l + 1)
            selectedLayerID = copy.id
        }
        return copy.id
    }

    /// Starts an ⌥-drag: puts an exact copy of a layer directly above it and selects
    /// the copy, without recording undo, so the drag can move the copy. Finish with
    /// `commitDuplicateDrag(restoring:undoManager:)`, which makes the whole thing one undo step.
    func beginDuplicateDrag(_ id: Layer.ID) -> (copy: Layer, before: StructureSnapshot)? {
        guard let (p, a, l) = locate(layer: id) else { return nil }
        let before = snapshot
        let original = pages[p].artboards[a].layers[l]
        let copy = Layer(name: original.name, kind: original.kind, frame: original.frame, fill: original.fill)
        pages[p].artboards[a].layers.insert(copy, at: l + 1)
        selectedLayerID = copy.id
        return (copy, before)
    }

    /// Records one undo step that removes the copy an ⌥-drag made, wherever it was dragged.
    func commitDuplicateDrag(restoring before: StructureSnapshot, undoManager: UndoManager?) {
        lastCoalesceKey = nil
        registerUndo(restoringStructure: before, actionName: "Duplicate", undoManager: undoManager)
    }

    /// "Page 3" when "Page 1" and "Page 2" exist: one more than the highest number in use.
    static func nextName(_ base: String, existing: [String]) -> String {
        let numbers = existing.compactMap { name -> Int? in
            guard name.hasPrefix(base + " ") else { return nil }
            return Int(name.dropFirst(base.count + 1))
        }
        return "\(base) \((numbers.max() ?? 0) + 1)"
    }

    /// Makes a change to pages or artboards as one undo step that puts back every page,
    /// the current page and the selection exactly as they were.
    private func changeStructure(actionName: String, undoManager: UndoManager?, _ change: () -> Void) {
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
        guard new != old else { return }
        pages[p].artboards[a] = new

        if continuesRun(coalesceKey, at: now) { return }

        registerUndo(restoring: old, actionName: actionName, undoManager: undoManager)
    }

    /// Changes an artboard's own settings without recording undo, for live feedback
    /// during a drag. Follow with `commitLiveEdit(from:actionName:undoManager:)`.
    func updateArtboardLive(_ id: Artboard.ID, _ change: (inout Artboard) -> Void) {
        guard let (p, a) = locate(artboard: id) else { return }
        var new = pages[p].artboards[a]
        change(&new)
        new.layers = pages[p].artboards[a].layers
        pages[p].artboards[a] = new
    }

    /// Records one undo step that returns the artboard's own settings to `original`,
    /// covering every live edit since it was captured.
    func commitLiveEdit(from original: Artboard, actionName: String, undoManager: UndoManager?) {
        guard var current = artboard(withID: original.id) else { return }
        current.layers = original.layers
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
    private func locate(artboard id: Artboard.ID) -> (page: Int, artboard: Int)? {
        for (p, page) in pages.enumerated() {
            if let a = page.artboards.firstIndex(where: { $0.id == id }) { return (p, a) }
        }
        return nil
    }

    /// Where a layer is, on any page.
    private func locate(layer id: Layer.ID) -> (page: Int, artboard: Int, layer: Int)? {
        for (p, page) in pages.enumerated() {
            for (a, artboard) in page.artboards.enumerated() {
                if let l = artboard.layers.firstIndex(where: { $0.id == id }) { return (p, a, l) }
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
