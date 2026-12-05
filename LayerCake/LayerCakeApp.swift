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
        Window("LayerCake", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .pasteboard) {
                DuplicateCommand()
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
    /// Duplicates the selected shape in the focused window; nil when nothing can be duplicated.
    @Entry var duplicateSelection: DuplicateAction?
    /// Hides or shows both sidebars in the focused window.
    @Entry var toggleSidebars: ToggleSidebarsAction?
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

/// What Edit → Duplicate does. Compared by the shape it acts on, so menus update
/// only when the selection changes.
struct DuplicateAction: Equatable {
    let layerID: Layer.ID
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.layerID == rhs.layerID }
}

/// Edit → Duplicate (⌘D).
struct DuplicateCommand: View {
    @FocusedValue(\.duplicateSelection) private var duplicate

    var body: some View {
        Button("Duplicate") { duplicate?.perform() }
            .keyboardShortcut("d")
            .disabled(duplicate == nil)
    }
}
