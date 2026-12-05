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

/// What's selected: one layer or one whole artboard.
enum Selection: Hashable {
    case layer(Layer.ID)
    case artboard(Artboard.ID)
}

/// The open design: its artboards plus what's currently selected.
@MainActor
@Observable
final class DesignDocument {
    var artboards: [Artboard]
    var selection: Selection?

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

    /// Edits sharing a key within this window collapse into one undo step,
    /// so dragging a color picker or a slider is undone in one go.
    @ObservationIgnored private var lastCoalesceKey: String?
    @ObservationIgnored private var lastCoalesceTime: Date = .distantPast
    static let coalesceWindow: TimeInterval = 1.0

    init(artboards: [Artboard] = [.sample]) {
        self.artboards = artboards
    }

    var selectedLayer: Layer? {
        selectedLayerID.flatMap(layer(withID:))
    }

    var selectedArtboard: Artboard? {
        selectedArtboardID.flatMap(artboard(withID:))
    }

    func artboard(withID id: Artboard.ID) -> Artboard? {
        artboards.first { $0.id == id }
    }

    func layer(withID id: Layer.ID) -> Layer? {
        guard let (a, l) = indices(of: id) else { return nil }
        return artboards[a].layers[l]
    }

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
        guard let (a, l) = indices(of: id) else { return }
        let old = artboards[a].layers[l]
        var new = old
        change(&new)
        guard new != old else { return }
        artboards[a].layers[l] = new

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
        guard let a = artboards.firstIndex(where: { $0.id == id }) else { return }
        let old = artboards[a]
        var new = old
        change(&new)
        new.layers = old.layers
        guard new != old else { return }
        artboards[a] = new

        if continuesRun(coalesceKey, at: now) { return }

        registerUndo(restoring: old, actionName: actionName, undoManager: undoManager)
    }

    /// Changes an artboard's own settings without recording undo, for live feedback
    /// during a drag. Follow with `commitLiveEdit(from:actionName:undoManager:)`.
    func updateArtboardLive(_ id: Artboard.ID, _ change: (inout Artboard) -> Void) {
        guard let a = artboards.firstIndex(where: { $0.id == id }) else { return }
        var new = artboards[a]
        change(&new)
        new.layers = artboards[a].layers
        artboards[a] = new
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
        guard let a = artboards.firstIndex(where: { $0.id == id }) else { return }
        artboards[a] = artboards[a].reframed(to: rect)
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
        guard let (a, l) = indices(of: id) else { return }
        change(&artboards[a].layers[l])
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
                guard let (a, l) = document.indices(of: layer.id) else { return }
                let current = document.artboards[a].layers[l]
                document.artboards[a].layers[l] = layer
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
                guard let a = document.artboards.firstIndex(where: { $0.id == artboard.id }) else { return }
                let current = document.artboards[a]
                var restored = artboard
                restored.layers = current.layers
                document.artboards[a] = restored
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
                guard let a = document.artboards.firstIndex(where: { $0.id == artboard.id }) else { return }
                let current = document.artboards[a]
                document.artboards[a] = artboard
                document.registerUndo(restoringWhole: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    private func indices(of id: Layer.ID) -> (Int, Int)? {
        for (a, artboard) in artboards.enumerated() {
            if let l = artboard.layers.firstIndex(where: { $0.id == id }) {
                return (a, l)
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
