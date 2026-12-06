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

    /// The same zoom, panned so the view's top-left corner shows canvas point `origin`.
    func showing(origin: CGPoint) -> CanvasViewport {
        var result = self
        result.pan = CGSize(width: -origin.x * zoom, height: -origin.y * zoom)
        return result
    }
}

/// The canvas navigator, fixed under the Layers panel: the outlines of the page's
/// artboards and of the shapes loose on the canvas, and a rectangle for the part the
/// window shows. Drag the rectangle to pan around; pressing elsewhere moves it there first.
struct CanvasNavigator: View {
    let page: Page
    @Binding var viewport: CanvasViewport
    /// The canvas view's size, for the part of the canvas it shows.
    let canvasSize: CGSize

    /// The mapping as the current drag began, held still so the box doesn't rescale under
    /// the pointer as the view moves.
    @State private var dragMap: NavigatorMap?
    /// The view's top-left canvas point as the current drag began.
    @State private var dragOrigin: CGPoint?

    static let height: CGFloat = 150

    var body: some View {
        GeometryReader { geometry in
            let visible = viewport.visibleRect(in: canvasSize)
            let map = dragMap ?? NavigatorMap(world: NavigatorMap.world(content: page.contentBounds, visible: visible),
                                              size: geometry.size)
            let viewRect = map.rect(for: visible)
            ZStack(alignment: .topLeading) {
                outlines(map)
                Rectangle()
                    .fill(Color.accentColor.opacity(0.1))
                    .stroke(Color.accentColor, lineWidth: 1.5)
                    .frame(width: max(viewRect.width, 4), height: max(viewRect.height, 4))
                    .offset(x: viewRect.minX, y: viewRect.minY)
                    .pointerStyle(dragMap == nil ? .grabIdle : .grabActive)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .clipped()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragMap == nil {
                            dragMap = map
                            if viewRect.contains(value.startLocation) {
                                dragOrigin = visible.origin
                            } else {
                                // Pressed outside the rectangle: centre the view there, then drag.
                                let middle = map.canvasPoint(for: value.startLocation)
                                dragOrigin = CGPoint(x: middle.x - visible.width / 2, y: middle.y - visible.height / 2)
                            }
                        }
                        guard let held = dragMap, let start = dragOrigin else { return }
                        viewport = viewport.showing(origin: CGPoint(x: start.x + value.translation.width / held.scale,
                                                                    y: start.y + value.translation.height / held.scale))
                    }
                    .onEnded { _ in
                        dragMap = nil
                        dragOrigin = nil
                    }
            )
        }
        .frame(height: Self.height)
        .floatingPanel(width: FloatingPanel.width, isCollapsed: true)
        .help("Drag the rectangle to move around the canvas")
        .accessibilityElement()
        .accessibilityLabel("Canvas navigator")
    }

    /// The artboards, lightly filled, and the loose shapes, as thin outlines.
    private func outlines(_ map: NavigatorMap) -> some View {
        Canvas { context, _ in
            let line = Color.primary.opacity(0.45)
            for board in page.artboards {
                if board.isCanvas {
                    for layer in board.layers where !board.isHidden(layer.id) {
                        let rect = map.rect(for: layer.visualBounds)
                        context.stroke(Path(rect.insetBy(dx: -0.25, dy: -0.25)), with: .color(line), lineWidth: 0.75)
                    }
                } else {
                    let rect = map.rect(for: board.canvasFrame)
                    context.fill(Path(rect), with: .color(Color.primary.opacity(0.08)))
                    context.stroke(Path(rect), with: .color(line), lineWidth: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
