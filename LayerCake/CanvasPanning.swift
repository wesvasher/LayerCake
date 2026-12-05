import AppKit
import SwiftUI

/// Where the canvas is looking: how far the content is shifted and how much it is magnified.
///
/// A point on the content at `p` appears on screen at `p * zoom + pan`. Kept separate
/// from the view so the math can be tested. The pan has no limits, so the canvas
/// extends forever in every direction.
struct CanvasViewport: Equatable {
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

/// Reports middle-button drags, scrolls and pinches that happen over this view.
///
/// SwiftUI has no gesture for the middle mouse button or for raw scrolling, so this
/// watches the window's events instead. Put it in the background of the view to
/// watch; it doesn't take part in hit testing, so ordinary clicks and drags still
/// reach the content above it.
struct CanvasEventReader: NSViewRepresentable {
    var onDragBegan: () -> Void
    /// Distance from where the middle-button drag started, in points; y grows downward.
    var onDragChanged: (CGSize) -> Void
    var onDragEnded: () -> Void
    var onScroll: (CanvasScroll) -> Void
    /// A trackpad pinch: the change in magnification (0.1 is 10% larger) and the pointer's position.
    var onMagnify: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        update(view)
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        update(view)
    }

    private func update(_ view: ReaderView) {
        view.onDragBegan = onDragBegan
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onScroll = onScroll
        view.onMagnify = onMagnify
    }

    final class ReaderView: NSView {
        var onDragBegan: () -> Void = {}
        var onDragChanged: (CGSize) -> Void = { _ in }
        var onDragEnded: () -> Void = {}
        var onScroll: (CanvasScroll) -> Void = { _ in }
        var onMagnify: (CGFloat, CGPoint) -> Void = { _, _ in }

        private var monitor: Any?
        private var dragStart: CGPoint?

        /// macOS numbers the middle button 2 (0 is left, 1 is right).
        private static let middleButton = 2

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel, .magnify]
            ) { [weak self] event in
                // Local monitors run on the main thread, so the event never crosses actors.
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        override func removeFromSuperview() {
            removeMonitor()
            super.removeFromSuperview()
        }

        private func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            endDrag()
        }

        /// Returns true when the event was used and shouldn't go any further.
        private func handle(_ event: NSEvent) -> Bool {
            guard event.window === window else { return false }
            let point = convert(event.locationInWindow, from: nil)

            switch event.type {
            case .scrollWheel:
                guard bounds.contains(point) else { return false }
                onScroll(CanvasScroll(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    precise: event.hasPreciseScrollingDeltas,
                    location: point
                ))
                return true
            case .magnify:
                guard bounds.contains(point) else { return false }
                onMagnify(event.magnification, point)
                return true
            case .otherMouseDown where event.buttonNumber == Self.middleButton:
                guard bounds.contains(point) else { return false }
                dragStart = point
                NSCursor.closedHand.push()
                onDragBegan()
                return true
            case .otherMouseDragged where event.buttonNumber == Self.middleButton:
                guard let dragStart else { return false }
                onDragChanged(CGSize(width: point.x - dragStart.x, height: point.y - dragStart.y))
                return true
            case .otherMouseUp where event.buttonNumber == Self.middleButton:
                guard dragStart != nil else { return false }
                endDrag()
                return true
            default:
                return false
            }
        }

        private func endDrag() {
            guard dragStart != nil else { return }
            dragStart = nil
            NSCursor.pop()
            onDragEnded()
        }
    }
}
