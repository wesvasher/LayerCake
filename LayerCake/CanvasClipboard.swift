import AppKit
import SwiftUI

/// Frames and loose shapes copied from a canvas, ready to paste onto any canvas, in this
/// window or another. Everything keeps its place on the canvas it came from.
struct CanvasClipping: Codable {
    /// Whole frames, at their places on the canvas.
    var frames: [Artboard]
    /// Loose shapes and groups, held on a canvas board, at their places on the canvas.
    /// Shapes copied out of a frame are here too, moved out by the frame's corner.
    var loose: Artboard?
    /// The bytes of every image the copied layers show, so they paste into other files too.
    var images: [UUID: ImageAsset]

    /// The data's type on the pasteboard.
    static let pasteboardType = NSPasteboard.PasteboardType("com.wesvasher.layercake.clipping")

    /// The box around everything copied, on the canvas.
    var bounds: CGRect? {
        let boxes = frames.map(\.canvasFrame) + (loose?.layers.map(\.visualBounds) ?? [])
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    var isEmpty: Bool { frames.isEmpty && (loose?.layers.isEmpty ?? true) }

    /// Puts this on the pasteboard in place of whatever was there.
    func write(to pasteboard: NSPasteboard = .general) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.pasteboardType)
    }

    /// What's on the pasteboard, when it's frames or shapes copied from LayerCake.
    static func read(from pasteboard: NSPasteboard = .general) -> CanvasClipping? {
        guard let data = pasteboard.data(forType: pasteboardType) else { return nil }
        return try? JSONDecoder().decode(CanvasClipping.self, from: data)
    }
}

extension DesignDocument {
    /// What's selected, split into frames and loose canvas items. Shapes selected inside
    /// a frame aren't loose, so they're left out.
    var canvasSelection: (frames: Set<Artboard.ID>, items: Set<UUID>) {
        let loose = highlightedItemIDs.filter { canvasBoard?.contains(item: $0) == true }
        return (selectedFrameIDs, loose)
    }

    /// The frames, and the loose shapes and groups (outermost only), on the current page
    /// that a box dragged out on the canvas touches. Hidden and locked ones aren't picked.
    func marqueeHits(_ rect: CGRect) -> (frames: Set<Artboard.ID>, items: Set<UUID>) {
        let frames = Set(currentPage.frames.filter { $0.canvasFrame.intersects(rect) }.map(\.id))
        var items: Set<UUID> = []
        if let board = canvasBoard {
            for node in board.tree where !board.layerOrGroupHidden(node.id) && !board.layerOrGroupLocked(node.id) {
                guard let box = board.bounds(of: node.id)?.offsetBy(dx: board.origin.x, dy: board.origin.y),
                      box.intersects(rect) else { continue }
                items.insert(node.id)
            }
        }
        return (frames, items)
    }

    /// Selects every frame and every loose shape and group on the current page, leaving
    /// out hidden and locked ones.
    func selectAll() {
        guard let everything = currentPage.contentBounds ?? currentPage.frames.first?.canvasFrame else { return }
        let hits = marqueeHits(everything.insetBy(dx: -1, dy: -1))
        selection = Selection(frames: Set(currentPage.frames.map(\.id)), items: hits.items)
    }

    /// Deletes whatever's selected, as one undo step: shapes and groups, or frames along
    /// with any loose shapes selected with them.
    func deleteSelection(actionName: String? = nil, undoManager: UndoManager?) {
        switch selection {
        case .items(let ids):
            if let actionName {
                changeStructure(actionName: actionName, undoManager: undoManager) { delete(ids, undoManager: nil) }
            } else {
                delete(ids, undoManager: undoManager)
            }
        case .artboard(let id):
            deleteFromCanvas(frames: [id], items: [], actionName: actionName ?? "Delete Artboard", undoManager: undoManager)
        case .multiple(let frames, let items):
            deleteFromCanvas(frames: frames, items: items, actionName: actionName ?? "Delete", undoManager: undoManager)
        case nil:
            break
        }
    }

    private func deleteFromCanvas(frames: Set<Artboard.ID>, items: Set<UUID>, actionName: String, undoManager: UndoManager?) {
        let p = currentPageIndex
        changeStructure(actionName: actionName, undoManager: undoManager) {
            pages[p].artboards.removeAll { !$0.isCanvas && frames.contains($0.id) }
            if !items.isEmpty, let c = pages[p].artboards.firstIndex(where: \.isCanvas) {
                var board = pages[p].artboards[c]
                board.setTree(board.tree.removing(board.normalized(items)).remaining)
                pages[p].artboards[c] = board
            }
            selection = nil
        }
    }

    /// The selection as something to copy: whole frames, and shapes and groups at their
    /// places on the canvas. Nil when nothing is selected.
    func clipping() -> CanvasClipping? {
        var frames: [Artboard] = []
        var nodes: [LayerNode] = []
        switch selection {
        case .artboard, .multiple:
            let (frameIDs, items) = canvasSelection
            // In the page's stacking order.
            frames = currentPage.frames.filter { frameIDs.contains($0.id) }
            if let board = canvasBoard {
                nodes = board.tree.removing(board.normalized(items)).removed
            }
        case .items(let ids):
            guard let (p, a) = locate(items: ids) else { return nil }
            let board = pages[p].artboards[a]
            let shift = CGSize(width: board.origin.x, height: board.origin.y)
            nodes = board.tree.removing(board.normalized(ids)).removed.map { $0.moved(by: shift) }
        case nil:
            return nil
        }
        var loose: Artboard?
        if !nodes.isEmpty {
            var board = Artboard(name: Artboard.canvasName, size: CGSize(width: 1, height: 1),
                                 background: .clear, layers: [], isCanvas: true)
            board.setTree(nodes)
            loose = board
        }
        let layers = frames.flatMap(\.layers) + (loose?.layers ?? [])
        let imageIDs = layers.flatMap { [$0.imageID] + $0.overrides.values.map(\.imageID) }.compactMap { $0 }
        let clip = CanvasClipping(frames: frames, loose: loose,
                                  images: images.filter { imageIDs.contains($0.key) })
        return clip.isEmpty ? nil : clip
    }

    /// Copies the selection to the pasteboard. Returns whether there was anything to copy.
    @discardableResult
    func copySelection(to pasteboard: NSPasteboard = .general) -> Bool {
        guard let clip = clipping() else { return false }
        clip.write(to: pasteboard)
        return true
    }

    /// Copies the selection to the pasteboard and deletes it, as one undo step.
    func cutSelection(to pasteboard: NSPasteboard = .general, undoManager: UndoManager?) {
        guard copySelection(to: pasteboard) else { return }
        deleteSelection(actionName: "Cut", undoManager: undoManager)
    }

    /// Adds copies of what was copied to the current page, with new IDs, and selects them.
    /// They land where they were, so frames copied from one canvas paste onto another in
    /// the same places. While the originals are still on this page the copies sit a little
    /// down and right of them, and when where they were is out of sight they're centred in
    /// `visibleRect` instead. Frames go on top of the page's other frames, and loose
    /// shapes on top of its other loose shapes.
    @discardableResult
    func paste(_ clip: CanvasClipping, visibleRect: CGRect? = nil, undoManager: UndoManager?) -> Selection? {
        guard let bounds = clip.bounds else { return nil }
        let p = currentPageIndex
        let page = pages[p]
        let originalsHere = clip.frames.contains { frame in page.artboards.contains { $0.id == frame.id } }
            || (clip.loose?.layers.contains { layer in page.artboards.contains { $0.contains(item: layer.id) } } ?? false)
        var shift = CGSize.zero
        if originalsHere {
            shift = Self.duplicateOffset
        } else if let visibleRect, !visibleRect.isEmpty, !visibleRect.contains(bounds.center) {
            shift = CGSize(width: (visibleRect.midX - bounds.midX).rounded(), height: (visibleRect.midY - bounds.midY).rounded())
        }

        var frameIDs: Set<Artboard.ID> = []
        var itemIDs: Set<UUID> = []
        changeStructure(actionName: "Paste", undoManager: undoManager) {
            // Images are only ever added, so undoing the paste can leave them.
            for (id, asset) in clip.images where images[id] == nil { images[id] = asset }
            let frames = clip.frames.map { frame in
                var copy = frame
                copy.id = UUID()
                copy.origin = CGPoint(x: frame.origin.x + shift.width, y: frame.origin.y + shift.height)
                copy.setTree(frame.tree.map { $0.copied(offset: .zero) })
                return copy
            }
            frameIDs = Set(frames.map(\.id))
            // Below the canvas board, which is drawn last, on top of the frames.
            let index = pages[p].artboards.firstIndex(where: \.isCanvas) ?? pages[p].artboards.count
            pages[p].artboards.insert(contentsOf: frames, at: index)
            if let loose = clip.loose, !loose.layers.isEmpty {
                let nodes = loose.tree.map { $0.copied(offset: shift) }
                itemIDs = Set(nodes.map(\.id))
                let c = canvasBoardIndex()
                var board = pages[p].artboards[c]
                let offset = CGSize(width: -board.origin.x, height: -board.origin.y)
                board.setTree(board.tree + nodes.map { $0.moved(by: offset) })
                pages[p].artboards[c] = board
            }
            selection = Selection(frames: frameIDs, items: itemIDs)
        }
        return selection
    }

    /// Pastes what's on the pasteboard, if it was copied from LayerCake. Returns whether it was.
    @discardableResult
    func pasteFromPasteboard(_ pasteboard: NSPasteboard = .general, visibleRect: CGRect?, undoManager: UndoManager?) -> Bool {
        guard let clip = CanvasClipping.read(from: pasteboard) else { return false }
        return paste(clip, visibleRect: visibleRect, undoManager: undoManager) != nil
    }
}

/// What Edit → Cut, Copy, Paste, Delete and Select All do on the canvas. Compared by the
/// selection, so menus update only when it changes.
struct ClipboardActions: Equatable {
    let selection: Selection?
    let cut: () -> Void
    let copy: () -> Void
    let paste: () -> Void
    let delete: () -> Void
    let selectAll: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.selection == rhs.selection }
}

/// Edit → Cut (⌘X), Copy (⌘C), Paste (⌘V), Delete and Select All (⌘A). While text is
/// being typed, or in a window without a canvas, they do their usual jobs on the text;
/// otherwise they act on the canvas's selection.
struct ClipboardCommands: View {
    @FocusedValue(\.clipboardActions) private var actions

    var body: some View {
        Button("Cut") { perform(#selector(NSText.cut(_:)), actions?.cut) }
            .keyboardShortcut("x")
        Button("Copy") { perform(#selector(NSText.copy(_:)), actions?.copy) }
            .keyboardShortcut("c")
        Button("Paste") { perform(#selector(NSText.paste(_:)), actions?.paste) }
            .keyboardShortcut("v")
        Button("Delete") { perform(#selector(NSText.delete(_:)), actions?.delete) }
        Button("Select All") { perform(#selector(NSText.selectAll(_:)), actions?.selectAll) }
            .keyboardShortcut("a")
    }

    private func perform(_ textAction: Selector, _ canvasAction: (() -> Void)?) {
        if let canvasAction, !(NSApp.keyWindow?.firstResponder is NSText) {
            canvasAction()
        } else {
            NSApp.sendAction(textAction, to: nil, from: nil)
        }
    }
}
