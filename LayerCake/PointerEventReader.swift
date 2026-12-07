import AppKit
import SwiftUI

/// Reports middle-button drags, and optionally scrolls and pinches, that happen over this view.
///
/// SwiftUI has no gesture for the middle mouse button or for raw scrolling, so this
/// watches the window's events instead. Put it in the background of the view to
/// watch; it doesn't take part in hit testing, so ordinary clicks and drags still
/// reach the content above it.
struct PointerEventReader: NSViewRepresentable {
    /// The pointer shown while a middle-button drag is under way.
    var dragCursor: NSCursor = .closedHand
    var onDragBegan: () -> Void
    /// Distance from where the middle-button drag started, in points; y grows downward.
    var onDragChanged: (CGSize) -> Void
    var onDragEnded: () -> Void
    /// Scrolls over the view. Left nil, scrolls pass through untouched.
    var onScroll: ((CanvasScroll) -> Void)? = nil
    /// A trackpad pinch: the change in magnification (0.1 is 10% larger) and the pointer's position.
    /// Left nil, pinches pass through untouched.
    var onMagnify: ((CGFloat, CGPoint) -> Void)? = nil
    /// Parts of the view, in its own coordinates, where scrolls, pinches and middle-button
    /// presses are left alone, such as panels floating over it.
    var ignoredRects: [CGRect] = []

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        update(view)
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        update(view)
    }

    private func update(_ view: ReaderView) {
        view.dragCursor = dragCursor
        view.onDragBegan = onDragBegan
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onScroll = onScroll
        view.onMagnify = onMagnify
        view.ignoredRects = ignoredRects
    }

    final class ReaderView: NSView {
        var dragCursor: NSCursor = .closedHand
        var onDragBegan: () -> Void = {}
        var onDragChanged: (CGSize) -> Void = { _ in }
        var onDragEnded: () -> Void = {}
        var onScroll: ((CanvasScroll) -> Void)?
        var onMagnify: ((CGFloat, CGPoint) -> Void)?
        var ignoredRects: [CGRect] = []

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
            // Where new scrolls, pinches and presses count. A drag already under way keeps going.
            let watched = bounds.contains(point) && !ignoredRects.contains { $0.contains(point) }

            switch event.type {
            case .scrollWheel:
                guard let onScroll, watched else { return false }
                onScroll(CanvasScroll(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    precise: event.hasPreciseScrollingDeltas,
                    location: point
                ))
                return true
            case .magnify:
                guard let onMagnify, watched else { return false }
                onMagnify(event.magnification, point)
                return true
            case .otherMouseDown where event.buttonNumber == Self.middleButton:
                guard watched else { return false }
                dragStart = point
                dragCursor.push()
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
