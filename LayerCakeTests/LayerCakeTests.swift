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

struct CanvasViewportTests {
    /// Where a point on the content appears on screen.
    func screen(_ p: CGPoint, in v: CanvasViewport) -> CGPoint {
        CGPoint(x: p.x * v.zoom + v.pan.width, y: p.y * v.zoom + v.pan.height)
    }

    func isClose(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) < 0.0001 && abs(a.y - b.y) < 0.0001
    }

    @Test func draggingMovesContentWithThePointer() {
        let v = CanvasViewport().dragged(from: CGSize(width: 100, height: -20), by: CGSize(width: 40, height: 30))
        #expect(v.pan == CGSize(width: 140, height: 10))
    }

    @Test func panHasNoLimits() {
        let v = CanvasViewport().dragged(from: .zero, by: CGSize(width: -50_000, height: 80_000))
        #expect(v.pan == CGSize(width: -50_000, height: 80_000))
    }

    @Test func trackpadScrollPans() {
        let v = CanvasViewport().scrolled(CanvasScroll(deltaX: 3, deltaY: -7, precise: true, location: .zero))
        #expect(v == CanvasViewport(pan: CGSize(width: 3, height: -7), zoom: 1))
    }

    @Test func mouseWheelUpZoomsInAndDownZoomsOut() {
        let up = CanvasViewport().scrolled(CanvasScroll(deltaX: 0, deltaY: 1, precise: false, location: .zero))
        #expect(abs(up.zoom - CanvasViewport.zoomPerLine) < 0.0001)
        let down = CanvasViewport().scrolled(CanvasScroll(deltaX: 0, deltaY: -1, precise: false, location: .zero))
        #expect(down.zoom < 1)
    }

    @Test func shiftWheelPansSideways() {
        let v = CanvasViewport().scrolled(CanvasScroll(deltaX: -2, deltaY: 0, precise: false, location: .zero))
        #expect(v == CanvasViewport(pan: CGSize(width: -2 * CanvasViewport.pointsPerLine, height: 0), zoom: 1))
    }

    @Test func zoomKeepsTheContentUnderThePointerStill() {
        let start = CanvasViewport(pan: CGSize(width: 37, height: -12), zoom: 1.3)
        let pointer = CGPoint(x: 400, y: 250)
        // The content point currently under the pointer.
        let content = CGPoint(x: (pointer.x - start.pan.width) / start.zoom,
                              y: (pointer.y - start.pan.height) / start.zoom)
        for v in [start.zoomed(by: 2.5, around: pointer), start.wheelZoomed(lines: -3, around: pointer)] {
            #expect(isClose(screen(content, in: v), pointer))
        }
    }

    @Test func zoomStaysInRange() {
        let v = CanvasViewport()
        #expect(v.zoomed(by: 1_000, around: .zero).zoom == CanvasViewport.zoomRange.upperBound)
        #expect(v.zoomed(by: 0.0001, around: .zero).zoom == CanvasViewport.zoomRange.lowerBound)
    }

    @Test func oneFastWheelFlickIsCapped() {
        let v = CanvasViewport().wheelZoomed(lines: 40, around: .zero)
        #expect(abs(v.zoom - pow(CanvasViewport.zoomPerLine, CanvasViewport.maxLinesPerEvent)) < 0.0001)
    }
}

struct SnappingTests {
    /// An 800×600 artboard with a 100×100 box at (100, 100) and a 200×200 one at (500, 300).
    let box = Layer(name: "Box", kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), fill: .red)
    let other = Layer(name: "Other", kind: .rectangle, frame: CGRect(x: 500, y: 300, width: 200, height: 200), fill: .blue)
    var artboard: Artboard {
        Artboard(name: "A", size: CGSize(width: 800, height: 600), layers: [box, other])
    }

    func snap(_ frame: CGRect) -> (frame: CGRect, guides: [SnapGuide]) {
        Snapping.snap(frame, moving: box.id, in: artboard, threshold: 8)
    }

    @Test func snapsLeftAndTopEdgesToTheArtboardEdges() {
        let result = snap(CGRect(x: 5, y: -6, width: 100, height: 100))
        #expect(result.frame.origin == .zero)
        #expect(Set(result.guides) == [SnapGuide(orientation: .vertical, position: 0),
                                      SnapGuide(orientation: .horizontal, position: 0)])
    }

    @Test func snapsRightEdgeToTheArtboardEdge() {
        let result = snap(CGRect(x: 696, y: 250, width: 100, height: 100))
        #expect(result.frame.maxX == 800)
    }

    @Test func snapsCenterToTheArtboardCenter() {
        let result = snap(CGRect(x: 347, y: 247, width: 100, height: 100))
        #expect(result.frame.midX == 400)
        #expect(result.frame.midY == 300)
    }

    @Test func snapsCenterToAnotherLayersCenter() {
        // The other layer's center is (600, 400).
        let result = snap(CGRect(x: 556, y: 20, width: 100, height: 100))
        #expect(result.frame.midX == 600)
        #expect(result.guides.contains(SnapGuide(orientation: .vertical, position: 600)))
    }

    // The other layer spans x 500–700 and y 300–500. These use a 60×60 box so only one line is in range.

    @Test func snapsLeftEdgeToAnotherLayersLeftEdge() {
        let result = snap(CGRect(x: 503, y: 30, width: 60, height: 60))
        #expect(result.frame.minX == 500)
        #expect(result.guides == [SnapGuide(orientation: .vertical, position: 500)])
    }

    @Test func snapsRightEdgeAgainstAnotherLayersLeftEdge() {
        let result = snap(CGRect(x: 437, y: 330, width: 60, height: 60))
        #expect(result.frame.maxX == 500)
    }

    @Test func snapsTopEdgeAgainstAnotherLayersBottomEdge() {
        let result = snap(CGRect(x: 100, y: 505, width: 60, height: 60))
        #expect(result.frame.minY == 500)
        #expect(result.guides == [SnapGuide(orientation: .horizontal, position: 500)])
    }

    @Test func farFromAnyLineDoesNotSnap() {
        let frame = CGRect(x: 230, y: 130, width: 100, height: 100)
        let result = snap(frame)
        #expect(result.frame == frame)
        #expect(result.guides.isEmpty)
    }

    @Test func picksTheClosestLine() {
        // Left edge is 6 from 0; right edge (397) is 3 from the artboard center (400).
        let result = snap(CGRect(x: 6, y: 130, width: 391, height: 100))
        #expect(result.frame.maxX == 400)
    }

    @Test func distancesReachTheArtboardEdgesWhenNothingIsBeside() {
        let frame = CGRect(x: 100, y: 100, width: 100, height: 100)
        let lengths = Snapping.distances(from: frame, moving: box.id, in: artboard).map(\.length)
        #expect(lengths.sorted() == [100, 100, 400, 600])
    }

    @Test func distancesStopAtALayerBeside() {
        // Level with the other layer (y 300–500), to its left.
        let frame = CGRect(x: 300, y: 350, width: 100, height: 100)
        let right = Snapping.distances(from: frame, moving: box.id, in: artboard)
            .first { $0.from.x == frame.maxX }
        #expect(right?.length == 100)
    }

    @Test func sidesOutsideTheArtboardAreLeftOut() {
        let frame = CGRect(x: -20, y: 100, width: 100, height: 100)
        let distances = Snapping.distances(from: frame, moving: box.id, in: artboard)
        #expect(distances.count == 3)
    }
}

@MainActor
struct ArtboardSelectionTests {
    @Test func selectingAFrameDeselectsTheLayerAndBack() {
        let document = DesignDocument()
        let artboard = document.artboards[0]
        document.selectedLayerID = artboard.layers[0].id

        document.selectedArtboardID = artboard.id
        #expect(document.selectedLayerID == nil)
        #expect(document.selectedArtboard == artboard)

        document.selectedLayerID = artboard.layers[1].id
        #expect(document.selectedArtboardID == nil)
    }

    @Test func frameEditsAreUndoable() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = document.artboards[0].id

        undo.beginUndoGrouping()
        document.updateArtboard(id, actionName: "Resize Frame", undoManager: undo) {
            $0.size = CGSize(width: 1440, height: 900)
            $0.background = .black
        }
        undo.endUndoGrouping()
        #expect(document.artboards[0].size == CGSize(width: 1440, height: 900))
        #expect(document.artboards[0].background == .black)

        undo.undo()
        #expect(document.artboards[0].size == CGSize(width: 800, height: 600))
        #expect(document.artboards[0].background == .white)

        undo.redo()
        #expect(document.artboards[0].size == CGSize(width: 1440, height: 900))
    }

    @Test func frameEditsLeaveLayersAlone() {
        let document = DesignDocument()
        let id = document.artboards[0].id
        let layers = document.artboards[0].layers

        document.updateArtboard(id, actionName: "Clear", undoManager: nil) { $0.layers = [] }
        #expect(document.artboards[0].layers == layers)
    }

    @Test func undoingAFrameEditKeepsLaterLayerEdits() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let artboardID = document.artboards[0].id
        let layerID = document.artboards[0].layers[0].id

        // A frame edit, then a layer edit that isn't undone.
        undo.beginUndoGrouping()
        document.updateArtboard(artboardID, actionName: "Rename Frame", undoManager: undo) { $0.name = "Phone" }
        undo.endUndoGrouping()
        document.updateLayerLive(layerID) { $0.name = "Kept" }

        undo.undo()
        #expect(document.artboards[0].name == "Desktop")
        #expect(document.layer(withID: layerID)?.name == "Kept")
    }
}
