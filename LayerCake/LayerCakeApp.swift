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

        // LayerCake → Settings… (⌘,)
        Settings {
            AppSettingsView()
        }
    }
}
