import Foundation
import Testing
@testable import LayerCake

@MainActor
struct LayerCakeTests {
    @Test func sampleArtboardHasLayers() {
        let document = DesignDocument()
        #expect(document.artboards.count == 1)
        #expect(document.artboards[0].layers.count == 2)
    }

    @Test func editIsUndoableAndRedoable() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = document.artboards[0].layers[0].id

        undo.beginUndoGrouping()
        document.updateLayer(id, actionName: "Rename Layer", undoManager: undo) { $0.name = "Card" }
        undo.endUndoGrouping()
        #expect(document.layer(withID: id)?.name == "Card")
        #expect(undo.undoActionName == "Rename Layer")

        undo.undo()
        #expect(document.layer(withID: id)?.name == "Background Card")

        undo.redo()
        #expect(document.layer(withID: id)?.name == "Card")
    }

    @Test func noOpEditRegistersNothing() {
        let document = DesignDocument()
        let undo = UndoManager()
        let layer = document.artboards[0].layers[0]

        document.updateLayer(layer.id, actionName: "Rename Layer", undoManager: undo) { $0.name = layer.name }
        #expect(!undo.canUndo)
    }

    @Test func rapidEditsWithSameKeyCoalesce() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = document.artboards[0].layers[0].id
        let t0 = Date(timeIntervalSinceReferenceDate: 0)

        undo.beginUndoGrouping()
        for (i, name) in ["C", "Ca", "Car", "Card"].enumerated() {
            document.updateLayer(id, actionName: "Rename Layer", undoManager: undo,
                                 coalesceKey: "name", now: t0 + Double(i) * 0.2) { $0.name = name }
        }
        undo.endUndoGrouping()

        // An edit after the window starts a new undo step.
        undo.beginUndoGrouping()
        document.updateLayer(id, actionName: "Rename Layer", undoManager: undo,
                             coalesceKey: "name", now: t0 + 5) { $0.name = "Cards" }
        undo.endUndoGrouping()

        undo.undo()
        #expect(document.layer(withID: id)?.name == "Card")
        undo.undo()
        #expect(document.layer(withID: id)?.name == "Background Card")
        #expect(!undo.canUndo)
    }

    @Test func liveDragCommitsAsOneUndoStep() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let original = document.artboards[0].layers[1]

        for step in 1...10 {
            document.updateLayerLive(original.id) { $0.frame.origin.x = original.frame.minX + CGFloat(step) }
        }
        #expect(!undo.canUndo)

        undo.beginUndoGrouping()
        document.commitLiveEdit(from: original, actionName: "Move Layer", undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.layer(withID: original.id)?.frame.minX == original.frame.minX + 10)

        undo.undo()
        #expect(document.layer(withID: original.id) == original)
        #expect(!undo.canUndo)
    }
}

struct CanvasPanTests {
    @Test func draggingMovesContentWithThePointer() {
        let pan = CanvasPan.dragged(from: CGSize(width: 100, height: -20), by: CGSize(width: 40, height: 30))
        #expect(pan == CGSize(width: 140, height: 10))
    }

    @Test func panHasNoLimits() {
        let pan = CanvasPan.dragged(from: .zero, by: CGSize(width: -50_000, height: 80_000))
        #expect(pan == CGSize(width: -50_000, height: 80_000))
    }

    @Test func preciseScrollMovesByPoints() {
        let pan = CanvasPan.scrolled(.zero, deltaX: 3, deltaY: -7, precise: true)
        #expect(pan == CGSize(width: 3, height: -7))
    }

    @Test func lineScrollMovesByLines() {
        let pan = CanvasPan.scrolled(CGSize(width: 10, height: 10), deltaX: 0, deltaY: -2, precise: false)
        #expect(pan == CGSize(width: 10, height: 10 - 2 * CanvasPan.pointsPerLine))
    }
}
