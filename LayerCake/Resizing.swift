import CoreGraphics

/// One of the eight handles around a selected shape: the corners and the middle of each side.
struct ResizeHandle: Hashable, CaseIterable {
    /// -1 for the left side, 1 for the right, 0 for neither (a top or bottom handle).
    var x: Int
    /// -1 for the top side, 1 for the bottom, 0 for neither (a left or right handle).
    var y: Int

    static let allCases: [ResizeHandle] = [
        .init(x: -1, y: -1), .init(x: 0, y: -1), .init(x: 1, y: -1),
        .init(x: -1, y: 0), .init(x: 1, y: 0),
        .init(x: -1, y: 1), .init(x: 0, y: 1), .init(x: 1, y: 1),
    ]

    var isCorner: Bool { x != 0 && y != 0 }

    /// Where the handle sits on `frame`.
    func point(on frame: CGRect) -> CGPoint {
        CGPoint(
            x: frame.midX + CGFloat(x) * frame.width / 2,
            y: frame.midY + CGFloat(y) * frame.height / 2
        )
    }
}

/// Resize rules for dragging a handle. No view code, so it can be tested.
enum Resizing {
    static let minimumSize: CGFloat = 1

    /// The frame after dragging `handle` by `translation` (in artboard points) from `frame`.
    ///
    /// The side opposite the handle stays put, and sizes never go below `minimumSize`.
    /// - Parameters:
    ///   - keepAspect: Keep the width-to-height ratio (⇧). Side handles then also scale
    ///     the other dimension about its center.
    ///   - fromCenter: Grow or shrink on both sides, keeping the center still (⌥).
    static func resize(
        _ frame: CGRect,
        handle: ResizeHandle,
        by translation: CGSize,
        keepAspect: Bool = false,
        fromCenter: Bool = false
    ) -> CGRect {
        let sides: CGFloat = fromCenter ? 2 : 1
        var width = frame.width + translation.width * CGFloat(handle.x) * sides
        var height = frame.height + translation.height * CGFloat(handle.y) * sides
        width = max(width.rounded(), minimumSize)
        height = max(height.rounded(), minimumSize)

        if keepAspect, frame.width > 0, frame.height > 0 {
            let scaleX = width / frame.width
            let scaleY = height / frame.height
            let scale: CGFloat
            if handle.isCorner {
                // Follow whichever direction the pointer has moved further.
                scale = abs(scaleX - 1) >= abs(scaleY - 1) ? scaleX : scaleY
            } else {
                scale = handle.x != 0 ? scaleX : scaleY
            }
            width = max((frame.width * scale).rounded(), minimumSize)
            height = max((frame.height * scale).rounded(), minimumSize)
        }

        return CGRect(
            x: anchored(start: frame.minX, end: frame.maxX, side: handle.x, size: width, fromCenter: fromCenter),
            y: anchored(start: frame.minY, end: frame.maxY, side: handle.y, size: height, fromCenter: fromCenter),
            width: width,
            height: height
        )
    }

    /// The new start (left or top) for a side of length `size`, keeping the fixed side still.
    private static func anchored(start: CGFloat, end: CGFloat, side: Int, size: CGFloat, fromCenter: Bool) -> CGFloat {
        if fromCenter || side == 0 { return (start + end) / 2 - size / 2 }
        return side > 0 ? start : end - size
    }
}
