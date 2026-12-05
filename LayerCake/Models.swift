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
    var size: CGSize
    var layers: [Layer]
}

/// The open design: its artboards plus what's currently selected.
@MainActor
@Observable
final class DesignDocument {
    var artboards: [Artboard]
    var selectedLayerID: Layer.ID?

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

        let coalesces = coalesceKey != nil
            && coalesceKey == lastCoalesceKey
            && now.timeIntervalSince(lastCoalesceTime) < Self.coalesceWindow
        lastCoalesceKey = coalesceKey
        lastCoalesceTime = now
        // The undo step registered by the run's first edit already restores
        // the layer as it was before the run started.
        if coalesces { return }

        registerUndo(restoring: old, actionName: actionName, undoManager: undoManager)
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
        size: CGSize(width: 800, height: 600),
        layers: [
            Layer(name: "Background Card", kind: .rectangle,
                  frame: CGRect(x: 80, y: 80, width: 400, height: 260), fill: .blue),
            Layer(name: "Circle", kind: .ellipse,
                  frame: CGRect(x: 420, y: 260, width: 200, height: 200), fill: .orange),
        ]
    )
}
