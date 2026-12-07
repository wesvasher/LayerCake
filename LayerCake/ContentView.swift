import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    /// The design shown in this window, one per file.
    let document: DesignDocument
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        // Rebuilt when a file loads, so the window takes on that file's layout.
        DocumentWindow(document: document)
            .id(document.loadGeneration)
            // A document is open, so the launcher has done its job. Once every window is
            // closed, the Dock icon brings it back.
            .onAppear {
                Launcher.openDocuments += 1
                dismissWindow(id: LauncherView.windowID)
                Launcher.open = { openWindow(id: LauncherView.windowID) }
            }
            .onDisappear { Launcher.openDocuments -= 1 }
    }
}

/// A file's window: the Pages and Frames sidebar, and the canvas with the Layers and
/// Design panels floating over it. It opens with the file's saved layout, and every
/// change to the layout is saved back to the file.
/// Changes made by hand also become the layout new files open with.
struct DocumentWindow: View {
    let document: DesignDocument
    @State private var sidebarVisibility: NavigationSplitViewVisibility
    /// The floating Layers and Design panels, each open or collapsed to its title bar.
    @State private var layersCollapsed: Bool
    @State private var designCollapsed: Bool
    /// How saving the file stands, shown in the top bar.
    @State private var saveStatus = SaveStatus.saved
    /// The Figma file being imported, while it is.
    @State private var importingFigma: String?
    /// What the last Figma import couldn't bring across, shown once it's done.
    @State private var figmaReport: FigmaImportSummary?
    /// The layout the window opened with, for the sidebar's starting width.
    @State private var initialLayout: ViewState
    /// Whether the sidebar has been set to the file's width; until then the window is still
    /// opening, and the widths it passes through aren't the file's.
    @State private var sidebarWidthSet = false

    init(document: DesignDocument) {
        self.document = document
        let layout = document.viewState
        _initialLayout = State(initialValue: layout)
        _sidebarVisibility = State(initialValue: layout.showSidebar ? .all : .detailOnly)
        _layersCollapsed = State(initialValue: layout.layersPanelCollapsed)
        _designCollapsed = State(initialValue: layout.designPanelCollapsed)
        // Opens where the file was left.
        _camera = State(initialValue: CanvasCamera(viewport: layout.viewport ?? CanvasViewport()))
    }
    /// What dragging on the canvas does.
    @State private var tool = CanvasTool.move
    /// The path being drawn with the pen tool.
    @State private var penDraft = PenDraft()
    /// Where the canvas is looking, shared with the toolbar's zoom controls.
    @State private var camera: CanvasCamera
    /// The middles of the window and the canvas, to centre the tool picker on the window.
    @State private var windowMidX: CGFloat = 0
    @State private var canvasMidX: CGFloat = 0
    /// The color or fill palette docked under the Design panel, if any.
    @State private var palette: OpenPalette?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            DocumentSidebar(document: document)
                // Narrow enough to tuck away, wide enough that names still show.
                .navigationSplitViewColumnWidth(min: 120, ideal: initialLayout.sidebarWidth, max: 2000)
                .background(SidebarWidthSetter(width: initialLayout.sidebarWidth) { sidebarWidthSet = true })
                // A width dragged by hand also becomes new files' width. Widths seen while
                // hidden, or mid-animation as it hides, aren't saved.
                .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width in
                    guard sidebarWidthSet, width >= 120, sidebarVisibility != .detailOnly else { return }
                    document.updateViewState(makeDefault: NSEvent.pressedMouseButtons != 0) { $0.sidebarWidth = width }
                }
        } detail: {
            CanvasView(document: document, tool: $tool, penDraft: $penDraft, camera: camera,
                       layersCollapsed: $layersCollapsed, designCollapsed: $designCollapsed, palette: $palette)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: { canvasMidX = $0 }
                .toolbar {
                    // In the middle of the window's top bar. The toolbar centres it over the
                    // canvas, so it's padded on one side by twice the difference: padding,
                    // unlike an offset, also moves where the toolbar takes its clicks.
                    ToolbarItem(placement: .principal) {
                        let shift = ToolPicker.shift(windowMidX: windowMidX, canvasMidX: canvasMidX)
                        // Its own glass, around the picker only rather than the padding.
                        ToolPicker(tool: $tool)
                            .padding(3)
                            .glassEffect(.regular.interactive(), in: Capsule())
                            .padding(.leading, max(shift * 2, 0))
                            .padding(.trailing, max(-shift * 2, 0))
                    }
                    .sharedBackgroundVisibility(.hidden)
                    // Next to the sidebar button, on the left of the top bar.
                    ToolbarItem(placement: .navigation) {
                        UndoRedoButtons(undoManager: undoManager)
                    }
                    // Saved, Saving…, Edited or Not Saved, left of the add menu.
                    ToolbarItem(placement: .primaryAction) {
                        SaveStatusView(status: saveStatus)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    // Pinned to the right of the window's top bar.
                    ToolbarItem(placement: .primaryAction) {
                        AddMenu(document: document, camera: camera) { tool = .frame }
                    }
                }
                // Color and fill boxes open their palette under the Design panel.
                .environment(\.paletteOpener, PaletteOpener { new in
                    withAnimation(FloatingPanel.animation) { palette = new }
                })
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: { windowMidX = $0 }
        // Edit → Duplicate (⌘D), Group (⌘G), Ungroup (⇧⌘G) and Frame Selection (⌘F) act on this window's
        // selected shapes and groups, and are off without any.
        .focusedSceneValue(\.selectionActions, selectionActions)
        // Edit → Cut, Copy, Paste, Delete and Select All, for frames and shapes alike.
        .focusedSceneValue(\.clipboardActions, clipboardActions)
        // Edit → Create Component (⌥⌘K), Detach Instance (⌥⌘B) and Go to Component.
        .focusedSceneValue(\.componentActions, componentActions)
        // Object → Resize to Fit (⌥⇧⌘R), for the selected frame.
        .focusedSceneValue(\.resizeToFit, document.selectedArtboard.map(\.id).map { id in
            ResizeToFitAction(artboardID: id) { document.resizeToFit(id, undoManager: undoManager) }
        })
        // File → Import… (⇧⌘I): images and SVGs, placed in the middle of the canvas.
        .focusedSceneValue(\.importFiles, ImportAction(perform: importFiles))
        // A new document started from the launcher's Import button, or from files dropped
        // on the launcher, takes those files in.
        .task {
            guard let urls = Launcher.pendingImport else { return }
            Launcher.pendingImport = nil
            importFiles(urls)
        }
        // Insert Component…, from the canvas's or an artboard's right-click menu.
        .sheet(item: Binding(get: { document.componentInsertSpot }, set: { document.componentInsertSpot = $0 })) { spot in
            ComponentBrowser(document: document, spot: spot)
        }
        .background { KeyDownReader(handler: handleKey) }
        .overlay {
            if let name = importingFigma {
                ProgressView("Importing \(name)…")
                    .padding(20)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert(figmaReport?.title ?? "", isPresented: Binding(get: { figmaReport != nil }, set: { if !$0 { figmaReport = nil } })) {
            Button("OK") { figmaReport = nil }
        } message: {
            Text(figmaReport?.message ?? "")
        }
        // Saves the file a second after each change.
        .background { AutosaveReader(status: $saveStatus) }
        // Selecting something else closes the palette, which was editing what was selected.
        .onChange(of: document.selection) {
            withAnimation(FloatingPanel.animation) { palette = nil }
        }
        .onChange(of: sidebarVisibility) { _, visibility in
            document.updateViewState(makeDefault: true) { $0.showSidebar = visibility != .detailOnly }
        }
        // View → Collapse/Expand Panels (⌘.): the Layers and Design panels. The sidebar
        // has its own button in the top bar.
        .focusedSceneValue(\.togglePanels, TogglePanelsAction(anyOpen: !layersCollapsed || !designCollapsed) {
            let collapse = FloatingPanel.collapseAll(layersCollapsed: layersCollapsed, designCollapsed: designCollapsed)
            withAnimation(FloatingPanel.animation) {
                layersCollapsed = collapse
                designCollapsed = collapse
            }
        })
        // Saved with the file, and as the default for new files.
        .onChange(of: layersCollapsed) { _, collapsed in
            document.updateViewState(makeDefault: true) { $0.layersPanelCollapsed = collapsed }
        }
        .onChange(of: designCollapsed) { _, collapsed in
            document.updateViewState(makeDefault: true) { $0.designPanelCollapsed = collapsed }
            // The palette goes away with the Design panel it was opened from.
            if collapsed { palette = nil }
        }
    }

    private var componentActions: ComponentActions {
        let items = document.selectedItemIDs
        let instance = document.selectedLayer.flatMap { $0.kind == .instance ? $0 : nil }
        var create: (() -> Void)?
        if !items.isEmpty {
            create = { document.createComponent(from: items, undoManager: undoManager) }
        } else if let frame = document.selectedArtboard, !document.isComponent(frame.id) {
            create = { document.createComponent(fromArtboard: frame.id, undoManager: undoManager) }
        }
        return ComponentActions(
            selection: document.selection,
            create: create,
            detach: instance.map { layer in { document.detachInstance(layer.id, undoManager: undoManager) } },
            goToComponent: instance?.componentID.flatMap { id in
                document.isComponent(id) ? { document.showComponent(id) } : nil
            }
        )
    }

    private var clipboardActions: ClipboardActions {
        ClipboardActions(
            selection: document.selection,
            cut: { document.cutSelection(undoManager: undoManager) },
            copy: { if !document.copySelection() { NSSound.beep() } },
            paste: {
                let visible = camera.viewport.visibleRect(in: camera.canvasSize)
                if !document.pasteFromPasteboard(visibleRect: visible, undoManager: undoManager) { NSSound.beep() }
            },
            delete: { document.deleteSelection(undoManager: undoManager) },
            selectAll: { document.selectAll() }
        )
    }

    private var selectionActions: SelectionActions? {
        let items = document.selectedItemIDs
        guard !items.isEmpty else { return nil }
        return SelectionActions(
            items: items,
            canUngroup: items.contains { document.group(withID: $0) != nil },
            duplicate: { document.duplicate(items, undoManager: undoManager) },
            group: { document.group(items, undoManager: undoManager) },
            ungroup: { document.ungroup(items, undoManager: undoManager) },
            frame: { if document.frameSelection(items, undoManager: undoManager) == nil { NSSound.beep() } }
        )
    }

    /// V picks the move tool, H the hand and P the pen. F switches to drawing a frame, R a
    /// rectangle, O an oval, T text and Z to the zoom tool; pressing any of those again goes back to moving. Escape puts any tool down,
    /// or else steps out of the selection: to the shape's group, then the next group up,
    /// then the frame, then nothing.
    private func handleKey(_ event: NSEvent) -> Bool {
        if document.editingVectorID != nil, handleVectorEditingKey(event) { return true }
        if event.hasNoModifiers, Self.isReturnKey(event), let layer = document.selectedLayer, layer.kind == .vector {
            document.beginEditingVector(layer.id)
            return true
        }
        // Return types into the selected text, as in Figma.
        if event.hasNoModifiers, Self.isReturnKey(event), let layer = document.selectedLayer, layer.kind == .text,
           document.artboard(containing: layer.id)?.isLocked(layer.id) == false {
            document.beginEditingText(layer.id, undoManager: undoManager)
            return true
        }
        // ⇧1 fits everything on the page in the window, as in Figma.
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .shift, event.keyCode == 18 {
            document.zoomToFitPage()
            return true
        }
        guard event.hasNoModifiers else { return false }
        // While drawing with the pen: Return or Escape finishes the path (putting the pen
        // down keeps it), and Delete takes back the last point.
        if tool == .pen, !penDraft.nodes.isEmpty {
            if event.keyCode == NSEvent.escapeKeyCode || Self.isReturnKey(event) {
                tool = .move
                return true
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                penDraft.nodes.removeLast()
                return true
            }
        }
        // Delete removes whatever's selected: shapes, frames, or both.
        if event.keyCode == 51 || event.keyCode == 117, document.selection != nil {
            document.deleteSelection(undoManager: undoManager)
            return true
        }
        if event.keyCode == NSEvent.escapeKeyCode {
            if document.editingGradientID != nil {
                // Puts the gradient's handles away; the shape stays selected.
                document.editingGradientID = nil
            } else if tool != .move {
                tool = .move
            } else {
                document.selectParent()
            }
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": tool = .move
        case "h": tool = .hand
        case "f": tool = tool == .frame ? .move : .frame
        case "z": tool = tool == .zoom ? .move : .zoom
        case "r": tool = tool == .rectangle ? .move : .rectangle
        case "o": tool = tool == .oval ? .move : .oval
        case "t": tool = tool == .text ? .move : .text
        case "p": tool = .pen
        default: return false
        }
        return true
    }

    /// Asks for image, SVG or Figma files. Images and SVGs go in the middle of the canvas;
    /// a Figma file's pages become new canvases.
    private func importFiles() {
        guard let urls = Self.chooseImportFiles() else { return }
        importFiles(urls)
    }

    /// The open panel for File → Import… and the launcher's Import button; nil if cancelled.
    static func chooseImportFiles() -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .svg, .figmaDocument]
        panel.allowsMultipleSelection = true
        panel.message = "Choose images, SVG files or a Figma file"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return nil }
        return panel.urls
    }

    /// Whether `url` is a file File → Import… takes.
    static func isImportable(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "fig" || SVGImport.isSVGFile(url) || ImageImport.isImageFile(url)
    }

    /// Places images and SVGs in the middle of the canvas, or adds a Figma file's pages.
    private func importFiles(_ urls: [URL]) {
        if let figma = urls.first(where: { $0.pathExtension.lowercased() == "fig" }) {
            importFigma(figma)
            return
        }
        let items = ImportedItem.read(urls)
        if items.isEmpty {
            NSSound.beep()
            return
        }
        document.addImports(items, at: camera.visibleMiddle, undoManager: undoManager)
    }

    /// Reads a Figma file away from the main thread, adds its pages as canvases, and says
    /// what couldn't come across.
    private func importFigma(_ url: URL) {
        importingFigma = url.deletingPathExtension().lastPathComponent
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try FigmaImporter.importFile(at: url) }
            }.value
            importingFigma = nil
            switch result {
            case .success(let imported):
                document.addImportedPages(imported.pages, components: imported.components, images: imported.images,
                                          undoManager: undoManager)
                figmaReport = FigmaImportSummary(report: imported.report, pageCount: imported.pages.count)
            case .failure(let error):
                NSApp.presentError(error)
            }
        }
    }

    static func isReturnKey(_ event: NSEvent) -> Bool { event.keyCode == 36 || event.keyCode == 76 }

    /// While a vector's points are being edited: Escape or Return finishes, Delete removes
    /// the selected points, and the arrow keys nudge them a point, or ten with ⇧.
    private func handleVectorEditingKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty, event.keyCode == NSEvent.escapeKeyCode || Self.isReturnKey(event) {
            document.endEditingVector()
            return true
        }
        if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 {
            document.deleteSelectedVectorNodes(undoManager: undoManager)
            return true
        }
        guard flags.isEmpty || flags == .shift, !document.selectedVectorNodes.isEmpty else { return false }
        let step: CGFloat = flags == .shift ? 10 : 1
        let offset: CGSize
        switch event.keyCode {
        case 123: offset = CGSize(width: -step, height: 0)
        case 124: offset = CGSize(width: step, height: 0)
        case 125: offset = CGSize(width: 0, height: step)
        case 126: offset = CGSize(width: 0, height: -step)
        default: return false
        }
        document.nudgeSelectedVectorNodes(by: offset, undoManager: undoManager)
        return true
    }

}

/// An endless canvas. Middle-drag or a trackpad scroll pans; the mouse wheel or a pinch zooms.
struct CanvasView: View {
    @Bindable var document: DesignDocument
    /// What dragging on the canvas does.
    @Binding var tool: CanvasTool
    /// The path being drawn with the pen tool.
    @Binding var penDraft: PenDraft

    /// Where the canvas is scrolled and zoomed, shared with the toolbar.
    let camera: CanvasCamera
    private var viewport: CanvasViewport {
        get { camera.viewport }
        nonmutating set { camera.viewport = newValue }
    }
    /// The pan when the current middle-button drag began.
    @State private var panStart: CGSize?
    /// The artboard whose label the pointer is over.
    @State private var hoveredArtboardID: Artboard.ID?
    /// A drag moving shapes drawn flat, in a frame or loose on the canvas, which aren't
    /// live views with drags of their own yet.
    @State private var flatMove: FlatMove?
    /// The frame the current drag began on, and whether it was drawn flat then, so the
    /// drag is this view's to handle rather than the live frame's own.
    @State private var flatDrag: (artboard: Artboard.ID, wasFlat: Bool)?
    /// Where the pointer last was over the canvas, for placing what the right-click menu
    /// inserts. Not watched by the view, so moving the pointer redraws nothing.
    @State private var pointerSpot = PointerSpot()
    /// The artboard as it was when the current corner-handle drag began.
    @State private var frameResizeOrigin: Artboard?
    /// The artboard as it was when the current label drag began.
    @State private var frameMoveOrigin: Artboard?
    /// A shape drag under way: its frame, drawn on top so the shapes show outside it,
    /// and the frame they'd go into if let go now, which gets a highlight.
    @State private var shapeMove: ShapeMove?
    /// The canvas view's size, for fitting a zoomed-to rectangle.
    @State private var canvasSize: CGSize = .zero
    /// A selection box being dragged out on empty canvas.
    @State private var marquee: Marquee?
    /// The floating panels, each open or collapsed to its title bar.
    @Binding var layersCollapsed: Bool
    @Binding var designCollapsed: Bool
    /// The color or fill palette docked under the Design panel, if any.
    @Binding var palette: OpenPalette?
    /// The height of the Design panel's column, which the docked palette shares.
    @State private var designColumnHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    /// Where the floating panels sit, so canvas scrolling leaves them alone.
    @State private var layersPanelFrame = CGRect.null
    @State private var designPanelFrame = CGRect.null
    /// The Layers panel's width while its edge is being dragged, and where the drag began.
    @State private var layersWidthDrag: (width: CGFloat, start: CGFloat)?
    /// A file with no saved view, such as a new one, opens with its artboards centred
    /// between the panels.
    @State private var needsOpeningView: Bool
    @Environment(\.undoManager) private var undoManager

    private static let space = "canvas"


    /// The Layers panel's width, shared by the navigator under it: the file's, or the one
    /// being dragged to.
    private var layersWidth: CGFloat {
        layersWidthDrag?.width ?? document.viewState.layersPanelWidth
    }

    /// A strip along the Layers panel's right edge that drags it wider or narrower. The new
    /// width is saved with the file, and for new files, when let go.
    private var layersWidthHandle: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .offset(x: 4)
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = layersWidthDrag?.start ?? layersWidth
                        let range = ViewState.layersPanelWidthRange
                        let width = min(max((start + drag.translation.width).rounded(), range.lowerBound), range.upperBound)
                        layersWidthDrag = (width, start)
                    }
                    .onEnded { _ in
                        guard let width = layersWidthDrag?.width else { return }
                        document.updateViewState(makeDefault: true) { $0.layersPanelWidth = width }
                        layersWidthDrag = nil
                    }
            )
            .help("Drag to resize the Layers panel")
    }

    /// Turns the pen's path into a vector layer, then goes back to the move tool with it selected.
    private func finishPen(_ path: VectorSubpath) {
        penDraft = PenDraft()
        document.addPenPath(path, undoManager: undoManager)
        tool = .move
    }

    /// Room left around a frame zoomed to, enough for its name above it.
    static let frameZoomMargin: CGFloat = 40
    /// How long a new window keeps centring its artboards while its size settles.
    static let openingSettleTime: Duration = .milliseconds(600)

    /// The canvas not covered by the open panels, in the canvas view's points.
    private var visibleCanvas: CGRect {
        Self.visibleArea(canvas: canvasSize, layersPanel: layersPanelFrame, designPanel: designPanelFrame)
    }

    /// The part of a canvas of size `canvas` between the Layers panel on the left and
    /// the Design panel on the right. A panel collapsed to its title bar covers too
    /// little to matter, and neither takes more than half the canvas.
    static func visibleArea(canvas: CGSize, layersPanel: CGRect, designPanel: CGRect = .null) -> CGRect {
        func isOpen(_ panel: CGRect) -> Bool { !panel.isNull && panel.height > canvas.height / 2 }
        let left = isOpen(layersPanel) ? min(layersPanel.maxX, canvas.width / 2) : 0
        let right = isOpen(designPanel) ? max(designPanel.minX, canvas.width / 2) : canvas.width
        return CGRect(x: left, y: 0, width: right - left, height: canvas.height)
    }

    init(document: DesignDocument, tool: Binding<CanvasTool>, penDraft: Binding<PenDraft>, camera: CanvasCamera,
         layersCollapsed: Binding<Bool>, designCollapsed: Binding<Bool>, palette: Binding<OpenPalette?>) {
        _document = Bindable(document)
        _tool = tool
        _penDraft = penDraft
        self.camera = camera
        _layersCollapsed = layersCollapsed
        _designCollapsed = designCollapsed
        _palette = palette
        _needsOpeningView = State(initialValue: document.viewState.viewport == nil)
    }

    var body: some View {
        CanvasBackground.color(document.currentPage.background)
            .contentShape(Rectangle())
            // A click no live layer took: on a loose shape drawn flat it selects the shape,
            // and on empty canvas it clears the selection.
            .onTapGesture(coordinateSpace: .local) { location in
                document.clickCanvas(at: viewport.canvasPoint(for: location),
                                     extending: NSEvent.modifierFlags.contains(.shift))
            }
            // Dragging on empty canvas draws a box that selects the frames and loose shapes
            // it touches; with ⇧ they're added to what's already selected.
            .gesture(marqueeGesture)
            // An overlay doesn't take part in layout, so artboards can sit
            // anywhere, including off screen, without resizing the canvas.
            .overlay(alignment: .topLeading) {
                artboards
                    .fixedSize()
                    .scaleEffect(viewport.zoom, anchor: .topLeading)
                    .offset(viewport.pan)
            }
            .overlay(alignment: .topLeading) { frameLabels }
            .overlay(alignment: .topLeading) {
                if let marquee {
                    let rect = marquee.screenRect
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.08))
                        .strokeBorder(Color.accentColor, lineWidth: 1)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            // Remembered for what the right-click menu inserts.
            .onContinuousHover(coordinateSpace: .local) { phase in
                if case .active(let location) = phase { pointerSpot.point = viewport.canvasPoint(for: location) }
            }
            // Right-clicking the canvas or an artboard (not a shape, which has its own menu).
            .contextMenu {
                Button("Insert Component…", systemImage: Layer.Kind.componentSymbol) {
                    document.componentInsertSpot = ComponentInsertSpot(point: pointerSpot.point ?? camera.visibleMiddle)
                }
                .disabled(document.componentsPage?.frames.isEmpty ?? true)
            }
            // With the frame tool, dragging anywhere draws a new frame, even over other frames.
            .overlay {
                if tool == .frame {
                    FrameDrawingLayer(viewport: viewport) { rect, _ in
                        document.addArtboard(at: rect, undoManager: undoManager)
                        tool = .move
                    }
                }
            }
            // With the rectangle or oval tool, dragging anywhere draws that shape, inside the
            // artboard where the drag began or loose on the canvas.
            .overlay {
                if let kind = tool.shapeKind {
                    FrameDrawingLayer(viewport: viewport, shape: kind) { rect, start in
                        document.addShape(kind, in: rect, startingAt: start, undoManager: undoManager)
                        tool = .move
                    }
                }
            }
            // With the text tool, a click starts a line of text there and a drag a box of
            // text that wraps at its width; either way, typing starts right away.
            .overlay {
                if tool == .text {
                    FrameDrawingLayer(viewport: viewport, pointer: .horizontalText, clickSize: .zero) { rect, _ in
                        document.addText(at: rect.origin, width: rect.width > 1 ? rect.width : nil, undoManager: undoManager)
                        tool = .move
                    }
                }
            }
            // The text being typed, over its layer, at the size it's drawn.
            .overlay(alignment: .topLeading) { textEditor }
            // With the pen tool, clicks and drags drop points for a new vector shape.
            .overlay {
                if tool == .pen {
                    PenDrawingLayer(viewport: viewport, draft: $penDraft) { path in
                        finishPen(path)
                    }
                }
            }
            // Putting the pen down keeps whatever was drawn.
            .onChange(of: tool) { _, newTool in
                if newTool != .pen, !penDraft.nodes.isEmpty { finishPen(penDraft.subpath(closed: false)) }
            }
            // With the zoom tool, a dragged rectangle fills the view; a click zooms in.
            // Either way it goes back to the move tool, like the frame tool.
            .overlay {
                if tool == .zoom {
                    ZoomToolLayer { rect in
                        let canvasRect = CGRect(origin: viewport.canvasPoint(for: rect.origin),
                                                size: CGSize(width: rect.width / viewport.zoom, height: rect.height / viewport.zoom))
                        withAnimation(.snappy(duration: 0.25)) { viewport = viewport.fitting(canvasRect, in: canvasSize) }
                        tool = .move
                    } onClick: { point, zoomOut in
                        withAnimation(.snappy(duration: 0.25)) { viewport = viewport.zoomed(by: zoomOut ? 0.5 : 2, around: point) }
                        tool = .move
                    }
                }
            }
            // With the hand tool, dragging anywhere pans; it stays on until another tool is picked.
            .overlay {
                if tool == .hand {
                    HandToolLayer(viewport: Binding(get: { camera.viewport }, set: { camera.viewport = $0 }))
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                canvasSize = $0
                camera.canvasSize = $0
            }
            // Keep clicks on artboards panned past the edge from reaching neighbouring panes.
            .contentShape(Rectangle())
            // Layers float over the canvas's left edge and Design over its right, always,
            // whether or not the sidebar shows.
            // The navigator is fixed under Layers and goes away with it.
            .overlay(alignment: .topLeading) {
                VStack(spacing: FloatingPanel.inset) {
                    LayersPanel(document: document, isCollapsed: $layersCollapsed, width: layersWidth)
                    if !layersCollapsed {
                        CanvasNavigator(page: document.currentPage, images: document.images, camera: camera,
                                        zoomToFit: document.zoomToFitPage, canvasSize: canvasSize, width: layersWidth)
                            .environment(\.componentLibrary, document.componentLibrary)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                // Drag the right edge, beside Layers and the navigator, to make both wider or narrower.
                .overlay(alignment: .trailing) {
                    if !layersCollapsed { layersWidthHandle }
                }
                // Measured before it's stretched below, so a collapsed panel is just its title bar.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                    layersPanelFrame = $0
                }
                // The window's height: Layers takes what the navigator leaves, and its list
                // scrolls, so the navigator always stays at the bottom.
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(FloatingPanel.inset)
            }
            // A color or fill palette docks under Design, which gives it the room.
            .overlay(alignment: .topTrailing) {
                VStack(spacing: FloatingPanel.inset) {
                    DesignPanel(document: document, isCollapsed: $designCollapsed)
                    if let palette, !designCollapsed {
                        PaletteDock(palette: palette, columnHeight: designColumnHeight) {
                            withAnimation(FloatingPanel.animation) { self.palette = nil }
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                    designPanelFrame = $0
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { designColumnHeight = $0 }
                .padding(FloatingPanel.inset)
                .clipped()
            }
            .coordinateSpace(.named(Self.space))
            // View → Zoom In (⌘+) and Zoom Out (⌘−), and the same keys pressed directly,
            // ⌘= included so + works without ⇧.
            .focusedSceneValue(\.canvasZoom, CanvasZoomAction(zoom: camera.zoom(by:), actualSize: camera.zoomToActualSize))
            .background {
                KeyDownReader { event in
                    if CanvasZoomAction.isActualSizeKey(event) {
                        camera.zoomToActualSize()
                        return true
                    }
                    guard let factor = CanvasZoomAction.factor(for: event) else { return false }
                    camera.zoom(by: factor)
                    return true
                }
            }
            // Picking a frame in the Layers panel's menu, or Zoom to Layer on a row, zooms
            // to fit it, clear of the panel.
            .onChange(of: document.canvasZoom) { _, request in
                guard let request else { return }
                withAnimation(.snappy(duration: 0.35)) {
                    viewport = viewport.fitting(request.rect, in: visibleCanvas, margin: Self.frameZoomMargin)
                }
            }
            // A new window settles its size over its first moments, starting out tiny, so
            // the artboards are centred again each time it changes until then.
            .onChange(of: visibleCanvas, initial: true) { _, visible in
                guard needsOpeningView, visible.width > 0, visible.height > 0,
                      let content = document.currentPage.contentBounds else { return }
                viewport = .opening(content, in: visible, margin: Self.frameZoomMargin)
            }
            .task {
                guard needsOpeningView else { return }
                try? await Task.sleep(for: Self.openingSettleTime)
                needsOpeningView = false
            }
            // Saved with this file only; files without one open centred on their artboards.
            .onChange(of: viewport) { _, viewport in
                document.updateViewState(makeDefault: false) { $0.viewport = viewport }
            }
            // Image and SVG files dragged in from Finder land where they're dropped: in the
            // frame under the pointer, or loose on empty canvas. SVGs become editable vectors.
            .dropDestination(for: URL.self) { urls, location in
                let items = ImportedItem.read(urls)
                guard !items.isEmpty else { return false }
                document.addImports(items, at: viewport.canvasPoint(for: location), undoManager: undoManager)
                return true
            }
            .background {
                PointerEventReader(
                    onDragBegan: { panStart = viewport.pan },
                    onDragChanged: { translation in
                        if let panStart { viewport = viewport.dragged(from: panStart, by: translation) }
                    },
                    onDragEnded: { panStart = nil },
                    onScroll: { scroll in viewport = viewport.scrolled(scroll) },
                    onMagnify: { magnification, location in
                        viewport = viewport.zoomed(by: 1 + magnification, around: location)
                    },
                    // Scrolling in a panel shouldn't move the canvas.
                    ignoredRects: [layersPanelFrame, designPanelFrame]
                )
            }
    }

    /// Where the text layer being typed into is edited: a text view over the layer, set at
    /// its size on screen, while the layer itself is hidden.
    @ViewBuilder
    private var textEditor: some View {
        if let id = document.editingTextID, let board = document.artboard(containing: id),
           let layer = board.layers.first(where: { $0.id == id }), let style = layer.text {
            let zoom = viewport.zoom
            let height = max(layer.frame.height, style.measuredSize(width: style.sizing == .autoWidth ? nil : layer.frame.width).height)
            // Auto width gets a little room past the text, so a new letter never wraps.
            let width = layer.frame.width + (style.sizing == .autoWidth ? 2 : 0)
            TextEditingField(
                style: style,
                color: NSColor(layer.fill).withAlphaComponent(layer.opacity),
                zoom: zoom,
                selectsAll: !style.string.isEmpty,
                onChange: { document.setEditingText($0) },
                onFinish: { document.endEditingText() }
            )
            .id(id)
            .frame(width: width * zoom, height: height * zoom)
            .offset(x: (board.origin.x + layer.frame.minX) * zoom + viewport.pan.width,
                    y: (board.origin.y + layer.frame.minY) * zoom + viewport.pan.height)
        }
    }

    /// Every artboard at its own position on the canvas. Names are drawn separately, in `frameLabels`.
    private var artboards: some View {
        let live = liveArtboardIDs
        let library = document.componentLibrary
        // Flat frames are bitmaps drawn at this many pixels per point.
        let pixelScale = ArtboardRasterCache.pixelScale(zoom: viewport.zoom, displayScale: displayScale)
        // Frames well off screen aren't drawn at all, unless something is going on in them.
        let shown = viewport.visibleRect(in: canvasSize).insetBy(dx: -200 / viewport.zoom, dy: -200 / viewport.zoom)
        return ZStack(alignment: .topLeading) {
            ForEach(document.artboards.filter { $0.isCanvas || live.contains($0.id) || $0.canvasFrame.intersects(shown) }) { artboard in
                artboardView(artboard, isLive: live.contains(artboard.id), library: library,
                             pixelScale: pixelScale)
                    // Dragging a frame drawn flat moves the shape under the pointer, or else
                    // the frame. Outside the view, so it carries on as the frame opens up,
                    // and alongside its click; it leaves drags on live frames to them.
                    .simultaneousGesture(flatDragGesture(for: artboard), including: artboard.isCanvas ? .subviews : .all)
                    .offset(x: artboard.origin.x, y: artboard.origin.y)
                    .zIndex(shapeMove?.source == artboard.id ? 1 : 0)
            }
        }
        // Instances in live layers draw from this.
        .environment(\.componentLibrary, library)
    }

    /// Drags out a selection box on empty canvas with the move tool, selecting as it goes.
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { value in
                guard tool == .move else { return }
                // Starting on a loose shape drawn flat moves it instead.
                if marquee == nil, flatMove == nil, let board = document.canvasBoard,
                   let layer = board.layer(at: viewport.canvasPoint(for: value.startLocation)) {
                    flatMove = beginFlatMove(layer, on: board)
                }
                if flatMove != nil {
                    flatMove?.offset = flatDelta(value.translation)
                    return
                }
                if marquee == nil {
                    let keep: (frames: Set<Artboard.ID>, items: Set<UUID>) = NSEvent.modifierFlags.contains(.shift) ? document.canvasSelection : ([], [])
                    marquee = Marquee(start: value.startLocation, end: value.location, keptFrames: keep.frames, keptItems: keep.items)
                }
                marquee?.end = value.location
                guard let marquee else { return }
                let hits = document.marqueeHits(marquee.canvasRect(viewport))
                let selection = Selection(frames: marquee.keptFrames.union(hits.frames), items: marquee.keptItems.union(hits.items))
                if selection != document.selection { document.selection = selection }
            }
            .onEnded { _ in
                marquee = nil
                endFlatMove()
            }
    }

    /// Drags on a frame drawn flat: the shape under the pointer (selecting it, which opens
    /// the frame), or the whole frame when there's none.
    private func flatDragGesture(for artboard: Artboard) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard !artboard.isCanvas else { return }
                if flatDrag?.artboard != artboard.id {
                    flatDrag = (artboard.id, !liveArtboardIDs.contains(artboard.id))
                    guard flatDrag?.wasFlat == true else { return }
                    let point = viewport.canvasPoint(for: value.startLocation)
                    let local = CGPoint(x: point.x - artboard.origin.x, y: point.y - artboard.origin.y)
                    if let layer = artboard.layer(at: local) {
                        flatMove = beginFlatMove(layer, on: artboard)
                    }
                }
                guard flatDrag?.wasFlat == true else { return }
                if flatMove != nil {
                    flatMove?.offset = flatDelta(value.translation)
                } else {
                    moveFrame(artboard, by: value.translation)
                }
            }
            .onEnded { _ in
                if flatDrag?.wasFlat == true {
                    endFlatMove()
                    endFrameMove()
                }
                flatDrag = nil
            }
    }

    /// Selects what a drag starting on `layer` moves, unless it's selected already, and
    /// notes where everything it moves started.
    private func beginFlatMove(_ layer: Layer, on artboard: Artboard) -> FlatMove {
        let candidates = [layer.id] + artboard.ancestors(of: layer.id)
        let item = candidates.first(where: document.selectedItemIDs.contains) ?? layer.id
        if !document.selectedItemIDs.contains(item) { document.selectedItemIDs = [item] }
        let items = artboard.normalized(document.selectedItemIDs)
        let moved = Set(items.flatMap { artboard.layers(in: $0).map(\.id) })
        return FlatMove(before: document.snapshot, originals: artboard.layers.filter { moved.contains($0.id) },
                        artboard: artboard.id)
    }

    /// A drag's movement in canvas points, to whole points.
    private func flatDelta(_ translation: CGSize) -> CGSize {
        CGSize(width: (translation.width / viewport.zoom).rounded(), height: (translation.height / viewport.zoom).rounded())
    }

    private func endFlatMove() {
        if let flatMove {
            document.moveLayersLive(flatMove.originals, by: flatMove.offset)
            document.commitMove(restoring: flatMove.before, undoManager: undoManager)
        }
        flatMove = nil
    }

    /// What a flat move shows on the artboard it's on.
    private func flatMovePreview(for artboard: Artboard) -> MovePreview? {
        guard let flatMove, flatMove.artboard == artboard.id else { return nil }
        return MovePreview(layers: Set(flatMove.originals.map(\.id)), offset: flatMove.offset)
    }

    /// A click on a frame drawn flat: selects the shape under the pointer, as clicking its
    /// live view would (⇧ adds it or takes it out), or else the frame itself.
    private func clickFlat(_ artboard: Artboard, at point: CGPoint) {
        guard let layer = artboard.layer(at: point) else {
            document.selectedArtboardID = artboard.id
            return
        }
        if NSEvent.modifierFlags.contains(.shift) {
            var items = document.selectedItemIDs.filter(artboard.contains(item:))
            if items.contains(layer.id) { items.remove(layer.id) } else { items.insert(layer.id) }
            document.selectedItemIDs = items
        } else {
            document.selectedItemIDs = [layer.id]
        }
    }

    /// The artboards drawn as live layers, each its own view taking clicks and drags: the
    /// one open for editing, and any a drag or an edit is under way in. The rest, the
    /// canvas's loose shapes included, are drawn as one flat picture each, which keeps
    /// panning and zooming quick on pages with many layers.
    private var liveArtboardIDs: Set<Artboard.ID> {
        var ids: Set<Artboard.ID> = []
        // The selected frame, or the one holding the selected layers.
        if let id = document.editingArtboardID { ids.insert(id) }
        if let id = shapeMove?.source { ids.insert(id) }
        if let id = shapeMove?.target { ids.insert(id) }
        for item in [document.editingTextID, document.editingVectorID].compactMap({ $0 }) {
            if let board = document.artboard(containing: item) { ids.insert(board.id) }
        }
        return ids
    }

    @ViewBuilder
    private func artboardView(_ artboard: Artboard, isLive: Bool, library: ComponentLibrary, pixelScale: CGFloat) -> some View {
        let isSelected = document.selectedFrameIDs.contains(artboard.id)
        let isHovered = hoveredArtboardID == artboard.id || shapeMove?.target == artboard.id
        let highlight: FrameHighlight = isSelected ? .selected : (isHovered ? .hovered : .none)
        if artboard.isCanvas {
            // Loose shapes: no edges to highlight, move or resize.
            if isLive {
                ArtboardView(artboard: artboard, document: document, camera: camera,
                             flatMovePreview: flatMovePreview(for: artboard)) { shapeMove = $0 }
            } else {
                // Clicks and drags go through to the canvas, which picks the shape underneath.
                FlatArtboardView(artboard: artboard, images: document.images, library: library, pixelScale: pixelScale)
                    .equatable()
                    .allowsHitTesting(false)
            }
        } else if !isLive {
            FlatArtboardView(artboard: artboard, images: document.images, library: library, pixelScale: pixelScale)
                .equatable()
                .clipped()
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                .overlay { FrameHighlightBorder(highlight: highlight, zoom: viewport.zoom) }
                .contentShape(Rectangle())
                // Selects the shape under the pointer, which opens the frame, or the frame.
                .onTapGesture { location in clickFlat(artboard, at: location) }
        } else {
            ArtboardView(artboard: artboard, document: document, camera: camera, highlight: highlight,
                         flatMovePreview: flatMovePreview(for: artboard)) {
                shapeMove = $0
            }
                // Dragging an empty part of the frame moves the frame. Shapes have their own
                // drag, which wins over this one, so dragging a shape still moves just the shape.
                .gesture(frameMoveGesture(for: artboard))
                .overlay(alignment: .topLeading) {
                    // Only a frame selected on its own can be resized.
                    if document.selectedArtboardID == artboard.id { frameHandles(for: artboard) }
                }
        }
    }

    /// Every frame's name, just above its top-left corner. Drawn outside the zoomed
    /// canvas, so names stay the same size and sharp at any zoom, like Figma's.
    private var frameLabels: some View {
        // Labels of frames well out of view aren't laid out at all.
        let shown = viewport.visibleRect(in: canvasSize).insetBy(dx: -200 / viewport.zoom, dy: -200 / viewport.zoom)
        let scheme = CanvasBackground.colorScheme(for: document.currentPage.background) ?? colorScheme
        return ZStack(alignment: .topLeading) {
            ForEach(document.frames.filter { $0.canvasFrame.intersects(shown) }) { artboard in
                frameLabel(artboard, colorScheme: scheme)
                    .offset(x: artboard.origin.x * viewport.zoom + viewport.pan.width,
                            y: artboard.origin.y * viewport.zoom + viewport.pan.height)
            }
        }
    }

    /// A frame's name. Click it to select the frame, or drag it to move the frame.
    /// A name longer than the frame is on screen is cut short.
    private func frameLabel(_ artboard: Artboard, colorScheme: ColorScheme) -> some View {
        let isSelected = document.selectedFrameIDs.contains(artboard.id)
        let isHovered = hoveredArtboardID == artboard.id || shapeMove?.target == artboard.id
        return Text(artboard.name)
            .font(.system(size: 11))
            .foregroundStyle(isSelected || isHovered ? Color.frameLabelHighlight : Color.secondary)
            // Light on a dark canvas, dark on a light one.
            .environment(\.colorScheme, colorScheme)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: max(artboard.size.width * viewport.zoom, 24), alignment: .leading)
            .fixedSize()
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    hoveredArtboardID = artboard.id
                } else if hoveredArtboardID == artboard.id {
                    hoveredArtboardID = nil
                }
            }
            .onTapGesture { document.selectedArtboardID = artboard.id }
            .gesture(frameMoveGesture(for: artboard))
            // Its bottom sits 6 points above the frame's top edge. Laid out in a frame of no
            // height at the canvas's corner and then moved, so it's never laid out off the
            // canvas, where it wouldn't be drawn.
            .padding(.bottom, 6)
            .frame(height: 0, alignment: .bottomLeading)
    }

    /// Square handles on a selected frame's corners. Each stays 7 points on screen.
    private func frameHandles(for artboard: Artboard) -> some View {
        let corners = ResizeHandle.allCases.filter(\.isCorner)
        let local = CGRect(origin: .zero, size: artboard.size)
        return ZStack(alignment: .topLeading) {
            ForEach(corners, id: \.self) { handle in
                Rectangle()
                    .fill(.white)
                    .strokeBorder(Color.frameHighlight, lineWidth: 1 / viewport.zoom)
                    .frame(width: 7 / viewport.zoom, height: 7 / viewport.zoom)
                    // A slightly larger hit area than the visible square.
                    .padding(3 / viewport.zoom)
                    .contentShape(Rectangle())
                    .pointerStyle(.frameResize(position: handle.pointerPosition))
                    .position(handle.point(on: local))
                    .gesture(frameResizeGesture(for: artboard, handle: handle))
            }
        }
        .frame(width: artboard.size.width, height: artboard.size.height, alignment: .topLeading)
    }

    /// Drags a frame around the canvas by its label or an empty part of it, recording a single undo step on release.
    /// Its shapes come along, since their positions are relative to the frame.
    private func frameMoveGesture(for artboard: Artboard) -> some Gesture {
        // Global space: the frame moves under the pointer, so its local space would shift mid-drag.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in moveFrame(artboard, by: value.translation) }
            .onEnded { _ in endFrameMove() }
    }

    /// Moves a frame by a drag's `translation` from where it was when the drag began, selecting it.
    private func moveFrame(_ artboard: Artboard, by translation: CGSize) {
        if frameMoveOrigin?.id != artboard.id {
            frameMoveOrigin = artboard
            document.selectedArtboardID = artboard.id
        }
        guard let start = frameMoveOrigin else { return }
        document.updateArtboardLive(start.id) {
            $0.origin = CGPoint(
                x: (start.origin.x + translation.width / viewport.zoom).rounded(),
                y: (start.origin.y + translation.height / viewport.zoom).rounded()
            )
        }
    }

    /// Records a frame move as one undo step.
    private func endFrameMove() {
        if let start = frameMoveOrigin {
            document.commitLiveEdit(from: start, actionName: "Move Artboard", undoManager: undoManager)
        }
        frameMoveOrigin = nil
    }

    /// Drags a corner handle to resize a frame, recording a single undo step on release.
    /// The frame's shapes stay where they are on the canvas. Hold ⇧ to keep
    /// proportions, and ⌥ to resize from the center.
    private func frameResizeGesture(for artboard: Artboard, handle: ResizeHandle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if frameResizeOrigin?.id != artboard.id {
                    frameResizeOrigin = artboard
                }
                guard let start = frameResizeOrigin else { return }
                let flags = NSEvent.modifierFlags
                let rect = Resizing.resize(
                    start.canvasFrame,
                    handle: handle,
                    by: CGSize(width: value.translation.width / viewport.zoom,
                               height: value.translation.height / viewport.zoom),
                    keepAspect: flags.contains(.shift),
                    fromCenter: flags.contains(.option)
                )
                document.reframeArtboardLive(start.id, to: rect)
            }
            .onEnded { _ in
                if let start = frameResizeOrigin {
                    document.commitReframe(from: start, actionName: "Resize Artboard", undoManager: undoManager)
                }
                frameResizeOrigin = nil
            }
    }
}

/// Shapes drawn flat being dragged: how the document was before, for the undo step, and
/// where each moved shape started.
struct FlatMove {
    var before: DesignDocument.StructureSnapshot
    var originals: [Layer]
    /// The artboard they're on.
    var artboard: Artboard.ID
    /// How far they've been dragged, in canvas points; the document only changes on letting go.
    var offset: CGSize = .zero
}

/// Shapes being dragged, drawn this far from where the document has them until let go.
struct MovePreview: Equatable {
    var layers: Set<Layer.ID>
    var offset: CGSize
}

/// A selection box being dragged out on the canvas, in the canvas view's points, and
/// what was selected before it when it was started with ⇧.
struct Marquee: Equatable {
    var start: CGPoint
    var end: CGPoint
    var keptFrames: Set<Artboard.ID>
    var keptItems: Set<UUID>

    var screenRect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// The box on the canvas.
    func canvasRect(_ viewport: CanvasViewport) -> CGRect {
        let rect = screenRect
        return CGRect(origin: viewport.canvasPoint(for: rect.origin),
                      size: CGSize(width: rect.width / viewport.zoom, height: rect.height / viewport.zoom))
    }
}

/// How a frame's border is drawn.
enum FrameHighlight {
    case none
    /// The pointer is over its label: a 2-point border.
    case hovered
    /// Selected: a 1-point border, with corner handles drawn separately.
    case selected
}

/// A shape drag on the canvas: the frame the shapes are in, and the frame they'd move
/// into if let go now, if another.
struct ShapeMove: Equatable {
    var source: Artboard.ID
    /// The frame they'd go into, which lights up; nil for their own frame or the canvas.
    var target: Artboard.ID?
}

/// A tap anywhere in the view's frame, empty parts included, when `isOn`.
private struct EmptyAreaTap: ViewModifier {
    let isOn: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            content
        }
    }
}

/// Where dragged shapes go when let go: into another frame, or loose onto the canvas.
enum MoveDestination: Equatable {
    case frame(Artboard.ID)
    case canvas

    var frame: Artboard.ID? {
        if case .frame(let id) = self { id } else { nil }
    }

    /// Where shapes on `source` whose middle is at `middle` on the canvas go: the topmost
    /// of `frames` under it, or the canvas when none is; nil when that's where they are.
    static func `for`(middle: CGPoint, from source: Artboard, frames: [Artboard]) -> MoveDestination? {
        if let target = frames.last(where: { $0.canvasFrame.contains(middle) }) {
            return target.id == source.id ? nil : .frame(target.id)
        }
        return source.isCanvas ? nil : .canvas
    }
}

struct ArtboardView: View {
    let artboard: Artboard
    let document: DesignDocument
    /// Where the canvas is looking. Its magnification turns pointer movement into artboard points.
    let camera: CanvasCamera
    /// The canvas magnification. Read from the camera, so drags in progress always use the
    /// current one, even in layer views that weren't redrawn as the zoom changed.
    var zoom: CGFloat { camera.viewport.zoom }
    /// The blue border for a hovered label or a selected frame.
    var highlight: FrameHighlight = .none
    /// A drag that began on this frame while it was drawn flat, moving these shapes; see
    /// `CanvasView.flatMove`.
    var flatMovePreview: MovePreview? = nil
    /// Told where a shape drag is going while it's under way, and nil when it ends.
    var onShapeMove: (ShapeMove?) -> Void = { _ in }
    @Environment(\.undoManager) private var undoManager

    /// The layer as it was when the current resize began.
    @State private var dragOrigin: Layer?
    /// The shape as it was when the current turn began.
    @State private var rotateOrigin: Layer?
    /// The shape as it was when the current corner radius drag began.
    @State private var radiusOrigin: Layer?
    /// The handle being dragged in the current resize.
    @State private var activeHandle: ResizeHandle?
    /// The shape the current move started on.
    @State private var dragSourceID: Layer.ID?
    /// Every shape the current move is moving, as it was when the move began.
    /// For an ⌥-drag these are the copies.
    @State private var moveOrigins: [Layer] = []
    /// The shapes and groups the current move is moving: the selection, or its copies.
    @State private var movedItems: Set<UUID> = []
    /// How the document looked before the current move, for its undo step.
    @State private var moveBefore: DesignDocument.StructureSnapshot?
    /// Whether the current move is an ⌥-drag that made copies.
    @State private var isDuplicating = false
    /// How far the pointer has moved in the current drag, in screen points.
    @State private var dragTranslation: CGSize = .zero
    /// How far the moving shapes are drawn from where they are in the document. A move
    /// only changes the document when it's let go, so nothing else in the window, such
    /// as the panels, the sidebar or the navigator, has to keep up while it's dragged.
    @State private var moveOffset: CGSize = .zero
    /// Lines the dragged layer has snapped to (any drag without ⌘).
    @State private var guides: [SnapGuide] = []
    /// Gaps around the dragged layer (⇧-drag).
    @State private var distances: [DistanceMeasurement] = []

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The canvas board has no background, so clicks on empty canvas reach the canvas.
            if !artboard.isCanvas {
                Rectangle().fill(artboard.background)
            }
            // Hidden shapes aren't drawn. Locked ones are, but clicks and drags pass
            // through them to the frame underneath.
            // Its own view that only redraws when the layers change, not on every zoom step.
            let move = movePreview
            ArtboardLayers(owner: self, artboard: artboard, editingTextID: document.editingTextID,
                           editingVectorID: document.editingVectorID, imageCount: document.images.count,
                           moving: move?.layers ?? [])
                .equatable()
            // The shapes being moved, drawn where they're dragged to, on top. They stay in
            // place in the layers underneath, unseen, so their drag carries on.
            if let move {
                ZStack(alignment: .topLeading) {
                    ForEach(artboard.visibleLayers.filter { move.layers.contains($0.id) }) { layer in
                        placed(layer)
                    }
                }
                .offset(move.offset)
                .allowsHitTesting(false)
            }
            // An outline around each selected shape, and around everything in each selected group.
            // A turned shape's outline turns with it; groups get the upright box around them.
            ForEach(selectionBounds.filter { $0.id != document.editingVectorID }, id: \.id) { item in
                // Divide by zoom so the outline stays the same thickness on screen.
                Rectangle()
                    .stroke(Color.accentColor, lineWidth: 1.5 / zoom)
                    .frame(width: item.bounds.width, height: item.bounds.height)
                    .rotationEffect(.degrees(item.rotation))
                    .offset(x: item.bounds.minX, y: item.bounds.minY)
                    .offset(move?.offset ?? .zero)
                    .allowsHitTesting(false)
            }
            if let editing = artboard.layers.first(where: { $0.id == document.editingVectorID }) {
                VectorEditOverlay(layer: editing, document: document, zoom: zoom)
            } else if let selected = artboard.layers.first(where: { $0.id == document.selectedLayerID }),
                      selected.id == document.editingGradientID, let gradient = selected.activeGradient,
                      !artboard.isHidden(selected.id), !artboard.isLocked(selected.id) {
                // In place of its resize handles while the fill palette is on Gradient.
                GradientEditOverlay(layer: selected, gradient: gradient, document: document, zoom: zoom)
            } else if let selected = artboard.layers.first(where: { $0.id == document.selectedLayerID }),
               !artboard.isHidden(selected.id), !artboard.isLocked(selected.id) {
                Group {
                    rotateHandles(for: selected)
                    // Too small on screen and they'd crowd the resize handles.
                    if selected.hasCorners, min(selected.frame.width, selected.frame.height) * zoom >= 40 {
                        radiusHandles(for: selected)
                    }
                    resizeHandles(for: selected)
                }
                .offset(move?.layers.contains(selected.id) == true ? move!.offset : .zero)
            }
            DragOverlay(extent: guideExtent, zoom: zoom, guides: guides, distances: distances)
        }
        // Pinned to the top-left corner: a layer reaching past the frame's edge makes the
        // stack bigger than the frame, and centring that would shift every layer.
        .frame(width: max(reach.maxX, 1), height: max(reach.maxY, 1), alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        // Shapes only take clicks inside this view's own frame, so the canvas board's frame
        // stretches over everything loose on it, left of and above its corner too, and is
        // then moved back so its corner stays at the canvas's origin.
        .padding(.leading, max(-reach.minX, 0))
        .padding(.top, max(-reach.minY, 0))
        .offset(x: min(reach.minX, 0), y: min(reach.minY, 0))
        // Shapes being dragged show outside the frame, on their way to another one.
        // Loose shapes on the canvas have no edges to be cut off at.
        .clipShape(Rectangle().inset(by: moveOrigins.isEmpty && !artboard.isCanvas ? 0 : -100_000))
        // Frames cast a shadow; the canvas board isn't a thing on the canvas to shadow.
        .shadow(color: .black.opacity(artboard.isCanvas ? 0 : 0.15), radius: artboard.isCanvas ? 0 : 4, y: 1)
        .overlay { FrameHighlightBorder(highlight: highlight, zoom: zoom) }
        // Clicking an empty part of an artboard selects the artboard. The canvas board has
        // no empty part of its own: clicks there are on the canvas. (A content shape would
        // also limit where its loose shapes take clicks, so it gets none.)
        .modifier(EmptyAreaTap(isOn: !artboard.isCanvas) { document.selectedArtboardID = artboard.id })
        // Pressing or releasing ⌘, ⇧ or ⌥ mid-drag takes effect without waiting for the mouse to move.
        .onModifierKeysChanged(mask: [.command, .shift, .option]) { _, _ in
            if dragOrigin != nil || !moveOrigins.isEmpty { applyDrag() }
        }
    }

    /// The shapes being dragged and how far, from this view's own drag or one that began
    /// while the frame was flat.
    private var movePreview: MovePreview? {
        if !moveOrigins.isEmpty { return MovePreview(layers: Set(moveOrigins.map(\.id)), offset: moveOffset) }
        return flatMovePreview
    }

    /// A layer drawn where it is, without clicks: for the shapes being dragged.
    private func placed(_ layer: Layer) -> some View {
        shape(for: layer)
            .frame(width: layer.frame.width, height: layer.frame.height)
            .scaleEffect(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1)
            .rotationEffect(.degrees(layer.rotation))
            .offset(x: layer.frame.minX, y: layer.frame.minY)
    }

    /// What this view covers, in this artboard's points: a frame's own rectangle, or for
    /// the canvas board everything loose on it, with room around for its handles.
    private var reach: CGRect {
        guard artboard.isCanvas else { return CGRect(origin: .zero, size: artboard.size) }
        guard let content = artboard.contentBounds else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let room = 40 / zoom
        return content.insetBy(dx: -room, dy: -room)
    }

    /// Where snap guides reach, in this artboard's points: across the frame, or across
    /// everything loose on the canvas.
    private var guideExtent: CGRect {
        guard artboard.isCanvas else { return CGRect(origin: .zero, size: artboard.size) }
        return document.artboard(withID: artboard.id)?.contentBounds ?? .zero
    }

    /// This artboard's own points, for pointer positions while turning a shape.
    private static let space = "artboard"

    /// The selected shapes and groups on this artboard, each with its outline: a shape's
    /// own box and turn, or the upright box around a group.
    private var selectionBounds: [(id: UUID, bounds: CGRect, rotation: CGFloat)] {
        document.highlightedItemIDs.compactMap { id in
            if let layer = artboard.layers.first(where: { $0.id == id }) { return (id, layer.frame, layer.rotation) }
            return artboard.bounds(of: id).map { (id, $0, 0) }
        }
    }

    /// What a drag on `layer` moves: the shape, or a group it's in when that group is
    /// selected (after Escape has stepped out to it).
    private func target(for layer: Layer) -> UUID {
        let candidates = [layer.id] + artboard.ancestors(of: layer.id)
        return candidates.first(where: document.selectedItemIDs.contains) ?? layer.id
    }

    /// Selects the clicked shape itself, even inside a group; Escape steps out to its groups.
    /// ⇧ adds it to the selection or takes it out. ⌘ also shows it in the Layers panel.
    private func click(_ layer: Layer) {
        let item = layer.id
        let flags = NSEvent.modifierFlags
        // Clicking inside the vector being edited, off its points, deselects them.
        if document.editingVectorID == item {
            document.selectedVectorNodes = []
            return
        }
        // Double-clicking text types into it.
        if layer.kind == .text, NSApp.currentEvent?.clickCount == 2, !artboard.isLocked(item) {
            document.beginEditingText(item, undoManager: undoManager)
            return
        }
        // Double-clicking a vector edits its points.
        if layer.kind == .vector, NSApp.currentEvent?.clickCount == 2, !artboard.isLocked(item) {
            document.beginEditingVector(item)
            return
        }
        // Double-clicking an instance goes to its component, to edit it there.
        if layer.kind == .instance, NSApp.currentEvent?.clickCount == 2, let id = layer.componentID, document.isComponent(id) {
            document.showComponent(id)
            return
        }
        if flags.contains(.command) {
            document.reveal(item)
        } else if flags.contains(.shift) {
            // Only items on this artboard can be selected together.
            var items = document.selectedItemIDs.filter(artboard.contains(item:))
            if items.contains(item) { items.remove(item) } else { items.insert(item) }
            document.selectedItemIDs = items
        } else {
            document.selectedItemIDs = [item]
        }
    }

    /// What right-clicking a shape on the canvas offers.
    @ViewBuilder
    private func layerMenu(for layer: Layer) -> some View {
        if layer.kind == .text {
            Button("Edit Text", systemImage: "character.cursor.ibeam") {
                document.beginEditingText(layer.id, undoManager: undoManager)
            }
            .disabled(artboard.isLocked(layer.id))
            Divider()
        }
        if layer.kind == .vector {
            Button("Edit Points", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                document.beginEditingVector(layer.id)
            }
            .disabled(artboard.isLocked(layer.id))
            Divider()
        }
        if layer.kind == .instance {
            Button("Go to Component", systemImage: Layer.Kind.componentSymbol) {
                if let id = layer.componentID { document.showComponent(id) }
            }
            .disabled(layer.componentID.map(document.isComponent) != true)
            Button("Detach Instance", systemImage: "square.dashed") {
                document.detachInstance(layer.id, undoManager: undoManager)
            }
            if !layer.overrides.isEmpty {
                Button("Reset Changes", systemImage: "arrow.counterclockwise") {
                    document.resetOverrides(layer.id, undoManager: undoManager)
                }
            }
            Divider()
        }
        // The whole selection when the shape is part of it, else just this shape.
        let items = document.selectedItemIDs.contains(layer.id) ? document.selectedItemIDs : [layer.id]
        Button("Create Component", systemImage: Layer.Kind.componentSymbol) {
            document.createComponent(from: items, undoManager: undoManager)
        }
        Divider()
        Button(items.count == 1 ? "Delete" : "Delete \(items.count) Layers", systemImage: "trash", role: .destructive) {
            document.delete(items, undoManager: undoManager)
        }
    }

    /// Makes sure what a drag starting on `layer` should move is selected, and returns it.
    /// Dragging something already selected moves the whole selection.
    private func selectForDrag(_ layer: Layer) -> Set<UUID> {
        let item = target(for: layer)
        if !document.selectedItemIDs.contains(item) {
            if NSEvent.modifierFlags.contains(.shift) {
                document.selectedItemIDs = document.selectedItemIDs.filter(artboard.contains(item:)).union([item])
            } else {
                document.selectedItemIDs = [item]
            }
        }
        return artboard.normalized(document.selectedItemIDs)
    }

    /// Drags a layer, updating it live and recording a single undo step on release.
    /// Snaps by default; hold ⌘ to move freely, and ⇧ to see the distances around it.
    /// Holding ⌥ as the drag starts drags a copy instead, placed directly above the original.
    private func moveGesture(for layer: Layer) -> some Gesture {
        // Global space: the layer moves under the pointer, so its local space would shift mid-drag.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragSourceID != layer.id {
                    dragSourceID = layer.id
                    var before = document.snapshot
                    var items = Array(selectForDrag(layer))
                    isDuplicating = false
                    if NSEvent.modifierFlags.contains(.option),
                       let (copies, duplicateBefore) = document.beginDuplicateDrag(items: Set(items)) {
                        items = copies
                        before = duplicateBefore
                        isDuplicating = true
                    }
                    moveBefore = before
                    movedItems = Set(items)
                    // Read the document, not `artboard`, which doesn't have the copies yet.
                    let current = document.artboard(withID: artboard.id) ?? artboard
                    moveOrigins = current.layers.filter { layer in
                        items.contains { current.layers(in: $0).contains { $0.id == layer.id } }
                    }
                }
                dragTranslation = value.translation
                applyDrag()
            }
            .onEnded { _ in endDrag() }
    }

    /// The eight square handles around the selected layer. Each stays the same size on screen.
    private func resizeHandles(for layer: Layer) -> some View {
        ForEach(ResizeHandle.allCases, id: \.self) { handle in
            Rectangle()
                .fill(.white)
                .stroke(Color.accentColor, lineWidth: 1 / zoom)
                .frame(width: 8 / zoom, height: 8 / zoom)
                // A slightly larger hit area than the visible square.
                .padding(3 / zoom)
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: handle.pointerPosition))
                .position(handle.point(on: layer.frame).rotated(by: layer.rotation, around: layer.frame.center))
                .gesture(resizeGesture(for: layer, handle: handle))
        }
    }

    /// Areas just outside each corner of the selected shape: dragging one turns the shape
    /// around its middle, like Figma. Hold ⇧ to turn in steps of 15°.
    private func rotateHandles(for layer: Layer) -> some View {
        let corners = ResizeHandle.allCases.filter(\.isCorner)
        let size = 18 / zoom
        let reach = 10 / zoom
        return ForEach(corners, id: \.self) { corner in
            let point = corner.point(on: layer.frame)
            let outside = CGPoint(x: point.x + CGFloat(corner.x) * reach, y: point.y + CGFloat(corner.y) * reach)
            Color.clear
                .frame(width: size, height: size)
                .contentShape(Rectangle())
                .pointerStyle(.image(Image(systemName: "arrow.trianglehead.clockwise.rotate.90"), hotSpot: .center))
                .position(outside.rotated(by: layer.rotation, around: layer.frame.center))
                .gesture(rotateGesture(for: layer))
        }
    }

    /// Small round handles just inside each corner of a selected rectangle or image, like
    /// Figma's. Dragging one toward the middle rounds all four corners, or only its own
    /// when the shape's corners are set separately. Each handle sits where its corner's
    /// curve starts, and never closer to the corner than a few points.
    private func radiusHandles(for layer: Layer) -> some View {
        let radii = layer.drawnCornerRadii
        return ForEach(CornerRadii.corners, id: \.self) { corner in
            let inset = max(radii[corner], 12 / zoom)
            let point = corner.point(on: layer.frame)
            let inside = CGPoint(x: point.x - CGFloat(corner.x) * inset, y: point.y - CGFloat(corner.y) * inset)
            Circle()
                .fill(.white)
                .stroke(Color.accentColor, lineWidth: 1 / zoom)
                .frame(width: 8 / zoom, height: 8 / zoom)
                // A slightly larger hit area than the visible circle.
                .padding(3 / zoom)
                .contentShape(Circle())
                .position(inside.rotated(by: layer.rotation, around: layer.frame.center))
                .gesture(radiusGesture(for: layer, corner: corner))
        }
    }

    private func radiusGesture(for layer: Layer, corner: ResizeHandle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if radiusOrigin?.id != layer.id { radiusOrigin = layer }
                guard let start = radiusOrigin else { return }
                let radius = Self.cornerRadius(for: start, corner: corner, pointer: value.location)
                document.updateLayerLive(start.id) { layer in
                    if layer.separateCorners { layer.cornerRadii[corner] = radius } else { layer.cornerRadius = radius }
                }
            }
            .onEnded { _ in
                if let start = radiusOrigin {
                    document.commitLiveEdit(from: start, actionName: "Change Corner Radius", undoManager: undoManager)
                }
                radiusOrigin = nil
            }
    }

    /// The corner radius for a pointer at `pointer` dragging `corner`'s handle: how far in
    /// from that corner it is, along the line to the middle, in whole points from zero to
    /// half the shape's shorter side.
    static func cornerRadius(for layer: Layer, corner: ResizeHandle, pointer: CGPoint) -> CGFloat {
        let local = pointer.rotated(by: -layer.rotation, around: layer.frame.center)
        let point = corner.point(on: layer.frame)
        let inward = ((local.x - point.x) * CGFloat(-corner.x) + (local.y - point.y) * CGFloat(-corner.y)) / 2
        return min(max(inward.rounded(), 0), layer.maxCornerRadius)
    }

    private func rotateGesture(for layer: Layer) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if rotateOrigin?.id != layer.id { rotateOrigin = layer }
                guard let start = rotateOrigin else { return }
                let middle = start.frame.center
                let angle = { (p: CGPoint) in atan2(p.y - middle.y, p.x - middle.x) * 180 / .pi }
                var degrees = start.rotation + angle(value.location) - angle(value.startLocation)
                if NSEvent.modifierFlags.contains(.shift) { degrees = (degrees / 15).rounded() * 15 }
                document.updateLayerLive(start.id) { $0.rotation = Layer.normalizedRotation(degrees) }
            }
            .onEnded { _ in
                if let start = rotateOrigin {
                    document.commitLiveEdit(from: start, actionName: "Rotate", undoManager: undoManager)
                }
                rotateOrigin = nil
            }
    }

    /// Drags a handle to resize a layer, recording a single undo step on release.
    /// Snaps the moving edges by default; hold ⌘ to resize freely, ⇧ to keep
    /// proportions, and ⌥ to resize from the center.
    private func resizeGesture(for layer: Layer, handle: ResizeHandle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if dragOrigin?.id != layer.id || activeHandle != handle {
                    dragOrigin = layer
                    activeHandle = handle
                }
                dragTranslation = value.translation
                applyDrag()
            }
            .onEnded { _ in endDrag() }
    }

    /// Where the moving shapes would go if let go now, going by their middle: into the
    /// topmost other frame under it, or out onto the canvas when it's over empty canvas.
    /// Nil while they're over their own frame, or loose shapes are over empty canvas.
    private func moveDestination() -> MoveDestination? {
        guard let first = moveOrigins.first, let current = document.artboard(withID: artboard.id) else { return nil }
        let bounds = moveOrigins.dropFirst().reduce(first.visualBounds) { $0.union($1.visualBounds) }
        let middle = CGPoint(x: current.origin.x + bounds.midX + moveOffset.width,
                             y: current.origin.y + bounds.midY + moveOffset.height)
        return MoveDestination.for(middle: middle, from: current, frames: document.frames)
    }

    private func endDrag() {
        if let before = moveBefore {
            let destination = moveDestination()
            // Only now does the move reach the document.
            document.moveLayersLive(moveOrigins, by: moveOffset)
            // Let go over another frame: the shapes move into it, staying where they are
            // on the canvas, in the same undo step as the move.
            switch destination {
            case .frame(let target): document.transferItemsLive(movedItems, to: target)
            case .canvas: document.transferItemsLive(movedItems, to: document.canvasBoardIDLive())
            case nil: break
            }
            onShapeMove(nil)
            if isDuplicating {
                // One undo step removes the copies, wherever they were dragged.
                document.commitDuplicateDrag(restoring: before, undoManager: undoManager)
            } else {
                document.commitMove(restoring: before, undoManager: undoManager)
            }
        } else if let start = dragOrigin {
            document.commitLiveEdit(from: start, actionName: "Resize Layer", undoManager: undoManager)
        }
        dragOrigin = nil
        dragSourceID = nil
        moveOrigins = []
        movedItems = []
        moveOffset = .zero
        moveBefore = nil
        isDuplicating = false
        activeHandle = nil
        guides = []
        distances = []
    }

    /// Moves the dragged shapes, or resizes the dragged shape, to follow the pointer,
    /// snapping and measuring according to the modifier keys held right now.
    private func applyDrag() {
        if let start = dragOrigin, let activeHandle {
            applyResize(start, handle: activeHandle)
            return
        }
        guard let first = moveOrigins.first else { return }
        let flags = NSEvent.modifierFlags
        let snapping = !flags.contains(.command)
        let measuring = flags.contains(.shift)

        // Everything being moved snaps and measures as one rectangle.
        let start = moveOrigins.dropFirst().reduce(first.visualBounds) { $0.union($1.visualBounds) }
        let moving = Set(moveOrigins.map(\.id))
        var frame = start
        frame.origin = CGPoint(
            x: (start.minX + dragTranslation.width / zoom).rounded(),
            y: (start.minY + dragTranslation.height / zoom).rounded()
        )
        if snapping {
            let snapped = Snapping.snap(
                frame, moving: moving, in: artboard, threshold: Snapping.screenThreshold / zoom
            )
            frame = snapped.frame
            guides = snapped.guides
        } else {
            guides = []
        }
        distances = measuring ? Snapping.distances(from: frame, moving: moving, in: artboard) : []

        moveOffset = CGSize(width: frame.minX - start.minX, height: frame.minY - start.minY)
        onShapeMove(ShapeMove(source: artboard.id, target: moveDestination()?.frame))
    }

    private func applyResize(_ start: Layer, handle: ResizeHandle) {
        let flags = NSEvent.modifierFlags
        let keepAspect = flags.contains(.shift)
        let fromCenter = flags.contains(.option)
        // Snapping one edge can't also keep proportions or a fixed center, so it only applies to
        // plain resizes of upright shapes.
        let snapping = !flags.contains(.command) && !keepAspect && !fromCenter && start.rotation == 0

        var frame = Resizing.resize(
            start.frame,
            rotation: start.rotation,
            handle: handle,
            by: CGSize(width: dragTranslation.width / zoom, height: dragTranslation.height / zoom),
            keepAspect: keepAspect,
            fromCenter: fromCenter
        )
        if snapping {
            let snapped = Snapping.snapResize(
                frame, handle: handle, moving: start.id, in: artboard, threshold: Snapping.screenThreshold / zoom
            )
            frame = snapped.frame
            guides = snapped.guides
        } else {
            guides = []
        }
        distances = []

        document.updateLayerLive(start.id) { layer in
            layer.frame = frame
            // Dragging a side makes text wrap at the new width; a corner fixes its size.
            if layer.kind == .text {
                layer.updateText { $0.sizing = handle.y == 0 && $0.sizing != .fixed ? .autoHeight : .fixed }
            }
        }
    }

    private func shape(for layer: Layer) -> some View {
        LayerArtwork(layer: layer, images: document.images, camera: camera)
    }

    /// One layer as its own view, in its place, taking clicks, drags and right-clicks.
    fileprivate func layerView(_ layer: Layer, isLocked: Bool, editingTextID: Layer.ID?, editingVectorID: Layer.ID?) -> some View {
        shape(for: layer)
            // Text being typed is shown by the editor over it instead.
            .opacity(editingTextID == layer.id ? 0 : 1)
            .frame(width: layer.frame.width, height: layer.frame.height)
            // Thin lines get a few extra points around them to be easier to click.
            .contentShape(Rectangle().inset(by: layer.frame.height < 8 ? -4 : 0))
            // Mirrored inside its box, then turned around its middle. Clicks follow both.
            .scaleEffect(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1)
            .rotationEffect(.degrees(layer.rotation))
            .offset(x: layer.frame.minX, y: layer.frame.minY)
            .onTapGesture { click(layer) }
            .gesture(moveGesture(for: layer), isEnabled: editingVectorID != layer.id)
            .contextMenu { layerMenu(for: layer) }
            .allowsHitTesting(!isLocked)
    }
}

/// An artboard's showing layers, each its own view. Compared by what it draws, so it's
/// skipped when only the zoom or the selection changes: with thousands of layers,
/// rebuilding them all on every zoom step is what made big files sluggish.
private struct ArtboardLayers: View, Equatable {
    let owner: ArtboardView
    let artboard: Artboard
    let editingTextID: Layer.ID?
    let editingVectorID: Layer.ID?
    /// A layer showing a new picture changes the layer too, so the count is enough.
    let imageCount: Int
    /// Shapes being dragged, which are drawn on top where they're going, so here they're
    /// kept, for their drag, but not seen. Changes only as a drag starts and ends.
    var moving: Set<Layer.ID> = []

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.artboard == b.artboard && a.editingTextID == b.editingTextID
            && a.editingVectorID == b.editingVectorID && a.imageCount == b.imageCount && a.moving == b.moving
    }

    var body: some View {
        let locked = artboard.lockedLayerIDs
        ZStack(alignment: .topLeading) {
            ForEach(artboard.visibleLayers) { layer in
                owner.layerView(layer, isLocked: locked.contains(layer.id),
                                editingTextID: editingTextID, editingVectorID: editingVectorID)
                    .opacity(moving.contains(layer.id) ? 0 : 1)
            }
        }
    }
}

/// The blue border round a hovered or selected frame. Drawn just outside the frame's
/// edge so it covers none of the content, and divided by zoom so it's the same on
/// screen at any zoom.
struct FrameHighlightBorder: View {
    let highlight: FrameHighlight
    let zoom: CGFloat

    var body: some View {
        if highlight != .none {
            let width = (highlight == .hovered ? 2 : 1) / zoom
            Rectangle()
                .strokeBorder(Color.frameHighlight, lineWidth: width)
                .padding(-width)
                .allowsHitTesting(false)
        }
    }
}

/// How a layer looks, filling its own box, unmoved and unturned: the one drawing of
/// each kind of layer, shared by the canvas and the navigator's preview.
struct LayerArtwork: View {
    let layer: Layer
    /// The document's pictures, for an image layer.
    let images: [UUID: ImageAsset]
    /// How far it's magnified on screen, so images pick a sharp enough picture.
    var zoom: CGFloat = 1
    /// The canvas's camera, when the layer is on the canvas: images then follow its zoom
    /// themselves, so other layers needn't redraw as it changes.
    var camera: CanvasCamera? = nil

    var body: some View {
        Group {
            switch layer.kind {
            case .rectangle: layer.cornerShape.fill(layer.fillStyle)
            case .line: Rectangle().fill(layer.fillStyle)
            case .ellipse: Ellipse().fill(layer.fillStyle)
            case .arrow: ArrowShape().fill(layer.fillStyle)
            case .vector:
                if let graphic = layer.vector {
                    VectorLayerView(graphic: graphic, size: layer.frame.size,
                                    gradient: layer.activeGradient.map { $0.shapeStyle(in: layer.frame.size) })
                }
            case .image:
                Group {
                    if let camera {
                        CameraImageLayerView(layer: layer, asset: layer.imageID.flatMap { images[$0] }, camera: camera)
                    } else {
                        ImageLayerView(layer: layer, asset: layer.imageID.flatMap { images[$0] }, zoom: zoom)
                    }
                }
                .clipShape(layer.cornerShape)
            case .text:
                if let style = layer.text { TextLayerView(style: style, color: layer.fill, size: layer.frame.size) }
            case .instance:
                InstanceArtwork(layer: layer, images: images)
            }
        }
        .opacity(layer.opacity)
    }
}

extension Color {
    /// The border around a hovered or selected frame.
    static let frameHighlight = Color(red: 13 / 255, green: 140 / 255, blue: 233 / 255)
    /// A hovered or selected frame's label. The light-mode blue reads well on a light
    /// canvas but is too dim on the dark one, so dark mode uses a brighter blue.
    static let frameLabelHighlight = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 63 / 255, green: 163 / 255, blue: 242 / 255, alpha: 1)
            : NSColor(srgbRed: 10 / 255, green: 109 / 255, blue: 194 / 255, alpha: 1)
    })
}

extension ResizeHandle {
    /// The resize pointer that matches this handle's position.
    var pointerPosition: FrameResizePosition {
        switch (x, y) {
        case (-1, -1): .topLeading
        case (0, -1): .top
        case (1, -1): .topTrailing
        case (-1, 0): .leading
        case (1, 0): .trailing
        case (-1, 1): .bottomLeading
        case (0, 1): .bottom
        default: .bottomTrailing
        }
    }
}

/// An image layer that follows the canvas's zoom on its own.
private struct CameraImageLayerView: View {
    let layer: Layer
    let asset: ImageAsset?
    let camera: CanvasCamera

    var body: some View {
        ImageLayerView(layer: layer, asset: asset, zoom: camera.viewport.zoom)
    }
}

/// Snap guides and distance labels drawn over an artboard while a layer is dragged.
/// Lines and labels are scaled against the zoom so they look the same at every zoom level.
struct DragOverlay: View {
    /// Where guide lines reach, in the artboard's points.
    let extent: CGRect
    let zoom: CGFloat
    let guides: [SnapGuide]
    let distances: [DistanceMeasurement]

    private let guideColor = Color.pink

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for guide in guides {
                    switch guide.orientation {
                    case .vertical:
                        path.move(to: CGPoint(x: guide.position, y: extent.minY))
                        path.addLine(to: CGPoint(x: guide.position, y: extent.maxY))
                    case .horizontal:
                        path.move(to: CGPoint(x: extent.minX, y: guide.position))
                        path.addLine(to: CGPoint(x: extent.maxX, y: guide.position))
                    }
                }
            }
            .stroke(guideColor, lineWidth: 1 / zoom)

            Path { path in
                let tick = 4 / zoom
                for distance in distances {
                    path.move(to: distance.from)
                    path.addLine(to: distance.to)
                    // Short end caps across the line, so it reads as a measurement.
                    let across = distance.from.x == distance.to.x ? CGSize(width: tick, height: 0) : CGSize(width: 0, height: tick)
                    for end in [distance.from, distance.to] {
                        path.move(to: CGPoint(x: end.x - across.width, y: end.y - across.height))
                        path.addLine(to: CGPoint(x: end.x + across.width, y: end.y + across.height))
                    }
                }
            }
            .stroke(guideColor, lineWidth: 1 / zoom)

            ForEach(distances, id: \.self) { distance in
                Text(distance.length, format: .number.precision(.fractionLength(0...1)))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(guideColor, in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
                    .scaleEffect(1 / zoom)
                    .position(x: (distance.from.x + distance.to.x) / 2, y: (distance.from.y + distance.to.y) / 2)
            }
        }
        // Laid out from the artboard's corner, so positions are artboard points.
        .frame(width: max(extent.maxX, 0), height: max(extent.maxY, 0), alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct InspectorView: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    /// The frame as it was when the current middle-button scrub of its size began.
    @State private var scrubOriginArtboard: Artboard?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let layer = document.selectedLayer {
                    layerSettings(layer)
                    PositionSection(document: document, items: [layer.id])
                    SizeSection(document: document, layer: layer)
                    if layer.kind == .text {
                        TextSection(document: document, layer: layer)
                    }
                    AppearanceSection(document: document, layer: layer)
                    if layer.kind == .instance {
                        InstanceSection(document: document, layer: layer)
                    } else if layer.kind == .image {
                        imageSettings(layer)
                    } else if layer.kind == .vector {
                        VectorSection(document: document, layer: layer)
                    } else {
                        InspectorSection("Fill") {
                            InspectorRow {
                                if layer.canHaveGradient {
                                    FillBox(fill: binding(layer, \.fill, action: "Change Fill", coalesce: true),
                                            gradient: binding(layer, \.activeGradient, action: "Change Fill", coalesce: true),
                                            savedGradient: { document.layer(withID: layer.id)?.gradient },
                                            library: GradientLibrary(document: document, undoManager: undoManager)) { show in
                                        document.editingGradientID = show ? layer.id : nil
                                    }
                                } else {
                                    ColorBox(color: binding(layer, \.fill, action: "Change Fill", coalesce: true))
                                }
                            }
                        }
                    }
                } else if let group = document.selectedGroupID.flatMap(document.group(withID:)) {
                    NameHeader(name: Binding(
                        get: { document.group(withID: group.id)?.name ?? group.name },
                        set: { document.renameGroup(group.id, to: $0, undoManager: undoManager) }
                    ), detail: "Group")
                    PositionSection(document: document, items: [group.id])
                } else if document.selectedItemIDs.count > 1 {
                    NameHeader(title: "\(document.selectedItemIDs.count) items selected")
                    PositionSection(document: document, items: document.selectedItemIDs)
                } else if case .multiple(let frames, let items) = document.selection {
                    NameHeader(title: "\(frames.count + items.count) items selected")
                } else if let artboard = document.selectedArtboard {
                    artboardSettings(artboard)
                } else {
                    // Nothing selected: the canvas itself.
                    NameHeader(title: document.currentPage.name, detail: "Canvas")
                    InspectorSection("Background") {
                        CanvasBackgroundPicker(selection: Binding(
                            get: { document.currentPage.background },
                            set: { document.setCanvasBackground($0, undoManager: undoManager) }
                        ))
                    }
                    CanvasStatisticsSections(document: document)
                }
            }
        }
        .scrollIndicators(.automatic)
        .font(.system(size: InspectorMetrics.fontSize))
        .controlSize(.small)
        // Fresh fields per selection, so a half-typed value never lands on the next one.
        .id(document.selection)
    }

    /// The layer's name across the top, like Figma's, with what kind of layer it is.
    private func layerSettings(_ layer: Layer) -> some View {
        NameHeader(name: binding(layer, \.name, action: "Rename Layer", coalesce: true), detail: layer.kind.title)
    }

    /// An image's pixel size, and buttons to show it at 1, 1/2 or 1/3 of that.
    @ViewBuilder
    private func imageSettings(_ layer: Layer) -> some View {
        if let pixels = layer.imageID.flatMap({ document.images[$0] })?.pixelSize {
            InspectorSection("Image") {
                InspectorRow {
                    HStack(spacing: 0) {
                        Text("px").foregroundStyle(.secondary)
                            .frame(width: InspectorMetrics.labelSlot, alignment: .leading)
                        Text("\(Int(pixels.width)) × \(Int(pixels.height))")
                        Spacer(minLength: 0)
                    }
                    .inspectorBox()
                    .help("The image's size in pixels")
                }
                InspectorRow {
                    // One point per pixel, or the size it was on a 2× or 3× screen.
                    TextButtonGroup(buttons: [(1, "1:1"), (2, "@2x"), (3, "@3x")].map { divisor, title in
                        .init(title: title, help: divisor == 1 ? "One point per pixel" : "As a \(title) image: 1/\(divisor) of the pixel size") {
                            document.setImageSize(layer.id, divisor: CGFloat(divisor), undoManager: undoManager)
                        }
                    })
                }
            }
        }
    }

    @ViewBuilder
    private func artboardSettings(_ artboard: Artboard) -> some View {
        NameHeader(name: binding(artboard, \.name, action: "Rename Artboard", coalesce: true),
                   detail: document.isComponent(artboard.id) ? "Component" : "Artboard")
        InspectorSection("Size") {
            InspectorRow {
                artboardBox("W", artboard, \.size.width)
                artboardBox("H", artboard, \.size.height)
            } trailing: {
                Button {
                    document.resizeToFit(artboard.id, undoManager: undoManager)
                } label: {
                    Image(systemName: ResizeToFitAction.systemImage)
                        .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(artboard.contentBounds == nil)
                .help("Resize to fit (⌥⇧⌘R)")
            }
        }
        InspectorSection("Fill") {
            InspectorRow {
                ColorBox(color: binding(artboard, \.background, action: "Change Background", coalesce: true))
            }
        }
    }

    /// A frame's width or height. Typing is undone per commit; a middle-button scrub in one step.
    private func artboardBox(_ label: String, _ artboard: Artboard, _ keyPath: WritableKeyPath<Artboard, CGFloat>) -> some View {
        let id = artboard.id
        let action = "Resize Artboard"
        return NumberBox(
            label: label,
            value: binding(artboard, keyPath, action: action),
            minimum: 1,
            onScrubBegan: { scrubOriginArtboard = document.artboard(withID: id) },
            onScrubChanged: { newValue in document.updateArtboardLive(id) { $0[keyPath: keyPath] = newValue } },
            onScrubEnded: {
                if let original = scrubOriginArtboard {
                    document.commitLiveEdit(from: original, actionName: action, undoManager: undoManager)
                }
                scrubOriginArtboard = nil
            }
        )
    }

    /// A binding that edits the live layer through the document, so each change is undoable.
    /// Coalesced bindings fold a burst of changes (typing, dragging a color) into one undo step.
    private func binding<Value: Equatable>(
        _ layer: Layer,
        _ keyPath: WritableKeyPath<Layer, Value>,
        action: String,
        coalesce: Bool = false
    ) -> Binding<Value> {
        let id = layer.id
        return Binding(
            get: { document.layer(withID: id)?[keyPath: keyPath] ?? layer[keyPath: keyPath] },
            set: { newValue in
                document.updateLayer(
                    id, actionName: action, undoManager: undoManager,
                    coalesceKey: coalesce ? "\(action)-\(id)" : nil
                ) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    /// The same as the layer binding above, for an artboard's own settings.
    private func binding<Value: Equatable>(
        _ artboard: Artboard,
        _ keyPath: WritableKeyPath<Artboard, Value>,
        action: String,
        coalesce: Bool = false
    ) -> Binding<Value> {
        let id = artboard.id
        return Binding(
            get: { document.artboard(withID: id)?[keyPath: keyPath] ?? artboard[keyPath: keyPath] },
            set: { newValue in
                document.updateArtboard(
                    id, actionName: action, undoManager: undoManager,
                    coalesceKey: coalesce ? "\(action)-\(id)" : nil
                ) { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}

/// What dragging on the canvas does.
enum CanvasTool {
    /// Select and move shapes and frames.
    case move
    /// Draw a new frame (F).
    case frame
    /// Drag a rectangle to zoom to it, or click to zoom in (Z).
    case zoom
    /// Drag to pan the canvas (H).
    case hand
    /// Click and drag to draw a vector shape point by point (P).
    case pen
    /// Drag to draw a rectangle (R).
    case rectangle
    /// Drag to draw an oval (O).
    case oval
    /// Click to type a line of text, or drag a box for text that wraps (T).
    case text

    /// The kind of shape a drawing tool makes, or nil for other tools.
    var shapeKind: Layer.Kind? {
        switch self {
        case .rectangle: .rectangle
        case .oval: .ellipse
        default: nil
        }
    }
}

/// The toolbar's tool switcher: move, zoom, hand and pen, as one segmented control.
/// None is lit while the frame tool is on.
struct ToolPicker: View {
    @Binding var tool: CanvasTool

    var body: some View {
        Picker("Tool", selection: $tool) {
            Label("Move (V)", systemImage: "cursorarrow").tag(CanvasTool.move)
            Label("Zoom (Z)", systemImage: "plus.magnifyingglass").tag(CanvasTool.zoom)
            Label("Hand (H)", systemImage: "hand.raised").tag(CanvasTool.hand)
            Label { Text("Pen (P)") } icon: { Image(nsImage: PenNib.toolbarIcon) }.tag(CanvasTool.pen)
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .fixedSize()
        .help("Move (V), Zoom (Z), Hand (H), Pen (P)")
    }
    /// How far right of the canvas's middle the window's middle is, to centre the picker
    /// on the window. Nothing until both are measured, and never more than half a
    /// sidebar's widest, so passing sizes while the window opens can't push it into
    /// the toolbar's overflow menu.
    static func shift(windowMidX: CGFloat, canvasMidX: CGFloat) -> CGFloat {
        guard windowMidX > 0, canvasMidX > 0 else { return 0 }
        return min(max((windowMidX - canvasMidX).rounded(), -maxShift), maxShift)
    }

    static let maxShift: CGFloat = 300
}

/// The hand tool, over the whole canvas: dragging anywhere pans the view, with an open
/// hand that closes while dragging.
struct HandToolLayer: View {
    @Binding var viewport: CanvasViewport
    @State private var panStart: CGSize?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(panStart == nil ? .grabIdle : .grabActive)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if panStart == nil { panStart = viewport.pan }
                        if let panStart { viewport = viewport.dragged(from: panStart, by: value.translation) }
                    }
                    .onEnded { _ in panStart = nil }
            )
    }
}

/// The zoom tool, over the whole canvas: drag a rectangle to fill the view with it, or
/// click to zoom in twice as far around the pointer. Hold ⌥ while clicking to zoom out.
struct ZoomToolLayer: View {
    /// The dragged rectangle, in the canvas view's points.
    let onZoomTo: (CGRect) -> Void
    /// Where the click was, in the canvas view's points, and whether ⌥ was held.
    let onClick: (CGPoint, Bool) -> Void

    @State private var start: CGPoint?
    @State private var current: CGPoint?

    /// A drag this short, in screen points, counts as a click.
    private static let clickSlop: CGFloat = 3

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.zoomIn)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        start = value.startLocation
                        current = value.location
                    }
                    .onEnded { value in
                        let rect = FrameDrawingLayer.screenRect(from: value.startLocation, to: value.location, square: false)
                        start = nil
                        current = nil
                        if rect.width < Self.clickSlop && rect.height < Self.clickSlop {
                            onClick(value.location, NSEvent.modifierFlags.contains(.option))
                        } else {
                            onZoomTo(rect)
                        }
                    }
            )
            .overlay(alignment: .topLeading) {
                if let start, let current {
                    let rect = FrameDrawingLayer.screenRect(from: start, to: current, square: false)
                    Rectangle()
                        .fill(Color.primary.opacity(0.05))
                        .strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Covers the canvas while the frame, rectangle or oval tool is on: the pointer is a
/// crosshair, and dragging draws the new frame or shape, showing its outline and size. A
/// click without dragging makes a 100×100 one there. Hold ⇧ for a square or circle.
struct FrameDrawingLayer: View {
    let viewport: CanvasViewport
    /// The shape being drawn, for its outline, or nil for a frame.
    var shape: Layer.Kind? = nil
    /// The pointer over the canvas.
    var pointer: PointerStyle = .rectSelection
    /// The size a click without dragging makes.
    var clickSize: CGSize = Self.clickSize
    /// The new frame's or shape's rectangle, and where the drag began, in canvas points.
    let onDraw: (CGRect, CGPoint) -> Void

    @State private var start: CGPoint?
    @State private var current: CGPoint?

    /// A click this short, in screen points, makes a default-size frame instead.
    private static let clickSlop: CGFloat = 3
    static let clickSize = CGSize(width: 100, height: 100)

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(pointer)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        start = value.startLocation
                        current = value.location
                    }
                    .onEnded { value in
                        let rect = Self.screenRect(from: value.startLocation, to: value.location,
                                                   square: NSEvent.modifierFlags.contains(.shift))
                        start = nil
                        current = nil
                        onDraw(Self.canvasRect(for: rect, viewport: viewport, clickSize: clickSize),
                               viewport.canvasPoint(for: value.startLocation))
                    }
            )
            .overlay(alignment: .topLeading) {
                if let start, let current {
                    let rect = Self.screenRect(from: start, to: current, square: NSEvent.modifierFlags.contains(.shift))
                    let size = Self.canvasRect(for: rect, viewport: viewport).size
                    outline
                        .frame(width: rect.width, height: rect.height)
                        .overlay(alignment: .bottom) {
                            Text("\(Int(size.width)) × \(Int(size.height))")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.frameHighlight, in: RoundedRectangle(cornerRadius: 3))
                                .fixedSize()
                                .offset(y: 24)
                        }
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }
            }
    }

    /// What's drawn while dragging: an oval for the oval tool, else a rectangle.
    @ViewBuilder
    private var outline: some View {
        if shape == .ellipse {
            Ellipse()
                .fill(Color.frameHighlight.opacity(0.06))
                .strokeBorder(Color.frameHighlight, lineWidth: 1)
        } else {
            Rectangle()
                .fill(Color.frameHighlight.opacity(0.06))
                .strokeBorder(Color.frameHighlight, lineWidth: 1)
        }
    }

    /// The rectangle between two screen points; with `square`, its shorter side grows to match.
    static func screenRect(from start: CGPoint, to end: CGPoint, square: Bool) -> CGRect {
        var dx = end.x - start.x
        var dy = end.y - start.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        return CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
    }

    /// A screen rectangle in canvas points, or a `clickSize` one at its corner for a click.
    static func canvasRect(for screen: CGRect, viewport: CanvasViewport, clickSize: CGSize = clickSize) -> CGRect {
        let origin = CGPoint(
            x: ((screen.minX - viewport.pan.width) / viewport.zoom).rounded(),
            y: ((screen.minY - viewport.pan.height) / viewport.zoom).rounded()
        )
        if screen.width < clickSlop && screen.height < clickSlop {
            return CGRect(origin: origin, size: clickSize)
        }
        return CGRect(origin: origin, size: CGSize(
            width: (screen.width / viewport.zoom).rounded(),
            height: (screen.height / viewport.zoom).rounded()
        ))
    }
}

#Preview {
    ContentView(document: DesignDocument())
        .frame(width: 1280, height: 800)
}

/// A left-to-right arrow filling its frame: a 2-point shaft along the middle and
/// a triangular head as tall as the frame at the right end.
struct ArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let headLength = min(rect.height, rect.width / 2)
        let shaft = min(2, rect.height)
        var path = Path()
        path.addRect(CGRect(x: rect.minX, y: rect.midY - shaft / 2,
                            width: rect.width - headLength, height: shaft))
        path.move(to: CGPoint(x: rect.maxX - headLength, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - headLength, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The pointer's last place over the canvas, in canvas points. A plain object, so
/// updating it as the pointer moves doesn't redraw the canvas.
final class PointerSpot {
    var point: CGPoint?
}
