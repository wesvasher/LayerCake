import AppKit
import SwiftUI

/// Where the canvas is looking: how far the content is shifted and how much it is magnified.
///
/// A point on the content at `p` appears on screen at `p * zoom + pan`. Kept separate
/// from the view so the math can be tested. The pan has no limits, so the canvas
/// extends forever in every direction.
struct CanvasViewport: Equatable, Codable, Sendable {
    var pan: CGSize = .zero
    var zoom: CGFloat = 1

    static let zoomRange: ClosedRange<CGFloat> = 0.1...10
    /// Zoom change per notch of a classic scroll wheel.
    static let zoomPerLine: CGFloat = 1.1
    /// Fast wheel spins report many lines at once; cap them so one flick can't jump too far.
    static let maxLinesPerEvent: CGFloat = 5
    /// Points to pan per line for wheels that scroll in lines rather than pixels.
    static let pointsPerLine: CGFloat = 16

    /// The viewport after dragging by `translation` from a drag that began at `start`.
    /// The content follows the pointer.
    /// The viewport that shows `rect` (in canvas points) as large as fits in a view of
    /// `size`, centred, within the zoom limits.
    func fitting(_ rect: CGRect, in size: CGSize) -> CanvasViewport {
        guard rect.width > 0, rect.height > 0, size.width > 0, size.height > 0 else { return self }
        let fit = min(size.width / rect.width, size.height / rect.height)
        let zoom = min(max(fit, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        return CanvasViewport(
            pan: CGSize(width: size.width / 2 - rect.midX * zoom, height: size.height / 2 - rect.midY * zoom),
            zoom: zoom
        )
    }

    /// The canvas point shown at `point` in the view.
    func canvasPoint(for point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - pan.width) / zoom, y: (point.y - pan.height) / zoom)
    }

    func dragged(from start: CGSize, by translation: CGSize) -> CanvasViewport {
        var result = self
        result.pan = CGSize(width: start.width + translation.width, height: start.height + translation.height)
        return result
    }

    /// The viewport after a scroll that pans.
    ///
    /// - Parameter precise: Trackpads and Magic Mice report points; classic wheels report lines.
    func panned(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) -> CanvasViewport {
        let scale = precise ? 1 : Self.pointsPerLine
        var result = self
        result.pan = CGSize(width: pan.width + deltaX * scale, height: pan.height + deltaY * scale)
        return result
    }

    /// The viewport after scaling by `factor`, keeping the content under `anchor` still.
    /// `anchor` is in the canvas view's coordinates, such as the pointer's position.
    func zoomed(by factor: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let newZoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let ratio = newZoom / zoom
        return CanvasViewport(
            pan: CGSize(
                width: anchor.x - (anchor.x - pan.width) * ratio,
                height: anchor.y - (anchor.y - pan.height) * ratio
            ),
            zoom: newZoom
        )
    }

    /// The viewport after turning a classic scroll wheel by `lines` notches; up zooms in.
    func wheelZoomed(lines: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let lines = min(max(lines, -Self.maxLinesPerEvent), Self.maxLinesPerEvent)
        return zoomed(by: pow(Self.zoomPerLine, lines), around: anchor)
    }

    /// The viewport after handling one scroll event: a classic mouse wheel zooms
    /// around the pointer, and anything else (trackpad, Magic Mouse, Shift-wheel) pans.
    func scrolled(_ scroll: CanvasScroll) -> CanvasViewport {
        if !scroll.precise && scroll.deltaY != 0 {
            return wheelZoomed(lines: scroll.deltaY, around: scroll.location)
        }
        return panned(deltaX: scroll.deltaX, deltaY: scroll.deltaY, precise: scroll.precise)
    }
}

/// One scroll event over the canvas.
struct CanvasScroll {
    var deltaX: CGFloat
    var deltaY: CGFloat
    /// True for trackpads and Magic Mice, which report points; false for classic wheels, which report lines.
    var precise: Bool
    /// The pointer, in the canvas view's coordinates.
    var location: CGPoint
}
