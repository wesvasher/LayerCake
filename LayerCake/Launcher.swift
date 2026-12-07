import AppKit
import SwiftUI

/// The launcher, shown when LayerCake opens without a file: the app's icon and name,
/// buttons to start a new document or open one, and the recently opened documents, each
/// with a small picture of its current canvas. It closes once a document window opens,
/// and comes back from Window → Welcome to LayerCake (⇧⌘1) or by clicking the Dock icon
/// when no window is open.
struct LauncherView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var recents: [RecentDocument] = []

    static let windowID = "launcher"

    var body: some View {
        HStack(spacing: 0) {
            actions
                .frame(width: 260)
                .frame(maxHeight: .infinity)
                .background(.regularMaterial)
            Divider()
            recentList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 780, height: 480)
        .onAppear {
            // Documents reopened at launch can show before the launcher does; later, the
            // launcher opens on request, so it stays even with documents open.
            defer { Launcher.hasShown = true }
            if !Launcher.hasShown && Launcher.openDocuments > 0 {
                dismissWindow(id: Self.windowID)
                return
            }
            recents = RecentDocument.all()
            // So the Dock icon can bring the launcher back once every window is closed.
            Launcher.open = { openWindow(id: Self.windowID) }
        }
        // The list changes as documents are opened elsewhere.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            recents = RecentDocument.all()
        }
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text("LayerCake")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 8)
            Text("Version \(Launcher.version)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            VStack(spacing: 4) {
                LauncherAction(title: "New Document", systemImage: "plus.square", shortcut: "⌘N") {
                    NSDocumentController.shared.newDocument(nil)
                }
                LauncherAction(title: "Open…", systemImage: "folder", shortcut: "⌘O") {
                    NSDocumentController.shared.openDocument(nil)
                }
                LauncherAction(title: "LayerCake on GitHub", systemImage: "arrow.up.right.square", shortcut: nil) {
                    NSWorkspace.shared.open(Launcher.homepage)
                }
            }
            .padding(.top, 28)
            .padding(.horizontal, 20)
            Spacer(minLength: 24)
        }
    }

    // MARK: - Recent documents

    @ViewBuilder
    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent")
                .font(.headline)
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 12)
            if recents.isEmpty {
                ContentUnavailableView {
                    Label("No Recent Documents", systemImage: "doc.on.doc")
                } description: {
                    Text("Documents you open appear here.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3), spacing: 18) {
                        ForEach(recents) { recent in
                            RecentDocumentCard(recent: recent)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            }
        }
    }
}

/// What the launcher needs from outside its own window.
@MainActor
enum Launcher {
    /// Opens the launcher window; set once the launcher has appeared.
    static var open: (() -> Void)?

    /// How many document windows are showing.
    static var openDocuments = 0

    /// Whether the launcher has appeared since LayerCake started.
    static var hasShown = false

    static let homepage = URL(string: "https://github.com/wesvasher/LayerCake")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}

/// One of the launcher's buttons: an icon, a title and its shortcut, lit on hover.
private struct LauncherAction: View {
    let title: String
    let systemImage: String
    let shortcut: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 15))
                    .frame(width: 22)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(Rectangle())
            .background(isHovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// A recent document in the launcher: its picture, name and when it last changed. Click
/// to open it.
private struct RecentDocumentCard: View {
    let recent: RecentDocument
    @State private var preview: NSImage?
    @State private var isHovered = false

    static let previewSize = CGSize(width: 168, height: 112)

    var body: some View {
        Button {
            NSDocumentController.shared.openDocument(withContentsOf: recent.url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05))
                    if let preview {
                        Image(nsImage: preview)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: Self.previewSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isHovered ? Color.accentColor : Color.primary.opacity(0.12),
                                      lineWidth: isHovered ? 2 : 1)
                }
                Text(recent.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let modified = recent.modified {
                    Text(modified, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(recent.url.path(percentEncoded: false))
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([recent.url]) }
        }
        .task(id: recent.modified) {
            preview = await DocumentPreview.image(for: recent.url, modified: recent.modified, size: Self.previewSize)
        }
    }
}

/// A file in the system's list of recently opened LayerCake documents.
struct RecentDocument: Identifiable, Equatable {
    let url: URL
    let modified: Date?

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    /// The recent documents that still exist, most recent first.
    static func all() -> [RecentDocument] {
        NSDocumentController.shared.recentDocumentURLs.compactMap { url in
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return RecentDocument(url: url, modified: modified)
        }
    }
}

/// Small pictures of saved documents for the launcher: the canvas that was showing when
/// the file was saved, drawn with the navigator's preview. Kept until the file changes.
@MainActor
enum DocumentPreview {
    private static var cache: [URL: (modified: Date?, image: NSImage)] = [:]

    static func image(for url: URL, modified: Date?, size: CGSize) async -> NSImage? {
        if let cached = cache[url], cached.modified == modified { return cached.image }
        // Read and decode away from the main thread; big images make big files.
        let file = await Task.detached(priority: .utility) { () -> DesignFile? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? DesignFile.decoded(from: data)
        }.value
        guard let file, let page = file.pages.first(where: { $0.id == file.currentPageID }) ?? file.pages.first else {
            return nil
        }
        let images = Dictionary(uniqueKeysWithValues: (file.images ?? [:]).compactMap { key, asset in
            UUID(uuidString: key).map { ($0, asset) }
        })
        let renderer = ImageRenderer(content: PagePreview(page: page, images: images, size: size)
            .environment(\.componentLibrary, ComponentLibrary(pages: file.pages)))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return nil }
        cache[url] = (modified, image)
        return image
    }
}

/// A page drawn to fit `size`, on its canvas color, with a little room around everything.
struct PagePreview: View {
    let page: Page
    let images: [UUID: ImageAsset]
    let size: CGSize

    var body: some View {
        let bounds = page.contentBounds ?? CGRect(x: 0, y: 0, width: 100, height: 100)
        let margin = max(bounds.width, bounds.height) * 0.08
        let world = bounds.insetBy(dx: -margin, dy: -margin)
        let scale = min(size.width / world.width, size.height / world.height)
        ZStack(alignment: .topLeading) {
            ForEach(page.artboards) { board in
                ArtboardPreview(artboard: board, images: images, zoom: scale)
                    .offset(x: board.origin.x - world.minX, y: board.origin.y - world.minY)
            }
        }
        .frame(width: world.width, height: world.height, alignment: .topLeading)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: world.width * scale, height: world.height * scale, alignment: .topLeading)
        .frame(width: size.width, height: size.height)
        .background(CanvasBackground.color(page.background))
    }
}
