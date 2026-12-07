import AppKit
import SwiftUI

/// Around a color or fill palette, docked under the Design panel, in its own floating
/// window, or a popover: a title with buttons to pop the palette out into a floating window
/// and to close the dock, and in a window or popover an edge to drag to resize it.
/// The width is the same for every palette, and is remembered.
struct PaletteContainer<Content: View>: View {
    enum Placement { case docked, floating, popover }

    let title: String
    var placement = Placement.popover
    /// Closes the dock it's in.
    var close: (() -> Void)? = nil
    /// Builds the palette, again for the floating window when it pops out. Its bindings
    /// keep editing the same thing there.
    let content: () -> Content
    @AppStorage(PaletteWidth.key) private var width: Double = PaletteWidth.default
    @Environment(\.dismiss) private var dismiss

    init(title: String, placement: Placement = .popover, close: (() -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.placement = placement
        self.close = close
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            if placement != .floating {
                HStack(spacing: 0) {
                    Text(title).font(.system(size: InspectorMetrics.fontSize, weight: .semibold))
                    Spacer()
                    headerButton("macwindow.on.rectangle", help: "Open in a floating window") {
                        FloatingPaletteWindow.show(title: title,
                                                   content: PaletteContainer(title: title, placement: .floating, content: content))
                        if placement == .docked { close?() } else { dismiss() }
                    }
                    if placement == .docked, let close {
                        headerButton("xmark", help: "Close", action: close)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
            }
            content()
        }
        .frame(width: placement == .docked ? nil : PaletteWidth.clamped(width))
        .frame(maxWidth: placement == .docked ? .infinity : nil)
        .overlay(alignment: placement == .floating ? .trailing : .leading) {
            // The dock is as wide as the Design panel above it.
            if placement != .docked {
                PaletteWidthHandle(width: $width, growsRight: placement == .floating)
            }
        }
    }

    private func headerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A palette to show docked under the Design panel.
struct OpenPalette: Identifiable {
    let id = UUID()
    let title: String
    let content: () -> AnyView
}

/// Opens a palette under the Design panel, for the color and fill boxes. Without one, as
/// outside a document window, they show it in a popover instead.
struct PaletteOpener {
    let open: (OpenPalette) -> Void
}

extension EnvironmentValues {
    @Entry var paletteOpener: PaletteOpener? = nil
}

/// The palette docked under the Design panel, as the navigator is under Layers: it slides
/// up from the bottom when a color or fill box is clicked, and the Design panel above gives
/// it the room. Drag the gap between the two to make the palette taller or shorter; the
/// height is remembered.
struct PaletteDock: View {
    let palette: OpenPalette
    /// The height of the Design panel's column, palette included.
    let columnHeight: CGFloat
    let close: () -> Void
    @AppStorage(PaletteHeight.key) private var height: Double = PaletteHeight.default
    /// The height while the gap is being dragged, and what it was when the drag began.
    @State private var drag: (height: Double, start: Double)?

    var body: some View {
        let shown = drag?.height ?? PaletteHeight.clamped(height, column: columnHeight)
        // In a hosting view of its own, so the palette's many small changes while a color
        // is dragged are laid out and drawn there alone, not with the canvas around it.
        // While the gap above is dragged the palette slides under the pointer, and takes no
        // part in the drag.
        IsolatedHost(ignoresMouse: drag != nil) {
            ScrollView {
                PaletteContainer(title: palette.title, placement: .docked, close: close) {
                    palette.content()
                }
            }
        }
        .allowsHitTesting(drag == nil)
        .id(palette.id)
        .frame(height: shown)
        .floatingPanel(width: FloatingPanel.width, isCollapsed: true)
        .overlay(alignment: .top) { resizeHandle(from: shown) }
    }

    /// The gap above the palette, dragged up to make it taller and down to make it shorter.
    private func resizeHandle(from shown: Double) -> some View {
        Color.clear
            .frame(height: FloatingPanel.inset + 4)
            .contentShape(Rectangle())
            .offset(y: -(FloatingPanel.inset + 2))
            .pointerStyle(.rowResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = drag?.start ?? shown
                        drag = (PaletteHeight.clamped((start - value.translation.height).rounded(), column: columnHeight), start)
                    }
                    .onEnded { _ in
                        if let new = drag?.height { height = new }
                        drag = nil
                    }
            )
            .help("Drag to resize the palette")
    }
}

/// The docked palette's height.
enum PaletteHeight {
    static let key = "colorPaletteHeight"
    static let `default`: Double = 440
    /// The least the palette can be, and the least it leaves the Design panel above it.
    static let minimum: Double = 160
    static let minimumDesignPanel: Double = 140

    /// `height`, kept to what leaves the Design panel its least in a column `column` high.
    static func clamped(_ height: Double, column: CGFloat) -> Double {
        max(min(height, Double(column) - minimumDesignPanel - Double(FloatingPanel.inset)), minimum)
    }
}

/// SwiftUI content in an AppKit hosting view of its own, filling the space it's given.
/// Changes inside don't lay out or redraw the views around it, and its size never depends
/// on what's inside. Its content keeps the window's appearance; anything else it needs
/// from the environment has to be passed in.
struct IsolatedHost<Content: View>: NSViewRepresentable {
    /// Lets clicks and drags through to what's around it.
    var ignoresMouse = false
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> HostView {
        let view = HostView(rootView: content())
        view.sizingOptions = []
        return view
    }

    func updateNSView(_ view: HostView, context: Context) {
        view.rootView = content()
        view.ignoresMouse = ignoresMouse
    }

    final class HostView: NSHostingView<Content> {
        var ignoresMouse = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            ignoresMouse ? nil : super.hitTest(point)
        }
    }
}

/// The palettes' shared width.
enum PaletteWidth {
    static let key = "colorPaletteWidth"
    static let `default`: Double = 360
    static let range: ClosedRange<Double> = 280...720

    static func clamped(_ width: Double) -> Double { min(max(width, range.lowerBound), range.upperBound) }
}

/// A strip along a palette's side that drags it wider or narrower. It goes by the pointer
/// on the screen, since the popover itself moves as it grows.
private struct PaletteWidthHandle: View {
    @Binding var width: Double
    /// On the right edge, where dragging right widens it; else on the left, where dragging left does.
    let growsRight: Bool
    @State private var start: (width: Double, mouseX: Double)?

    var body: some View {
        Color.clear
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in
                        let mouseX = Double(NSEvent.mouseLocation.x)
                        let begin = start ?? (PaletteWidth.clamped(width), mouseX)
                        start = begin
                        let moved = mouseX - begin.mouseX
                        width = PaletteWidth.clamped((begin.width + (growsRight ? moved : -moved)).rounded())
                    }
                    .onEnded { _ in start = nil }
            )
            .help("Drag to resize")
    }
}

/// Palettes popped out of their popovers: small floating windows above the document
/// windows, each editing what its palette was opened for. Closing one forgets it.
@MainActor
enum FloatingPaletteWindow {
    private static var open: [NSPanel] = []

    static func show(title: String, content: some View) {
        let hosting = NSHostingController(rootView: content)
        // The window follows the palette's size as it's resized or switches tabs.
        hosting.sizingOptions = [.preferredContentSize]
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PaletteWidth.default, height: 400),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = title
        panel.contentViewController = hosting
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        // Near the pointer, where the popover was.
        let mouse = NSEvent.mouseLocation
        panel.setFrameTopLeftPoint(NSPoint(x: mouse.x - panel.frame.width - 20, y: mouse.y + 40))
        panel.makeKeyAndOrderFront(nil)
        open.append(panel)
        let id = ObjectIdentifier(panel)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated {
                open.removeAll { ObjectIdentifier($0) == id }
            }
        }
    }
}
