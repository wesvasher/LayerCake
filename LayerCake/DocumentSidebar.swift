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

/// Every page in the document. Click one to show it on the canvas; + adds a page.
/// Double-click a page, or use its context menu, to rename it.
private struct PagesSection: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    @State private var renamingPageID: Page.ID?
    @State private var draftName = ""
    @FocusState private var nameFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Canvases", addHelp: "New Canvas") {
                document.addPage(undoManager: undoManager)
            }
            List(selection: Binding(
                get: { document.currentPageID },
                set: { if let id = $0 { document.showPage(id) } }
            )) {
                ForEach(document.pagesForSidebar) { page in
                    if page.holdsComponents {
                        // Always there and always first: every component, ready to edit.
                        Label(page.name, systemImage: Layer.Kind.componentSymbol)
                            .badge(page.frames.count)
                            .help("Your components. Select layers and choose Edit → Create Component (⌥⌘K) to add one.")
                            .tag(page.id)
                    } else {
                        row(for: page)
                            .tag(page.id)
                            .contextMenu {
                                Button("Rename") { startRenaming(page) }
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

    @ViewBuilder
    private func row(for page: Page) -> some View {
        if renamingPageID == page.id {
            TextField("Canvas Name", text: $draftName)
                .textFieldStyle(.plain)
                .focused($nameFieldFocused)
                .onSubmit { finishRenaming(page) }
                .onExitCommand { renamingPageID = nil }
                .onChange(of: nameFieldFocused) { _, focused in
                    if !focused { finishRenaming(page) }
                }
        } else {
            Label(page.name, systemImage: LayersPanel.canvasSymbol)
                .simultaneousGesture(TapGesture(count: 2).onEnded { startRenaming(page) })
        }
    }

    private func startRenaming(_ page: Page) {
        draftName = page.name
        renamingPageID = page.id
        nameFieldFocused = true
    }

    private func finishRenaming(_ page: Page) {
        guard renamingPageID == page.id else { return }
        document.renamePage(page.id, to: draftName, undoManager: undoManager)
        renamingPageID = nil
    }
}

/// The current page's frames. Click one to select it; + adds a frame.
private struct FramesSection: View {
    let document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Artboards", addHelp: "New Artboard") {
                document.addArtboard(undoManager: undoManager)
            }
            List(selection: frameSelection) {
                ForEach(document.frames) { artboard in
                    Label(artboard.name, systemImage: LayersPanel.frameSymbol)
                        .tag(artboard.id)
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
