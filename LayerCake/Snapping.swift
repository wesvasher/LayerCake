import CoreGraphics

/// A line a dragged layer has snapped to, in artboard coordinates.
struct SnapGuide: Hashable {
    enum Orientation: Hashable {
        /// A vertical line at `position` on the x axis.
        case vertical
        /// A horizontal line at `position` on the y axis.
        case horizontal
    }

    var orientation: Orientation
    var position: CGFloat
}

/// A gap between a layer and the nearest thing beside it, in artboard coordinates.
struct DistanceMeasurement: Hashable {
    var from: CGPoint
    var to: CGPoint

    var length: CGFloat { hypot(to.x - from.x, to.y - from.y) }
}

/// Snapping and spacing rules for moving a layer on an artboard. No view code, so it can be tested.
enum Snapping {
    /// How close, in screen points, a layer's edge or center must come to a line to snap to it.
    static let screenThreshold: CGFloat = 8

    /// Moves `frame` so one of its edges or its center lines up with the nearest line it's
    /// close to, separately on each axis. The lines are the artboard's edges and center lines,
    /// and the edges and center lines of the other layers.
    ///
    /// - Parameters:
    ///   - moving: The layers being dragged; they're never targets for themselves.
    ///   - threshold: The snap distance in artboard points (the screen threshold divided by the zoom).
    static func snap(
        _ frame: CGRect,
        moving: Set<Layer.ID>,
        in artboard: Artboard,
        threshold: CGFloat
    ) -> (frame: CGRect, guides: [SnapGuide]) {
        let (xTargets, yTargets) = targets(moving: moving, in: artboard)

        var result = frame
        var guides: [SnapGuide] = []
        if let (shift, target) = nearest([frame.minX, frame.midX, frame.maxX], to: xTargets, within: threshold) {
            result.origin.x += shift
            guides.append(SnapGuide(orientation: .vertical, position: target))
        }
        if let (shift, target) = nearest([frame.minY, frame.midY, frame.maxY], to: yTargets, within: threshold) {
            result.origin.y += shift
            guides.append(SnapGuide(orientation: .horizontal, position: target))
        }
        return (result, guides)
    }

    /// Snaps only the sides `handle` is moving, so resizing a shape can line its edge up
    /// with the same lines a move snaps to. The opposite sides stay where they are.
    static func snapResize(
        _ frame: CGRect,
        handle: ResizeHandle,
        moving: Set<Layer.ID>,
        in artboard: Artboard,
        threshold: CGFloat
    ) -> (frame: CGRect, guides: [SnapGuide]) {
        let (xTargets, yTargets) = targets(moving: moving, in: artboard)
        var result = frame
        var guides: [SnapGuide] = []

        if handle.x != 0 {
            let edge = handle.x > 0 ? frame.maxX : frame.minX
            if let (shift, target) = nearest([edge], to: xTargets, within: threshold) {
                let width = frame.width + shift * CGFloat(handle.x)
                if width >= Resizing.minimumSize {
                    if handle.x < 0 { result.origin.x += shift }
                    result.size.width = width
                    guides.append(SnapGuide(orientation: .vertical, position: target))
                }
            }
        }
        if handle.y != 0 {
            let edge = handle.y > 0 ? frame.maxY : frame.minY
            if let (shift, target) = nearest([edge], to: yTargets, within: threshold) {
                let height = frame.height + shift * CGFloat(handle.y)
                if height >= Resizing.minimumSize {
                    if handle.y < 0 { result.origin.y += shift }
                    result.size.height = height
                    guides.append(SnapGuide(orientation: .horizontal, position: target))
                }
            }
        }
        return (result, guides)
    }

    /// The lines a layer can snap to: the artboard's edges and center lines,
    /// and the edges and center lines of every other layer.
    private static func targets(moving: Set<Layer.ID>, in artboard: Artboard) -> (x: [CGFloat], y: [CGFloat]) {
        let others = artboard.layers.filter { !moving.contains($0.id) && !artboard.isHidden($0.id) }
        // The canvas has no edges to snap to, only the other loose shapes.
        let x: [CGFloat] = (artboard.isCanvas ? [] : [0, artboard.size.width / 2, artboard.size.width])
            + others.flatMap { (layer: Layer) -> [CGFloat] in [layer.visualBounds.minX, layer.visualBounds.midX, layer.visualBounds.maxX] }
        let y: [CGFloat] = (artboard.isCanvas ? [] : [0, artboard.size.height / 2, artboard.size.height])
            + others.flatMap { (layer: Layer) -> [CGFloat] in [layer.visualBounds.minY, layer.visualBounds.midY, layer.visualBounds.maxY] }
        return (x, y)
    }

    /// The smallest shift that puts one of `lines` on one of `targets`, if any is within `threshold`.
    private static func nearest(
        _ lines: [CGFloat], to targets: [CGFloat], within threshold: CGFloat
    ) -> (shift: CGFloat, target: CGFloat)? {
        var best: (shift: CGFloat, target: CGFloat)?
        for line in lines {
            for target in targets {
                let shift = target - line
                if abs(shift) <= threshold, abs(shift) < abs(best?.shift ?? .infinity) {
                    best = (shift, target)
                }
            }
        }
        return best
    }

    /// The gaps from `frame` to the nearest thing on each side: another layer
    /// directly beside it, or else the artboard's edge. Sides with no gap
    /// (touching, overlapping or outside the artboard) are left out.
    static func distances(from frame: CGRect, moving: Set<Layer.ID>, in artboard: Artboard) -> [DistanceMeasurement] {
        let others = artboard.layers.filter { !moving.contains($0.id) && !artboard.isHidden($0.id) }.map(\.visualBounds)
        let besideVertically = others.filter { $0.minY < frame.maxY && $0.maxY > frame.minY }
        let besideHorizontally = others.filter { $0.minX < frame.maxX && $0.maxX > frame.minX }

        // On the canvas, with no edges, a side with nothing beside it has no gap to show.
        let edges = artboard.isCanvas ? frame : CGRect(origin: .zero, size: artboard.size)
        let left = besideVertically.filter { $0.maxX <= frame.minX }.map(\.maxX).max() ?? edges.minX
        let right = besideVertically.filter { $0.minX >= frame.maxX }.map(\.minX).min() ?? edges.maxX
        let top = besideHorizontally.filter { $0.maxY <= frame.minY }.map(\.maxY).max() ?? edges.minY
        let bottom = besideHorizontally.filter { $0.minY >= frame.maxY }.map(\.minY).min() ?? edges.maxY

        return [
            DistanceMeasurement(from: CGPoint(x: left, y: frame.midY), to: CGPoint(x: frame.minX, y: frame.midY)),
            DistanceMeasurement(from: CGPoint(x: frame.maxX, y: frame.midY), to: CGPoint(x: right, y: frame.midY)),
            DistanceMeasurement(from: CGPoint(x: frame.midX, y: top), to: CGPoint(x: frame.midX, y: frame.minY)),
            DistanceMeasurement(from: CGPoint(x: frame.midX, y: frame.maxY), to: CGPoint(x: frame.midX, y: bottom)),
        ].filter { $0.to.x > $0.from.x || $0.to.y > $0.from.y }
    }
}

extension Snapping {
    /// `snap` for a single layer.
    static func snap(_ frame: CGRect, moving: Layer.ID, in artboard: Artboard, threshold: CGFloat)
        -> (frame: CGRect, guides: [SnapGuide]) {
        snap(frame, moving: [moving], in: artboard, threshold: threshold)
    }

    /// `snapResize` for a single layer.
    static func snapResize(_ frame: CGRect, handle: ResizeHandle, moving: Layer.ID, in artboard: Artboard, threshold: CGFloat)
        -> (frame: CGRect, guides: [SnapGuide]) {
        snapResize(frame, handle: handle, moving: [moving], in: artboard, threshold: threshold)
    }

    /// `distances` for a single layer.
    static func distances(from frame: CGRect, moving: Layer.ID, in artboard: Artboard) -> [DistanceMeasurement] {
        distances(from: frame, moving: [moving], in: artboard)
    }
}
