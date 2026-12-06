import SwiftUI

/// How the navigator maps the canvas into its small box: `world`, a canvas rectangle,
/// shrunk to fit the box, centred, keeping its proportions.
struct NavigatorMap: Equatable {
    let world: CGRect
    let size: CGSize
    /// Room left inside the box's edges.
    static let inset: CGFloat = 10

    /// The canvas the navigator covers: everything on the page and what the window shows,
    /// with a little room around them. Nil before there's anything to show.
    static func world(content: CGRect?, visible: CGRect) -> CGRect {
        let box = content.map { $0.union(visible) } ?? visible
        let margin = max(box.width, box.height) * 0.05
        return box.insetBy(dx: -margin, dy: -margin)
    }

    /// Navigator points per canvas point.
    var scale: CGFloat {
        guard world.width > 0, world.height > 0 else { return 1 }
        let w = max(size.width - 2 * Self.inset, 1), h = max(size.height - 2 * Self.inset, 1)
        return min(w / world.width, h / world.height)
    }

    /// Where the canvas's `world` origin lands in the box, centring it.
    private var origin: CGPoint {
        CGPoint(x: (size.width - world.width * scale) / 2, y: (size.height - world.height * scale) / 2)
    }

    func point(for canvas: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (canvas.x - world.minX) * scale, y: origin.y + (canvas.y - world.minY) * scale)
    }

    func rect(for canvas: CGRect) -> CGRect {
        CGRect(origin: point(for: canvas.origin), size: CGSize(width: canvas.width * scale, height: canvas.height * scale))
    }

    func canvasPoint(for point: CGPoint) -> CGPoint {
        CGPoint(x: world.minX + (point.x - origin.x) / scale, y: world.minY + (point.y - origin.y) / scale)
    }
}

extension CanvasViewport {
    /// The part of the canvas a view of `size` shows, in canvas points.
    func visibleRect(in size: CGSize) -> CGRect {
        CGRect(origin: canvasPoint(for: .zero), size: CGSize(width: size.width / zoom, height: size.height / zoom))
    }

    /// The view zoomed so it shows a rectangle with one corner held at `anchor` and the
    /// opposite one dragged towards `corner`, keeping the proportions of a view of `size`,
    /// as when a corner of the navigator's rectangle is dragged. The rectangle reaches
    /// whichever of the pointer's two distances needs the larger one, within the zoom limits.
    func resized(anchor: CGPoint, corner: CGPoint, in size: CGSize) -> CanvasViewport {
        guard size.width > 0, size.height > 0 else { return self }
        let aspect = size.width / size.height
        let width = max(abs(corner.x - anchor.x), abs(corner.y - anchor.y) * aspect, 0.0001)
        let zoom = min(max(size.width / width, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let shown = CGSize(width: size.width / zoom, height: size.height / zoom)
        let origin = CGPoint(x: corner.x < anchor.x ? anchor.x - shown.width : anchor.x,
                             y: corner.y < anchor.y ? anchor.y - shown.height : anchor.y)
        return CanvasViewport(pan: CGSize(width: -origin.x * zoom, height: -origin.y * zoom), zoom: zoom)
    }

    /// The same zoom, panned so the view's top-left corner shows canvas point `origin`.
    func showing(origin: CGPoint) -> CanvasViewport {
        var result = self
        result.pan = CGSize(width: -origin.x * zoom, height: -origin.y * zoom)
        return result
    }
}

/// The canvas navigator, fixed under the Layers panel: a small picture of the page, its
/// artboards and the shapes loose on the canvas, and a rectangle for the part the
/// window shows, in the window's proportions. Drag the rectangle to pan around; pressing
/// elsewhere moves it there first. Hold ⇧ to keep the move sideways or up and down.
/// Drag a corner to zoom: the opposite corner stays put.
struct CanvasNavigator: View {
    let page: Page
    /// The document's pictures, for image layers in the preview.
    let images: [UUID: ImageAsset]
    /// Where the canvas is looking, shared with the canvas.
    let camera: CanvasCamera
    /// Zooms the canvas to fit everything on the page.
    let zoomToFit: () -> Void
    /// The canvas view's size, for the part of the canvas it shows.
    let canvasSize: CGSize

    /// The mapping as the current drag began, held still so the box doesn't rescale under
    /// the pointer as the view moves.
    @State private var dragMap: NavigatorMap?
    /// The view's top-left canvas point as the current drag began.
    @State private var dragOrigin: CGPoint?
    /// The corner that stays put while another is dragged, in canvas points.
    @State private var resizeAnchor: CGPoint?

    private static let space = "navigator"

    private var viewport: CanvasViewport {
        get { camera.viewport }
        nonmutating set { camera.viewport = newValue }
    }

    static let height: CGFloat = 150
    /// The view rectangle's rounded corners.
    static let viewCornerRadius: CGFloat = 2
    /// How far outside the view rectangle a press still grabs it, in the navigator's points.
    static let grabSlop: CGFloat = 4
    /// The smallest the view rectangle can be on either side and still take corner drags.
    static let minResizableSide: CGFloat = 24

    /// A drag kept to the way it mostly goes, sideways or up and down, for ⇧.
    static func axisLocked(_ translation: CGSize) -> CGSize {
        abs(translation.width) >= abs(translation.height)
            ? CGSize(width: translation.width, height: 0)
            : CGSize(width: 0, height: translation.height)
    }

    /// Whether a view rectangle this big gets corners to resize it by. A smaller one can
    /// only be moved.
    static func allowsResize(_ rect: CGRect) -> Bool {
        min(rect.width, rect.height) >= minResizableSide
    }

    var body: some View {
        VStack(spacing: 0) {
            map
            Divider()
            NavigatorZoomBar(camera: camera, canFit: page.contentBounds != nil, zoomToFit: zoomToFit)
                .padding(.horizontal, InspectorMetrics.trailingMargin)
                .padding(.vertical, 6)
        }
        .floatingPanel(width: FloatingPanel.width, isCollapsed: true)
    }

    private var map: some View {
        GeometryReader { geometry in
            let visible = viewport.visibleRect(in: canvasSize)
            let map = dragMap ?? NavigatorMap(world: NavigatorMap.world(content: page.contentBounds, visible: visible),
                                              size: geometry.size)
            let viewRect = map.rect(for: visible)
            ZStack(alignment: .topLeading) {
                preview(map)
                outlines(map)
                let shape = RoundedRectangle(cornerRadius: Self.viewCornerRadius, style: .continuous)
                shape
                    .fill(Color.accentColor.opacity(0.1))
                    .stroke(Color.accentColor, lineWidth: 1.5)
                    .frame(width: max(viewRect.width, 4), height: max(viewRect.height, 4))
                    .offset(x: viewRect.minX, y: viewRect.minY)
                    // A little room around it, so a tiny box is still easy to grab.
                    .contentShape(Rectangle().inset(by: -Self.grabSlop))
                    .pointerStyle(dragMap == nil ? .grabIdle : .grabActive)
                // Too small and its corners would cover it, leaving nowhere to grab it to move.
                if Self.allowsResize(viewRect) {
                    ForEach(Corner.allCases, id: \.self) { corner in
                        cornerHandle(corner, map: map, viewRect: viewRect, visible: visible)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .coordinateSpace(.named(Self.space))
            .clipped()
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if dragMap == nil {
                            dragMap = map
                            if viewRect.insetBy(dx: -Self.grabSlop, dy: -Self.grabSlop).contains(value.startLocation) {
                                dragOrigin = visible.origin
                            } else {
                                // Pressed outside the rectangle: centre the view there, then drag.
                                let middle = map.canvasPoint(for: value.startLocation)
                                dragOrigin = CGPoint(x: middle.x - visible.width / 2, y: middle.y - visible.height / 2)
                            }
                        }
                        guard let held = dragMap, let start = dragOrigin else { return }
                        let move = NSEvent.modifierFlags.contains(.shift)
                            ? Self.axisLocked(value.translation) : value.translation
                        viewport = viewport.showing(origin: CGPoint(x: start.x + move.width / held.scale,
                                                                    y: start.y + move.height / held.scale))
                    }
                    .onEnded { _ in
                        dragMap = nil
                        dragOrigin = nil
                    }
            )
        }
        .frame(height: Self.height)
        .help("Drag the rectangle to move around the canvas")
        .accessibilityElement()
        .accessibilityLabel("Canvas navigator")
    }

    enum Corner: CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing

        var x: CGFloat { self == .topLeading || self == .bottomLeading ? 0 : 1 }
        var y: CGFloat { self == .topLeading || self == .topTrailing ? 0 : 1 }
        var pointerPosition: FrameResizePosition {
            switch self {
            case .topLeading: .topLeading
            case .topTrailing: .topTrailing
            case .bottomLeading: .bottomLeading
            case .bottomTrailing: .bottomTrailing
            }
        }

        func point(in rect: CGRect) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }

        func opposite(in rect: CGRect) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * (1 - x), y: rect.minY + rect.height * (1 - y))
        }
    }

    /// An unseen spot on a corner of the view's rectangle that zooms when dragged. The
    /// pointer turns into a resize arrow over it.
    private func cornerHandle(_ corner: Corner, map: NavigatorMap, viewRect: CGRect, visible: CGRect) -> some View {
        Color.clear
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: corner.pointerPosition))
            .position(corner.point(in: viewRect))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if dragMap == nil {
                            dragMap = map
                            resizeAnchor = corner.opposite(in: visible)
                        }
                        guard let held = dragMap, let anchor = resizeAnchor else { return }
                        viewport = viewport.resized(anchor: anchor, corner: held.canvasPoint(for: value.location), in: canvasSize)
                    }
                    .onEnded { _ in
                        dragMap = nil
                        resizeAnchor = nil
                    }
            )
            .help("Drag to zoom")
    }

    /// The page drawn small: each artboard's background and shapes, cut off at its edges,
    /// then the loose shapes on top, as the canvas stacks them. Flattened into one picture,
    /// so it costs the same to draw however much is on the page.
    private func preview(_ map: NavigatorMap) -> some View {
        let world = map.world
        let origin = map.point(for: world.origin)
        return ZStack(alignment: .topLeading) {
            ForEach(page.artboards) { board in
                ArtboardPreview(artboard: board, images: images, zoom: map.scale)
                    .offset(x: board.origin.x - world.minX, y: board.origin.y - world.minY)
            }
        }
        .frame(width: world.width, height: world.height, alignment: .topLeading)
        .scaleEffect(map.scale, anchor: .topLeading)
        .frame(width: world.width * map.scale, height: world.height * map.scale, alignment: .topLeading)
        // Flattened before it's moved into place, or the move would push part of it
        // outside the picture and cut it off.
        .drawingGroup()
        .offset(x: origin.x, y: origin.y)
        .allowsHitTesting(false)
    }

    /// A thin edge round each artboard, so it shows even when its background matches the panel.
    private func outlines(_ map: NavigatorMap) -> some View {
        Canvas { context, _ in
            for board in page.artboards where !board.isCanvas {
                context.stroke(Path(map.rect(for: board.canvasFrame)), with: .color(Color.primary.opacity(0.3)), lineWidth: 0.75)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One artboard as it looks, without handles or anything to click: its background and
/// its shown layers, cut off at its edges. The canvas board has neither background nor edges.
struct ArtboardPreview: View {
    let artboard: Artboard
    let images: [UUID: ImageAsset]
    var zoom: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !artboard.isCanvas {
                Rectangle().fill(artboard.background)
            }
            ForEach(artboard.layers.filter { !artboard.isHidden($0.id) }) { layer in
                LayerArtwork(layer: layer, images: images, zoom: zoom)
                    .frame(width: layer.frame.width, height: layer.frame.height)
                    .scaleEffect(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1)
                    .rotationEffect(.degrees(layer.rotation))
                    .offset(x: layer.frame.minX, y: layer.frame.minY)
            }
        }
        .frame(width: artboard.size.width, height: artboard.size.height, alignment: .topLeading)
        .clipShape(Rectangle().inset(by: artboard.isCanvas ? -100_000 : 0))
    }
}

/// The navigator's zoom controls, small and in the Design panel's style: zoom out, the
/// zoom as a percentage and zoom in in one box, a button to fit everything on the page,
/// and 1:1 for 100%. Each button is off once it has nothing left to do.
struct NavigatorZoomBar: View {
    let camera: CanvasCamera
    /// Whether there's anything on the page to fit.
    var canFit = true
    let zoomToFit: () -> Void

    static let height: CGFloat = 22

    var body: some View {
        let zoom = camera.viewport.zoom
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ZoomBarButton(title: "Zoom Out", help: "Zoom Out (⌘−)", isEnabled: zoom > CanvasViewport.zoomRange.lowerBound) {
                    camera.zoom(by: 1 / CanvasZoomAction.step)
                } label: {
                    Image(systemName: "minus")
                }
                Text(zoom, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .help("Zoom")
                ZoomBarButton(title: "Zoom In", help: "Zoom In (⌘+)", isEnabled: zoom < CanvasViewport.zoomRange.upperBound) {
                    camera.zoom(by: CanvasZoomAction.step)
                } label: {
                    Image(systemName: "plus")
                }
            }
            .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
            ZoomBarButton(title: "Zoom to Fit", help: "Zoom to Fit All (⇧1)", isEnabled: canFit, width: 26) {
                zoomToFit()
            } label: {
                Image(systemName: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left")
            }
            .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
            ZoomBarButton(title: "Actual Size", help: "Actual Size, 100% (⌘0)", isEnabled: abs(zoom - 1) >= 0.0001, width: 36) {
                camera.zoomToActualSize()
            } label: {
                Text("1:1").monospacedDigit()
            }
            .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
        }
        .font(.system(size: InspectorMetrics.fontSize))
        .frame(height: Self.height)
    }
}

/// A small button in the zoom bar, lit while the pointer is over it.
private struct ZoomBarButton<Label: View>: View {
    let title: String
    let help: String
    var isEnabled = true
    var width: CGFloat = 26
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label
                .frame(width: width, height: NavigatorZoomBar.height)
                .contentShape(Rectangle())
                .background(isHovered && isEnabled ? Color.primary.opacity(0.08) : .clear,
                            in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .foregroundStyle(isEnabled ? .primary : .tertiary)
        .help(help)
        .accessibilityLabel(title)
        .onHover { isHovered = $0 }
    }
}
