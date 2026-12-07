import SwiftUI

/// The left sidebar: Canvases on top and the current canvas's Artboards below. Canvases
/// keeps its height as the window is resized, and Artboards takes the rest; drag the
/// line between them to share the height differently.
/// Layers live in the floating `LayersPanel` over the canvas instead.
struct DocumentSidebar: View {
    let document: DesignDocument
    /// The Canvases height while the line under it is being dragged, and where the drag began.
    @State private var drag: (height: CGFloat, start: CGFloat)?

    /// The least either section can be given.
    static let minCanvasesHeight: CGFloat = 100
    static let minArtboardsHeight: CGFloat = 150

    var body: some View {
        GeometryReader { geometry in
            let height = Self.canvasesHeight(drag?.height ?? document.viewState.pagesHeight, in: geometry.size.height)
            VStack(spacing: 0) {
                PagesSection(document: document)
                    .frame(height: height)
                SidebarSplitHandle()
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = drag?.start ?? height
                                drag = (Self.canvasesHeight((start + value.translation.height).rounded(), in: geometry.size.height), start)
                            }
                            .onEnded { _ in
                                // Saved with the file, and for new files.
                                if let height = drag?.height {
                                    document.updateViewState(makeDefault: true) { $0.pagesHeight = height }
                                }
                                drag = nil
                            }
                    )
                FramesSection(document: document)
                    .frame(maxHeight: .infinity)
            }
        }
    }

    /// `height` for Canvases, kept to what leaves Artboards its least in a sidebar `total` high.
    static func canvasesHeight(_ height: CGFloat, in total: CGFloat) -> CGFloat {
        max(min(height, total - minArtboardsHeight - SidebarSplitHandle.thickness), minCanvasesHeight)
    }
}

/// The line between the sidebar's sections, with a little room around it to grab.
struct SidebarSplitHandle: View {
    static let thickness: CGFloat = 7

    var body: some View {
        Divider()
            .frame(maxWidth: .infinity)
            .frame(height: Self.thickness)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
    }
}

/// A sidebar section or column title, with an optional + button.
struct SidebarHeader: View {
    let title: String
    var addHelp: String? = nil
    var add: (() -> Void)? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if let add {
                Button(action: add) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help(addHelp ?? "")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// Every page in the document. Click one to show it on the canvas; + adds a page, ready
/// to name. Double-click a page, or use its context menu, to rename it.
private struct PagesSection: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Canvases", addHelp: "New Canvas") {
                document.renamingID = document.addPage(undoManager: undoManager)
            }
            List(selection: Binding(
                get: { document.currentPageID },
                set: { if let id = $0 { document.showPage(id) } }
            )) {
                ForEach(document.pagesForSidebar) { page in
                    if page.holdsComponents {
                        // Always there and always first: every component, ready to edit.
                        Label {
                            Text(page.name)
                        } icon: {
                            Image(systemName: Layer.Kind.componentSymbol)
                                .imageScale(.small)
                        }
                        .badge(page.frames.count)
                            .help("Your components. Select layers and choose Edit → Create Component (⌥⌘K) to add one.")
                            .tag(page.id)
                        // A faint line setting it apart from the canvases below.
                        Divider()
                            .opacity(0.6)
                            .selectionDisabled()
                    } else {
                        row(for: page)
                            .tag(page.id)
                            .contextMenu {
                                Button("Rename") { document.renamingID = page.id }
                                Button("Delete Canvas", role: .destructive) {
                                    document.deletePage(page.id, undoManager: undoManager)
                                }
                                .disabled(document.pages.filter { !$0.holdsComponents }.count == 1)
                            }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func row(for page: Page) -> some View {
        Label {
            RenamableName(name: page.name, isRenaming: document.renamingID == page.id) {
                document.renamePage(page.id, to: $0, undoManager: undoManager)
            } finish: {
                document.endRenaming(page.id)
            }
        } icon: {
            LayersPanel.canvasIcon
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { document.renamingID = page.id })
    }
}

/// The current page's frames. Click one to select it; + adds a frame, ready to name.
/// Double-click a frame, or use its context menu, to rename it.
private struct FramesSection: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Artboards", addHelp: "New Artboard") {
                document.renamingID = document.addArtboard(undoManager: undoManager)
            }
            canvasRow
            Divider()
                .padding(.horizontal, 12)
            List(selection: frameSelection) {
                ForEach(document.frames) { artboard in
                    Label {
                        RenamableName(name: artboard.name, isRenaming: document.renamingID == artboard.id) {
                            document.renameItem(artboard.id, to: $0, undoManager: undoManager)
                        } finish: {
                            document.endRenaming(artboard.id)
                        }
                    } icon: {
                        LayersPanel.frameIcon
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { document.renamingID = artboard.id })
                    .tag(artboard.id)
                    .contextMenu {
                        Button("Rename") { document.renamingID = artboard.id }
                        // Selects it too, as picking it from the Layers panel's menu does.
                        Button("Zoom to Artboard") { document.zoom(toArtboard: artboard.id) }
                        Button("Insert Component…") {
                            let frame = artboard.canvasFrame
                            document.componentInsertSpot = ComponentInsertSpot(point: CGPoint(x: frame.midX, y: frame.midY))
                        }
                        .disabled(document.componentsByName.isEmpty)
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if document.frames.isEmpty {
                    Text("No artboards on this canvas. Click + to add one.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
        }
    }

    /// The canvas itself, pinned above the frames, which scroll under it. It stands for
    /// everything on the canvas that isn't in a frame: it's highlighted with nothing
    /// selected (as after clicking empty canvas) or with loose shapes selected, and
    /// clicking it does what clicking empty canvas does. It can't be renamed or deleted.
    /// A one-row list of its own, so it highlights just like the frames below.
    private var canvasRow: some View {
        List(selection: Binding<Bool?>(
            get: { document.isCanvasFocused ? true : nil },
            set: { if $0 != nil { document.selection = nil } }
        )) {
            Label {
                Text(Artboard.canvasName)
            } icon: {
                LayersPanel.canvasIcon
            }
            .tag(true)
            .help("Everything on this canvas that isn't in an artboard")
        }
        .listStyle(.sidebar)
        .scrollDisabled(true)
        .frame(height: Self.canvasRowHeight)
    }

    /// Room for the canvas row and the list's own margins around it.
    private static let canvasRowHeight: CGFloat = 44

    /// The frame to highlight: the selected one, or the one holding the selected layer.
    /// Clicking a frame selects it.
    private var frameSelection: Binding<Artboard.ID?> {
        Binding(
            get: { document.selection == nil ? nil : document.focusedArtboardID },
            set: { document.selectedArtboardID = $0 }
        )
    }
}
