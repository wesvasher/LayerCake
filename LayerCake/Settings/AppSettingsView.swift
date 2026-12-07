import AppKit
import SwiftUI

/// The app's light/dark setting.
enum AppAppearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }
    static let storageKey = "appAppearance"

    var title: String {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .auto: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    /// Hover text for the tile.
    var help: String {
        switch self {
        case .auto: "Match your Mac's setting"
        case .light: "Always use light windows"
        case .dark: "Always use dark windows"
        }
    }

    /// Applies the setting to every window in the app.
    @MainActor func apply() {
        switch self {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    static var saved: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .auto
    }
}

/// Version details for LayerCake itself.
enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
}

/// LayerCake → Settings…: a sidebar with General (shown first) and Appearance.
struct AppSettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.auto
    @AppStorage(ImageZoomStyle.storageKey) private var imageZoomStyle = ImageZoomStyle.sharp

    /// The sections in the Settings sidebar.
    enum Pane: String, CaseIterable, Identifiable {
        case general, appearance
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            }
        }

        var icon: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "circle.lefthalf.filled"
            }
        }
    }

    @State private var pane: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { pane in
                Label(pane.title, systemImage: pane.icon)
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: generalPane
                case .appearance: appearancePane
                }
            }
            .formStyle(.grouped)
            .navigationTitle((pane ?? .general).title)
        }
        .frame(width: 720, height: 540)
        // Open on General every time.
        .onDisappear { pane = .general }
        .onChange(of: appearance) { _, new in new.apply() }
    }

    // MARK: - Panes

    /// The app and its version. Shown when Settings opens.
    private var generalPane: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("LayerCake")
                            .font(.title2.bold())
                        Text("Version \(AppInfo.version) (\(AppInfo.build))")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var appearancePane: some View {
        Form {
            Section("Appearance") {
                ChoiceCards(selection: $appearance, options: AppAppearance.allCases.map {
                    .init(value: $0, title: $0.title, systemImage: $0.systemImage, help: $0.help)
                })
                Text("Auto follows your Mac's setting. This changes LayerCake's windows; each frame's background is set in its own settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Zoomed-In Images") {
                ChoiceCards(selection: $imageZoomStyle, options: ImageZoomStyle.allCases.map {
                    .init(value: $0, title: $0.title, systemImage: $0.systemImage, help: $0.help)
                })
                Text("How bitmap images look when zoomed in past their own pixels. Images shown smaller than their pixels are always smoothed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
