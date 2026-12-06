import AppKit
import SwiftUI

/// A path being drawn with the pen tool, its points in canvas points.
struct PenDraft: Equatable {
    var nodes: [VectorNode] = []

    /// How close to the first point, in the view's points, a click closes the path.
    static let closeDistance: CGFloat = 7

    /// Whether a press at `point` (canvas points) would close the path on its first point.
    func closes(at point: CGPoint, zoom: CGFloat) -> Bool {
        guard nodes.count >= 2, let first = nodes.first else { return false }
        return hypot(point.x - first.point.x, point.y - first.point.y) * zoom <= Self.closeDistance
    }

    /// Pulls handles out of the point at `index` towards `target`: the outgoing handle
    /// follows the pointer and the incoming one mirrors it, for a smooth curve.
    mutating func pullHandles(at index: Int, to target: CGPoint) {
        let point = nodes[index].point
        nodes[index].handleOut = target
        nodes[index].handleIn = CGPoint(x: 2 * point.x - target.x, y: 2 * point.y - target.y)
    }

    /// The path drawn so far, as a subpath.
    func subpath(closed: Bool) -> VectorSubpath {
        VectorSubpath(nodes: nodes, isClosed: closed)
    }

    /// `point` moved so the line to it from `anchor` runs at a multiple of 45°, for ⇧.
    static func constrained(_ point: CGPoint, from anchor: CGPoint) -> CGPoint {
        let dx = point.x - anchor.x, dy = point.y - anchor.y
        let length = hypot(dx, dy)
        guard length > 0 else { return point }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        // Keep the reach along the chosen direction, so it stays under the pointer.
        let reach = dx * cos(angle) + dy * sin(angle)
        return CGPoint(x: anchor.x + cos(angle) * reach, y: anchor.y + sin(angle) * reach)
    }
}

extension VectorGraphic {
    /// A graphic holding one pen-drawn path, moved so its outline starts at the corner,
    /// and where that corner was, in the same points as `subpath`. A closed path is
    /// filled light gray with a gray border, and an open one is a black line, as new
    /// shapes look elsewhere in the app.
    static func penShape(_ subpath: VectorSubpath) -> (graphic: VectorGraphic, origin: CGPoint) {
        let shape = VectorShape(
            subpaths: [subpath],
            fill: subpath.isClosed ? VectorColor(red: 217 / 255, green: 217 / 255, blue: 217 / 255) : nil,
            stroke: subpath.isClosed ? VectorColor(red: 151 / 255, green: 151 / 255, blue: 151 / 255) : .black,
            strokeWidth: 1,
            lineCap: .round,
            lineJoin: .round
        )
        var graphic = VectorGraphic(shapes: [shape], size: .zero)
        var box = graphic.outlineBounds ?? CGRect(origin: subpath.nodes.first?.point ?? .zero, size: .zero)
        // At least a point across, so a straight line still has a box to click.
        if box.width < 1 { box = box.insetBy(dx: (box.width - 1) / 2, dy: 0) }
        if box.height < 1 { box = box.insetBy(dx: 0, dy: (box.height - 1) / 2) }
        graphic = graphic.offset(by: CGSize(width: -box.minX, height: -box.minY))
        graphic.size = box.size
        return (graphic, box.origin)
    }
}

/// The pen tool, over the whole canvas. Each click drops a sharp point, and pressing and
/// dragging pulls out handles for a smooth one. A line follows the pointer from the last
/// point to show the next segment; hold ⇧ to keep it to 45° steps. Clicking the first
/// point again closes the shape. Return or Escape finishes an open path, and Delete
/// takes back the last point.
struct PenDrawingLayer: View {
    let viewport: CanvasViewport
    @Binding var draft: PenDraft
    /// Called with the finished path, in canvas points.
    let onFinish: (VectorSubpath) -> Void

    /// Where the pointer is, in the view's points, for the line to the next point.
    @State private var hover: CGPoint?
    /// Whether the current press landed on the first point, to close the path.
    @State private var closing = false
    /// Where the current press began, in the view's points; nil between presses. A
    /// change from a press that began somewhere else is a new press, even if the last
    /// one's end never arrived.
    @State private var pressStart: CGPoint?
    private var pressing: Bool { pressStart != nil }

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.image(Image(nsImage: PenNib.cursor), hotSpot: PenNib.cursorHotSpot))
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hover = location
                case .ended: hover = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        hover = value.location
                        if pressStart != value.startLocation { press(at: value.startLocation) }
                        // A press that hasn't moved is a sharp point.
                        guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                        let target = viewport.canvasPoint(for: value.location)
                        if closing {
                            draft.pullHandles(at: 0, to: target)
                        } else if !draft.nodes.isEmpty {
                            draft.pullHandles(at: draft.nodes.count - 1, to: target)
                        }
                    }
                    .onEnded { _ in
                        pressStart = nil
                        if closing {
                            closing = false
                            onFinish(draft.subpath(closed: true))
                        }
                    }
            )
            .overlay(alignment: .topLeading) { preview.allowsHitTesting(false) }
    }

    private func press(at location: CGPoint) {
        pressStart = location
        closing = false
        var point = viewport.canvasPoint(for: location)
        if draft.closes(at: point, zoom: viewport.zoom) {
            closing = true
            return
        }
        if NSEvent.modifierFlags.contains(.shift), let last = draft.nodes.last {
            point = PenDraft.constrained(point, from: last.point)
        }
        draft.nodes.append(VectorNode(point: point))
    }

    private func screen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * viewport.zoom + viewport.pan.width, y: p.y * viewport.zoom + viewport.pan.height)
    }

    /// The path so far, the line to the pointer, the points, and the last point's handles.
    @ViewBuilder
    private var preview: some View {
        let nodes = draft.nodes.map { node in
            VectorNode(point: screen(node.point), handleIn: node.handleIn.map(screen), handleOut: node.handleOut.map(screen))
        }
        let hoverClosing = hover.map { draft.closes(at: viewport.canvasPoint(for: $0), zoom: viewport.zoom) } ?? false
        ZStack(alignment: .topLeading) {
            VectorShape(subpaths: [VectorSubpath(nodes: nodes)], fill: nil).path(scale: CGSize(width: 1, height: 1))
                .stroke(Color.accentColor, lineWidth: 1.5)
            if let last = nodes.last, let hover, !pressing {
                Path { path in
                    path.move(to: last.point)
                    var end = hover
                    if hoverClosing, let first = nodes.first {
                        end = first.point
                        path.addCurve(to: end, control1: last.handleOut ?? last.point, control2: first.handleIn ?? end)
                    } else {
                        if NSEvent.modifierFlags.contains(.shift) {
                            end = screen(PenDraft.constrained(viewport.canvasPoint(for: hover), from: draft.nodes.last!.point))
                        }
                        path.addCurve(to: end, control1: last.handleOut ?? last.point, control2: end)
                    }
                }
                .stroke(Color.accentColor.opacity(0.6), lineWidth: 1)
            }
            if let last = nodes.last {
                handleLines(last)
            }
            if closing, let first = nodes.first {
                handleLines(first)
            }
            ForEach(nodes.indices, id: \.self) { i in
                let isFirstTarget = i == 0 && (hoverClosing || closing)
                VectorMarker.point(selected: i == nodes.count - 1 || isFirstTarget, unit: 1)
                    .position(nodes[i].point)
            }
        }
    }

    /// A point's handles: a line out to a small diamond on each side that has one.
    @ViewBuilder
    private func handleLines(_ node: VectorNode) -> some View {
        ForEach([node.handleIn, node.handleOut].compactMap { $0 }, id: \.self) { handle in
            VectorMarker.handleLine(from: node.point, to: handle, unit: 1)
            VectorMarker.handle(unit: 1)
                .position(handle)
        }
    }
}

/// The pen tool's picture: a fountain pen's nib, tip down and to the left, with its
/// breather hole and slit, drawn rather than taken from SF Symbols, which has none.
enum PenNib {
    /// The nib's outline, `size` points square, tip towards the bottom left.
    static func path(size: CGFloat) -> (outline: NSBezierPath, details: NSBezierPath, tip: CGPoint) {
        // Drawn upright around (0, 0) in a box 16 tall, tip down, then turned 45°.
        let outline = NSBezierPath()
        outline.move(to: CGPoint(x: -3.6, y: -4.2))
        outline.line(to: CGPoint(x: 3.6, y: -4.2))
        outline.curve(to: CGPoint(x: 0, y: 7.2), controlPoint1: CGPoint(x: 5.2, y: 0.4), controlPoint2: CGPoint(x: 2.4, y: 3.6))
        outline.curve(to: CGPoint(x: -3.6, y: -4.2), controlPoint1: CGPoint(x: -2.4, y: 3.6), controlPoint2: CGPoint(x: -5.2, y: 0.4))
        outline.close()
        // The collar the nib sits in.
        let details = NSBezierPath()
        details.move(to: CGPoint(x: -3.2, y: -6.6))
        details.line(to: CGPoint(x: 3.2, y: -6.6))
        // The breather hole and the slit down to the tip.
        details.appendOval(in: CGRect(x: -1.1, y: -0.2, width: 2.2, height: 2.2))
        details.move(to: CGPoint(x: 0, y: 2))
        details.line(to: CGPoint(x: 0, y: 7.2))

        var transform = AffineTransform(translationByX: size / 2, byY: size / 2)
        transform.scale(size / 16)
        transform.rotate(byDegrees: 45)
        outline.transform(using: transform)
        details.transform(using: transform)
        return (outline, details, transform.transform(CGPoint(x: 0, y: 7.2)))
    }

    private static func image(size: CGFloat, lineWidth: CGFloat, halo: Bool, template: Bool) -> NSImage {
        let image = NSImage(size: CGSize(width: size, height: size), flipped: true) { _ in
            let (outline, details, _) = path(size: size)
            for p in [outline, details] {
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
            }
            if halo {
                // A white edge, so the pointer shows on dark canvases too.
                NSColor.white.setStroke()
                outline.lineWidth = lineWidth + 2.5
                outline.stroke()
                details.lineWidth = lineWidth + 2.5
                details.stroke()
                NSColor.white.setFill()
                outline.fill()
            }
            NSColor.black.setStroke()
            outline.lineWidth = lineWidth
            outline.stroke()
            details.lineWidth = lineWidth
            details.stroke()
            return true
        }
        image.isTemplate = template
        return image
    }

    static let toolbarIcon = image(size: 16, lineWidth: 1.3, halo: false, template: true)
    static let cursor = image(size: 22, lineWidth: 1.3, halo: true, template: false)
    /// The nib's tip, where the point goes down.
    static var cursorHotSpot: UnitPoint {
        let tip = path(size: 22).tip
        return UnitPoint(x: tip.x / 22, y: tip.y / 22)
    }
}
