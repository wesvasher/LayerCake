import SwiftUI

/// The left sidebar: Pages on top and the current page's Frames below.
/// Drag the divider between the two sections to share the height differently.
/// Layers live in the floating `LayersPanel` over the canvas instead.
struct DocumentSidebar: View {
    let document: DesignDocument
    /// The Pages height the window opened with, from the file's layout.
    @State private var initialPagesHeight: CGFloat

    init(document: DesignDocument) {
        self.document = document
        _initialPagesHeight = State(initialValue: document.viewState.pagesHeight)
    }

    var body: some View {
        VSplitView {
            PagesSection(document: document)
                .frame(minHeight: 100, idealHeight: initialPagesHeight)
                // Dragging the divider sets this file's Pages height and new files'.
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height in
                    guard height > 0 else { return }
                    document.updateViewState(makeDefault: NSEvent.pressedMouseButtons != 0) { $0.pagesHeight = height }
                }
            FramesSection(document: document)
                .frame(minHeight: 150)
        }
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
    /// The sidebar's icon color: a fixed color, so the sidebar doesn't tint the icons
    /// the accent blue. White on the dark sidebar (black on a light one).
    static let iconColor = Color(nsColor: .labelColor)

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
                                .imageScale(.medium)
                                .foregroundStyle(Self.iconColor)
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
            LayersPanel.canvasIcon.foregroundStyle(Self.iconColor)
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
            List(selection: frameSelection) {
                ForEach(document.frames) { artboard in
                    Label {
                        RenamableName(name: artboard.name, isRenaming: document.renamingID == artboard.id) {
                            document.renameItem(artboard.id, to: $0, undoManager: undoManager)
                        } finish: {
                            document.endRenaming(artboard.id)
                        }
                    } icon: {
                        Image(systemName: LayersPanel.frameSymbol)
                            .foregroundStyle(PagesSection.iconColor)
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { document.renamingID = artboard.id })
                    .tag(artboard.id)
                    .contextMenu {
                        Button("Rename") { document.renamingID = artboard.id }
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

    /// The frame to highlight: the selected one, or the one holding the selected layer.
    /// Clicking a frame selects it.
    private var frameSelection: Binding<Artboard.ID?> {
        Binding(
            get: { document.selection == nil ? nil : document.focusedArtboardID },
            set: { document.selectedArtboardID = $0 }
        )
    }
}
