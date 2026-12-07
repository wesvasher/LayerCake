import AppKit
import SwiftUI

/// Sets the window's sidebar to `width` once, when the window first shows. The split
/// view's ideal width alone isn't followed when a window opens, so new and reopened
/// files would otherwise start with a narrow sidebar.
/// `applied` is called once that's done (or there was no sidebar showing to set), so
/// widths seen before then, while the window opens, aren't taken as chosen.
struct SidebarWidthSetter: NSViewRepresentable {
    let width: CGFloat
    let applied: () -> Void

    func makeNSView(context: Context) -> NSView { Setter(width: width, applied: applied) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Setter: NSView {
        let width: CGFloat
        let applied: () -> Void
        private var done = false

        init(width: CGFloat, applied: @escaping () -> Void) {
            self.width = width
            self.applied = applied
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !done, window != nil else { return }
            // After SwiftUI has laid the split view out.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        private func apply() {
            guard !done, let root = window?.contentView else { return }
            done = true
            if let split = Self.splitView(in: root), split.subviews.count > 1,
               !split.isSubviewCollapsed(split.subviews[0]) {
                split.setPosition(width, ofDividerAt: 0)
            }
            // Once the new width has been laid out.
            DispatchQueue.main.async { [applied] in applied() }
        }

        /// The outermost split view: the sidebar and the canvas.
        private static func splitView(in view: NSView) -> NSSplitView? {
            var queue = [view]
            while !queue.isEmpty {
                let next = queue.removeFirst()
                if let split = next as? NSSplitView, split.isVertical { return split }
                queue += next.subviews
            }
            return nil
        }
    }
}
