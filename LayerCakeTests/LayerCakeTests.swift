import ImageIO
import UniformTypeIdentifiers
import Foundation
import SwiftUI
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

struct ResizingTests {
    let frame = CGRect(x: 100, y: 100, width: 200, height: 100)

    func resize(_ x: Int, _ y: Int, _ dx: CGFloat, _ dy: CGFloat,
                keepAspect: Bool = false, fromCenter: Bool = false) -> CGRect {
        Resizing.resize(frame, handle: ResizeHandle(x: x, y: y), by: CGSize(width: dx, height: dy),
                        keepAspect: keepAspect, fromCenter: fromCenter)
    }

    @Test func sideHandleChangesOnlyItsDimension() {
        #expect(resize(1, 0, 30, 50) == CGRect(x: 100, y: 100, width: 230, height: 100))
        #expect(resize(0, -1, 40, -20) == CGRect(x: 100, y: 80, width: 200, height: 120))
    }

    @Test func cornerHandleKeepsTheOppositeCornerStill() {
        #expect(resize(-1, -1, 20, 10) == CGRect(x: 120, y: 110, width: 180, height: 90))
    }

    @Test func sizeNeverGoesBelowOne() {
        #expect(resize(1, 0, -500, 0) == CGRect(x: 100, y: 100, width: 1, height: 100))
        #expect(resize(-1, 0, 500, 0) == CGRect(x: 299, y: 100, width: 1, height: 100))
    }

    @Test func shiftKeepsProportionsFollowingTheBiggerMove() {
        #expect(resize(1, 1, 100, 10, keepAspect: true) == CGRect(x: 100, y: 100, width: 300, height: 150))
    }

    @Test func shiftOnASideHandleScalesAboutTheOtherCenter() {
        #expect(resize(1, 0, 100, 0, keepAspect: true) == CGRect(x: 100, y: 75, width: 300, height: 150))
    }

    @Test func optionResizesFromTheCenter() {
        #expect(resize(1, 0, 10, 0, fromCenter: true) == CGRect(x: 90, y: 100, width: 220, height: 100))
    }

    @Test func handlesSitOnTheCornersAndSides() {
        #expect(ResizeHandle(x: -1, y: -1).point(on: frame) == CGPoint(x: 100, y: 100))
        #expect(ResizeHandle(x: 0, y: 1).point(on: frame) == CGPoint(x: 200, y: 200))
        #expect(ResizeHandle(x: 1, y: 0).point(on: frame) == CGPoint(x: 300, y: 150))
    }

    /// An 800×600 artboard with another layer spanning x 500–700 and y 300–500.
    let other = Layer(name: "Other", kind: .rectangle, frame: CGRect(x: 500, y: 300, width: 200, height: 200), fill: .blue)
    let moving = Layer(name: "Box", kind: .rectangle, frame: .zero, fill: .red)
    var artboard: Artboard {
        Artboard(name: "A", size: CGSize(width: 800, height: 600), layers: [moving, other])
    }

    @Test func resizedRightEdgeSnapsToAnotherLayersEdge() {
        let result = Snapping.snapResize(CGRect(x: 100, y: 100, width: 397, height: 100),
                                         handle: ResizeHandle(x: 1, y: 0), moving: moving.id,
                                         in: artboard, threshold: 8)
        #expect(result.frame == CGRect(x: 100, y: 100, width: 400, height: 100))
        #expect(result.guides == [SnapGuide(orientation: .vertical, position: 500)])
    }

    @Test func resizedLeftEdgeSnapsToTheArtboardEdgeAndKeepsTheRightEdge() {
        let result = Snapping.snapResize(CGRect(x: 5, y: 100, width: 200, height: 100),
                                         handle: ResizeHandle(x: -1, y: 0), moving: moving.id,
                                         in: artboard, threshold: 8)
        #expect(result.frame == CGRect(x: 0, y: 100, width: 205, height: 100))
    }

    @Test func edgesTheHandleDoesNotMoveNeverSnap() {
        // The top edge is 3 from the artboard's top, but a right handle only moves the right edge.
        let frame = CGRect(x: 100, y: 3, width: 150, height: 100)
        let result = Snapping.snapResize(frame, handle: ResizeHandle(x: 1, y: 0), moving: moving.id,
                                         in: artboard, threshold: 8)
        #expect(result.frame == frame)
    }
}

struct ScrubbingTests {
    @Test func rightRaisesAndLeftLowers() {
        #expect(Scrubbing.advance(100, deltaX: 12, precise: false) == 112)
        #expect(Scrubbing.advance(100, deltaX: -12, precise: false) == 88)
    }

    @Test func shiftMovesTenTimesSlowerInTenths() {
        let raw = Scrubbing.advance(100, deltaX: 3, precise: true)
        #expect(abs(raw - 100.3) < 0.0001)
        #expect(Scrubbing.value(fromRaw: raw, minimum: nil, precise: true) == 100.3)
        // Without ⇧ the same value shows as a whole point.
        #expect(Scrubbing.value(fromRaw: raw, minimum: nil) == 100)
    }

    @Test func slowMovementsAddUpInsteadOfRoundingAway() {
        var raw: CGFloat = 50
        for _ in 0..<4 { raw = Scrubbing.advance(raw, deltaX: 0.3, precise: false) }
        #expect(Scrubbing.value(fromRaw: raw, minimum: nil) == 51)
    }

    @Test func valueStaysAtOrAboveTheMinimum() {
        #expect(Scrubbing.value(fromRaw: -40, minimum: 1) == 1)
        #expect(Scrubbing.value(fromRaw: -40, minimum: nil) == -40)
    }
}

@MainActor
struct ArtboardLiveEditTests {
    @Test func liveFrameEditsCommitAsOneUndoStep() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let original = document.artboards[0]

        for width in stride(from: 810, through: 900, by: 10) {
            document.updateArtboardLive(original.id) { $0.size.width = CGFloat(width) }
        }
        #expect(!undo.canUndo)

        undo.beginUndoGrouping()
        document.commitLiveEdit(from: original, actionName: "Resize Frame", undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.artboards[0].size.width == 900)

        undo.undo()
        #expect(document.artboards[0] == original)
        #expect(!undo.canUndo)
    }

    @Test func liveFrameEditsLeaveLayersAlone() {
        let document = DesignDocument()
        let id = document.artboards[0].id
        let layers = document.artboards[0].layers
        document.updateArtboardLive(id) { $0.layers = [] }
        #expect(document.artboards[0].layers == layers)
    }
}

@MainActor
struct FrameResizeTests {
    @Test func reframingFromTheTopLeftKeepsShapesStillOnTheCanvas() {
        let artboard = Artboard.sample
        let layer = artboard.layers[0]
        let canvasBefore = CGPoint(x: artboard.origin.x + layer.frame.minX, y: artboard.origin.y + layer.frame.minY)

        // Drag the top-left corner 30 right and 20 down.
        let rect = Resizing.resize(artboard.canvasFrame, handle: ResizeHandle(x: -1, y: -1), by: CGSize(width: 30, height: 20))
        let result = artboard.reframed(to: rect)

        #expect(result.origin == CGPoint(x: artboard.origin.x + 30, y: artboard.origin.y + 20))
        #expect(result.size == CGSize(width: 770, height: 580))
        let moved = result.layers[0]
        #expect(CGPoint(x: result.origin.x + moved.frame.minX, y: result.origin.y + moved.frame.minY) == canvasBefore)
        #expect(moved.frame.size == layer.frame.size)
    }

    @Test func reframingFromTheBottomRightLeavesShapesAlone() {
        let artboard = Artboard.sample
        let rect = Resizing.resize(artboard.canvasFrame, handle: ResizeHandle(x: 1, y: 1), by: CGSize(width: 100, height: 50))
        let result = artboard.reframed(to: rect)
        #expect(result.origin == artboard.origin)
        #expect(result.size == CGSize(width: 900, height: 650))
        #expect(result.layers == artboard.layers)
    }

    @Test func frameResizeUndoesInOneStepIncludingShapes() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let original = document.artboards[0]

        for step in 1...5 {
            let rect = Resizing.resize(original.canvasFrame, handle: ResizeHandle(x: -1, y: -1),
                                       by: CGSize(width: CGFloat(step * 10), height: 0))
            document.reframeArtboardLive(original.id, to: rect)
        }
        #expect(!undo.canUndo)

        undo.beginUndoGrouping()
        document.commitReframe(from: original, actionName: "Resize Frame", undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.artboards[0].size.width == 750)

        undo.undo()
        #expect(document.artboards[0] == original)
        undo.redo()
        #expect(document.artboards[0].size.width == 750)
        #expect(document.artboards[0].layers[0].frame.minX == original.layers[0].frame.minX - 50)
    }
}

@MainActor
struct FrameMoveTests {
    @Test func movingAFrameKeepsItsShapesInsideItAndUndoesInOneStep() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let original = document.artboards[0]

        for step in 1...4 {
            document.updateArtboardLive(original.id) {
                $0.origin = CGPoint(x: original.origin.x + CGFloat(step * 25), y: original.origin.y - 40)
            }
        }
        #expect(document.artboards[0].origin == CGPoint(x: original.origin.x + 100, y: original.origin.y - 40))
        // Shape positions are relative to the frame, so they're unchanged and move with it.
        #expect(document.artboards[0].layers == original.layers)

        undo.beginUndoGrouping()
        document.commitLiveEdit(from: original, actionName: "Move Frame", undoManager: undo)
        undo.endUndoGrouping()
        undo.undo()
        #expect(document.artboards[0] == original)
        #expect(!undo.canUndo)
    }
}

@MainActor
struct PageTests {
    func makeUndo() -> UndoManager {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return undo
    }

    /// Runs `body` as one undo group, as a user action would be.
    func step(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    @Test func newDocumentHasOnePage() {
        let document = DesignDocument()
        #expect(document.pages.map(\.name) == ["Canvas 1", "Components"])
        #expect(document.componentsPage?.holdsComponents == true)
        #expect(document.currentPage.artboards == document.artboards)
    }

    @Test func addingAPageShowsItEmptyAndClearsTheSelection() {
        let document = DesignDocument()
        let undo = makeUndo()
        let firstPage = document.currentPageID
        document.selectedLayerID = document.artboards[0].layers[0].id

        step(undo) { document.addPage(undoManager: undo) }
        #expect(document.pages.map(\.name) == ["Canvas 1", "Canvas 2", "Components"])
        #expect(document.currentPageID != firstPage)
        #expect(document.artboards.isEmpty)
        #expect(document.selection == nil)

        undo.undo()
        #expect(document.pages.count == 2)
        #expect(document.currentPageID == firstPage)
        #expect(document.selectedLayerID == document.artboards[0].layers[0].id)
    }

    @Test func eachPageKeepsItsOwnFrames() {
        let document = DesignDocument()
        let firstPage = document.currentPageID
        let secondPage = document.addPage(undoManager: nil)
        document.addArtboard(undoManager: nil)
        #expect(document.artboards.map(\.name) == ["Artboard 1"])

        document.showPage(firstPage)
        #expect(document.artboards.map(\.name) == ["Desktop"])
        document.showPage(secondPage)
        #expect(document.artboards.map(\.name) == ["Artboard 1"])
    }

    @Test func renamingTrimsAndIgnoresBlankNames() {
        let document = DesignDocument()
        let id = document.currentPageID
        document.renamePage(id, to: "  Home  ", undoManager: nil)
        #expect(document.currentPage.name == "Home")
        document.renamePage(id, to: "   ", undoManager: nil)
        #expect(document.currentPage.name == "Home")
    }

    @Test func deletingAPageShowsANeighbourAndUndoBringsItBack() {
        let document = DesignDocument()
        let undo = makeUndo()
        let first = document.currentPageID
        let second = document.addPage(undoManager: nil)

        let components = document.componentsPage!.id
        step(undo) { document.deletePage(second, undoManager: undo) }
        #expect(document.pages.map(\.id) == [first, components])
        #expect(document.currentPageID == first)

        undo.undo()
        #expect(document.pages.map(\.id) == [first, second, components])
        #expect(document.currentPageID == second)
    }

    @Test func theLastPageCannotBeDeleted() {
        let document = DesignDocument()
        document.deletePage(document.currentPageID, undoManager: nil)
        #expect(document.pages.count == 2)
    }

    @Test func theComponentsCanvasCannotBeDeletedOrRenamed() {
        let document = DesignDocument()
        document.addPage(undoManager: nil)
        let components = document.componentsPage!.id
        document.deletePage(components, undoManager: nil)
        document.renamePage(components, to: "Stuff", undoManager: nil)
        #expect(document.componentsPage?.name == "Components")
        #expect(document.pages.count == 3)
    }

    @Test func newFramesGoToTheRightOfTheOthersAndAreSelected() {
        let document = DesignDocument()
        let existing = document.artboards[0]
        let id = document.addArtboard(undoManager: nil)
        let added = document.artboard(withID: id)!
        #expect(added.name == "Artboard 1")
        #expect(added.origin == CGPoint(x: existing.canvasFrame.maxX + 100, y: existing.origin.y))
        #expect(document.selectedArtboardID == id)
        #expect(document.addArtboard(undoManager: nil) != id)
        #expect(document.artboards.last?.name == "Artboard 2")
    }

    @Test func nextNameCountsPastTheHighestNumber() {
        #expect(DesignDocument.nextName("Page", existing: []) == "Page 1")
        #expect(DesignDocument.nextName("Page", existing: ["Page 1", "Page 4", "Home"]) == "Page 5")
    }

    @Test func undoingAnEditOnAnotherPageShowsThatPage() {
        let document = DesignDocument()
        let undo = makeUndo()
        let first = document.currentPageID
        let layerID = document.artboards[0].layers[0].id

        step(undo) {
            document.updateLayer(layerID, actionName: "Rename Layer", undoManager: undo) { $0.name = "Card" }
        }
        document.addPage(undoManager: nil)
        #expect(document.currentPageID != first)

        undo.undo()
        #expect(document.currentPageID == first)
        #expect(document.layer(withID: layerID)?.name == "Background Card")
    }

    @Test func layersColumnFollowsTheSelection() {
        let document = DesignDocument()
        let first = document.artboards[0]
        let second = document.addArtboard(undoManager: nil)

        // Nothing selected: the canvas, which has nothing loose on it yet.
        document.selection = nil
        #expect(document.focusedArtboardID == nil && document.isCanvasFocused)
        document.selectedArtboardID = second
        #expect(document.focusedArtboardID == second)
        document.selectedLayerID = first.layers[1].id
        #expect(document.focusedArtboardID == first.id)
    }
}

@MainActor
struct DuplicateTests {
    @Test func duplicateIsOffsetAboveTheOriginalAndSelected() throws {
        let document = DesignDocument()
        let original = document.artboards[0].layers[0]

        let id = try #require(document.duplicateLayer(original.id, undoManager: nil))
        let layers = document.artboards[0].layers
        #expect(layers.count == 3)
        // Directly after the original in the array, so drawn directly above it.
        #expect(layers.firstIndex { $0.id == id } == 1)
        let copy = layers[1]
        #expect(copy.id != original.id)
        #expect(copy.name == original.name)
        #expect(copy.kind == original.kind)
        #expect(copy.fill == original.fill)
        #expect(copy.frame == original.frame.offsetBy(dx: 10, dy: 10))
        #expect(document.selectedLayerID == id)
    }

    @Test func duplicateUndoesInOneStep() {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let before = document.artboards[0].layers
        let original = before[1]
        document.selectedLayerID = original.id

        undo.beginUndoGrouping()
        document.duplicateLayer(original.id, undoManager: undo)
        undo.endUndoGrouping()
        #expect(undo.undoActionName == "Duplicate")

        undo.undo()
        #expect(document.artboards[0].layers == before)
        #expect(document.selectedLayerID == original.id)
    }
}

@MainActor
struct DuplicateDragTests {
    @Test func optionDragCopyStartsOnTheOriginalDirectlyAboveIt() throws {
        let document = DesignDocument()
        let original = document.artboards[0].layers[0]

        let (copy, _) = try #require(document.beginDuplicateDrag(original.id))
        let layers = document.artboards[0].layers
        #expect(layers.map(\.id) == [original.id, copy.id, layers[2].id])
        #expect(copy.frame == original.frame)
        #expect(document.selectedLayerID == copy.id)
    }

    @Test func movingTheCopyLeavesTheOriginalAndUndoesInOneStep() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let before = document.artboards[0].layers
        let original = before[1]
        document.selectedLayerID = original.id

        undo.beginUndoGrouping()
        let (copy, snapshot) = try #require(document.beginDuplicateDrag(original.id))
        for step in 1...5 {
            document.updateLayerLive(copy.id) { $0.frame.origin.x = original.frame.minX + CGFloat(step * 20) }
        }
        document.commitDuplicateDrag(restoring: snapshot, undoManager: undo)
        undo.endUndoGrouping()

        #expect(document.layer(withID: original.id) == original)
        #expect(document.layer(withID: copy.id)?.frame.minX == original.frame.minX + 100)
        #expect(undo.undoActionName == "Duplicate")

        undo.undo()
        #expect(document.artboards[0].layers == before)
        #expect(document.selectedLayerID == original.id)
        #expect(!undo.canUndo)
    }
}

@MainActor
struct GroupTests {
    /// Background Card, Circle, and a third shape on top.
    private func makeDocument() -> (DesignDocument, [Layer.ID]) {
        var artboard = Artboard.sample
        artboard.layers.append(Layer(name: "Star", kind: .rectangle,
                                     frame: CGRect(x: 600, y: 40, width: 50, height: 50), fill: .yellow))
        let document = DesignDocument(artboards: [artboard])
        return (document, artboard.layers.map(\.id))
    }

    @Test func groupingSelectsTheNewGroupAndKeepsTheDrawingOrder() throws {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        let group = try #require(document.group([ids[0], ids[1]], undoManager: undo))
        let artboard = document.artboards[0]

        #expect(document.selectedGroupID == group)
        #expect(artboard.groups.map(\.name) == ["Group 1"])
        #expect(artboard.layers.map(\.id) == ids)
        #expect(artboard.layers.map(\.groupID) == [group, group, nil])
        #expect(artboard.tree.map(\.id) == [group, ids[2]])
        #expect(artboard.bounds(of: group) == CGRect(x: 80, y: 80, width: 540, height: 380))
    }

    @Test func groupingMembersThatArentNeighboursGathersThemUnderTheTopOne() throws {
        let (document, ids) = makeDocument()
        let group = try #require(document.group([ids[0], ids[2]], undoManager: nil))
        let artboard = document.artboards[0]

        // The Circle stays below; the group takes the Star's place on top.
        #expect(artboard.layers.map(\.id) == [ids[1], ids[0], ids[2]])
        #expect(artboard.tree.map(\.id) == [ids[1], group])
        #expect(artboard.tree[1].members.map(\.id) == [ids[0], ids[2]])
    }

    @Test func groupsNestAndUngroupInPlace() throws {
        let (document, ids) = makeDocument()
        let inner = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        let outer = try #require(document.group([inner, ids[2]], undoManager: nil))
        #expect(document.artboards[0].ancestors(of: ids[0]) == [inner, outer])
        #expect(document.artboards[0].outermostItem(containing: ids[0]) == outer)

        document.ungroup([outer], undoManager: nil)
        #expect(document.selectedItemIDs == [inner, ids[2]])
        #expect(document.artboards[0].groups.map(\.id) == [inner])
        #expect(document.artboards[0].tree.map(\.id) == [inner, ids[2]])
    }

    @Test func groupingAndUngroupingUndo() throws {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        document.selectedItemIDs = [ids[0], ids[1]]
        let before = document.artboards[0]

        let group = try #require(document.group([ids[0], ids[1]], undoManager: undo))
        undo.undo()
        #expect(document.artboards[0] == before)
        #expect(document.selectedItemIDs == [ids[0], ids[1]])

        undo.redo()
        #expect(document.selectedGroupID == group)
        let grouped = document.artboards[0]
        document.ungroup([group], undoManager: undo)
        #expect(document.artboards[0].groups.isEmpty)
        undo.undo()
        #expect(document.artboards[0] == grouped)
    }

    @Test func framingTheSelectionMovesItIntoANewFrameWhereItWas() throws {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        let source = document.artboards[0]
        let group = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        let grouped = document.artboards

        let id = try #require(document.frameSelection([group, ids[2]], undoManager: undo))
        let frame = try #require(document.artboard(withID: id))
        #expect(document.selectedArtboardID == id)
        #expect(undo.undoActionName == "Frame Selection")
        // Card, Circle and Star span 80,40 to 650,460 in a frame at 60,80.
        #expect(frame.canvasFrame == CGRect(x: 140, y: 120, width: 570, height: 420))
        #expect(frame.tree.map(\.id) == [group, ids[2]])
        #expect(frame.layers.map(\.id) == ids)
        // Same place on the canvas.
        for layer in frame.layers {
            let original = try #require(source.layers.first { $0.id == layer.id })
            #expect(layer.frame.offsetBy(dx: frame.origin.x, dy: frame.origin.y)
                == original.frame.offsetBy(dx: source.origin.x, dy: source.origin.y))
        }
        #expect(document.artboard(withID: source.id)?.layers.isEmpty == true)
        #expect(document.artboard(withID: source.id)?.groups.isEmpty == true)

        undo.undo()
        #expect(document.artboards == grouped)
    }

    @Test func framingPartOfAGroupLeavesTheRestInIt() throws {
        let (document, ids) = makeDocument()
        let group = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        let id = try #require(document.frameSelection([ids[1]], undoManager: nil))
        #expect(document.artboard(withID: id)?.layers.map(\.id) == [ids[1]])
        #expect(document.artboard(withID: id)?.groups.isEmpty == true)
        #expect(document.artboards[0].tree.map(\.id) == [group, ids[2]])
        #expect(document.artboards[0].layers.map(\.id) == [ids[0], ids[2]])
    }

    @Test func framingLooseShapesTakesThemOffTheCanvas() throws {
        let document = DesignDocument(artboards: [])
        let shape = try #require(document.addShape(.rectangle, canvasMiddle: CGPoint(x: 500, y: 500), undoManager: nil))
        let box = try #require(document.layer(withID: shape)).frame

        let id = try #require(document.frameSelection([shape], undoManager: nil))
        #expect(document.artboard(withID: id)?.canvasFrame == box)
        #expect(document.artboard(withID: id)?.layers.first?.frame.origin == .zero)
        #expect(document.canvasBoard?.layers.isEmpty == true)
    }

    @Test func duplicatingAGroupCopiesItsMembersAboveIt() throws {
        let (document, ids) = makeDocument()
        let group = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        let copies = document.duplicate([group], undoManager: nil)
        let artboard = document.artboards[0]

        let copy = try #require(copies.first)
        #expect(copy != group)
        #expect(artboard.groups.count == 2)
        #expect(artboard.tree.map(\.id) == [group, copy, ids[2]])
        #expect(artboard.bounds(of: copy) == artboard.bounds(of: group)?.offsetBy(dx: 10, dy: 10))
        #expect(document.selectedItemIDs == [copy])
    }

    @Test func movingSeveralShapesIsOneUndoStep() {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        let before = document.snapshot
        let originals = document.artboards[0].layers.filter { $0.id != ids[2] }

        document.moveLayersLive(originals, by: CGSize(width: 5, height: 7))
        document.moveLayersLive(originals, by: CGSize(width: 20, height: 30))
        document.commitMove(restoring: before, undoManager: undo)
        #expect(document.layer(withID: ids[0])?.frame.origin == CGPoint(x: 100, y: 110))
        #expect(document.layer(withID: ids[1])?.frame.origin == CGPoint(x: 440, y: 290))

        undo.undo()
        #expect(document.artboards[0].layers.map(\.frame) == originals.map(\.frame) + [document.artboards[0].layers[2].frame])
    }

    @Test func itemsOnDifferentFramesDontGroup() {
        let (document, ids) = makeDocument()
        document.addArtboard(undoManager: nil)
        let other = Layer(name: "Elsewhere", kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        document.artboards[1].layers.append(other)
        #expect(document.group([ids[0], other.id], undoManager: nil) == nil)
        #expect(document.artboards[0].groups.isEmpty)
    }
}

@MainActor
struct ReorderTests {
    /// Background Card, Circle and Star, bottom to top.
    private func makeDocument() -> (DesignDocument, [Layer.ID]) {
        var artboard = Artboard.sample
        artboard.layers.append(Layer(name: "Star", kind: .rectangle,
                                     frame: CGRect(x: 600, y: 40, width: 50, height: 50), fill: .yellow))
        return (DesignDocument(artboards: [artboard]), artboard.layers.map(\.id))
    }

    @Test func movingAShapeToTheTopAndBackIsUndoable() {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        document.moveItems([ids[0]], into: nil, at: 3, undoManager: undo)
        #expect(document.artboards[0].layers.map(\.id) == [ids[1], ids[2], ids[0]])

        document.moveItems([ids[0]], into: nil, at: 1, undoManager: undo)
        #expect(document.artboards[0].layers.map(\.id) == [ids[1], ids[0], ids[2]])

        undo.undo()
        undo.undo()
        #expect(document.artboards[0].layers.map(\.id) == ids)
    }

    @Test func droppingWhereItAlreadyIsChangesNothing() {
        let (document, ids) = makeDocument()
        let undo = UndoManager()
        document.moveItems([ids[1]], into: nil, at: 2, undoManager: undo)
        document.moveItems([ids[1]], into: nil, at: 1, undoManager: undo)
        #expect(document.artboards[0].layers.map(\.id) == ids)
        #expect(!undo.canUndo)
    }

    @Test func shapesMoveIntoAndOutOfGroups() throws {
        let (document, ids) = makeDocument()
        let group = try #require(document.group([ids[0], ids[1]], undoManager: nil))

        // Star into the group, between Background Card and Circle.
        document.moveItems([ids[2]], into: group, at: 1, undoManager: nil)
        var artboard = document.artboards[0]
        #expect(artboard.layers.map(\.id) == [ids[0], ids[2], ids[1]])
        #expect(artboard.layers.allSatisfy { $0.groupID == group })

        // Circle out to the top level, below the group.
        document.moveItems([ids[1]], into: nil, at: 0, undoManager: nil)
        artboard = document.artboards[0]
        #expect(artboard.tree.map(\.id) == [ids[1], group])
        #expect(artboard.layer(ids[1])?.groupID == nil)
    }

    @Test func aGroupCantMoveIntoItself() throws {
        let (document, ids) = makeDocument()
        let inner = try #require(document.group([ids[0]], undoManager: nil))
        let outer = try #require(document.group([inner, ids[1]], undoManager: nil))
        let before = document.artboards[0]
        document.moveItems([outer], into: inner, at: 0, undoManager: nil)
        #expect(document.artboards[0] == before)
    }

    @Test func emptiedGroupsDisappear() throws {
        let (document, ids) = makeDocument()
        let group = try #require(document.group([ids[0]], undoManager: nil))
        document.moveItems([ids[0]], into: nil, at: 3, undoManager: nil)
        #expect(document.artboards[0].group(withID: group) == nil)
        #expect(document.artboards[0].layers.map(\.id) == [ids[1], ids[2], ids[0]])
    }
}

private extension Artboard {
    func layer(_ id: Layer.ID) -> Layer? { layers.first { $0.id == id } }
}

@MainActor
struct SelectParentTests {
    @Test func escapeStepsOutOneGroupAtATimeThenToTheFrameThenNothing() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let inner = try #require(document.group([ids[0]], undoManager: nil))
        let outer = try #require(document.group([inner, ids[1]], undoManager: nil))

        document.selectedLayerID = ids[0]
        document.selectParent()
        #expect(document.selectedItemIDs == [inner])
        document.selectParent()
        #expect(document.selectedItemIDs == [outer])
        document.selectParent()
        #expect(document.selectedArtboardID == document.artboards[0].id)
        document.selectParent()
        #expect(document.selection == nil)
    }

    @Test func shapesInTheSameGroupStepOutToThatOneGroup() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        document.selectedItemIDs = [ids[0], ids[1]]
        document.selectParent()
        #expect(document.selectedItemIDs == [group])
    }
}

@MainActor
struct GroupIntoGroupTests {
    @Test func aGroupDroppedOnAnotherGoesInsideOnTop() throws {
        var artboard = Artboard.sample
        artboard.layers.append(Layer(name: "Star", kind: .rectangle,
                                     frame: CGRect(x: 600, y: 40, width: 50, height: 50), fill: .yellow))
        let document = DesignDocument(artboards: [artboard])
        let ids = artboard.layers.map(\.id)
        let first = try #require(document.group([ids[0]], undoManager: nil))
        let second = try #require(document.group([ids[1], ids[2]], undoManager: nil))
        let undo = UndoManager()

        // What the Layers panel does when the second folder is dropped on the first.
        document.moveItems([second], into: first, at: 1, undoManager: undo)
        let result = document.artboards[0]
        #expect(result.tree.map(\.id) == [first])
        #expect(result.tree[0].members.map(\.id) == [ids[0], second])
        #expect(result.ancestors(of: ids[2]) == [second, first])

        undo.undo()
        #expect(document.artboards[0].tree.map(\.id) == [first, second])
    }
}

@MainActor
struct DesignFileTests {
    @Test func aSavedDesignLoadsBackTheSame() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0]], undoManager: nil))
        document.addPage(undoManager: nil)
        document.addArtboard(undoManager: nil)

        let data = try document.file.encoded()
        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: data))

        #expect(loaded.pages.map(\.id) == document.pages.map(\.id))
        #expect(loaded.currentPage.id == document.currentPage.id)
        let original = document.pages[0].artboards[0]
        let restored = loaded.pages[0].artboards[0]
        #expect(restored.layers.map(\.frame) == original.layers.map(\.frame))
        #expect(restored.layers.map(\.groupID) == original.layers.map(\.groupID))
        #expect(restored.group(withID: group)?.name == "Group 1")
        #expect(loaded.selection == nil)
        // Saving the loaded copy gives the same file.
        #expect(try DesignFile.decoded(from: loaded.file.encoded()) == DesignFile.decoded(from: data))
    }

    @Test func colorsSurviveSaving() throws {
        let document = DesignDocument()
        let id = document.artboards[0].layers[0].id
        document.updateLayer(id, actionName: "Fill", undoManager: nil) {
            $0.fill = Color(red: 0.2, green: 0.4, blue: 0.6)
        }
        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        let resolved = try #require(loaded.layer(withID: id)).fill.resolve(in: EnvironmentValues())
        #expect(abs(resolved.red - 0.2) < 0.01)
        #expect(abs(resolved.green - 0.4) < 0.01)
        #expect(abs(resolved.blue - 0.6) < 0.01)
    }

    @Test func filesFromANewerVersionAreRefused() throws {
        var file = DesignDocument().file
        file.version = DesignFile.currentVersion + 1
        #expect(throws: DesignFileError.self) { try DesignFile.decoded(from: file.encoded()) }
    }

    @Test func anUntitledDesignHasOneEmptyFrame() {
        let document = DesignDocument.untitled()
        #expect(document.pages.count == 2)
        #expect(document.artboards.map(\.name) == ["Artboard 1"])
        #expect(document.artboards[0].layers.isEmpty)
    }
}

@MainActor
struct HideAndLockTests {
    @Test func hidingAGroupHidesWhatsInsideAndUndoes() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0]], undoManager: nil))
        let undo = UndoManager()

        document.setHidden(group, true, undoManager: undo)
        #expect(document.artboards[0].isHidden(ids[0]))
        #expect(!document.artboards[0].layerOrGroupHidden(ids[0]))
        #expect(!document.artboards[0].isHidden(ids[1]))
        undo.undo()
        #expect(!document.artboards[0].isHidden(ids[0]))
    }

    @Test func lockingAShapeLocksOnlyThatShape() {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        document.setLocked(ids[1], true, undoManager: nil)
        #expect(document.artboards[0].isLocked(ids[1]))
        #expect(!document.artboards[0].isLocked(ids[0]))
    }

    @Test func hiddenShapesArentSnappedTo() {
        var artboard = Artboard.sample
        artboard.layers[1].isHidden = true
        let moving = artboard.layers[0]
        // 3 points from the hidden circle's left edge (420), far from anything else.
        let frame = CGRect(x: 423 - moving.frame.width, y: 500, width: moving.frame.width, height: 50)
        let snapped = Snapping.snap(frame, moving: moving.id, in: artboard, threshold: 8)
        #expect(snapped.frame == frame)
    }

    @Test func hiddenAndLockedAreSaved() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0]], undoManager: nil))
        document.setHidden(group, true, undoManager: nil)
        document.setLocked(ids[1], true, undoManager: nil)
        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        #expect(loaded.artboards[0].layerOrGroupHidden(group))
        #expect(loaded.artboards[0].layerOrGroupLocked(ids[1]))
    }

    @Test func layerRowsListOpenGroupsTopmostFirst() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0]], undoManager: nil))
        let tree = document.artboards[0].tree
        #expect(LayerRowItem.rows(for: tree, expanded: []).map(\.id) == [ids[1], group])
        let open = LayerRowItem.rows(for: tree, expanded: [group])
        #expect(open.map(\.id) == [ids[1], group, ids[0]])
        #expect(open.map(\.depth) == [0, 0, 1])
        #expect(open[0].index == 1)
        #expect(open[2].parent == group)
    }
}

@MainActor
struct AddShapeTests {
    @Test func newShapesGoInTheMiddleOfTheFrameOnTop() throws {
        let document = DesignDocument.untitled()
        let undo = UndoManager()
        let id = try #require(document.addShapeInFrame(.rectangle, undoManager: undo))
        let artboard = document.artboards[0]
        #expect(artboard.layers.last?.id == id)
        #expect(artboard.layers.last?.name == "Rectangle 1")
        #expect(artboard.layers.last?.frame == CGRect(x: 350, y: 250, width: 100, height: 100))
        #expect(document.selectedLayerID == id)

        document.addShapeInFrame(.rectangle, undoManager: undo)
        #expect(document.artboards[0].layers.last?.name == "Rectangle 2")
        undo.undo()
        undo.undo()
        #expect(document.artboards[0].layers.isEmpty)
    }

    @Test func linesAndArrowsAreThinAndWide() throws {
        let document = DesignDocument.untitled()
        let line = try #require(document.addShapeInFrame(.line, undoManager: nil))
        let arrow = try #require(document.addShapeInFrame(.arrow, undoManager: nil))
        #expect(document.layer(withID: line)?.frame.size == CGSize(width: 200, height: 2))
        #expect(document.layer(withID: arrow)?.frame.size == CGSize(width: 200, height: 16))
        #expect(document.layer(withID: arrow)?.name == "Arrow 1")
    }

    @Test func withNothingSelectedShapesGoLooseInTheMiddleOfTheView() throws {
        let document = DesignDocument.untitled()
        #expect(document.isCanvasFocused)
        let id = try #require(document.addShape(.ellipse, canvasMiddle: CGPoint(x: 2000, y: 1000), undoManager: nil))
        let canvas = try #require(document.canvasBoard)
        #expect(canvas.layers.map(\.id) == [id])
        #expect(canvas.layers[0].frame == CGRect(x: 1950, y: 950, width: 100, height: 100))
        // Selecting it keeps the Layers panel on the canvas.
        #expect(document.focusedArtboardID == canvas.id && document.isCanvasFocused)
        // With nothing selected the panel shows the canvas, not the first frame.
        document.selection = nil
        #expect(document.focusedArtboardID == canvas.id)
    }

    @Test func withNoLooseShapesTheCanvasIsStillFocused() {
        let document = DesignDocument(artboards: [Artboard.sample])
        #expect(document.focusedArtboardID == nil && document.isCanvasFocused)
        document.selectedArtboardID = document.artboards[0].id
        #expect(!document.isCanvasFocused)
    }

    @Test func allShapeKindsSave() throws {
        let document = DesignDocument.untitled()
        for kind in Layer.Kind.shapes { document.addShapeInFrame(kind, undoManager: nil) }
        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        #expect(loaded.artboards[0].layers.map(\.kind) == Layer.Kind.shapes)
    }
}

@MainActor
struct FrameDrawingTests {
    @Test func aDraggedRectangleBecomesCanvasPoints() {
        let viewport = CanvasViewport(pan: CGSize(width: 100, height: 50), zoom: 2)
        let screen = FrameDrawingLayer.screenRect(from: CGPoint(x: 300, y: 250), to: CGPoint(x: 100, y: 450), square: false)
        #expect(screen == CGRect(x: 100, y: 250, width: 200, height: 200))
        #expect(FrameDrawingLayer.canvasRect(for: screen, viewport: viewport) == CGRect(x: 0, y: 100, width: 100, height: 100))
    }

    @Test func shiftMakesASquare() {
        let rect = FrameDrawingLayer.screenRect(from: .zero, to: CGPoint(x: 50, y: -20), square: true)
        #expect(rect == CGRect(x: 0, y: -50, width: 50, height: 50))
    }

    @Test func aClickMakesADefaultFrame() {
        let rect = FrameDrawingLayer.canvasRect(for: CGRect(x: 40, y: 60, width: 1, height: 0), viewport: CanvasViewport())
        #expect(rect == CGRect(x: 40, y: 60, width: 100, height: 100))
    }

    @Test func drawnFramesAreSelectedAndNamedInOrder() {
        let document = DesignDocument.untitled()
        let undo = UndoManager()
        let id = document.addArtboard(at: CGRect(x: 10.4, y: 20.6, width: 300.2, height: 200), undoManager: undo)
        #expect(document.selectedArtboardID == id)
        #expect(document.artboard(withID: id)?.canvasFrame == CGRect(x: 10, y: 21, width: 300, height: 200))
        #expect(document.artboard(withID: id)?.name == "Artboard 2")
        undo.undo()
        #expect(document.artboards.count == 1)
    }
}

@MainActor
struct LayerDropTargetTests {
    /// Rows: Circle (shape), Group 1 (open group), Background Card inside it.
    private func rows() throws -> (rows: [LayerRowItem], ids: [Layer.ID], group: LayerGroup.ID) {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([ids[0]], undoManager: nil))
        return (LayerRowItem.rows(for: document.artboards[0].tree, expanded: [group]), ids, group)
    }

    @Test func shapeRowsSplitInHalf() throws {
        let (rows, ids, _) = try rows()
        #expect(LayersPanel.dropTarget(at: 5, in: rows)?.row == ids[1])
        #expect(LayersPanel.dropTarget(at: 5, in: rows)?.zone == .above)
        #expect(LayersPanel.dropTarget(at: 20, in: rows)?.zone == .below)
    }

    @Test func groupRowsTakeDropsInTheirMiddleThird() throws {
        let (rows, _, group) = try rows()
        #expect(LayersPanel.dropTarget(at: 32 + 4, in: rows)?.zone == .above)
        #expect(LayersPanel.dropTarget(at: 32 + 16, in: rows)?.row == group)
        #expect(LayersPanel.dropTarget(at: 32 + 16, in: rows)?.zone == .into)
        #expect(LayersPanel.dropTarget(at: 32 + 28, in: rows)?.zone == .below)
    }

    @Test func pastTheEndsCountsAsTheFirstOrLastRow() throws {
        let (rows, ids, _) = try rows()
        #expect(LayersPanel.dropTarget(at: -40, in: rows)?.row == ids[1])
        #expect(LayersPanel.dropTarget(at: 500, in: rows)?.row == ids[0])
        #expect(LayersPanel.dropTarget(at: 500, in: rows)?.zone == .below)
        #expect(LayersPanel.dropTarget(at: 10, in: []) == nil)
    }
}

/// A blank image file `width` by `height` pixels, saved as `type` with `dpi` dots per inch.
private func imageData(width: Int, height: Int, dpi: Double, type: UTType = .png) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    let properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

@MainActor
struct ImageImportTests {
    @Test func screenDPIsBecomeScales() {
        #expect(ImageImport.pointScale(dpi: nil) == 1)
        #expect(ImageImport.pointScale(dpi: 72) == 1)
        #expect(ImageImport.pointScale(dpi: 144) == 2)
        #expect(ImageImport.pointScale(dpi: 216) == 3)
        // Print resolutions aren't screen captures.
        #expect(ImageImport.pointScale(dpi: 300) == 1)
        #expect(ImageImport.pointScale(dpi: 96) == 1)
    }

    @Test func aRetinaScreenshotIsHalfSizeButKeepsEveryPixel() throws {
        let data = try imageData(width: 400, height: 300, dpi: 144)
        let image = try #require(ImageImport.read(data: data, name: "Screenshot"))
        #expect(image.pointSize == CGSize(width: 200, height: 150))
        #expect(image.asset.pixelSize == CGSize(width: 400, height: 300))
        #expect(image.asset.data == data)
    }

    @Test func aPhotoKeepsOnePixelPerPoint() throws {
        let data = try imageData(width: 120, height: 80, dpi: 300, type: .jpeg)
        let image = try #require(ImageImport.read(data: data, name: "Photo"))
        #expect(image.pointSize == CGSize(width: 120, height: 80))
    }

    @Test func otherFilesArentImages() {
        #expect(ImageImport.read(data: Data("hello".utf8), name: "Notes") == nil)
        #expect(ImageImport.isImageFile(URL(fileURLWithPath: "/a/b.png")))
        #expect(ImageImport.isImageFile(URL(fileURLWithPath: "/a/b.JPG")))
        #expect(!ImageImport.isImageFile(URL(fileURLWithPath: "/a/b.txt")))
    }

    @Test func droppedOnAFrameGoesInItCentredOnThePointer() throws {
        let document = DesignDocument.untitled() // Artboard 1: 800×600 at (60, 80)
        let image = try #require(ImageImport.read(data: try imageData(width: 200, height: 100, dpi: 72), name: "Pic"))
        let ids = document.addImages([image], at: CGPoint(x: 360, y: 280), undoManager: nil)
        let id = try #require(ids.first)
        let layer = try #require(document.layer(withID: id))
        #expect(document.artboards.count == 1)
        #expect(layer.kind == .image && layer.name == "Pic")
        #expect(layer.frame == CGRect(x: 200, y: 150, width: 200, height: 100))
        #expect(document.selectedLayerID == layer.id)
        #expect(layer.imageID.flatMap { document.images[$0] } == image.asset)
    }

    @Test func droppedOnEmptyCanvasSitsLooseOnTheCanvas() throws {
        let document = DesignDocument.untitled()
        let image = try #require(ImageImport.read(data: try imageData(width: 300, height: 200, dpi: 144), name: "Shot"))
        document.addImages([image], at: CGPoint(x: 2000, y: 1000), undoManager: nil)
        // No new frame: it goes on the page's canvas board, at canvas positions.
        #expect(document.frames.count == 1)
        let canvas = try #require(document.canvasBoard)
        #expect(canvas.origin == .zero)
        #expect(canvas.layers.map(\.frame) == [CGRect(x: 1925, y: 950, width: 150, height: 100)])
        #expect(document.selectedLayerID == canvas.layers.first?.id)
        // Saved and opened again, it's still loose.
        let reopened = DesignDocument.untitled()
        reopened.load(try DesignFile.decoded(from: document.file.encoded()))
        #expect(reopened.canvasBoard?.layers.map(\.frame) == canvas.layers.map(\.frame))
        #expect(reopened.frames.count == 1)
    }

    @Test func undoRemovesDroppedImages() throws {
        let document = DesignDocument.untitled()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let image = try #require(ImageImport.read(data: try imageData(width: 10, height: 10, dpi: 72), name: "A"))
        undo.beginUndoGrouping()
        document.addImages([image, image], at: CGPoint(x: 100, y: 100), undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.artboards[0].layers.count == 2)
        undo.undo()
        #expect(document.artboards[0].layers.isEmpty)
    }

    @Test func imagesSaveWholeAndUnusedOnesAreLeftOut() throws {
        let document = DesignDocument.untitled()
        #expect(document.file.version == 1)
        let data = try imageData(width: 64, height: 32, dpi: 144)
        let image = try #require(ImageImport.read(data: data, name: "Kept"))
        document.addImages([image], at: CGPoint(x: 100, y: 100), undoManager: nil)
        document.images[UUID()] = image.asset // No layer uses this one.
        let file = document.file
        #expect(file.version == 2)
        #expect(file.images?.count == 1)

        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: file.encoded()))
        let layer = try #require(loaded.artboards[0].layers.first)
        #expect(layer.kind == .image)
        #expect(layer.imageID.flatMap { loaded.images[$0] }?.data == data)
    }

    @Test func copiesShareTheirPicture() throws {
        let document = DesignDocument.untitled()
        let image = try #require(ImageImport.read(data: try imageData(width: 10, height: 10, dpi: 72), name: "A"))
        let id = try #require(document.addImages([image], at: CGPoint(x: 100, y: 100), undoManager: nil).first)
        let copy = try #require(document.duplicateLayer(id, undoManager: nil))
        #expect(document.layer(withID: copy)?.imageID == document.layer(withID: id)?.imageID)
    }
}

@MainActor
struct ImageScaleTests {
    @Test func buttonsSetPixelHalfAndThirdSizes() throws {
        let document = DesignDocument.untitled()
        let undo = UndoManager()
        let image = try #require(ImageImport.read(data: try imageData(width: 600, height: 300, dpi: 144), name: "Shot"))
        let id = try #require(document.addImages([image], at: CGPoint(x: 300, y: 300), undoManager: nil).first)
        let origin = try #require(document.layer(withID: id)).frame.origin
        document.setImageSize(id, divisor: 1, undoManager: undo)
        #expect(document.layer(withID: id)?.frame == CGRect(origin: origin, size: CGSize(width: 600, height: 300)))
        document.setImageSize(id, divisor: 3, undoManager: undo)
        #expect(document.layer(withID: id)?.frame.size == CGSize(width: 200, height: 100))
        document.setImageSize(id, divisor: 2, undoManager: undo)
        #expect(document.layer(withID: id)?.frame.size == CGSize(width: 300, height: 150))
    }

    @Test func shapesAreLeftAlone() throws {
        let document = DesignDocument.untitled()
        let id = try #require(document.addShapeInFrame(.rectangle, undoManager: nil))
        document.setImageSize(id, divisor: 2, undoManager: nil)
        #expect(document.layer(withID: id)?.frame.size == CGSize(width: 100, height: 100))
    }
}

struct LayerListScrollTests {
    @Test func scrollsByPointsOrRowsAndStaysInRange() {
        let trackpad = CanvasScroll(deltaX: 0, deltaY: -30, precise: true, location: .zero)
        let wheel = CanvasScroll(deltaX: 0, deltaY: -2, precise: false, location: .zero)
        #expect(LayersPanel.scrolled(0, by: trackpad) == 30)
        #expect(LayersPanel.scrolled(0, by: wheel) == 2 * LayerRow.height)
        #expect(LayersPanel.clampedScroll(-10, contentHeight: 500, visibleHeight: 200) == 0)
        #expect(LayersPanel.clampedScroll(400, contentHeight: 500, visibleHeight: 200) == 300)
        // A list that fits never scrolls.
        #expect(LayersPanel.clampedScroll(50, contentHeight: 100, visibleHeight: 200) == 0)
    }
}

@MainActor
struct RevealInLayersTests {
    @Test func revealSelectsTheItemEvenDeepInGroups() throws {
        var artboard = Artboard.sample
        artboard.layers.append(Layer(name: "Star", kind: .rectangle,
                                     frame: CGRect(x: 600, y: 40, width: 50, height: 50), fill: .yellow))
        let document = DesignDocument(artboards: [artboard])
        let ids = artboard.layers.map(\.id)
        let inner = try #require(document.group([ids[0], ids[1]], undoManager: nil))
        _ = try #require(document.group([inner, ids[2]], undoManager: nil))

        document.reveal(ids[0])
        let first = try #require(document.layerReveal)
        #expect(document.selectedItemIDs == [ids[0]])
        #expect(first.item == ids[0])

        // Asking again for the same item is a new request, so the panel shows it again.
        document.reveal(ids[0])
        #expect(document.layerReveal != first)

        // Something not in the file is ignored.
        document.reveal(UUID())
        #expect(document.selectedItemIDs == [ids[0]])
    }

    @Test func scrollingToARowOnlyMovesWhenItIsOutOfView() {
        let h = LayerRow.height
        let pad = LayersPanel.listPadding
        // 40 rows, 200 points of list showing. Row 2 is already in view.
        #expect(LayersPanel.scroll(toShow: 2, rowCount: 40, from: 0, visibleHeight: 200) == 0)
        // Row 30 is out of view, so it moves to the middle.
        let scroll = LayersPanel.scroll(toShow: 30, rowCount: 40, from: 0, visibleHeight: 200)
        #expect(scroll == pad + 30 * h + h / 2 - 100)
        // The last row can't scroll past the end of the list.
        let end = CGFloat(40) * h + pad * 2 - 200
        #expect(LayersPanel.scroll(toShow: 39, rowCount: 40, from: 0, visibleHeight: 200) == end)
        // A row above the view brings the list back up.
        #expect(LayersPanel.scroll(toShow: 0, rowCount: 40, from: 600, visibleHeight: 200) == 0)
    }

    @Test func sparksSpreadAllAroundAndStartOnTheEdge() {
        let sparks = Spark.burst(count: 34)
        #expect(sparks.count == 34)
        for spark in sparks {
            #expect((0...1).contains(spark.start.x) && (0...1).contains(spark.start.y))
            #expect(spark.delay + spark.life <= SparkBurst.duration)
        }
        // Some head each way.
        #expect(sparks.contains { cos($0.angle) > 0.5 } && sparks.contains { cos($0.angle) < -0.5 })
        #expect(sparks.contains { sin($0.angle) > 0.5 } && sparks.contains { sin($0.angle) < -0.5 })
    }
}

@MainActor
struct ResizeToFitTests {
    @Test func shrinksToItsContentsWhichStayPutOnTheCanvas() throws {
        // Card at (80, 80) 400×260 and Circle at (420, 260) 200×200, in an 800×600 frame at (60, 80).
        let document = DesignDocument(artboards: [Artboard.sample])
        let id = document.artboards[0].id
        let before = document.artboards[0].layers.map { $0.frame.offsetBy(dx: 60, dy: 80) }
        let undo = UndoManager()

        document.resizeToFit(id, undoManager: undo)
        let artboard = document.artboards[0]
        #expect(artboard.origin == CGPoint(x: 140, y: 160))
        #expect(artboard.size == CGSize(width: 540, height: 380))
        #expect(artboard.layers[0].frame.origin == .zero)
        #expect(artboard.layers.map { $0.frame.offsetBy(dx: artboard.origin.x, dy: artboard.origin.y) } == before)

        undo.undo()
        #expect(document.artboards[0] == Artboard.sample)
    }

    @Test func growsToTakeInShapesHangingOutside() throws {
        var sample = Artboard.sample
        sample.layers[0].frame.origin = CGPoint(x: -50, y: 100)
        let document = DesignDocument(artboards: [sample])
        document.resizeToFit(sample.id, undoManager: nil)
        let artboard = document.artboards[0]
        #expect(artboard.origin == CGPoint(x: 10, y: 180))
        #expect(artboard.size == CGSize(width: 670, height: 360))
    }

    @Test func turnedShapesFitByTheirTurnedBoxAndHiddenOnesAreLeftOut() throws {
        var sample = Artboard.sample
        sample.layers[0].isHidden = true
        sample.layers[1].rotation = 45
        let document = DesignDocument(artboards: [sample])
        document.resizeToFit(sample.id, undoManager: nil)
        let artboard = document.artboards[0]
        let side = 200 * 2.squareRoot()
        #expect(abs(artboard.size.width - side) < 0.001)
        #expect(abs(artboard.size.height - side) < 0.001)
    }

    @Test func anEmptyFrameStaysAsItIs() {
        var sample = Artboard.sample
        sample.layers = []
        let document = DesignDocument(artboards: [sample])
        let undo = UndoManager()
        document.resizeToFit(sample.id, undoManager: undo)
        #expect(document.artboards[0] == sample)
        #expect(!undo.canUndo)
    }
}

struct ImageZoomStyleTests {
    @Test func shrunkImagesAreDrawnAtTheirOwnResolution() {
        // A 2000×1000-pixel @2x screenshot shrunk to 250×125 on a 2× screen is drawn at
        // 1000×500 points, every pixel, then shrunk.
        let shrunk = ImageLayerView.drawingSize(for: CGSize(width: 250, height: 125),
                                                pixels: CGSize(width: 2000, height: 1000), displayScale: 2)
        #expect(shrunk == CGSize(width: 1000, height: 500))
        // Drawn larger than its pixels, it's drawn at the layer's size.
        let large = ImageLayerView.drawingSize(for: CGSize(width: 3000, height: 1500),
                                               pixels: CGSize(width: 2000, height: 1000), displayScale: 2)
        #expect(large == CGSize(width: 3000, height: 1500))
    }

    @Test func sharpPixelsOnlyWhenMagnified() {
        #expect(ImageZoomStyle.sharp.interpolation(screenPixelsPerImagePixel: 4) == .none)
        // At exactly one pixel per pixel, or shrunk, it's smoothed so it doesn't look jagged.
        #expect(ImageZoomStyle.sharp.interpolation(screenPixelsPerImagePixel: 1) == .high)
        #expect(ImageZoomStyle.sharp.interpolation(screenPixelsPerImagePixel: 0.5) == .high)
        #expect(ImageZoomStyle.smooth.interpolation(screenPixelsPerImagePixel: 4) == .high)
    }
}

@MainActor
struct LooseShapeTests {
    @Test func shapesLetGoOverEmptyCanvasGoLooseAndBackIntoAFrame() throws {
        let frame = Artboard.sample  // 800×600 at (60, 80)
        let document = DesignDocument(artboards: [frame])
        // Middle far right of the frame: out onto the canvas.
        let out = MoveDestination.for(middle: CGPoint(x: 2000, y: 300), from: frame, frames: document.frames)
        #expect(out == .canvas)
        // Middle still over its own frame: it stays.
        #expect(MoveDestination.for(middle: CGPoint(x: 100, y: 100), from: frame, frames: document.frames) == nil)

        let card = frame.layers[0].id  // (80, 80) in the frame, so (140, 160) on the canvas
        let undo = UndoManager()
        let before = document.snapshot
        document.transferItemsLive([card], to: document.canvasBoardIDLive())
        document.commitMove(restoring: before, undoManager: undo)
        let canvas = try #require(document.canvasBoard)
        #expect(canvas.layers.map(\.id) == [card])
        #expect(canvas.layers[0].frame.origin == CGPoint(x: 140, y: 160))
        // Loose shapes are over frames, and the canvas isn't one of the page's frames.
        #expect(document.artboards.last?.isCanvas == true)
        #expect(document.frames.map(\.id) == [frame.id])

        // From the canvas, over the frame: back in.
        let back = MoveDestination.for(middle: CGPoint(x: 300, y: 300), from: canvas, frames: document.frames)
        #expect(back == .frame(frame.id))
        // A loose shape over empty canvas stays loose.
        #expect(MoveDestination.for(middle: CGPoint(x: 5000, y: 0), from: canvas, frames: document.frames) == nil)

        undo.undo()
        #expect(document.canvasBoard == nil)
        #expect(document.artboards == [frame])
    }

    @Test func looseShapesHaveNoFrameToAlignOrSnapToOrStepOutTo() throws {
        let document = DesignDocument(artboards: [Artboard.sample])
        let image = try #require(ImageImport.read(data: try imageData(width: 100, height: 100, dpi: 72), name: "Pic"))
        let id = try #require(document.addImages([image], at: CGPoint(x: 3000, y: 3000), undoManager: nil).first)
        let start = try #require(document.layer(withID: id)).frame

        document.align([id], .left, undoManager: nil)
        #expect(document.layer(withID: id)?.frame == start)

        let canvas = try #require(document.canvasBoard)
        let snapped = Snapping.snap(start.offsetBy(dx: 3, dy: 3), moving: id, in: canvas, threshold: 8)
        #expect(snapped.guides.isEmpty)
        #expect(Snapping.distances(from: start, moving: id, in: canvas).isEmpty)

        document.selectParent()
        #expect(document.selection == nil)
        // New frames go under loose shapes.
        document.addArtboard(undoManager: nil)
        #expect(document.artboards.last?.isCanvas == true)
    }
}

@MainActor
struct DeleteTests {
    /// Background Card, Circle and Star, the last two in a group.
    private func makeDocument() throws -> (DesignDocument, [Layer.ID], LayerGroup.ID) {
        var artboard = Artboard.sample
        artboard.layers.append(Layer(name: "Star", kind: .rectangle,
                                     frame: CGRect(x: 600, y: 40, width: 50, height: 50), fill: .yellow))
        let document = DesignDocument(artboards: [artboard])
        let ids = artboard.layers.map(\.id)
        let group = try #require(document.group([ids[1], ids[2]], undoManager: nil))
        return (document, ids, group)
    }

    @Test func deletingAShapeTakesOnlyItAndUndoBringsItBack() throws {
        let (document, ids, _) = try makeDocument()
        let before = document.artboards[0]
        let undo = UndoManager()
        document.selectedItemIDs = [ids[0], ids[1]]
        document.delete([ids[0]], undoManager: undo)
        #expect(document.artboards[0].layers.map(\.id) == [ids[1], ids[2]])
        // What's left of the selection stays selected.
        #expect(document.selectedItemIDs == [ids[1]])
        undo.undo()
        #expect(document.artboards[0] == before)
    }

    @Test func deletingAGroupTakesEverythingInIt() throws {
        let (document, ids, group) = try makeDocument()
        document.delete([group], undoManager: nil)
        #expect(document.artboards[0].layers.map(\.id) == [ids[0]])
        #expect(document.artboards[0].groups.isEmpty)
    }

    @Test func deletingEverythingInAGroupDropsTheGroup() throws {
        let (document, ids, _) = try makeDocument()
        document.delete([ids[1], ids[2]], undoManager: nil)
        #expect(document.artboards[0].layers.map(\.id) == [ids[0]])
        #expect(document.artboards[0].groups.isEmpty)
        #expect(document.selection == nil)
    }
}

/// A settings store of its own, so tests don't touch the app's.
private func scratchSettings() -> UserDefaults {
    let name = "LayerCakeTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
struct ViewStateTests {
    @Test func layoutSavesInTheFile() throws {
        let settings = scratchSettings()
        let document = DesignDocument.untitled(settings: settings)
        document.updateViewState(makeDefault: false) {
            $0.sidebarWidth = 300
            $0.layersPanelCollapsed = true
            $0.viewport = CanvasViewport(pan: CGSize(width: 40, height: -20), zoom: 2)
        }
        let file = try DesignFile.decoded(from: document.file.encoded())
        // Opened on another Mac, with nothing remembered there.
        let loaded = DesignDocument.untitled(settings: scratchSettings())
        loaded.load(file)
        #expect(loaded.viewState == document.viewState)
        #expect(loaded.documentID == document.documentID)
    }

    @Test func changesByHandBecomeTheDefaultForNewFilesOnly() {
        let settings = scratchSettings()
        let old = DesignDocument.untitled(settings: settings)
        old.updateViewState(makeDefault: true) { $0.designPanelCollapsed = true }
        #expect(old.viewState.designPanelCollapsed)

        let other = DesignDocument.untitled(settings: settings)
        #expect(other.viewState.designPanelCollapsed)
        other.updateViewState(makeDefault: true) { $0.sidebarWidth = 222 }

        // The first file keeps its own sidebar width; new files get both changes.
        #expect(old.viewState.sidebarWidth == ViewState().sidebarWidth)
        let new = DesignDocument.untitled(settings: settings)
        #expect(new.viewState.sidebarWidth == 222)
        #expect(new.viewState.designPanelCollapsed)
    }

    @Test func canvasesStartAt360AndOldSplitHeightsAreDropped() throws {
        #expect(ViewState().pagesHeight == 360)
        let old = try JSONDecoder().decode(ViewState.self, from: Data(#"{"pagesHeight": 200, "sidebarWidth": 300}"#.utf8))
        #expect(old.pagesHeight == 360)
        #expect(old.sidebarWidth == 300)
        #expect(old.layersPanelWidth == FloatingPanel.width)
    }

    @Test func layersWidthAndCanvasesHeightRoundTripAndCarryToNewFiles() throws {
        var state = ViewState()
        state.pagesHeight = 420
        state.layersPanelWidth = 310
        let decoded = try JSONDecoder().decode(ViewState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)

        let settings = scratchSettings()
        DesignDocument.untitled(settings: settings).updateViewState(makeDefault: true) { $0.layersPanelWidth = 310 }
        #expect(DesignDocument.untitled(settings: settings).viewState.layersPanelWidth == 310)
    }

    @Test func canvasesHeightLeavesArtboardsRoom() {
        #expect(DocumentSidebar.canvasesHeight(360, in: 900) == 360)
        // A short window takes the room from Canvases, down to its least.
        #expect(DocumentSidebar.canvasesHeight(360, in: 400) == 400 - 150 - SidebarSplitHandle.thickness)
        #expect(DocumentSidebar.canvasesHeight(360, in: 200) == 100)
        #expect(DocumentSidebar.canvasesHeight(20, in: 900) == 100)
    }

    @Test func measuredSizesAndZoomDontBecomeDefaults() {
        let settings = scratchSettings()
        let document = DesignDocument.untitled(settings: settings)
        document.updateViewState(makeDefault: false) {
            $0.pagesHeight = 333
            $0.viewport = CanvasViewport(pan: .zero, zoom: 3)
        }
        let new = DesignDocument.untitled(settings: settings)
        #expect(new.viewState.pagesHeight == ViewState().pagesHeight)
        #expect(new.viewState.viewport == nil)
    }

    @Test func theLayoutRememberedOnThisMacWinsOverTheSavedOne() throws {
        let settings = scratchSettings()
        let document = DesignDocument.untitled(settings: settings)
        let saved = document.file
        // Changed after the last save, with nothing else edited.
        document.updateViewState(makeDefault: false) { $0.designPanelCollapsed = true }
        document.rememberViewState()

        let reopened = DesignDocument.untitled(settings: settings)
        reopened.load(saved)
        #expect(reopened.viewState.designPanelCollapsed)
    }

    @Test func commandPeriodCollapsesAnOpenPanelThenOpensBoth() {
        // One open, one collapsed: ⌘. collapses both...
        #expect(FloatingPanel.collapseAll(layersCollapsed: true, designCollapsed: false))
        #expect(FloatingPanel.collapseAll(layersCollapsed: false, designCollapsed: true))
        // ...both open: both collapse...
        #expect(FloatingPanel.collapseAll(layersCollapsed: false, designCollapsed: false))
        // ...and both collapsed: both open.
        #expect(!FloatingPanel.collapseAll(layersCollapsed: true, designCollapsed: true))
    }

    @Test func olderFilesOpenWithTheDefaultLayout() throws {
        let settings = scratchSettings()
        DesignDocument.untitled(settings: settings).updateViewState(makeDefault: true) { $0.sidebarWidth = 280 }
        let json = #"{"version":1,"currentPageID":"00000000-0000-0000-0000-000000000001","pages":[{"id":"00000000-0000-0000-0000-000000000001","name":"Page 1","artboards":[]}]}"#
        let document = DesignDocument.untitled(settings: settings)
        document.load(try DesignFile.decoded(from: Data(json.utf8)))
        #expect(document.viewState.sidebarWidth == 280)
        // A layout saved before a setting existed still reads.
        let partial = try JSONDecoder().decode(ViewState.self, from: Data(#"{"sidebarWidth":150}"#.utf8))
        #expect(partial.sidebarWidth == 150 && partial.designPanelCollapsed == ViewState().designPanelCollapsed)
    }
}

@MainActor
struct MoveBetweenFramesTests {
    @Test func shapesAndGroupsMoveToAnotherFrameKeepingTheirPlaceOnTheCanvas() throws {
        let a = Artboard(name: "A", origin: CGPoint(x: 0, y: 0), size: CGSize(width: 400, height: 400), layers: [])
        let b = Artboard(name: "B", origin: CGPoint(x: 500, y: 100), size: CGSize(width: 400, height: 400), layers: [])
        let document = DesignDocument(artboards: [a, b], settings: scratchSettings())
        document.selectedArtboardID = a.id
        let one = try #require(document.addShapeInFrame(.rectangle, undoManager: nil))
        let two = try #require(document.addShapeInFrame(.ellipse, undoManager: nil))
        let group = try #require(document.group([one, two], undoManager: nil))
        let before = try #require(document.layer(withID: one)).frame

        #expect(document.transferItemsLive([group], to: b.id))
        let moved = try #require(document.artboard(withID: b.id))
        #expect(document.artboard(withID: a.id)?.layers.isEmpty == true)
        #expect(moved.groups.map(\.id) == [group])
        #expect(Set(moved.layers.map(\.id)) == [one, two])
        // 500 right and 100 down on the canvas is (−500, −100) in B's own points.
        #expect(document.layer(withID: one)?.frame == before.offsetBy(dx: -500, dy: -100))
    }

    @Test func movingIntoTheSameFrameDoesNothing() throws {
        let document = DesignDocument.untitled(settings: scratchSettings())
        let id = try #require(document.addShapeInFrame(.rectangle, undoManager: nil))
        #expect(!document.transferItemsLive([id], to: document.artboards[0].id))
    }
}

@MainActor
struct PositionTests {
    /// A 400×300 frame with a 100×50 rectangle at (10, 20) and a 20×20 ellipse at (200, 100).
    private func setup() throws -> (DesignDocument, Layer.ID, Layer.ID) {
        let frame = Artboard(name: "F", size: CGSize(width: 400, height: 300), layers: [
            Layer(name: "R", kind: .rectangle, frame: CGRect(x: 10, y: 20, width: 100, height: 50), fill: .gray),
            Layer(name: "E", kind: .ellipse, frame: CGRect(x: 200, y: 100, width: 20, height: 20), fill: .gray),
        ])
        let document = DesignDocument(artboards: [frame], settings: scratchSettings())
        return (document, frame.layers[0].id, frame.layers[1].id)
    }

    @Test func oneShapeAlignsWithItsFrame() throws {
        let (document, r, _) = try setup()
        document.align([r], .right, undoManager: nil)
        #expect(document.layer(withID: r)?.frame.origin == CGPoint(x: 300, y: 20))
        document.align([r], .centerY, undoManager: nil)
        #expect(document.layer(withID: r)?.frame.origin == CGPoint(x: 300, y: 125))
    }

    @Test func severalShapesAlignWithTheBoxAroundThem() throws {
        let (document, r, e) = try setup()
        document.align([r, e], .bottom, undoManager: nil)
        #expect(document.layer(withID: r)?.frame.maxY == 120)
        #expect(document.layer(withID: e)?.frame.maxY == 120)
        document.align([r, e], .left, undoManager: nil)
        #expect(document.layer(withID: e)?.frame.minX == 10)
    }

    @Test func alignIsOneUndoStep() throws {
        let (document, r, e) = try setup()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        document.align([r, e], .top, undoManager: undo)
        undo.endUndoGrouping()
        undo.undo()
        #expect(document.layer(withID: e)?.frame.minY == 100)
    }

    @Test func xAndYMoveTheWholeSelection() throws {
        let (document, r, e) = try setup()
        #expect(document.selectionBounds([r, e]) == CGRect(x: 10, y: 20, width: 210, height: 100))
        document.moveSelection([r, e], x: 0, y: nil, undoManager: nil)
        #expect(document.layer(withID: r)?.frame.minX == 0)
        #expect(document.layer(withID: e)?.frame.minX == 190)
    }

    @Test func aTurnedShapeLinesUpByHowItLooks() throws {
        let (document, r, _) = try setup()
        document.rotate([r], by: 90, undoManager: nil)
        let layer = try #require(document.layer(withID: r))
        #expect(layer.rotation == 90)
        // 100×50 turned a quarter looks 50×100, around the same middle (60, 45).
        #expect(layer.visualBounds.size.width.rounded() == 50)
        #expect(layer.visualBounds.size.height.rounded() == 100)
        document.align([r], .left, undoManager: nil)
        #expect(abs(document.layer(withID: r)!.visualBounds.minX) < 0.001)
    }

    @Test func rotatingSeveralTurnsThemAroundTheirSharedMiddle() throws {
        let (document, r, e) = try setup()
        let before = try #require(document.selectionBounds([r, e]))
        document.rotate([r, e], by: 180, undoManager: nil)
        let after = try #require(document.selectionBounds([r, e]))
        #expect(abs(after.midX - before.midX) < 0.001 && abs(after.midY - before.midY) < 0.001)
        // The ellipse was at the bottom right; now it's at the top left.
        #expect(abs(document.layer(withID: e)!.frame.minX - 10) < 0.001)
        #expect(document.layer(withID: e)?.rotation == 180)
    }

    @Test func flippingMirrorsAcrossTheMiddle() throws {
        let (document, r, e) = try setup()
        document.flip([r, e], horizontally: true, undoManager: nil)
        #expect(document.layer(withID: r)?.frame.minX == 120) // was 10..110, now 120..220
        #expect(document.layer(withID: e)?.frame.minX == 10)
        #expect(document.layer(withID: r)?.flipX == true)
        // Flipping a turned shape turns it the other way.
        document.rotate([r], by: 30, undoManager: nil)
        document.flip([r], horizontally: false, undoManager: nil)
        #expect(abs(document.layer(withID: r)!.rotation + 30) < 0.001)
        #expect(document.layer(withID: r)?.flipY == true)
    }

    @Test func turnsStayBetweenMinusAndPlus180() {
        #expect(Layer.normalizedRotation(270) == -90)
        #expect(Layer.normalizedRotation(-180) == 180)
        #expect(Layer.normalizedRotation(540) == 180)
        #expect(Layer.normalizedRotation(45) == 45)
    }

    @Test func resizingATurnedShapeKeepsTheOppositeCornerStill() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 50)
        let handle = ResizeHandle(x: 1, y: 1)
        let corner = { (f: CGRect) in ResizeHandle(x: -1, y: -1).point(on: f).rotated(by: 90, around: f.center) }
        // Turned a quarter, the shape's right side faces down: dragging down 20 widens it by 20.
        let result = Resizing.resize(frame, rotation: 90, handle: handle, by: CGSize(width: 0, height: 20),
                                     keepAspect: false, fromCenter: false)
        #expect(abs(result.width - 120) < 0.001 && abs(result.height - 50) < 0.001)
        let before = corner(frame), after = corner(result)
        #expect(abs(before.x - after.x) < 0.001 && abs(before.y - after.y) < 0.001)
    }

    @Test func turnsAndFlipsSave() throws {
        let (document, r, _) = try setup()
        document.rotate([r], by: 45, undoManager: nil)
        document.flip([r], horizontally: true, undoManager: nil)
        let loaded = DesignDocument.untitled(settings: scratchSettings())
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        let layer = try #require(loaded.layer(withID: r))
        #expect(layer.rotation == -45 && layer.flipX && !layer.flipY)
    }
}

@MainActor
struct AppearanceTests {
    private let rect = Layer(name: "R", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 200, height: 100), fill: .gray)

    @Test func draggingAHandleInwardRoundsTheCorners() {
        // The top-left handle dragged 30 in each way: a 30-point radius.
        #expect(ArtboardView.cornerRadius(for: rect, corner: ResizeHandle(x: -1, y: -1), pointer: CGPoint(x: 30, y: 30)) == 30)
        // The bottom-right handle works the same way, toward the middle.
        #expect(ArtboardView.cornerRadius(for: rect, corner: ResizeHandle(x: 1, y: 1), pointer: CGPoint(x: 180, y: 80)) == 20)
    }

    @Test func radiusStopsAtHalfTheShorterSideAndAtZero() {
        #expect(ArtboardView.cornerRadius(for: rect, corner: ResizeHandle(x: -1, y: -1), pointer: CGPoint(x: 90, y: 90)) == 50)
        #expect(ArtboardView.cornerRadius(for: rect, corner: ResizeHandle(x: -1, y: -1), pointer: CGPoint(x: -20, y: -20)) == 0)
    }

    @Test func aTurnedShapesHandleFollowsItsTurn() {
        var turned = rect
        turned.rotation = 180
        // Turned half a turn, its top-left corner is at the bottom right on screen.
        #expect(ArtboardView.cornerRadius(for: turned, corner: ResizeHandle(x: -1, y: -1), pointer: CGPoint(x: 170, y: 70)) == 30)
    }

    @Test func onlyRectanglesAndImagesHaveCorners() {
        var layer = rect
        layer.cornerRadius = 80
        #expect(layer.drawnCornerRadius == 50)
        layer.kind = .ellipse
        #expect(!layer.hasCorners && layer.drawnCornerRadius == 0)
    }

    @Test func opacityAndRadiusSave() throws {
        let document = DesignDocument(artboards: [Artboard(name: "F", size: CGSize(width: 400, height: 300), layers: [rect])],
                                      settings: scratchSettings())
        document.updateLayer(rect.id, actionName: "", undoManager: nil) {
            $0.opacity = 0.4
            $0.cornerRadius = 12
        }
        let loaded = DesignDocument.untitled(settings: scratchSettings())
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        let layer = try #require(loaded.layer(withID: rect.id))
        #expect(layer.opacity == 0.4 && layer.cornerRadius == 12)
    }

    @Test func scrubbedValuesStayInRange() {
        #expect(Scrubbing.value(fromRaw: 130, minimum: 0, maximum: 100) == 100)
        #expect(Scrubbing.value(fromRaw: -5, minimum: 0, maximum: 100) == 0)
    }
}

@MainActor
struct CornerTests {
    private let rect = Layer(name: "R", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 200, height: 100), fill: .gray)
    private let topLeft = ResizeHandle(x: -1, y: -1), topRight = ResizeHandle(x: 1, y: -1)
    private let bottomRight = ResizeHandle(x: 1, y: 1), bottomLeft = ResizeHandle(x: -1, y: 1)

    @Test func eachCornerHasItsOwnRadius() {
        var layer = rect
        layer.cornerRadii[topLeft] = 10
        layer.cornerRadii[bottomRight] = 70
        #expect(layer.cornerRadii == CornerRadii(topLeft: 10, topRight: 0, bottomRight: 70, bottomLeft: 0))
        // Each is held to half the shorter side on its own.
        #expect(layer.drawnCornerRadii == CornerRadii(topLeft: 10, topRight: 0, bottomRight: 50, bottomLeft: 0))
        // One radius for all reads as the roundest, and sets all four.
        #expect(layer.cornerRadius == 70)
        layer.cornerRadius = 8
        #expect(layer.cornerRadii == CornerRadii(all: 8))
    }

    @Test func goingBackToOneRadiusUsesTheRoundestCorner() {
        var layer = rect
        layer.setSeparateCorners(true)
        layer.cornerRadii = CornerRadii(topLeft: 4, topRight: 30, bottomRight: 12, bottomLeft: 0)
        layer.setSeparateCorners(false)
        #expect(!layer.separateCorners && layer.cornerRadii == CornerRadii(all: 30))
    }

    @Test func flippingKeepsEachRadiusOnTheCornerItsOn() throws {
        var layer = rect
        layer.cornerRadii = CornerRadii(topLeft: 40, topRight: 0, bottomRight: 0, bottomLeft: 0)
        let document = DesignDocument(artboards: [Artboard(name: "F", size: CGSize(width: 400, height: 300), layers: [layer])],
                                      settings: scratchSettings())
        document.flip([layer.id], horizontally: true, undoManager: nil)
        let flipped = try #require(document.layer(withID: layer.id))
        // The round corner moves to the top right, where the flip puts it...
        #expect(flipped.cornerRadii == CornerRadii(topLeft: 0, topRight: 40, bottomRight: 0, bottomLeft: 0))
        // ...which is the top left of the shape before it's drawn mirrored.
        #expect(flipped.cornerShape.radii == CornerRadii(topLeft: 40, topRight: 0, bottomRight: 0, bottomLeft: 0))
        document.flip([layer.id], horizontally: false, undoManager: nil)
        #expect(document.layer(withID: layer.id)?.cornerRadii == CornerRadii(topLeft: 0, topRight: 0, bottomRight: 40, bottomLeft: 0))
    }

    @Test func cornersAndSmoothingSave() throws {
        var layer = rect
        layer.cornerRadii = CornerRadii(topLeft: 1, topRight: 2, bottomRight: 3, bottomLeft: 4)
        layer.separateCorners = true
        layer.smoothCorners = true
        layer.cornerSmoothing = 0.8
        let document = DesignDocument(artboards: [Artboard(name: "F", size: CGSize(width: 400, height: 300), layers: [layer])],
                                      settings: scratchSettings())
        let loaded = DesignDocument.untitled(settings: scratchSettings())
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        let saved = try #require(loaded.layer(withID: layer.id))
        #expect(saved.cornerRadii == layer.cornerRadii && saved.separateCorners)
        #expect(saved.smoothCorners && saved.cornerSmoothing == 0.8)
    }

    @Test func equalCornersSaveAsOneRadius() throws {
        var layer = rect
        layer.cornerRadius = 9
        // Saved the old way, as one radius, so older copies of the app can read it...
        let data = try JSONEncoder().encode(layer)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["cornerRadius"] as? Double == 9 && json["cornerRadii"] == nil)
        #expect(json["smoothCorners"] == nil && json["cornerSmoothing"] == nil)
        // ...and read back as nine on every corner.
        let loaded = try JSONDecoder().decode(Layer.self, from: data)
        #expect(loaded.cornerRadii == CornerRadii(all: 9) && !loaded.separateCorners && !loaded.smoothCorners)
        #expect(loaded.cornerSmoothing == Layer.iOSCornerSmoothing)
    }

    @Test func aSmoothCornerReachesFurtherAlongTheSides() {
        // 60% smoothing on a 20-point radius starts the curve 32 points from the corner.
        let smooth = SmoothRoundedRectangle.cornerShape(radius: 20, smoothing: 0.6, budget: 50)
        #expect(abs(smooth.p - 32) < 0.001)
        // The pieces meet: the lead ends where the arc starts, and the arc where the trail starts.
        let lead = smooth.curves[0], arc = smooth.curves[1], trail = smooth.curves[2]
        let leadEnd = lead.to
        // The arc starts on its circle (centered 20 in from the corner) at the lead's end.
        #expect(abs(hypot(leadEnd.x + 20, leadEnd.y - 20) - 20) < 0.001)
        #expect(abs(arc.to.x + leadEnd.y) < 0.001 && abs(arc.to.y + leadEnd.x) < 0.001)
        #expect(trail.to == CGPoint(x: 0, y: smooth.p))
        // A plain corner is just a quarter circle.
        let plain = SmoothRoundedRectangle.cornerShape(radius: 20, smoothing: 0, budget: 50)
        #expect(plain.p == 20 && plain.curves.count == 1)
    }

    @Test func smoothingGivesWayWhenThereIsNoRoom() {
        // A 50-point radius on a 100-point square already fills the side: no room to smooth.
        let full = SmoothRoundedRectangle.cornerShape(radius: 50, smoothing: 0.6, budget: 50)
        #expect(full.p == 50 && full.curves.count == 1)
        // A 40-point radius has 10 points to spare: smoothing shrinks to 25%.
        let some = SmoothRoundedRectangle.cornerShape(radius: 40, smoothing: 0.6, budget: 50)
        #expect(some.p == 50)
    }

    @Test func theOutlineFillsItsBox() {
        let shape = SmoothRoundedRectangle(radii: CornerRadii(topLeft: 0, topRight: 30, bottomRight: 10, bottomLeft: 50), smoothing: 0.6)
        let box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let bounds = shape.path(in: box).boundingRect
        #expect(abs(bounds.minX) < 0.001 && abs(bounds.minY) < 0.001)
        #expect(abs(bounds.maxX - 200) < 0.001 && abs(bounds.maxY - 100) < 0.001)
        // The square corner is still filled; the round ones are cut away.
        let path = shape.path(in: box)
        #expect(path.contains(CGPoint(x: 0.5, y: 0.5)))
        #expect(!path.contains(CGPoint(x: 199.5, y: 0.5)))
        #expect(!path.contains(CGPoint(x: 0.5, y: 99.5)))
    }
}

@MainActor
struct CanvasBackgroundTests {
    @Test func theCanvasColorSavesWithThePageAndUndoes() throws {
        let undo = UndoManager()
        let document = DesignDocument.untitled(settings: scratchSettings())
        #expect(document.currentPage.background == nil)
        let black = CanvasBackground.swatches[0]
        document.setCanvasBackground(black, undoManager: undo)
        #expect(document.currentPage.background == black)

        let loaded = DesignDocument.untitled(settings: scratchSettings())
        loaded.load(try DesignFile.decoded(from: document.file.encoded()))
        #expect(loaded.currentPage.background == black)

        undo.undo()
        #expect(document.currentPage.background == nil)
    }

    @Test func frameNamesReadOnTheCanvas() {
        #expect(CanvasBackground.colorScheme(for: nil) == nil)
        #expect(CanvasBackground.colorScheme(for: CanvasBackground.swatches.first) == .dark)
        #expect(CanvasBackground.colorScheme(for: CanvasBackground.swatches.last) == .light)
    }

    @Test func swatchesRunFromBlackToWhite() {
        #expect(CanvasBackground.swatches.count == 12)
        #expect(ColorBox.hex(Color(CanvasBackground.swatches.first!)) == "000000")
        #expect(ColorBox.hex(Color(CanvasBackground.swatches.last!)) == "FFFFFF")
    }

    @Test func saveStatusFollowsTheFile() {
        let url = URL(fileURLWithPath: "/tmp/a.layercake")
        #expect(SaveStatus.of(fileURL: nil, isEdited: true, isSaving: false) == .neverSaved)
        #expect(SaveStatus.of(fileURL: url, isEdited: true, isSaving: false) == .edited)
        #expect(SaveStatus.of(fileURL: url, isEdited: true, isSaving: true) == .saving)
        #expect(SaveStatus.of(fileURL: url, isEdited: false, isSaving: false) == .saved)
    }
}

@MainActor
struct StatisticsTests {
    @Test func aPageCountsItsFramesLayersAndKinds() {
        var circle = Layer(name: "C", kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        circle.isHidden = true
        let rect = Layer(name: "R", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        var locked = rect
        locked.id = UUID()
        locked.isLocked = true
        let small = Artboard(name: "Small", origin: CGPoint(x: 0, y: 0), size: CGSize(width: 100, height: 100), layers: [rect])
        let big = Artboard(name: "Big", origin: CGPoint(x: 200, y: 0), size: CGSize(width: 100, height: 50), layers: [circle, locked])
        var loose = Artboard(name: Artboard.canvasName, size: CGSize(width: 1, height: 1),
                             layers: [Layer(name: "L", kind: .line, frame: CGRect(x: 50, y: 300, width: 100, height: 2), fill: .black)])
        loose.isCanvas = true

        let stats = PageStatistics(page: Page(name: "P", artboards: [small, big, loose]))
        #expect(stats.frames == 2 && stats.layers == 4 && stats.looseLayers == 1 && stats.layersInFrames == 3)
        #expect(stats.kinds == [.rectangle: 2, .ellipse: 1, .line: 1])
        #expect(stats.hidden == 1 && stats.locked == 1)
        #expect(stats.busiestFrame?.name == "Big" && stats.busiestFrame?.layers == 2)
        // From the left frame at x 0 to the right one's edge at 300, and down to the loose line at 302.
        #expect(stats.extent == CGSize(width: 300, height: 302))
    }

    @Test func anEmptyPageHasNoSize() {
        let stats = PageStatistics(page: Page(name: "P", artboards: []))
        #expect(stats.frames == 0 && stats.layers == 0 && stats.extent == nil && stats.busiestFrame == nil)
    }

    @Test func theFileCountsOnlyImagesInUse() {
        let used = UUID(), unused = UUID()
        var image = Layer(name: "I", kind: .image, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .clear)
        image.imageID = used
        let pages = [Page(name: "A", artboards: [Artboard(name: "F", size: CGSize(width: 10, height: 10), layers: [image])]),
                     Page(name: "B", artboards: [])]
        let images = [used: ImageAsset(data: Data(count: 2048), pixelSize: CGSize(width: 1, height: 1)),
                      unused: ImageAsset(data: Data(count: 999), pixelSize: CGSize(width: 1, height: 1))]
        let stats = FileStatistics(pages: pages, images: images)
        #expect(stats.pages == 2 && stats.frames == 1 && stats.layers == 1)
        #expect(stats.images == 1 && stats.imageBytes == 2048)
    }
}

struct ZoomToolTests {
    @Test func aRectangleFillsTheViewCentred() {
        let viewport = CanvasViewport().fitting(CGRect(x: 100, y: 100, width: 200, height: 100), in: CGSize(width: 800, height: 600))
        // 800 wide / 200 = 4, 600 high / 100 = 6: the narrower fit wins.
        #expect(viewport.zoom == 4)
        // The rectangle's middle (200, 150) lands in the view's middle (400, 300).
        #expect(viewport.pan == CGSize(width: 400 - 800, height: 300 - 600))
    }

    @Test func aFrameFitsBesideTheLayersPanelWithRoomAround() {
        let canvas = CGSize(width: 1000, height: 600)
        let panel = CGRect(x: 8, y: 8, width: 240, height: 584)
        let visible = CanvasView.visibleArea(canvas: canvas, layersPanel: panel)
        #expect(visible == CGRect(x: 248, y: 0, width: 752, height: 600))
        // A collapsed panel leaves the whole canvas.
        let collapsed = CGRect(x: 8, y: 8, width: 240, height: 36)
        #expect(CanvasView.visibleArea(canvas: canvas, layersPanel: collapsed) == CGRect(origin: .zero, size: canvas))
        // The Design panel on the right takes its side too.
        let design = CGRect(x: 752, y: 8, width: 240, height: 584)
        #expect(CanvasView.visibleArea(canvas: canvas, layersPanel: panel, designPanel: design)
                == CGRect(x: 248, y: 0, width: 504, height: 600))
        #expect(CanvasView.visibleArea(canvas: canvas, layersPanel: .null, designPanel: design)
                == CGRect(x: 0, y: 0, width: 752, height: 600))

        // An 800×600 frame at (60, 80), with 40 points kept clear each side: 672 of 800
        // wide (0.84) is tighter than 520 of 600 high (0.87), so width sets the zoom.
        let frame = CGRect(x: 60, y: 80, width: 800, height: 600)
        let viewport = CanvasViewport().fitting(frame, in: visible, margin: 40)
        #expect(abs(viewport.zoom - 0.84) < 0.0001)
        // Its middle lands in the middle of the visible part.
        let middle = CGPoint(x: frame.midX * viewport.zoom + viewport.pan.width,
                             y: frame.midY * viewport.zoom + viewport.pan.height)
        #expect(abs(middle.x - visible.midX) < 0.001 && abs(middle.y - visible.midY) < 0.001)
    }

    @MainActor @Test func pickingAFrameSelectsItAndAsksToZoom() throws {
        let document = DesignDocument(artboards: [Artboard.sample])
        let id = document.artboards[0].id
        document.zoom(toArtboard: id)
        let first = try #require(document.canvasZoom)
        #expect(document.selectedArtboardID == id && first.rect == document.artboards[0].canvasFrame)
        // Picking it again zooms again.
        document.zoom(toArtboard: id)
        #expect(document.canvasZoom != first)
    }

    @MainActor @Test func zoomToLayerFitsItWhereItIsOnTheCanvas() throws {
        // The card is at (80, 80) 400×260 in a frame at (60, 80).
        let document = DesignDocument(artboards: [Artboard.sample])
        let card = document.artboards[0].layers[0].id
        document.zoom(toItem: card)
        #expect(document.canvasZoom?.rect == CGRect(x: 140, y: 160, width: 400, height: 260))
        // A group fits everything in it.
        let circle = document.artboards[0].layers[1].id
        let group = try #require(document.group([card, circle], undoManager: nil))
        document.zoom(toItem: group)
        #expect(document.canvasZoom?.rect == CGRect(x: 140, y: 160, width: 540, height: 380))
    }

    @MainActor @Test func actualSizeZoomsTo100PercentAroundTheMiddle() {
        let camera = CanvasCamera(viewport: CanvasViewport(pan: CGSize(width: 100, height: 50), zoom: 0.5))
        camera.canvasSize = CGSize(width: 800, height: 600)
        let middle = CGPoint(x: 400, y: 300)
        let before = camera.viewport.canvasPoint(for: middle)
        camera.zoomToActualSize()
        #expect(camera.viewport.zoom == 1)
        // What was in the middle stays there.
        let after = camera.viewport.canvasPoint(for: middle)
        #expect(abs(after.x - before.x) < 0.001 && abs(after.y - before.y) < 0.001)
        camera.zoom(by: 2)
        #expect(camera.viewport.zoom == 2)
    }

    @Test func commandPlusAndMinusZoomInAndOut() {
        // + works with or without ⇧, on the main keys or the keypad.
        #expect(CanvasZoomAction.factor(forKey: "=") == 2)
        #expect(CanvasZoomAction.factor(forKey: "+") == 2)
        #expect(CanvasZoomAction.factor(forKey: "-") == 0.5)
        #expect(CanvasZoomAction.factor(forKey: "z") == nil)
        // Zooming in then out lands back where it started.
        let start = CanvasViewport(pan: CGSize(width: 30, height: -40), zoom: 1)
        let middle = CGPoint(x: 400, y: 300)
        let back = start.zoomed(by: 2, around: middle).zoomed(by: 0.5, around: middle)
        #expect(back == start)
    }

    @Test func toolPickerCentresOnTheWindow() {
        // Inspector showing on the right: the canvas's middle is left of the window's.
        #expect(ToolPicker.shift(windowMidX: 774, canvasMidX: 639) == 135)
        // Not measured yet: stays put.
        #expect(ToolPicker.shift(windowMidX: 774, canvasMidX: 0) == 0)
        // A passing size while the window opens can't push it far.
        #expect(ToolPicker.shift(windowMidX: 640, canvasMidX: 50) == ToolPicker.maxShift)
    }

    @Test func zoomStaysWithinItsLimits() {
        let tiny = CanvasViewport().fitting(CGRect(x: 0, y: 0, width: 1, height: 1), in: CGSize(width: 800, height: 600))
        #expect(tiny.zoom == CanvasViewport.zoomRange.upperBound)
        let empty = CanvasViewport(pan: CGSize(width: 5, height: 5), zoom: 2)
        #expect(empty.fitting(.zero, in: CGSize(width: 800, height: 600)) == empty)
    }
}

extension DesignDocument {
    /// Adds a shape to the focused frame, or the first frame when nothing is selected,
    /// for tests that just need a shape in a frame.
    @discardableResult
    func addShapeInFrame(_ kind: Layer.Kind, undoManager: UndoManager?) -> Layer.ID? {
        if selection == nil, let first = frames.first { selectedArtboardID = first.id }
        return addShape(kind, canvasMiddle: .zero, undoManager: undoManager)
    }

}

@Suite struct CornerSmoothingPresetTests {
    @Test func presetsAreNamedAndOrdered() {
        let presets = Layer.cornerSmoothingPresets
        #expect(presets.map(\.title) == ["Subtle 30%", "iOS 60%", "Full 100%"])
        #expect(presets.map(\.amount) == presets.map(\.amount).sorted())
    }

    @Test func applyingAPresetTurnsSmoothingOn() {
        var layer = Layer(name: "R", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .red)
        #expect(layer.cornerSmoothingPreset == nil)
        let full = Layer.cornerSmoothingPresets.last!
        layer.applyCornerSmoothing(full)
        #expect(layer.smoothCorners && layer.cornerSmoothing == 1)
        #expect(layer.cornerSmoothingPreset == full)
        layer.cornerSmoothing = 0.45
        #expect(layer.cornerSmoothingPreset == nil)
        layer.cornerSmoothing = 0.6
        #expect(layer.cornerSmoothingPreset?.name == "iOS")
        layer.smoothCorners = false
        #expect(layer.cornerSmoothingPreset == nil)
    }
}

@Suite struct OpeningViewTests {
    let visible = CGRect(x: 250, y: 0, width: 800, height: 700)

    @Test func smallContentIsCentredAtActualSize() {
        let viewport = CanvasViewport.opening(CGRect(x: 60, y: 80, width: 400, height: 300), in: visible, margin: 40)
        #expect(viewport.zoom == 1)
        // The middle of the content lands in the middle of the visible area.
        #expect(viewport.pan.width + 260 == visible.midX && viewport.pan.height + 230 == visible.midY)
    }

    @Test func largeContentZoomsOutToFit() {
        let content = CGRect(x: 60, y: 80, width: 1600, height: 1200)
        let viewport = CanvasViewport.opening(content, in: visible, margin: 40)
        // 720 points across inside the margins, for 1600 of content.
        #expect(abs(viewport.zoom - 0.45) < 0.0001)
        #expect(abs(viewport.pan.width + content.midX * viewport.zoom - visible.midX) < 0.0001)
        #expect(abs(viewport.pan.height + content.midY * viewport.zoom - visible.midY) < 0.0001)
    }

    @MainActor @Test func untitledDocumentHasNoSavedViewAndBoundsCoverItsArtboard() {
        let document = DesignDocument.untitled(settings: UserDefaults(suiteName: "OpeningViewTests")!)
        #expect(document.viewState.viewport == nil)
        #expect(document.currentPage.contentBounds == document.currentPage.frames.first?.canvasFrame)
    }
}

@Suite struct SVGImportTests {
    func svg(_ body: String, attributes: String = #"width="100" height="100" viewBox="0 0 100 100""#) -> ImportedVector? {
        SVGImport.read(data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" \#(attributes)>\#(body)</svg>"#.utf8), name: "Icon")
    }

    @Test func readsPathCommandsIntoPointsAndHandles() throws {
        let subpaths = PathData.parse("M10 10 L20 10 h10 v10 C40 20 40 30 30 30 S20 40 10 30 Q0 20 10 10 Z")
        let path = try #require(subpaths.first)
        #expect(subpaths.count == 1 && path.isClosed)
        #expect(path.nodes.map(\.point) == [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 10), CGPoint(x: 30, y: 10),
                                            CGPoint(x: 30, y: 20), CGPoint(x: 30, y: 30), CGPoint(x: 10, y: 30)])
        // The C curve's handles land on the points either side of it.
        #expect(path.nodes[3].handleOut == CGPoint(x: 40, y: 20) && path.nodes[4].handleIn == CGPoint(x: 40, y: 30))
        // S mirrors the last handle through the point.
        #expect(path.nodes[4].handleOut == CGPoint(x: 20, y: 30))
        // The final Q curve back to the start joins the first point rather than doubling it.
        #expect(path.nodes[0].handleIn != nil && path.nodes[5].handleOut != nil)
    }

    @Test func readsCompactNumbersAndRelativeCommands() throws {
        let path = try #require(PathData.parse("m1-2l.5.5-1e1,0z").first)
        #expect(path.nodes.map(\.point) == [CGPoint(x: 1, y: -2), CGPoint(x: 1.5, y: -1.5), CGPoint(x: -8.5, y: -1.5)])
        #expect(PathData.numbers(in: "1.5.5-2e-1") == [1.5, 0.5, -0.2])
    }

    @Test func arcsBecomeCurvesThatReachTheirEnd() throws {
        let path = try #require(PathData.parse("M0 50 A50 50 0 0 1 100 50").first)
        let last = try #require(path.nodes.last)
        #expect(last.point == CGPoint(x: 100, y: 50))
        #expect(path.nodes.count == 3)
        // Half a circle of radius 50 bulges up to y = 0.
        let shape = VectorShape(subpaths: [path])
        #expect(abs(shape.path.boundingRect.minY - 0) < 0.5)
    }

    @Test func importsShapesStylesAndTransforms() throws {
        let vector = try #require(svg("""
            <style>.accent { fill: #ff0000 }</style>
            <g transform="translate(10 20)">
              <rect class="accent" x="0" y="0" width="30" height="20"/>
              <circle cx="50" cy="10" r="10" fill="none" stroke="rgb(0, 0, 255)" stroke-width="2"/>
            </g>
            <defs><rect x="0" y="0" width="500" height="500"/></defs>
            """))
        #expect(vector.name == "Icon")
        #expect(vector.graphic.shapes.count == 2)
        let rect = vector.graphic.shapes[0], circle = vector.graphic.shapes[1]
        #expect(rect.fill == VectorColor(red: 1, green: 0, blue: 0) && rect.stroke == nil)
        #expect(circle.fill == nil && circle.stroke == VectorColor(red: 0, green: 0, blue: 1) && circle.strokeWidth == 2)
        // Moved to start at the corner: the rect began at (10, 20), the circle reaches x = 70.
        #expect(vector.pointSize == CGSize(width: 60, height: 20))
        #expect(rect.subpaths[0].nodes[0].point == .zero)
    }

    @Test func viewBoxScalesToTheSVGsSize() throws {
        let vector = try #require(svg(#"<rect width="10" height="10"/>"#, attributes: #"width="200" height="200" viewBox="0 0 20 20""#))
        #expect(vector.pointSize == CGSize(width: 100, height: 100))
    }

    @Test func gradientFillsBecomeTheirAverageColor() throws {
        let vector = try #require(svg("""
            <defs><linearGradient id="g"><stop offset="0" stop-color="#000"/><stop offset="1" stop-color="#fff"/></linearGradient></defs>
            <rect width="10" height="10" fill="url(#g)"/>
            """))
        #expect(vector.graphic.shapes.first?.fill == VectorColor(red: 0.5, green: 0.5, blue: 0.5))
    }

    @Test func notSVGOrNothingDrawnIsNil() {
        #expect(SVGImport.read(data: Data("hello".utf8), name: "x") == nil)
        #expect(svg("<g/>") == nil)
    }

    @Test func colors() {
        #expect(SVGImport.color(from: "#0f0") == VectorColor(red: 0, green: 1, blue: 0))
        #expect(SVGImport.color(from: "#00000080")?.alpha == 128.0 / 255)
        #expect(SVGImport.color(from: "rgba(255, 0, 0, 0.5)") == VectorColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        #expect(SVGImport.color(from: "navy") == VectorColor(red: 0, green: 0, blue: 128.0 / 255))
    }
}

@Suite struct VectorEditingTests {
    /// A 100 × 100 square with straight sides.
    let square = VectorGraphic(shapes: [VectorShape(subpaths: [VectorSubpath(nodes: [
        VectorNode(point: CGPoint(x: 0, y: 0)), VectorNode(point: CGPoint(x: 100, y: 0)),
        VectorNode(point: CGPoint(x: 100, y: 100)), VectorNode(point: CGPoint(x: 0, y: 100)),
    ], isClosed: true)])], size: CGSize(width: 100, height: 100))

    @Test func addingAPointOnACurveKeepsItsShape() throws {
        let circle = VectorGraphic(shapes: [VectorShape(subpaths: [SVGImport.ellipse(center: CGPoint(x: 50, y: 50), rx: 50, ry: 50)])],
                                   size: CGSize(width: 100, height: 100))
        let hit = try #require(circle.nearestSegmentPoint(to: CGPoint(x: 86, y: 86), tolerance: 5))
        let (split, ref) = try #require(circle.insertingNode(shape: hit.shape, subpath: hit.subpath, segment: hit.segment, t: hit.t))
        #expect(split.shapes[0].subpaths[0].nodes.count == 5)
        let new = try #require(split[ref])
        // On the circle, and smooth through it.
        #expect(abs(hypot(new.point.x - 50, new.point.y - 50) - 50) < 0.1)
        #expect(new.isSmooth)
        let before = circle.outlineBounds!, after = split.outlineBounds!
        #expect(abs(before.width - after.width) < 0.01 && abs(before.height - after.height) < 0.01)
    }

    @Test func pointsFarFromTheOutlineAddNothing() {
        #expect(square.nearestSegmentPoint(to: CGPoint(x: 50, y: 50), tolerance: 5) == nil)
        #expect(square.nearestSegmentPoint(to: CGPoint(x: 50, y: 2), tolerance: 5)?.segment == 0)
    }

    @Test func deletingPointsDropsEmptySubpathsAndShapes() {
        let one = square.removingNodes([VectorNodeRef(shape: 0, subpath: 0, node: 0)])
        #expect(one.shapes[0].subpaths[0].nodes.count == 3)
        let all = square.removingNodes(Set((0..<3).map { VectorNodeRef(shape: 0, subpath: 0, node: $0) }))
        #expect(all.shapes.isEmpty)
    }

    @Test func doubleClickingAPointSwitchesBetweenCornerAndSmooth() throws {
        let ref = VectorNodeRef(shape: 0, subpath: 0, node: 1)
        let smooth = square.togglingSmooth(ref)
        #expect(try #require(smooth[ref]).isSmooth)
        let corner = smooth.togglingSmooth(ref)
        #expect(corner[ref]?.handleIn == nil && corner[ref]?.handleOut == nil)
    }

    @Test func refittingKeepsEverythingWhereItAppears() throws {
        var layer = Layer(name: "V", kind: .vector, frame: CGRect(x: 100, y: 100, width: 200, height: 200),
                          fill: .black, rotation: 90, vector: square)
        // Drag the bottom-right corner 50 further right (in the graphic's points, so 100 on the canvas).
        let ref = VectorNodeRef(shape: 0, subpath: 0, node: 2)
        let topLeft = layer.vector![VectorNodeRef(shape: 0, subpath: 0, node: 0)]!.point
        func onCanvas(_ layer: Layer, _ p: CGPoint) -> CGPoint {
            let s = layer.vectorScale
            return CGPoint(x: layer.frame.minX + p.x * s.width, y: layer.frame.minY + p.y * s.height)
                .rotated(by: layer.rotation, around: layer.frame.center)
        }
        let before = onCanvas(layer, topLeft)
        layer.vector![ref] = layer.vector![ref]!.offset(by: CGSize(width: 50, height: 0))
        layer.fitFrameToVector()
        #expect(layer.vector!.size == CGSize(width: 150, height: 100))
        #expect(layer.frame.size == CGSize(width: 300, height: 200))
        let after = onCanvas(layer, layer.vector![VectorNodeRef(shape: 0, subpath: 0, node: 0)]!.point)
        #expect(abs(after.x - before.x) < 0.001 && abs(after.y - before.y) < 0.001)
    }

    @MainActor @Test func importedSVGsArePlacedSavedAndEdited() throws {
        let document = DesignDocument.untitled(settings: UserDefaults(suiteName: "VectorEditingTests")!)
        let vector = ImportedVector(graphic: square, name: "Square")
        let ids = document.addImports([.vector(vector)], at: CGPoint(x: 5000, y: 5000), undoManager: nil)
        let id = try #require(ids.first)
        let layer = try #require(document.layer(withID: id))
        #expect(layer.kind == .vector && layer.frame == CGRect(x: 4950, y: 4950, width: 100, height: 100))

        // Saved and read back.
        let data = try JSONEncoder().encode(layer)
        #expect(try JSONDecoder().decode(Layer.self, from: data).vector == square)

        // Editing ends when something else is selected.
        document.beginEditingVector(id)
        #expect(document.editingVectorID == id && document.selectedLayerID == id)
        document.selectedVectorNodes = [VectorNodeRef(shape: 0, subpath: 0, node: 0)]
        document.deleteSelectedVectorNodes(undoManager: nil)
        #expect(document.layer(withID: id)?.vector?.shapes[0].subpaths[0].nodes.count == 3)
        document.selection = nil
        #expect(document.editingVectorID == nil)
    }
}

@MainActor
struct PenToolTests {
    private func node(_ x: CGFloat, _ y: CGFloat) -> VectorNode { VectorNode(point: CGPoint(x: x, y: y)) }

    @Test func dragMirrorsHandles() {
        var draft = PenDraft(nodes: [node(10, 10)])
        draft.pullHandles(at: 0, to: CGPoint(x: 30, y: 20))
        #expect(draft.nodes[0].handleOut == CGPoint(x: 30, y: 20))
        #expect(draft.nodes[0].handleIn == CGPoint(x: -10, y: 0))
        #expect(draft.nodes[0].isSmooth)
    }

    @Test func clickingFirstPointCloses() {
        let draft = PenDraft(nodes: [node(0, 0), node(100, 0)])
        #expect(draft.closes(at: CGPoint(x: 3, y: 2), zoom: 1))
        #expect(!draft.closes(at: CGPoint(x: 10, y: 0), zoom: 1))
        // Zoomed in, the same canvas distance is further on screen.
        #expect(!draft.closes(at: CGPoint(x: 3, y: 2), zoom: 4))
        // One point can't close into a shape.
        #expect(!PenDraft(nodes: [node(0, 0)]).closes(at: .zero, zoom: 1))
    }

    @Test func shiftKeepsTo45Degrees() {
        let p = PenDraft.constrained(CGPoint(x: 100, y: 8), from: .zero)
        #expect(abs(p.y) < 0.0001)
        #expect(abs(p.x - 100) < 0.0001)
        let d = PenDraft.constrained(CGPoint(x: 50, y: 46), from: .zero)
        #expect(abs(d.x - d.y) < 0.0001)
    }

    @Test func pathBecomesVectorLayerOnArtboard() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let board = try #require(document.artboards.first { !$0.isCanvas })
        let start = CGPoint(x: board.origin.x + 20, y: board.origin.y + 30)
        let path = VectorSubpath(nodes: [
            VectorNode(point: start),
            VectorNode(point: CGPoint(x: start.x + 50, y: start.y + 40)),
            VectorNode(point: CGPoint(x: start.x + 100, y: start.y)),
        ], isClosed: true)
        let count = board.layers.count

        undo.beginUndoGrouping()
        let id = try #require(document.addPenPath(path, undoManager: undo))
        undo.endUndoGrouping()

        let layer = try #require(document.layer(withID: id))
        #expect(layer.kind == .vector)
        #expect(layer.frame == CGRect(x: 20, y: 30, width: 100, height: 40))
        #expect(layer.vector?.size == CGSize(width: 100, height: 40))
        #expect(layer.vector?.shapes.first?.subpaths.first?.nodes.first?.point == .zero)
        #expect(layer.vector?.shapes.first?.fill != nil)
        #expect(document.selectedLayerID == id)
        #expect(undo.undoActionName == "Add Vector")

        undo.undo()
        #expect(document.artboards.first { $0.id == board.id }?.layers.count == count)
    }

    @Test func openPathIsAStrokedLine() throws {
        let document = DesignDocument()
        let path = VectorSubpath(nodes: [node(-500, -500), node(-400, -500)])
        let id = try #require(document.addPenPath(path, undoManager: nil))
        let layer = try #require(document.layer(withID: id))
        #expect(layer.vector?.shapes.first?.fill == nil)
        #expect(layer.vector?.shapes.first?.stroke == .black)
        // A flat line still gets a point of height.
        #expect(layer.frame.height == 1)
        #expect(layer.frame.width == 100)
    }

    @Test func singlePointAddsNothing() {
        let document = DesignDocument()
        #expect(document.addPenPath(VectorSubpath(nodes: [node(0, 0)]), undoManager: nil) == nil)
    }
}

struct NavigatorTests {
    @Test func worldCoversContentAndViewWithMargin() {
        let world = NavigatorMap.world(content: CGRect(x: 0, y: 0, width: 100, height: 50),
                                       visible: CGRect(x: 50, y: -50, width: 100, height: 50))
        // Union is (0, -50, 150, 100); 5% of 150 is 7.5 on each side.
        #expect(world == CGRect(x: -7.5, y: -57.5, width: 165, height: 115))
    }

    @Test func mapFitsAndCentresAndRoundTrips() {
        let map = NavigatorMap(world: CGRect(x: 100, y: 100, width: 400, height: 100), size: CGSize(width: 220, height: 150))
        // 200 points across inside the inset, for 400 canvas points.
        #expect(map.scale == 0.5)
        #expect(map.rect(for: map.world) == CGRect(x: 10, y: 50, width: 200, height: 50))
        let p = CGPoint(x: 333, y: 150)
        let back = map.canvasPoint(for: map.point(for: p))
        #expect(abs(back.x - p.x) < 0.0001 && abs(back.y - p.y) < 0.0001)
    }

    @Test func viewportShowsOrigin() {
        let viewport = CanvasViewport(pan: CGSize(width: 10, height: 20), zoom: 2)
        #expect(viewport.visibleRect(in: CGSize(width: 200, height: 100)) == CGRect(x: -5, y: -10, width: 100, height: 50))
        let moved = viewport.showing(origin: CGPoint(x: 40, y: 30))
        #expect(moved.zoom == 2)
        #expect(moved.visibleRect(in: CGSize(width: 200, height: 100)).origin == CGPoint(x: 40, y: 30))
    }
}

struct NavigatorResizeTests {
    private let size = CGSize(width: 200, height: 100)

    @Test func draggingACornerZoomsAroundTheOppositeOne() {
        // Bottom-right corner dragged out to 400 wide, from a top-left anchor at (10, 20).
        let viewport = CanvasViewport().resized(anchor: CGPoint(x: 10, y: 20), corner: CGPoint(x: 410, y: 60), in: size)
        #expect(viewport.zoom == 0.5)
        #expect(viewport.visibleRect(in: size) == CGRect(x: 10, y: 20, width: 400, height: 200))
    }

    @Test func keepsTheWindowsProportionsUsingTheLargerReach() {
        // Dragged up and left: 50 across, but 100 down needs 200 across at 2:1.
        let viewport = CanvasViewport().resized(anchor: CGPoint(x: 300, y: 300), corner: CGPoint(x: 250, y: 200), in: size)
        #expect(viewport.zoom == 1)
        #expect(viewport.visibleRect(in: size) == CGRect(x: 100, y: 200, width: 200, height: 100))
    }

    @Test func staysWithinZoomLimits() {
        let tiny = CanvasViewport().resized(anchor: .zero, corner: CGPoint(x: 1, y: 1), in: size)
        #expect(tiny.zoom == CanvasViewport.zoomRange.upperBound)
        let huge = CanvasViewport().resized(anchor: .zero, corner: CGPoint(x: 100_000, y: 1), in: size)
        #expect(huge.zoom == CanvasViewport.zoomRange.lowerBound)
        #expect(huge.visibleRect(in: size).origin == .zero)
    }
}

struct HSBColorTests {
    @Test func hexRoundTrips() throws {
        let color = try #require(HSBColor.fromHex("#94A68E"))
        #expect(color.hex == "94A68E")
        #expect(HSBColor.fromHex("fff")?.hex == "FFFFFF")
        #expect(HSBColor.fromHex("12345") == nil)
        #expect(HSBColor.fromHex("GGGGGG") == nil)
    }

    @Test func convertsPrimariesBothWays() {
        let red = HSBColor(red: 1, green: 0, blue: 0)
        #expect(red.hue == 0 && red.saturation == 1 && red.brightness == 1)
        let green = HSBColor(hue: 1.0 / 3, saturation: 1, brightness: 1)
        #expect(green.hex == "00FF00")
        let blue = HSBColor(red: 0, green: 0, blue: 1)
        #expect(abs(blue.hue - 2.0 / 3) < 0.000001)
    }

    @Test func grayKeepsTheHueItWasGiven() {
        let gray = HSBColor(red: 0.5, green: 0.5, blue: 0.5, hue: 0.3)
        #expect(gray.hue == 0.3)
        #expect(gray.saturation == 0)
        #expect(HSBColor.fromHex("808080", alpha: 0.4, hue: 0.7)?.hue == 0.7)
        #expect(HSBColor.fromHex("808080", alpha: 0.4, hue: 0.7)?.alpha == 0.4)
    }
}

@MainActor
struct NavigatorSmallBoxTests {
    @Test func onlyABigEnoughBoxResizes() {
        #expect(CanvasNavigator.allowsResize(CGRect(x: 0, y: 0, width: 60, height: 40)))
        #expect(!CanvasNavigator.allowsResize(CGRect(x: 0, y: 0, width: 60, height: 10)))
        #expect(!CanvasNavigator.allowsResize(CGRect(x: 0, y: 0, width: 4, height: 4)))
    }
}

@MainActor
struct NavigatorShiftDragTests {
    @Test func shiftKeepsTheMainDirection() {
        #expect(CanvasNavigator.axisLocked(CGSize(width: 30, height: -8)) == CGSize(width: 30, height: 0))
        #expect(CanvasNavigator.axisLocked(CGSize(width: -5, height: 12)) == CGSize(width: 0, height: 12))
    }
}

@MainActor
struct DrawShapeToolTests {
    @Test func drawnShapeGoesInTheArtboardWhereTheDragBegan() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let board = try #require(document.artboards.first { !$0.isCanvas })
        let start = CGPoint(x: board.origin.x + 10, y: board.origin.y + 20)
        // Reaches past the artboard's edge, but began inside it.
        let rect = CGRect(x: start.x, y: start.y, width: board.size.width + 50, height: 40.4)

        undo.beginUndoGrouping()
        let id = try #require(document.addShape(.ellipse, in: rect, startingAt: start, undoManager: undo))
        undo.endUndoGrouping()

        let layer = try #require(document.layer(withID: id))
        #expect(layer.kind == .ellipse)
        #expect(layer.frame == CGRect(x: 10, y: 20, width: board.size.width + 50, height: 40))
        #expect(document.artboards.first { $0.id == board.id }?.layers.last?.id == id)
        #expect(document.selectedLayerID == id)
        #expect(undo.undoActionName == "Add Ellipse")
    }

    @Test func drawnShapeOutsideArtboardsIsLooseOnTheCanvas() throws {
        let document = DesignDocument()
        let start = CGPoint(x: -900, y: -900)
        let id = try #require(document.addShape(.rectangle, in: CGRect(origin: start, size: CGSize(width: 0.2, height: 30)),
                                                startingAt: start, undoManager: nil))
        let layer = try #require(document.layer(withID: id))
        // On the canvas board, which sits at the origin, so these are canvas positions.
        #expect(layer.frame == CGRect(x: -900, y: -900, width: 1, height: 30))
        #expect(document.artboards.first(where: \.isCanvas)?.layers.contains { $0.id == id } == true)
    }

    @Test func toolsMakeTheirShapes() {
        #expect(CanvasTool.rectangle.shapeKind == .rectangle)
        #expect(CanvasTool.oval.shapeKind == .ellipse)
        #expect(CanvasTool.frame.shapeKind == nil)
    }
}

@MainActor
struct ZoomToFitPageTests {
    @Test func asksToFitEverythingOnThePage() throws {
        let document = DesignDocument()
        document.addShape(.rectangle, in: CGRect(x: -500, y: -400, width: 50, height: 50),
                          startingAt: CGPoint(x: -500, y: -400), undoManager: nil)
        document.zoomToFitPage()
        let request = try #require(document.canvasZoom)
        #expect(request.rect == document.currentPage.contentBounds)
        #expect(request.rect.minX == -500 && request.rect.minY == -400)
    }
}

@MainActor
struct TextToolTests {
    private func addTyped(_ string: String, to document: DesignDocument, undo: UndoManager) throws -> Layer.ID {
        let board = try #require(document.artboards.first { !$0.isCanvas })
        undo.beginUndoGrouping()
        let id = try #require(document.addText(at: CGPoint(x: board.origin.x + 10, y: board.origin.y + 20), undoManager: undo))
        document.setEditingText(string)
        document.endEditingText()
        undo.endUndoGrouping()
        return id
    }

    @Test func newTextUsesTheSystemFontAndFitsItsWords() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = try addTyped("Hello", to: document, undo: undo)
        let layer = try #require(document.layer(withID: id))
        let style = try #require(layer.text)
        #expect(layer.kind == .text)
        #expect(style.fontFamily == nil)
        #expect(style.nsFont().familyName == NSFont.systemFont(ofSize: 12).familyName)
        #expect(layer.frame.origin == CGPoint(x: 10, y: 20))
        #expect(layer.frame.size == style.measuredSize())
        #expect(layer.frame.width > 20)
        #expect(document.editingTextID == nil)
        #expect(undo.undoActionName == "Add Text")
        undo.undo()
        #expect(document.layer(withID: id) == nil)
    }

    @Test func textLeftEmptyLeavesNoLayerAndNothingToUndo() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = try addTyped("  ", to: document, undo: undo)
        #expect(document.layer(withID: id) == nil)
        // The test's own undo group is all there is: no step was recorded in it.
        #expect(undo.undoActionName == "")
    }

    @Test func editingTextIsOneUndoStep() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = try addTyped("One", to: document, undo: undo)
        undo.beginUndoGrouping()
        document.beginEditingText(id, undoManager: undo)
        document.setEditingText("One two")
        document.setEditingText("One two three")
        document.selection = nil   // Clicking away finishes typing.
        undo.endUndoGrouping()
        #expect(document.layer(withID: id)?.text?.string == "One two three")
        #expect(undo.undoActionName == "Edit Text")
        undo.undo()
        #expect(document.layer(withID: id)?.text?.string == "One")
    }

    @Test func emptyingExistingTextDeletesItUndoably() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = try addTyped("Gone", to: document, undo: undo)
        undo.beginUndoGrouping()
        document.beginEditingText(id, undoManager: undo)
        document.setEditingText("")
        document.endEditingText()
        undo.endUndoGrouping()
        #expect(document.layer(withID: id) == nil)
        undo.undo()
        #expect(document.layer(withID: id)?.text?.string == "Gone")
    }

    @Test func autoHeightWrapsAtItsWidth() {
        var layer = Layer(name: "T", kind: .text, frame: CGRect(x: 0, y: 0, width: 60, height: 1), fill: .black,
                          text: TextStyle(string: "A few words that wrap", sizing: .autoHeight))
        layer.fitText()
        #expect(layer.frame.width == 60)
        let oneLine = TextStyle(string: "A").measuredSize().height
        #expect(layer.frame.height > oneLine * 1.5)
        // Bigger type makes a taller box.
        let before = layer.frame.height
        layer.updateText { $0.fontSize = 40 }
        #expect(layer.frame.height > before)
    }

    @Test func lineHeightAndNewLinesGrowTheBox() {
        let plain = TextStyle(string: "A\nB").measuredSize()
        let spaced = TextStyle(string: "A\nB", lineHeight: 60).measuredSize()
        #expect(spaced.height > plain.height)
        let trailing = TextStyle(string: "A\n").measuredSize()
        #expect(trailing.height > TextStyle(string: "A").measuredSize().height)
    }

    @Test func negativeLetterSpacingDrawsEveryLetterInsideTheBox() {
        for spacing in [0.0, -8, 12] as [CGFloat] {
            let style = TextStyle(string: "Welcome", fontSize: 120, weight: .black, letterSpacing: spacing)
            let layout = TextLayout(style: style, width: nil)
            let ink = layout.path.boundingRect
            #expect(layout.size == style.measuredSize())
            // The letters reach the box's right side, give or take the spacing after the last one.
            #expect(abs(ink.maxX - layout.size.width) <= abs(spacing) + 12)
            #expect(ink.minY >= -1)
            #expect(ink.maxY <= layout.size.height + 1)
        }
    }

    @Test func textStyleIsSaved() throws {
        let layer = Layer(name: "T", kind: .text, frame: CGRect(x: 1, y: 2, width: 3, height: 4), fill: .black,
                          text: TextStyle(string: "Hi", fontFamily: "Helvetica", fontSize: 31, weight: .bold, italic: true,
                                          alignment: .center, lineHeight: 40, letterSpacing: 1.5, sizing: .fixed))
        let data = try JSONEncoder().encode(layer)
        let decoded = try JSONDecoder().decode(Layer.self, from: data)
        #expect(decoded.text == layer.text)
        #expect(decoded.kind == .text)
    }
}

@MainActor
struct FigmaImportTests {
    private func commands(_ list: [(UInt8, [Float])]) -> Data {
        var data = Data()
        for (command, numbers) in list {
            data.append(command)
            for n in numbers { withUnsafeBytes(of: n.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        }
        return data
    }

    @Test func pathCommandsBecomeSubpaths() {
        let data = commands([(1, [0, 0]), (2, [10, 0]), (4, [12, 2, 12, 8, 10, 10]), (2, [0, 0]), (0, []),
                             (1, [20, 20]), (3, [25, 30, 30, 20])])
        let subpaths = FigmaImporter.subpaths(fromCommands: data)
        #expect(subpaths.count == 2)
        // The closing point repeats the first, so it's folded away.
        #expect(subpaths[0].isClosed)
        #expect(subpaths[0].nodes.map(\.point) == [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)])
        #expect(subpaths[0].nodes[1].handleOut == CGPoint(x: 12, y: 2))
        #expect(subpaths[0].nodes[2].handleIn == CGPoint(x: 12, y: 8))
        // A quadratic curve becomes the matching cubic one.
        #expect(!subpaths[1].isClosed)
        let out = try? #require(subpaths[1].nodes[0].handleOut)
        #expect(abs((out?.x ?? 0) - 23.333) < 0.01 && abs((out?.y ?? 0) - 26.667) < 0.01)
    }

    @Test func transformsBecomePositionTurnAndMirror() {
        let size = CGSize(width: 40, height: 20)
        let plain = FigmaImporter.place(CGAffineTransform(translationX: 5, y: 7), size: size)
        #expect(plain.frame == CGRect(x: 5, y: 7, width: 40, height: 20))
        #expect(plain.rotation == 0 && !plain.flipX)
        // Turned 90° clockwise around the top-left corner at (100, 0).
        let turned = FigmaImporter.place(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 100, ty: 0), size: size)
        #expect(abs(turned.rotation - 90) < 0.001)
        #expect(abs(turned.frame.midX - 90) < 0.001 && abs(turned.frame.midY - 20) < 0.001)
        let mirrored = FigmaImporter.place(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 40, ty: 0), size: size)
        #expect(mirrored.flipX && mirrored.rotation == 0)
        #expect(mirrored.frame == CGRect(x: 0, y: 0, width: 40, height: 20))
    }

    @Test func figmaStyleNamesBecomeWeights() {
        #expect(FigmaImporter.weight("Semi Bold") == .semibold)
        #expect(FigmaImporter.weight("SemiBold Italic") == .semibold)
        #expect(FigmaImporter.weight("Extra Bold") == .heavy)
        #expect(FigmaImporter.weight("ExtraLight") == .ultraLight)
        #expect(FigmaImporter.weight("Light Italic") == .light)
        #expect(FigmaImporter.weight("Bold") == .bold)
        #expect(FigmaImporter.weight("Book") == .regular)
    }

    @Test func notAFigmaFileSaysSo() {
        #expect(throws: FigmaFile.Failure.self) { try FigmaFile(data: Data("hello".utf8)) }
    }

    /// A real Figma file, when one has been put in the app's temporary folder.
    @Test func importsARealFigmaFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Figma.fig")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let start = Date()
        let result = try FigmaImporter.importFile(at: url)
        print("Figma import:", result.pages.map(\.name), result.report.artboardCount, "artboards,",
              result.report.layerCount, "layers,", result.images.count, "images in",
              String(format: "%.1f", Date().timeIntervalSince(start)), "s")
        print(FigmaImportSummary(report: result.report, pageCount: result.pages.count).message)
        #expect(result.pages.count >= 1)
        #expect(result.report.layerCount > 0)
        for page in result.pages {
            for board in page.artboards {
                // Every layer's group exists on its artboard, and groups' parents do too.
                let groups = Set(board.groups.map(\.id))
                #expect(board.layers.allSatisfy { $0.groupID.map(groups.contains) ?? true })
                #expect(board.groups.allSatisfy { $0.parentID.map(groups.contains) ?? true })
                #expect(board.layers.allSatisfy { $0.imageID.map { result.images[$0] != nil } ?? true })
            }
        }
        let document = DesignDocument()
        document.addImportedPages(result.pages, images: result.images, undoManager: nil)
        #expect(document.currentPage.id == result.pages.first?.id)
        // Survives saving and reading back.
        let data = try JSONEncoder().encode(document.file)
        let reread = try DesignFile.decoded(from: data)
        #expect(reread.pages.count == document.pages.count)
    }
}

struct CanvasSpeedTests {
    /// The one-pass sets agree with asking about each shape, through nested groups.
    @Test func hiddenAndLockedSetsMatchPerLayerChecks() {
        let outer = LayerGroup(name: "Outer", isHidden: true)
        let inner = LayerGroup(name: "Inner", parentID: outer.id, isLocked: true)
        let free = LayerGroup(name: "Free")
        var a = Layer(name: "A", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        a.groupID = inner.id
        var b = Layer(name: "B", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        b.groupID = free.id
        b.isLocked = true
        var c = Layer(name: "C", kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        c.isHidden = true
        let d = Layer(name: "D", kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .red)
        let board = Artboard(name: "Board", size: CGSize(width: 100, height: 100), layers: [a, b, c, d], groups: [outer, inner, free])
        #expect(board.hiddenLayerIDs == Set(board.layers.filter { board.isHidden($0.id) }.map(\.id)))
        #expect(board.lockedLayerIDs == Set(board.layers.filter { board.isLocked($0.id) }.map(\.id)))
        #expect(board.hiddenLayerIDs == [a.id, c.id])
        #expect(board.lockedLayerIDs == [a.id, b.id])
        #expect(board.visibleLayers.map(\.id) == [b.id, d.id])
    }

    /// Laying the same text out twice gives the same result, from the cache the second time.
    @Test func cachedTextLayoutMatchesFreshOne() {
        let style = TextStyle(string: "Hello there")
        let fresh = TextLayout(style: style, width: 40)
        let first = TextLayout.cached(style: style, width: 40)
        let second = TextLayout.cached(style: style, width: 40)
        #expect(first.size == fresh.size && second.size == fresh.size)
        #expect(TextLayout.cached(style: style, width: nil).size != first.size)
    }
}

struct FlatClickTests {
    /// A click finds the topmost showing, unlocked shape, in its turned box.
    @Test func layerAtPointFindsTopmostShape() {
        let bottom = Layer(name: "Bottom", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .red)
        let top = Layer(name: "Top", kind: .rectangle, frame: CGRect(x: 40, y: 40, width: 20, height: 20), fill: .red)
        var hidden = Layer(name: "Hidden", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .red)
        hidden.isHidden = true
        var turned = Layer(name: "Turned", kind: .rectangle, frame: CGRect(x: 150, y: 0, width: 100, height: 10), fill: .red)
        turned.rotation = 90
        let board = Artboard(name: "Board", size: CGSize(width: 300, height: 300), layers: [bottom, top, hidden, turned])
        #expect(board.layer(at: CGPoint(x: 50, y: 50))?.id == top.id)
        #expect(board.layer(at: CGPoint(x: 10, y: 10))?.id == bottom.id)
        #expect(board.layer(at: CGPoint(x: 200, y: 40))?.id == turned.id)
        #expect(board.layer(at: CGPoint(x: 240, y: 5)) == nil)
    }
}

@MainActor
struct ComponentTests {
    /// A document whose first frame's first two layers became a component.
    func documentWithComponent() throws -> (DesignDocument, Artboard.ID, Layer.ID) {
        let document = DesignDocument()
        let ids = Array(document.artboards[0].layers.prefix(2).map(\.id))
        let component = try #require(document.createComponent(from: Set(ids), undoManager: nil))
        let instance = try #require(document.artboards[0].layers.first { $0.kind == .instance })
        return (document, component, instance.id)
    }

    @Test func creatingAComponentMovesTheLayersAndLeavesAnInstance() throws {
        let document = DesignDocument()
        let originals = Array(document.artboards[0].layers.prefix(2))
        let bounds = originals.map(\.frame).reduce(originals[0].frame) { $0.union($1) }
        let (made, component, instanceID) = (document, try #require(document.createComponent(
            from: Set(originals.map(\.id)), undoManager: nil)), document.selectedItemIDs.first)
        let board = try #require(made.componentsPage?.frames.first { $0.id == component })
        #expect(board.layers.count == 2)
        #expect(board.size == bounds.size)
        let instance = try #require(made.artboards[0].layers.first { $0.id == instanceID })
        #expect(instance.kind == .instance)
        #expect(instance.componentID == component)
        #expect(instance.frame == bounds)
        #expect(!made.artboards[0].layers.contains { originals.map(\.id).contains($0.id) })
    }

    @Test func instancesStretchTheirComponentAndApplyTheirChanges() throws {
        let (document, component, instanceID) = try documentWithComponent()
        let board = try #require(document.componentLibrary.boards[component])
        var instance = try #require(document.layer(withID: instanceID))
        instance.frame.size = CGSize(width: board.size.width * 2, height: board.size.height)
        let first = board.layers[0]
        instance.overrides[first.id.uuidString] = LayerOverride(isHidden: true, fill: Color.red.resolve(in: EnvironmentValues()))
        let contents = try #require(document.componentLibrary.contents(of: instance))
        #expect(contents.size == instance.frame.size)
        #expect(contents.layers[0].frame.width == first.frame.width * 2)
        #expect(contents.layers[0].frame.minX == first.frame.minX * 2)
        #expect(contents.layers[0].isHidden)
        #expect(contents.layers[0].fill.resolve(in: EnvironmentValues()) == Color.red.resolve(in: EnvironmentValues()))
        #expect(contents.layers[1] .isHidden == board.layers[1].isHidden)
    }

    @Test func insertingPlacesAnotherInstance() throws {
        let (document, component, _) = try documentWithComponent()
        let id = try #require(document.insertInstance(of: component, canvasMiddle: .zero, undoManager: nil))
        #expect(document.layer(withID: id)?.componentID == component)
        #expect(document.artboards.flatMap(\.layers).filter { $0.componentID == component }.count == 2)
    }

    @Test func detachingGivesAGroupOfCopies() throws {
        let (document, component, instanceID) = try documentWithComponent()
        let componentLayers = try #require(document.componentLibrary.boards[component]).layers
        let group = try #require(document.detachInstance(instanceID, undoManager: nil))
        let artboard = document.artboards[0]
        #expect(artboard.group(withID: group) != nil)
        let members = artboard.layers.filter { $0.groupID == group }
        #expect(members.count == componentLayers.count)
        #expect(Set(members.map(\.id)).isDisjoint(with: componentLayers.map(\.id)))
        #expect(!artboard.layers.contains { $0.kind == .instance })
    }

    @Test func instancesSurviveSaving() throws {
        let (document, component, instanceID) = try documentWithComponent()
        let key = try #require(document.componentLibrary.boards[component]?.layers.first?.id.uuidString)
        document.updateLayer(instanceID, actionName: "", undoManager: nil) {
            $0.overrides[key] = LayerOverride(isHidden: true)
        }
        let file = document.file
        #expect(file.version == 3)
        let loaded = DesignDocument.untitled()
        loaded.load(try DesignFile.decoded(from: file.encoded()))
        let instance = try #require(loaded.layer(withID: instanceID))
        #expect(instance.componentID == component)
        #expect(instance.overrides[key]?.isHidden == true)
        #expect(loaded.isComponent(component))
    }
}

@MainActor
struct FigmaComponentImportTests {
    static func guid(_ local: Int) -> KiwiValue { .object(["sessionID": .int(1), "localID": .int(local)]) }

    static func solid(_ r: Double, _ g: Double, _ b: Double) -> KiwiValue {
        .array([.object(["type": .string("SOLID"), "color": .object(["r": .double(r), "g": .double(g), "b": .double(b), "a": .double(1)])])])
    }

    static func node(_ id: Int, parent: Int?, _ type: String, _ name: String, x: Double = 0, y: Double = 0,
                     w: Double = 0, h: Double = 0, position: String = "a", extra: [String: KiwiValue] = [:]) -> KiwiValue {
        var fields: [String: KiwiValue] = [
            "guid": guid(id), "type": .string(type), "name": .string(name),
            "size": .object(["x": .double(w), "y": .double(h)]),
            "transform": .object(["m00": .double(1), "m11": .double(1), "m02": .double(x), "m12": .double(y)]),
        ]
        if let parent { fields["parentIndex"] = .object(["guid": guid(parent), "position": .string(position)]) }
        return .object(fields.merging(extra) { _, new in new })
    }

    static func override(_ path: [Int], _ changes: [String: KiwiValue]) -> KiwiValue {
        .object(changes.merging(["guidPath": .object(["guids": .array(path.map(guid))])]) { _, new in new })
    }

    static func instance(of symbol: Int, overrides: [KiwiValue]) -> [String: KiwiValue] {
        ["symbolData": .object(["symbolID": guid(symbol), "symbolOverrides": .array(overrides)])]
    }

    /// A Button component (a red background and a blue dot), a Card component holding a
    /// Button, and on the page a Button with a green dot and a Card whose button hides its dot.
    static func importFile() -> FigmaImportResult {
        let nodes: [KiwiValue] = [
            node(0, parent: nil, "DOCUMENT", "Document"),
            node(1, parent: 0, "CANVAS", "Page 1"),
            node(10, parent: 1, "SYMBOL", "Button", w: 100, h: 40, position: "a"),
            node(11, parent: 10, "RECTANGLE", "Background", w: 100, h: 40, position: "a", extra: ["fillPaints": solid(1, 0, 0)]),
            node(12, parent: 10, "RECTANGLE", "Dot", x: 10, y: 10, w: 20, h: 20, position: "b", extra: ["fillPaints": solid(0, 0, 1)]),
            node(20, parent: 1, "SYMBOL", "Card", x: 0, y: 100, w: 200, h: 100, position: "b"),
            node(21, parent: 20, "INSTANCE", "Button", x: 10, y: 10, w: 100, h: 40, extra: instance(of: 10, overrides: [])),
            node(30, parent: 1, "INSTANCE", "Green Button", x: 300, y: 0, w: 100, h: 40, position: "c",
                 extra: instance(of: 10, overrides: [override([12], ["fillPaints": solid(0, 1, 0)])])),
            node(40, parent: 1, "INSTANCE", "Plain Card", x: 300, y: 100, w: 200, h: 100, position: "d",
                 extra: instance(of: 20, overrides: [override([21, 12], ["visible": .bool(false)])])),
        ]
        var importer = FigmaImporter(file: FigmaFile(document: .object(["nodeChanges": .array(nodes)])))
        return importer.run()
    }

    @Test func componentsBecomeFramesForTheComponentsCanvas() {
        let result = Self.importFile()
        #expect(result.components.map(\.name) == ["Button", "Card"])
        #expect(result.report.componentCount == 2)
        let card = result.components[1]
        let nested = card.layers.first { $0.kind == .instance }
        #expect(nested?.componentID == result.components[0].id)
    }

    @Test func instancesStayLinkedAndKeepWhatTheyChange() throws {
        let result = Self.importFile()
        let library = ComponentLibrary(boards: Dictionary(uniqueKeysWithValues: result.components.map { ($0.id, $0) }))
        let button = result.components[0], card = result.components[1]
        let dot = try #require(button.layers.first { $0.name == "Dot" })
        let nested = try #require(card.layers.first { $0.kind == .instance })
        let page = try #require(result.pages.first)
        let instances = page.artboards.flatMap(\.layers).filter { $0.kind == .instance }

        let green = try #require(instances.first { $0.name == "Green Button" })
        #expect(green.componentID == button.id)
        #expect(green.overrides.count == 1)
        let shown = try #require(library.contents(of: green)?.layers.first { $0.name == "Dot" })
        #expect(shown.fill.resolve(in: EnvironmentValues()) == Color(.sRGB, red: 0, green: 1, blue: 0).resolve(in: EnvironmentValues()))

        let plain = try #require(instances.first { $0.name == "Plain Card" })
        #expect(plain.componentID == card.id)
        #expect(plain.overrides.keys.sorted() == [nested.id.uuidString + "/" + dot.id.uuidString])
        #expect(plain.overrides.values.first?.isHidden == true)
        // The components placed on the page are instances of themselves, unchanged.
        let placed = instances.filter { $0.name == "Button" || $0.name == "Card" }
        #expect(placed.count == 2)
        #expect(placed.allSatisfy { $0.overrides.isEmpty })
    }

    @Test func importingPutsComponentsOnTheComponentsCanvas() {
        let result = Self.importFile()
        let document = DesignDocument()
        document.addImportedPages(result.pages, components: result.components, images: result.images, undoManager: nil)
        #expect(document.componentsPage?.frames.map(\.name) == ["Button", "Card"])
        #expect(document.pages.last?.holdsComponents == true)
        let frames = document.componentsPage?.frames ?? []
        #expect(frames[1].origin.x > frames[0].canvasFrame.maxX)
    }
}

@MainActor
struct RenameInPanelTests {
    @Test func renamesArtboardsGroupsAndLayersUndoably() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        let artboard = document.artboards[0].id
        let layers = document.artboards[0].layers.map(\.id)
        let group = try #require(document.group([layers[0]], undoManager: nil))
        document.renameItem(artboard, to: "Home", undoManager: undo)
        document.renameItem(group, to: "Header", undoManager: undo)
        document.renameItem(layers[1], to: "Logo", undoManager: undo)
        #expect(document.artboard(withID: artboard)?.name == "Home")
        #expect(document.artboards[0].group(withID: group)?.name == "Header")
        #expect(document.layer(withID: layers[1])?.name == "Logo")
        undo.undo()
        #expect(document.layer(withID: layers[1])?.name != "Logo")
    }

    @Test func endingAnOldRenameLeavesANewOneAlone() {
        let document = DesignDocument()
        let first = UUID(), second = UUID()
        document.renamingID = second
        document.endRenaming(first)
        #expect(document.renamingID == second)
        document.endRenaming(second)
        #expect(document.renamingID == nil)
    }
}

@MainActor
struct LookupSpeedTests {
    /// A big canvas listed before the one being worked on, like a file with an old
    /// archive canvas at the top: finding the selected shape doesn't wade through it.
    @Test func lookupsOnTheCurrentCanvasSkipEarlierBigOnes() throws {
        let document = DesignDocument()
        let current = document.currentPageID
        let target = try #require(document.artboards[0].layers.first?.id)
        let filler = (0..<20_000).map { i in
            Layer(name: "Old \(i)", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .gray)
        }
        let big = Page(name: "OLD", artboards: [Artboard(name: "Archive", size: CGSize(width: 100, height: 100), layers: filler)])
        document.pages.insert(big, at: 0)
        document.showPage(current)
        document.selectedItemIDs = [target]

        #expect(document.pageSearchOrder.first == document.currentPageIndex)
        let start = Date()
        for _ in 0..<2_000 {
            _ = document.selectedLayerID
            _ = document.focusedArtboardID
        }
        // Scanning 20,000 shapes each time would take seconds.
        #expect(Date().timeIntervalSince(start) < 0.5)
        #expect(document.selectedLayerID == target)
        // Shapes on other canvases are still found.
        #expect(document.layer(withID: filler[19_999].id) != nil)
    }
}

@MainActor
struct InsertComponentTests {
    @Test func insertsIntoTheFrameUnderThePointOrLooseOnTheCanvas() throws {
        let (document, component, _) = try ComponentTests().documentWithComponent()
        let size = try #require(document.componentLibrary.boards[component]).size
        let frame = document.frames[0]
        let inside = CGPoint(x: frame.canvasFrame.midX, y: frame.canvasFrame.midY)
        let id = try #require(document.insertInstance(of: component, at: inside, undoManager: nil))
        let placed = try #require(frame.id == document.locate(layer: id).map { document.pages[$0.page].artboards[$0.artboard].id } ? document.layer(withID: id) : nil)
        #expect(abs(placed.frame.midX - frame.size.width / 2) <= 1)
        #expect(placed.frame.size == size)
        #expect(document.selectedLayerID == id)

        let outside = CGPoint(x: frame.canvasFrame.maxX + 500, y: frame.canvasFrame.minY)
        let loose = try #require(document.insertInstance(of: component, at: outside, undoManager: nil))
        let (p, a, _) = try #require(document.locate(layer: loose))
        #expect(document.pages[p].artboards[a].isCanvas)
        #expect(abs((document.layer(withID: loose)?.frame.midX ?? 0) - outside.x) <= 1)
    }

    @Test func browserSectionsFollowFolderNamesAndSearch() {
        let boards = ["Buttons / Primary", "Buttons / Secondary", "Logo", "Cards / Big"].map {
            Artboard(name: $0, size: CGSize(width: 10, height: 10), layers: [])
        }
        let sections = ComponentBrowser.sections(boards, matching: "")
        #expect(sections.map(\.title) == ["", "Buttons", "Cards"])
        #expect(sections[1].components.compactMap { sections[1].names[$0.id] } == ["Primary", "Secondary"])
        #expect(ComponentBrowser.sections(boards, matching: "prim").map(\.title) == ["Buttons"])
    }
}

@MainActor
struct GradientTests {
    private let black = VectorColor(red: 0, green: 0, blue: 0)
    private let white = VectorColor(red: 1, green: 1, blue: 1)

    private func blackToWhite() -> LayerGradient {
        LayerGradient(stops: [.init(location: 0, color: black), .init(location: 1, color: white)])
    }

    @Test func aSolidColorFadesAwayLeftToRight() {
        let gradient = LayerGradient.fading(Color(.sRGB, red: 1, green: 0, blue: 0))
        #expect(gradient.kind == .linear)
        #expect(gradient.start == CGPoint(x: 0, y: 0.5) && gradient.end == CGPoint(x: 1, y: 0.5))
        #expect(gradient.sortedStops.map(\.color.alpha) == [1, 0])
        #expect(gradient.sortedStops.map(\.color.red) == [1, 1])
    }

    @Test func colorsBlendBetweenStops() {
        let gradient = blackToWhite()
        #expect(gradient.color(at: 0.25).red == 0.25)
        #expect(gradient.color(at: -1) == black)
        #expect(gradient.color(at: 2) == white)
    }

    @Test func addingAStopGoesHalfwayToTheNextInTheColorThere() {
        var gradient = blackToWhite()
        let added = gradient.addStop(after: 0)
        #expect(gradient.stops[added].location == 0.5)
        #expect(gradient.stops[added].color.red == 0.5)
        #expect(gradient.stopOrder == [0, added, 1])
        // After the last stop, it goes halfway back to the one before.
        let back = gradient.addStop(after: 1)
        #expect(gradient.stops[back].location == 0.75)
    }

    @Test func flippingAndTurning() {
        let gradient = blackToWhite()
        #expect(gradient.reversed().sortedStops.map(\.color) == [white, black])
        let turned = gradient.turnedClockwise()
        // Left to right becomes top to bottom.
        #expect(turned.start == CGPoint(x: 0.5, y: 0) && turned.end == CGPoint(x: 0.5, y: 1))
        #expect(turned.turnedClockwise().turnedClockwise().turnedClockwise() == gradient)
    }

    @Test func gradientsSaveAndOpenWithTheLayer() throws {
        var layer = Layer(name: "Box", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 50), fill: .red)
        var gradient = blackToWhite()
        gradient.kind = .radial
        gradient.start = CGPoint(x: 0.25, y: 0.4)
        gradient.end = CGPoint(x: 1.2, y: -0.1)
        layer.gradient = gradient
        let decoded = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(decoded.gradient == gradient)

        // Solid shapes save as before, without one.
        layer.gradient = nil
        let solid = try JSONEncoder().encode(layer)
        #expect(!String(decoding: solid, as: UTF8.self).contains("gradient"))
    }

    @Test func flatDrawingPaintsTheGradientWhereItRuns() throws {
        var layer = Layer(name: "Box", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 10), fill: .red)
        layer.gradient = blackToWhite()
        let context = try #require(CGContext(
            data: nil, width: 100, height: 10, bitsPerComponent: 8, bytesPerRow: 400,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // y down, as the canvas draws.
        context.translateBy(x: 0, y: 10)
        context.scaleBy(x: 1, y: -1)
        LayerDrawing.draw(layer, images: [:], in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func red(x: Int) -> UInt8 { pixels[5 * 400 + x * 4] }
        #expect(red(x: 2) < 20)
        #expect(red(x: 97) > 235)
        #expect(red(x: 50) > 100 && red(x: 50) < 155)
    }

    @Test func vectorsPaintTheirFilledShapesWithTheGradient() throws {
        // Two filled squares side by side, red and green, with a black stroke-only line
        // that a gradient leaves alone.
        func square(_ x: CGFloat, _ fill: VectorColor) -> VectorShape {
            VectorShape(subpaths: [VectorSubpath(nodes: [
                VectorNode(point: CGPoint(x: x, y: 0)), VectorNode(point: CGPoint(x: x + 50, y: 0)),
                VectorNode(point: CGPoint(x: x + 50, y: 10)), VectorNode(point: CGPoint(x: x, y: 10)),
            ], isClosed: true)], fill: fill)
        }
        var layer = Layer(name: "Vector", kind: .vector, frame: CGRect(x: 0, y: 0, width: 100, height: 10), fill: .black)
        layer.vector = VectorGraphic(shapes: [square(0, VectorColor(red: 1, green: 0, blue: 0)),
                                              square(50, VectorColor(red: 0, green: 1, blue: 0))],
                                     size: CGSize(width: 100, height: 10))
        #expect(layer.canHaveGradient)
        layer.gradient = blackToWhite()
        let context = try #require(CGContext(
            data: nil, width: 100, height: 10, bitsPerComponent: 8, bytesPerRow: 400,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: 10)
        context.scaleBy(x: 1, y: -1)
        LayerDrawing.draw(layer, images: [:], in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func rgb(x: Int) -> (UInt8, UInt8) { (pixels[5 * 400 + x * 4], pixels[5 * 400 + x * 4 + 1]) }
        // One gradient across both squares, black to white, in place of red and green.
        #expect(rgb(x: 2).0 < 20 && rgb(x: 2).1 < 20)
        #expect(rgb(x: 97).0 > 235 && rgb(x: 97).1 > 235)
        // Back to solid, each square has its own color again.
        layer.activeGradient = nil
        context.clear(CGRect(x: 0, y: 0, width: 100, height: 10))
        LayerDrawing.draw(layer, images: [:], in: context)
        #expect(rgb(x: 25).0 > 235 && rgb(x: 25).1 < 20)
        #expect(rgb(x: 75).0 < 20 && rgb(x: 75).1 > 235)
    }

    @Test func switchingToSolidKeepsTheGradientForLater() throws {
        var layer = Layer(name: "Box", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 50), fill: .red)
        var gradient = blackToWhite()
        gradient.end = CGPoint(x: 0.3, y: 0.9)
        layer.activeGradient = gradient
        layer.activeGradient = nil
        #expect(layer.activeGradient == nil)
        #expect(layer.gradient == gradient)

        // Kept through saving, too.
        let reopened = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(reopened.activeGradient == nil)
        #expect(reopened.gradient == gradient)

        layer.activeGradient = layer.gradient
        #expect(layer.activeGradient == gradient)
        #expect(!layer.solidFill)
    }

    @Test func handlesGoAwayWhenSomethingElseIsSelected() throws {
        let document = DesignDocument()
        let ids = document.artboards[0].layers.map(\.id)
        document.selectedLayerID = ids[0]
        document.editingGradientID = ids[0]
        document.selectedLayerID = ids[0]
        #expect(document.editingGradientID == ids[0])
        document.selectedLayerID = ids[1]
        #expect(document.editingGradientID == nil)
    }
}

@MainActor
struct SavedGradientTests {
    private let gradient = LayerGradient(
        kind: .radial,
        stops: [.init(location: 0, color: VectorColor(red: 1, green: 0.5, blue: 0, alpha: 1)),
                .init(location: 1, color: VectorColor(red: 0, green: 0, blue: 1, alpha: 0.2))],
        start: CGPoint(x: 0.25, y: 0.75), end: CGPoint(x: 1, y: 0))

    /// Colors come back from hex to the nearest 1/255.
    private func close(_ a: LayerGradient, _ b: LayerGradient) -> Bool {
        a.kind == b.kind && a.start == b.start && a.end == b.end && a.stops.count == b.stops.count
            && zip(a.sortedStops, b.sortedStops).allSatisfy { x, y in
                x.location == y.location
                    && [x.color.red - y.color.red, x.color.green - y.color.green, x.color.blue - y.color.blue,
                        x.color.alpha - y.color.alpha].allSatisfy { abs($0) <= 0.5 / 255 }
            }
    }

    @Test func gradientFilesRoundTrip() throws {
        let data = try GradientFile(name: "Sunset", gradient: gradient).encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"color\" : \"#FF8000FF\""))
        #expect(text.contains("\"type\" : \"radial\""))
        let read = try GradientFile.read(data)
        #expect(read.name == "Sunset")
        #expect(close(read.gradient, gradient))
    }

    @Test func handWrittenFilesWithShortColorsRead() throws {
        let text = """
        { "format": "LayerCake Gradient", "version": 1, "name": "Two", "type": "linear",
          "start": [0, 0], "end": [0, 1],
          "stops": [ { "position": 0, "color": "ff0000" }, { "position": 1, "color": "#0000FF80" } ] }
        """
        let read = try GradientFile.read(Data(text.utf8))
        #expect(read.gradient.sortedStops.map(\.color.red) == [1, 0])
        #expect(abs(read.gradient.sortedStops[1].color.alpha - 128.0 / 255) < 0.001)
    }

    @Test func badFilesSayWhy() {
        #expect(throws: GradientFileError.self) { try GradientFile.read(Data("hello".utf8)) }
        let oneStop = """
        { "format": "LayerCake Gradient", "version": 1, "name": "x", "type": "linear", "start": [0,0], "end": [1,0],
          "stops": [ { "position": 0, "color": "#000000" } ] }
        """
        #expect(throws: GradientFileError.self) { try GradientFile.read(Data(oneStop.utf8)) }
        let badColor = oneStop.replacingOccurrences(of: "\"#000000\" }", with: "\"#000000\" }, { \"position\": 1, \"color\": \"blue\" }")
        #expect(throws: GradientFileError.self) { try GradientFile.read(Data(badColor.utf8)) }
    }

    @Test func savedGradientsGoInTheFileAndUndo() throws {
        let document = DesignDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        for _ in 0..<2 {
            undo.beginUndoGrouping()
            document.saveGradient(gradient, undoManager: undo)
            undo.endUndoGrouping()
        }
        #expect(document.savedGradients.map(\.name) == ["Gradient 1", "Gradient 2"])

        let reopened = DesignDocument()
        reopened.load(try DesignFile.decoded(from: document.file.encoded()))
        #expect(reopened.savedGradients == document.savedGradients)

        undo.undo()
        #expect(document.savedGradients.map(\.name) == ["Gradient 1"])
        // Files without any leave them out.
        #expect(DesignDocument().file.gradients == nil)
    }
}

struct PaletteDockTests {
    @Test func heightLeavesTheDesignPanelRoom() {
        // A tall window takes the height asked for.
        #expect(PaletteHeight.clamped(440, column: 1000) == 440)
        // A short one keeps the Design panel its least, with the gap between them.
        #expect(PaletteHeight.clamped(440, column: 500) == 500 - PaletteHeight.minimumDesignPanel - 8)
        // The palette never goes below its own least.
        #expect(PaletteHeight.clamped(40, column: 1000) == PaletteHeight.minimum)
        #expect(PaletteHeight.clamped(440, column: 200) == PaletteHeight.minimum)
    }
}
