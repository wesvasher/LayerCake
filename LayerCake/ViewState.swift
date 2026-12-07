import Foundation

/// How a file's window is laid out: panel sizes, which panels show, and where the canvas
/// is scrolled and zoomed. Saved in the file, and also in the app's settings, so changes
/// stick even when nothing else in the file changed and it isn't saved again.
///
/// Changing the layout by hand also makes it the default for new files; the zoom and
/// scroll position belong to each file alone.
struct ViewState: Codable, Equatable, Sendable {
    var sidebarWidth: CGFloat = 260
    /// The Canvases list's height in the left sidebar, above Artboards. It stays put as
    /// the window is resized; Artboards takes up the rest.
    var pagesHeight: CGFloat = 360
    var showSidebar = true
    /// The floating Layers and Design panels, each open or collapsed to its title bar.
    var layersPanelCollapsed = false
    var designPanelCollapsed = false
    /// The floating Layers panel's width, which the navigator under it shares.
    var layersPanelWidth: CGFloat = FloatingPanel.width
    /// Nil until the canvas has been scrolled or zoomed.
    var viewport: CanvasViewport? = nil

    init() {}

    /// The Canvases height is saved under a new name: heights saved before it stayed put
    /// were measured from a split that shared out the window's height, so they start over.
    private enum CodingKeys: String, CodingKey {
        case sidebarWidth, pagesHeight = "canvasesHeight", showSidebar, layersPanelCollapsed, designPanelCollapsed
        case layersPanelWidth, viewport
    }

    /// The narrowest and widest the Layers panel can be dragged.
    static let layersPanelWidthRange: ClosedRange<CGFloat> = 200...480

    /// Missing settings take their defaults, so files and settings saved before a
    /// setting existed still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ViewState()
        sidebarWidth = try c.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth) ?? d.sidebarWidth
        pagesHeight = try c.decodeIfPresent(CGFloat.self, forKey: .pagesHeight) ?? d.pagesHeight
        showSidebar = try c.decodeIfPresent(Bool.self, forKey: .showSidebar) ?? d.showSidebar
        layersPanelCollapsed = try c.decodeIfPresent(Bool.self, forKey: .layersPanelCollapsed) ?? d.layersPanelCollapsed
        designPanelCollapsed = try c.decodeIfPresent(Bool.self, forKey: .designPanelCollapsed) ?? d.designPanelCollapsed
        layersPanelWidth = try c.decodeIfPresent(CGFloat.self, forKey: .layersPanelWidth) ?? d.layersPanelWidth
        viewport = try c.decodeIfPresent(CanvasViewport.self, forKey: .viewport)
    }

    /// The settings that carry over to new files, each copied on its own when it changes.
    static var layoutSizes: [WritableKeyPath<ViewState, CGFloat>] { [\.sidebarWidth, \.pagesHeight, \.layersPanelWidth] }
    static var layoutSwitches: [WritableKeyPath<ViewState, Bool>] { [\.showSidebar, \.layersPanelCollapsed, \.designPanelCollapsed] }

    /// `defaults` with whichever layout settings differ between `old` and `self` copied in.
    func copyingLayoutChanges(from old: ViewState, into defaults: ViewState) -> ViewState {
        var result = defaults
        for path in Self.layoutSizes where self[keyPath: path] != old[keyPath: path] {
            result[keyPath: path] = self[keyPath: path]
        }
        for path in Self.layoutSwitches where self[keyPath: path] != old[keyPath: path] {
            result[keyPath: path] = self[keyPath: path]
        }
        result.viewport = nil
        return result
    }

    private static let defaultKey = "defaultViewState"
    private static func fileKey(_ id: UUID) -> String { "viewState.\(id.uuidString)" }

    /// The layout new files start with: the last one set by hand in any file.
    static func newFileDefault(in defaults: UserDefaults) -> ViewState {
        defaults.data(forKey: defaultKey).flatMap { try? JSONDecoder().decode(ViewState.self, from: $0) } ?? ViewState()
    }

    func saveAsNewFileDefault(in defaults: UserDefaults) {
        var state = self
        state.viewport = nil
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.defaultKey)
    }

    /// The layout last used for the file with this ID on this Mac, if any.
    static func remembered(for id: UUID, in defaults: UserDefaults) -> ViewState? {
        defaults.data(forKey: fileKey(id)).flatMap { try? JSONDecoder().decode(ViewState.self, from: $0) }
    }

    func remember(for id: UUID, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.fileKey(id))
    }
}
