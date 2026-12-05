import SwiftUI

/// The left sidebar: Pages on top, and Layers below with the current page's
/// frames on the left and the chosen frame's layers on the right.
/// Drag the divider between the two sections to share the height differently.
struct DocumentSidebar: View {
    let document: DesignDocument

    var body: some View {
        VSplitView {
            PagesSection(document: document)
                .frame(minHeight: 100, idealHeight: 170)
            LayersSection(document: document)
                .frame(minHeight: 200)
        }
    }
}

/// A sidebar section or column title, with an optional + button.
private struct SidebarHeader: View {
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
            SidebarHeader(title: "Pages", addHelp: "New Page") {
                document.addPage(undoManager: undoManager)
            }
            List(selection: Binding(
                get: { document.currentPageID },
                set: { if let id = $0 { document.showPage(id) } }
            )) {
                ForEach(document.pages) { page in
                    row(for: page)
                        .tag(page.id)
                        .contextMenu {
                            Button("Rename") { startRenaming(page) }
                            Button("Delete Page", role: .destructive) {
                                document.deletePage(page.id, undoManager: undoManager)
                            }
                            .disabled(document.pages.count == 1)
                        }
                }
            }
            .listStyle(.sidebar)
        }
    }

    @ViewBuilder
    private func row(for page: Page) -> some View {
        if renamingPageID == page.id {
            TextField("Page Name", text: $draftName)
                .textFieldStyle(.plain)
                .focused($nameFieldFocused)
                .onSubmit { finishRenaming(page) }
                .onExitCommand { renamingPageID = nil }
                .onChange(of: nameFieldFocused) { _, focused in
                    if !focused { finishRenaming(page) }
                }
        } else {
            Label(page.name, systemImage: "doc")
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

/// Two columns: the current page's frames, and the layers in the frame that's
/// selected (or holds the selected layer, or else the first frame).
private struct LayersSection: View {
    @Bindable var document: DesignDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Layers")
            Divider()
            HStack(spacing: 0) {
                framesColumn
                    .frame(minWidth: 140, maxWidth: .infinity)
                Divider()
                layersColumn
                    .frame(minWidth: 140, maxWidth: .infinity)
            }
        }
    }

    private var framesColumn: some View {
        VStack(spacing: 0) {
            SidebarHeader(title: "Frames", addHelp: "New Frame") {
                document.addArtboard(undoManager: undoManager)
            }
            List(selection: frameSelection) {
                ForEach(document.artboards) { artboard in
                    Label(artboard.name, systemImage: "square.dashed")
                        .tag(artboard.id)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if document.artboards.isEmpty {
                    emptyNote("No frames on this page. Click + to add one.")
                }
            }
        }
    }

    private var layersColumn: some View {
        let artboard = document.focusedArtboardID.flatMap(document.artboard(withID:))
        return VStack(spacing: 0) {
            SidebarHeader(title: artboard?.name ?? "Layers")
            List(selection: $document.selectedLayerID) {
                // Topmost first, like the canvas's stacking order read from the top.
                ForEach(artboard?.layers.reversed() ?? []) { layer in
                    Label(layer.name, systemImage: layer.kind == .rectangle ? "rectangle" : "circle")
                        .tag(layer.id)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if let artboard, artboard.layers.isEmpty {
                    emptyNote("No layers in this frame.")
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

    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
    }
}
