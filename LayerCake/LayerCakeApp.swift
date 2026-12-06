import SwiftUI

/// Applies the saved light/dark setting before any window appears.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.saved.apply()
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
            CommandGroup(after: .pasteboard) {
                SelectionCommands()
                ResizeToFitCommand()
            }
            CommandGroup(after: .sidebar) {
                ToggleSidebarsCommand()
            }
        }

        // LayerCake → Settings… (⌘,)
        Settings {
            AppSettingsView()
        }
    }
}

extension FocusedValues {
    /// Duplicate, Group and Ungroup for the focused window's selection; nil when nothing is selected.
    @Entry var selectionActions: SelectionActions?
    /// Resizes the focused window's selected frame to fit its contents; nil when no frame is selected.
    @Entry var resizeToFit: ResizeToFitAction?
    /// Hides or shows both sidebars in the focused window.
    @Entry var toggleSidebars: ToggleSidebarsAction?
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

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.canUngroup == rhs.canUngroup
    }
}

/// Edit → Duplicate (⌘D), Group Selection (⌘G) and Ungroup (⇧⌘G).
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

/// What View → Hide/Show Sidebars does. Compared by whether a sidebar is showing,
/// so the menu title updates.
struct ToggleSidebarsAction: Equatable {
    let anyShown: Bool
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.anyShown == rhs.anyShown }
}

/// View → Hide Sidebars / Show Sidebars (⌘.): both the left and right sidebars at once.
struct ToggleSidebarsCommand: View {
    @FocusedValue(\.toggleSidebars) private var toggle

    var body: some View {
        Button(toggle?.anyShown == false ? "Show Sidebars" : "Hide Sidebars") { toggle?.perform() }
            .keyboardShortcut(".")
            .disabled(toggle == nil)
    }
}
