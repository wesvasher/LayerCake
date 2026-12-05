import AppKit
import SwiftUI

/// Pan math for the canvas, kept separate from the view so it can be tested.
/// The pan is how far the canvas content is shifted from its home position;
/// it has no limits, so the canvas extends forever in every direction.
enum CanvasPan {
    /// Points to move per line for mice whose wheel scrolls in lines rather than pixels.
    static let pointsPerLine: CGFloat = 16

    /// The pan after dragging by `translation` from `start`. The content follows the pointer.
    static func dragged(from start: CGSize, by translation: CGSize) -> CGSize {
        CGSize(width: start.width + translation.width, height: start.height + translation.height)
    }

    /// The pan after a scroll-wheel or trackpad scroll.
    ///
    /// - Parameter precise: Trackpads and Magic Mice report pixels; classic wheels report lines.
    static func scrolled(_ pan: CGSize, deltaX: CGFloat, deltaY: CGFloat, precise: Bool) -> CGSize {
        let scale = precise ? 1 : pointsPerLine
        return CGSize(width: pan.width + deltaX * scale, height: pan.height + deltaY * scale)
    }
}

/// Reports middle-button drags and scrolls that happen over this view.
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
    /// A scroll: horizontal delta, vertical delta, and whether the deltas are in points.
    var onScroll: (CGFloat, CGFloat, Bool) -> Void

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
    }

    final class ReaderView: NSView {
        var onDragBegan: () -> Void = {}
        var onDragChanged: (CGSize) -> Void = { _ in }
        var onDragEnded: () -> Void = {}
        var onScroll: (CGFloat, CGFloat, Bool) -> Void = { _, _, _ in }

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
                matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel]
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
                onScroll(event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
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
