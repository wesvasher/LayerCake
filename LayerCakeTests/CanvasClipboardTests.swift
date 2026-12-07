import AppKit
import Foundation
import Testing
@testable import LayerCake

/// Selecting frames and loose shapes together, and deleting, copying and pasting them.
@MainActor
struct CanvasClipboardTests {
    /// The sample frame (60, 80, 800×600), a second frame right of it at x 960, and a
    /// loose square below them at (100, 800).
    private func makeDocument() -> (DesignDocument, first: Artboard.ID, second: Artboard.ID, loose: Layer.ID) {
        let document = DesignDocument()
        let first = document.frames[0].id
        let second = document.addArtboard(undoManager: nil)
        let loose = document.addShape(.rectangle, in: CGRect(x: 100, y: 800, width: 50, height: 50),
                                      startingAt: CGPoint(x: 125, y: 825), undoManager: nil)!
        document.selection = nil
        return (document, first, second, loose)
    }

    private func scratchPasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("LayerCakeTests-\(UUID().uuidString)"))
    }

    @Test func aSelectionIsNothingItemsAFrameOrAMix() {
        let frame = UUID(), other = UUID(), item = UUID()
        #expect(Selection(frames: [], items: []) == nil)
        #expect(Selection(frames: [], items: [item]) == .items([item]))
        #expect(Selection(frames: [frame], items: []) == .artboard(frame))
        #expect(Selection(frames: [frame, other], items: []) == .multiple(frames: [frame, other], items: []))
        #expect(Selection(frames: [frame], items: [item]) == .multiple(frames: [frame], items: [item]))
    }

    @Test func aBoxPicksTheFramesAndLooseShapesItTouches() {
        let (document, first, second, loose) = makeDocument()
        let hits = document.marqueeHits(CGRect(x: 0, y: 0, width: 1000, height: 1000))
        #expect(hits.frames == [first, second])
        #expect(hits.items == [loose])
        // A box over the empty canvas below the frames picks only the square.
        #expect(document.marqueeHits(CGRect(x: 90, y: 790, width: 20, height: 20)) == ([], [loose]))
        #expect(document.marqueeHits(CGRect(x: 2000, y: 2000, width: 10, height: 10)) == ([], []))
    }

    @Test func aBoxSkipsHiddenAndLockedShapes() {
        let (document, _, _, loose) = makeDocument()
        document.setLocked(loose, true, undoManager: nil)
        #expect(document.marqueeHits(CGRect(x: 90, y: 790, width: 20, height: 20)).items.isEmpty)
        document.setLocked(loose, false, undoManager: nil)
        document.setHidden(loose, true, undoManager: nil)
        #expect(document.marqueeHits(CGRect(x: 90, y: 790, width: 20, height: 20)).items.isEmpty)
    }

    @Test func selectAllPicksEveryFrameAndLooseShape() {
        let (document, first, second, loose) = makeDocument()
        document.selectAll()
        #expect(document.selection == .multiple(frames: [first, second], items: [loose]))
        #expect(document.selectedFrameIDs == [first, second])
        #expect(document.highlightedItemIDs == [loose])
        // Escape steps out to nothing.
        document.selectParent()
        #expect(document.selection == nil)
    }

    @Test func deletingFramesAndLooseShapesIsOneUndoStep() {
        let (document, first, second, loose) = makeDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        document.selection = .multiple(frames: [first, second], items: [loose])
        undo.beginUndoGrouping()
        document.deleteSelection(undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.frames.isEmpty)
        #expect(document.layer(withID: loose) == nil)
        #expect(document.selection == nil)
        undo.undo()
        #expect(document.frames.map(\.id) == [first, second])
        #expect(document.layer(withID: loose) != nil)
        #expect(document.selection == .multiple(frames: [first, second], items: [loose]))
    }

    @Test func deletingALoneFrame() {
        let (document, first, second, _) = makeDocument()
        document.selection = .artboard(first)
        document.deleteSelection(undoManager: nil)
        #expect(document.frames.map(\.id) == [second])
    }

    @Test func framesAndShapesPasteOntoAnotherCanvasInTheSamePlaces() throws {
        let (document, first, second, loose) = makeDocument()
        let original = document.artboard(withID: first)!
        document.selection = .multiple(frames: [first, second], items: [loose])
        let pasteboard = scratchPasteboard()
        #expect(document.copySelection(to: pasteboard))

        let page = document.addPage(undoManager: nil)
        document.showPage(page)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(document.pasteFromPasteboard(pasteboard, visibleRect: nil, undoManager: undo))
        undo.endUndoGrouping()

        let pasted = document.frames
        #expect(pasted.count == 2)
        #expect(pasted.map(\.name) == [original.name, document.artboard(withID: second)!.name])
        #expect(pasted[0].canvasFrame == original.canvasFrame)
        #expect(!pasted.contains { $0.id == first || $0.id == second })
        // The frame's layers come along, with new IDs.
        #expect(pasted[0].layers.count == original.layers.count)
        #expect(Set(pasted[0].layers.map(\.id)).isDisjoint(with: original.layers.map(\.id)))
        let square = try #require(document.canvasBoard?.layers.first)
        #expect(square.id != loose)
        #expect(square.frame == CGRect(x: 100, y: 800, width: 50, height: 50))
        #expect(document.selection == .multiple(frames: Set(pasted.map(\.id)), items: [square.id]))

        undo.undo()
        #expect(document.frames.isEmpty)
        #expect(document.canvasBoard?.layers.isEmpty ?? true)
        // The originals are untouched.
        document.showPage(document.pages[0].id)
        #expect(document.frames.map(\.id) == [first, second])
    }

    @Test func pastingWhereTheOriginalsAreSitsALittleOff() throws {
        let (document, first, _, loose) = makeDocument()
        let original = document.artboard(withID: first)!
        document.selection = .multiple(frames: [first], items: [loose])
        let clip = try #require(document.clipping())
        document.paste(clip, undoManager: nil)
        let copy = try #require(document.frames.last)
        #expect(copy.origin == CGPoint(x: original.origin.x + 10, y: original.origin.y + 10))
        #expect(document.canvasBoard?.layers.last?.frame.origin == CGPoint(x: 110, y: 810))
    }

    @Test func pastingOutOfSightCentresInTheView() throws {
        let (document, _, _, loose) = makeDocument()
        document.selection = .items([loose])
        let clip = try #require(document.clipping())
        let page = document.addPage(undoManager: nil)
        document.showPage(page)
        document.paste(clip, visibleRect: CGRect(x: 5000, y: 5000, width: 1000, height: 1000), undoManager: nil)
        #expect(document.canvasBoard?.layers.first?.frame == CGRect(x: 5475, y: 5475, width: 50, height: 50))
        #expect(document.selectedItemIDs.count == 1)
    }

    @Test func shapesCopiedOutOfAFramePasteLooseInTheirCanvasPlaces() throws {
        let (document, first, _, _) = makeDocument()
        let frame = document.artboard(withID: first)!
        let layer = frame.layers[0]
        document.selectedItemIDs = [layer.id]
        let clip = try #require(document.clipping())
        let page = document.addPage(undoManager: nil)
        document.showPage(page)
        document.paste(clip, undoManager: nil)
        let pasted = try #require(document.canvasBoard?.layers.first)
        #expect(pasted.frame.origin == CGPoint(x: frame.origin.x + layer.frame.minX, y: frame.origin.y + layer.frame.minY))
    }

    @Test func groupsComeAlongWhole() throws {
        let (document, _, _, loose) = makeDocument()
        let other = document.addShape(.ellipse, in: CGRect(x: 200, y: 800, width: 50, height: 50),
                                      startingAt: CGPoint(x: 225, y: 825), undoManager: nil)!
        let group = try #require(document.group([loose, other], undoManager: nil))
        document.selection = .items([group])
        let clip = try #require(document.clipping())
        let page = document.addPage(undoManager: nil)
        document.showPage(page)
        document.paste(clip, undoManager: nil)
        let board = try #require(document.canvasBoard)
        #expect(board.groups.count == 1)
        #expect(board.groups[0].id != group)
        #expect(board.layers.count == 2)
        #expect(board.layers.allSatisfy { $0.groupID == board.groups[0].id })
        #expect(document.selection == .items([board.groups[0].id]))
    }

    @Test func cutCopiesThenDeletes() throws {
        let (document, first, _, _) = makeDocument()
        document.selection = .artboard(first)
        let pasteboard = scratchPasteboard()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        document.cutSelection(to: pasteboard, undoManager: undo)
        undo.endUndoGrouping()
        #expect(undo.undoActionName == "Cut")
        #expect(document.artboard(withID: first) == nil)
        #expect(document.pasteFromPasteboard(pasteboard, visibleRect: nil, undoManager: nil))
        #expect(document.frames.count == 2)
    }

    @Test func imagesTravelWithTheirLayers() throws {
        let (document, first, _, _) = makeDocument()
        let imageID = UUID()
        document.images[imageID] = ImageAsset(data: Data([1, 2, 3]), pixelSize: CGSize(width: 1, height: 1))
        document.updateLayerLive(document.artboard(withID: first)!.layers[0].id) { $0.imageID = imageID }
        document.selection = .artboard(first)
        let pasteboard = scratchPasteboard()
        document.copySelection(to: pasteboard)

        let other = DesignDocument()
        #expect(other.images[imageID] == nil)
        #expect(other.pasteFromPasteboard(pasteboard, visibleRect: nil, undoManager: nil))
        #expect(other.images[imageID]?.data == Data([1, 2, 3]))
    }

    @Test func onlyTheArtboardBeingEditedIsOpen() {
        let (document, first, second, loose) = makeDocument()
        let inFrame = document.artboard(withID: first)!.layers[0].id
        #expect(document.editingArtboardID == nil)
        document.selection = .artboard(second)
        #expect(document.editingArtboardID == second)
        document.selectedItemIDs = [inFrame]
        #expect(document.editingArtboardID == first)
        document.selectedItemIDs = [loose]
        #expect(document.editingArtboardID == document.canvasBoard?.id)
        // Frames picked together stay flat; loose shapes picked with them open the canvas's.
        document.selection = .multiple(frames: [first, second], items: [])
        #expect(document.editingArtboardID == nil)
        document.selection = .multiple(frames: [first], items: [loose])
        #expect(document.editingArtboardID == document.canvasBoard?.id)
    }

    @Test func clickingAFlatLooseShapeSelectsIt() {
        let (document, first, _, loose) = makeDocument()
        let other = document.addShape(.ellipse, in: CGRect(x: 200, y: 800, width: 50, height: 50),
                                      startingAt: CGPoint(x: 225, y: 825), undoManager: nil)!
        document.selection = .artboard(first)
        document.clickCanvas(at: CGPoint(x: 125, y: 825), extending: false)
        #expect(document.selection == .items([loose]))
        // ⇧ adds another, and takes it out again.
        document.clickCanvas(at: CGPoint(x: 225, y: 825), extending: true)
        #expect(document.selection == .items([loose, other]))
        document.clickCanvas(at: CGPoint(x: 225, y: 825), extending: true)
        #expect(document.selection == .items([loose]))
        // ⇧ on empty canvas keeps the selection; a plain click there clears it.
        document.clickCanvas(at: CGPoint(x: 3000, y: 3000), extending: true)
        #expect(document.selection == .items([loose]))
        document.clickCanvas(at: CGPoint(x: 3000, y: 3000), extending: false)
        #expect(document.selection == nil)
    }

    @Test func nothingSelectedCopiesNothing() {
        let (document, _, _, _) = makeDocument()
        let pasteboard = scratchPasteboard()
        #expect(!document.copySelection(to: pasteboard))
        #expect(!document.pasteFromPasteboard(pasteboard, visibleRect: nil, undoManager: nil))
    }
}
