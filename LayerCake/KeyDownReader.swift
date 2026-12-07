import AppKit
import SwiftUI

/// Passes key presses in this view's window to `handler`, unless text is being typed,
/// where keys keep their usual jobs (Escape cancels the edit, letters type).
/// The handler returns true for keys it used, which then go no further.
///
/// SwiftUI's key handlers need keyboard focus on a particular view; this watches the
/// whole window instead, so shortcuts work wherever the user last clicked.
struct KeyDownReader: NSViewRepresentable {
    var handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.handler = handler
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.handler = handler
    }

    final class ReaderView: NSView {
        var handler: (NSEvent) -> Bool = { _ in false }
        private var monitor: Any?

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
            guard event.window === window, !(window?.firstResponder is NSText) else { return false }
            return handler(event)
        }
    }
}

extension NSEvent {
    /// The Escape key's code on every Mac keyboard.
    static let escapeKeyCode: UInt16 = 53

    /// Whether ⌘, ⌥, ⌃ and ⇧ are all up.
    var hasNoModifiers: Bool {
        modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }
}
