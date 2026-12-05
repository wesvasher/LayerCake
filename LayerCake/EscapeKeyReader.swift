import AppKit
import SwiftUI

/// Calls `action` when Escape is pressed in this view's window, unless text is being
/// typed, where Escape keeps its usual job of cancelling the edit.
///
/// SwiftUI's key handlers need keyboard focus on a particular view; this watches the
/// whole window instead, so Escape works wherever the user last clicked.
struct EscapeKeyReader: NSViewRepresentable {
    var action: () -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.action = action
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.action = action
    }

    final class ReaderView: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        /// The Escape key's code on every Mac keyboard.
        private static let escapeKeyCode: UInt16 = 53

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Local monitors run on the main thread, so the event never crosses actors.
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        override func removeFromSuperview() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            super.removeFromSuperview()
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard event.window === window, event.keyCode == Self.escapeKeyCode,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  !(window?.firstResponder is NSText) else { return false }
            action()
            return true
        }
    }
}
