import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The launcher, shown when LayerCake opens without a file: the app's icon, name and
/// version, buttons to start, open or import, and the recently opened documents. Files
/// dropped on its left side are opened, or imported into a new document. It closes once
/// a document window opens, and comes back from Window → Welcome to LayerCake (⇧⌘1) or by
/// clicking the Dock icon when no window is open.
struct LauncherView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var recents: [URL] = []
    @State private var selectedRecent: URL?
    @State private var isDropTargeted = false

    static let windowID = "launcher"

    var body: some View {
        // Content stays below the hidden title bar; only the right side's background reaches the top.
        HStack(spacing: 0) {
            actions
                .frame(width: 420)
            Divider()
                .ignoresSafeArea()
            recentList
                .frame(width: 300)
        }
        .frame(height: 420)
        .onAppear {
            // Documents reopened at launch can show before the launcher does; later, the
            // launcher opens on request, so it stays even with documents open.
            defer { Launcher.hasShown = true }
            if !Launcher.hasShown && Launcher.openDocuments > 0 {
                dismissWindow(id: Self.windowID)
                return
            }
            refreshRecents()
            // So the Dock icon can bring the launcher back once every window is closed.
            Launcher.open = { openWindow(id: Self.windowID) }
        }
        // The list changes as documents are opened elsewhere.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshRecents()
        }
    }

    // MARK: - Left side

    private var actions: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 4)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 104, height: 104)
                .accessibilityHidden(true)
            Text("LayerCake")
                .font(.system(size: 34, weight: .bold))
                .padding(.top, 6)
            Text("Version \(Launcher.version)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 24)

            VStack(spacing: 8) {
                LauncherButton(title: "New Project", subtitle: "Start with an empty project",
                               systemImage: "plus.square.on.square") {
                    NSDocumentController.shared.newDocument(nil)
                }
                LauncherButton(title: "Open Project…", subtitle: "Open a saved LayerCake project",
                               systemImage: "folder") {
                    NSDocumentController.shared.openDocument(nil)
                }
                LauncherButton(title: "Import…", subtitle: "Images, SVGs or Figma files, or drop them here",
                               systemImage: "square.and.arrow.down") {
                    if let urls = DocumentWindow.chooseImportFiles() { importIntoNewDocument(urls) }
                }
            }
            .padding(.horizontal, 44)
            Spacer(minLength: 32)
        }
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(Color.accentColor)
                .padding(10)
                .opacity(isDropTargeted ? 1 : 0)
        }
        // LayerCake files open; images, SVGs and Figma files go into a new document.
        .dropDestination(for: URL.self) { urls, _ in
            let designs = urls.filter { $0.pathExtension.lowercased() == UTType.layerCakeDesign.preferredFilenameExtension }
            let imports = urls.filter(DocumentWindow.isImportable)
            designs.forEach(open)
            if !imports.isEmpty { importIntoNewDocument(imports) }
            return !designs.isEmpty || !imports.isEmpty
        } isTargeted: { isDropTargeted = $0 }
    }

    // MARK: - Right side

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent Projects")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

            if recents.isEmpty {
                ContentUnavailableView {
                    Label("No Recent Projects", systemImage: "clock")
                } description: {
                    Text("Projects you save or open appear here.")
                }
                .frame(maxHeight: .infinity)
            } else {
                List(recents, id: \.self, selection: $selectedRecent) { url in
                    RecentProjectRow(url: url)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: URL.self) { urls in
                    if let url = urls.first {
                        Button("Open") { open(url) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                } primaryAction: { urls in
                    if let url = urls.first { open(url) }
                }
                .onKeyPress(.return) {
                    guard let selectedRecent else { return .ignored }
                    open(selectedRecent)
                    return .handled
                }

                HStack {
                    Spacer()
                    Button("Clear Recents") {
                        NSDocumentController.shared.clearRecentDocuments(nil)
                        refreshRecents()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                .padding(12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background.secondary, ignoresSafeAreaEdges: .all)
    }

    // MARK: - Actions

    /// The recent documents that still exist, most recent first.
    private func refreshRecents() {
        let urls = NSDocumentController.shared.recentDocumentURLs.filter {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        }
        if urls != recents { recents = urls }
    }

    private func open(_ url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
                refreshRecents()
            }
        }
    }

    /// Starts an untitled document that takes these files in once its window shows.
    private func importIntoNewDocument(_ urls: [URL]) {
        Launcher.pendingImport = urls
        NSDocumentController.shared.newDocument(nil)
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

    /// Files for the next new document window to import, from the launcher.
    static var pendingImport: [URL]?

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}

/// One of the launcher's large buttons: an icon, a title and a short description.
private struct LauncherButton: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isHovered ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.quaternary))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// A recent document: its icon, its name and the folder it's in.
private struct RecentProjectRow: View {
    let url: URL

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(for: .layerCakeDesign))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .lineLimit(1)
                Text(folder)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.vertical, 3)
        .help(url.path(percentEncoded: false))
    }

    /// The folder, with the home folder shown as "~".
    private var folder: String {
        let path = url.deletingLastPathComponent().path(percentEncoded: false)
        let home = Self.realHome
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// The user's home folder (not the app's sandbox container).
    private static let realHome: String = {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }()
}
