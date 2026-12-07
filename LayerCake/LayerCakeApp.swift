import SwiftUI

/// Applies the saved light/dark setting before any window appears, and shows the
/// launcher instead of an empty document when LayerCake opens or its Dock icon is
/// clicked with no windows open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.saved.apply()
    }

    /// The launcher takes the place of a new untitled document.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            if let open = Launcher.open {
                open()
            } else {
                NSDocumentController.shared.newDocument(nil)
            }
        }
        return false
    }
}

@main
struct LayerCakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // One window per .layercake file. File → New, Open, Save and Save As come with it.
        DocumentGroup {
            ContentView(document: $0)
        } makeDocument: { _, _ in
            // Opening a saved file starts from this too; its contents replace it once read.
            DesignDocument.untitled()
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .importExport) {
                ImportCommand()
            }
            // Cut, Copy, Paste, Delete and Select All work on the canvas as well as on text.
            CommandGroup(replacing: .pasteboard) {
                ClipboardCommands()
                Divider()
                SelectionCommands()
                ComponentCommands()
                ResizeToFitCommand()
            }
            CommandGroup(after: .sidebar) {
                TogglePanelsCommand()
                Divider()
                ZoomCommands()
            }
        }

        // The launcher: shown at startup, and from Window → Welcome to LayerCake (⇧⌘1).
        Window("Welcome to LayerCake", id: LauncherView.windowID) {
            LauncherView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .keyboardShortcut("1", modifiers: [.command, .shift])

        // LayerCake → Settings… (⌘,)
        Settings {
            AppSettingsView()
        }
    }
}

extension FocusedValues {
    /// Duplicate, Group and Ungroup for the focused window's selection; nil when nothing is selected.
    @Entry var selectionActions: SelectionActions?
    /// Cut, Copy, Paste, Delete and Select All for the focused window's canvas.
    @Entry var clipboardActions: ClipboardActions?
    /// Create Component, Detach Instance and Go to Component for the focused window's selection.
    @Entry var componentActions: ComponentActions?
    /// Resizes the focused window's selected frame to fit its contents; nil when no frame is selected.
    @Entry var resizeToFit: ResizeToFitAction?
    /// Zooms the focused window's canvas in or out.
    @Entry var canvasZoom: CanvasZoomAction?
    /// Hides or shows both sidebars in the focused window.
    @Entry var togglePanels: TogglePanelsAction?
    /// Places images and SVG files in the focused window.
    @Entry var importFiles: ImportAction?
}

/// What File → Import does. Always equal, since what it does never changes.
struct ImportAction: Equatable {
    let perform: () -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// File → Import… (⇧⌘I): picks image and SVG files to place in the middle of the canvas.
struct ImportCommand: View {
    @FocusedValue(\.importFiles) private var action

    var body: some View {
        Button("Import…") { action?.perform() }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(action == nil)
    }
}

/// What Edit → Duplicate, Group and Ungroup do. Compared by the selection they act on,
/// so menus update only when it changes.
struct SelectionActions: Equatable {
    let items: Set<UUID>
    /// Whether a group is among the items.
    let canUngroup: Bool
    let duplicate: () -> Void
    let group: () -> Void
    let ungroup: () -> Void
    let frame: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.canUngroup == rhs.canUngroup
    }
}

/// Edit → Duplicate (⌘D), Group Selection (⌘G), Ungroup (⇧⌘G) and Frame Selection (⌘F).
struct SelectionCommands: View {
    @FocusedValue(\.selectionActions) private var actions

    var body: some View {
        Button("Duplicate") { actions?.duplicate() }
            .keyboardShortcut("d")
            .disabled(actions == nil)
        Divider()
        Button("Group Selection") { actions?.group() }
            .keyboardShortcut("g")
            .disabled(actions == nil)
        Button("Ungroup") { actions?.ungroup() }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(actions?.canUngroup != true)
        Button("Frame Selection") { actions?.frame() }
            .keyboardShortcut("f")
            .disabled(actions == nil)
    }
}

/// What Edit → Create Component, Detach Instance and Go to Component do. Each is nil when
/// it doesn't apply to the selection. Compared by the selection.
struct ComponentActions: Equatable {
    let selection: Selection?
    let create: (() -> Void)?
    let detach: (() -> Void)?
    let goToComponent: (() -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection && (lhs.create == nil) == (rhs.create == nil)
            && (lhs.detach == nil) == (rhs.detach == nil) && (lhs.goToComponent == nil) == (rhs.goToComponent == nil)
    }
}

/// Edit → Create Component (⌥⌘K), Detach Instance (⌥⌘B) and Go to Component, as in Figma.
struct ComponentCommands: View {
    @FocusedValue(\.componentActions) private var actions

    var body: some View {
        Divider()
        Button("Create Component") { actions?.create?() }
            .keyboardShortcut("k", modifiers: [.command, .option])
            .disabled(actions?.create == nil)
        Button("Detach Instance") { actions?.detach?() }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(actions?.detach == nil)
        Button("Go to Component") { actions?.goToComponent?() }
            .disabled(actions?.goToComponent == nil)
    }
}

/// What Edit → Resize to Fit does. Compared by the frame it acts on.
struct ResizeToFitAction: Equatable {
    let artboardID: Artboard.ID
    let perform: () -> Void

    /// Arrows pointing in, like Figma's button.
    static let systemImage = "arrow.down.right.and.arrow.up.left"

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.artboardID == rhs.artboardID }
}

/// Edit → Resize to Fit (⌥⇧⌘R): shrinks or grows the selected frame to just fit its contents.
struct ResizeToFitCommand: View {
    @FocusedValue(\.resizeToFit) private var action

    var body: some View {
        Divider()
        Button("Resize to Fit") { action?.perform() }
            .keyboardShortcut("r", modifiers: [.command, .shift, .option])
            .disabled(action == nil)
    }
}

/// What View → Zoom In and Zoom Out do: zoom the canvas by a factor around its middle.
/// Always equal, since what it does never changes.
struct CanvasZoomAction: Equatable {
    let zoom: (CGFloat) -> Void
    /// Zooms to 100%.
    let actualSize: () -> Void

    /// Each step doubles or halves the zoom.
    static let step: CGFloat = 2

    static func == (lhs: Self, rhs: Self) -> Bool { true }

    /// The zoom factor for a key press: ⌘+ or ⌘= in, ⌘− out, on the main keys or the
    /// keypad; nil for anything else.
    static func factor(for event: NSEvent) -> CGFloat? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == .command || flags == [.command, .shift] else { return nil }
        return factor(forKey: event.charactersIgnoringModifiers ?? "")
    }

    /// Whether a key press is ⌘0, for 100%.
    static func isActualSizeKey(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            && event.charactersIgnoringModifiers == "0"
    }

    static func factor(forKey key: String) -> CGFloat? {
        switch key {
        case "=", "+": step
        case "-", "_": 1 / step
        default: nil
        }
    }
}

/// View → Zoom In (⌘+), Zoom Out (⌘−) and Actual Size (⌘0) for the canvas.
struct ZoomCommands: View {
    @FocusedValue(\.canvasZoom) private var zoom

    var body: some View {
        Button("Zoom In") { zoom?.zoom(CanvasZoomAction.step) }
            .keyboardShortcut("+")
            .disabled(zoom == nil)
        Button("Zoom Out") { zoom?.zoom(1 / CanvasZoomAction.step) }
            .keyboardShortcut("-")
            .disabled(zoom == nil)
        Button("Actual Size") { zoom?.actualSize() }
            .keyboardShortcut("0")
            .disabled(zoom == nil)
    }
}

/// What View → Collapse/Expand Panels does. Compared by whether a panel is open,
/// so the menu title updates.
struct TogglePanelsAction: Equatable {
    let anyOpen: Bool
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.anyOpen == rhs.anyOpen }
}

/// View → Collapse Panels / Expand Panels (⌘.): collapses the floating Layers and Design
/// panels if either is open, and opens both when both are collapsed. The Pages and
/// Frames sidebar has its own button in the top bar.
struct TogglePanelsCommand: View {
    @FocusedValue(\.togglePanels) private var toggle

    var body: some View {
        Button(toggle?.anyOpen == false ? "Expand Panels" : "Collapse Panels") { toggle?.perform() }
            .keyboardShortcut(".")
            .disabled(toggle == nil)
    }
}
