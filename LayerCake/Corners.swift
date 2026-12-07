import SwiftUI

/// How round each of a shape's four corners is, in points, as they appear: top-left is the
/// corner you see at the top left before the shape is turned, flipped or not.
struct CornerRadii: Hashable, Codable {
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottomRight: CGFloat
    var bottomLeft: CGFloat

    init(topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// The same radius on every corner.
    init(all radius: CGFloat) {
        self.init(topLeft: radius, topRight: radius, bottomRight: radius, bottomLeft: radius)
    }

    static let zero = CornerRadii(all: 0)

    /// The four corners, clockwise from the top left.
    static let corners: [ResizeHandle] = [.init(x: -1, y: -1), .init(x: 1, y: -1), .init(x: 1, y: 1), .init(x: -1, y: 1)]

    /// The radius of the corner a corner handle sits on.
    subscript(corner: ResizeHandle) -> CGFloat {
        get {
            switch (corner.x < 0, corner.y < 0) {
            case (true, true): topLeft
            case (false, true): topRight
            case (false, false): bottomRight
            case (true, false): bottomLeft
            }
        }
        set {
            switch (corner.x < 0, corner.y < 0) {
            case (true, true): topLeft = newValue
            case (false, true): topRight = newValue
            case (false, false): bottomRight = newValue
            case (true, false): bottomLeft = newValue
            }
        }
    }

    var largest: CGFloat { max(topLeft, topRight, bottomRight, bottomLeft) }
    var areEqual: Bool { topLeft == topRight && topRight == bottomRight && bottomRight == bottomLeft }

    /// Each corner held between zero and `limit`.
    func clamped(to limit: CGFloat) -> CornerRadii {
        func clamp(_ r: CGFloat) -> CGFloat { min(max(r, 0), max(limit, 0)) }
        return CornerRadii(topLeft: clamp(topLeft), topRight: clamp(topRight),
                           bottomRight: clamp(bottomRight), bottomLeft: clamp(bottomLeft))
    }

    /// The radii seen in a mirror: left and right swap, top and bottom swap, or both.
    func mirrored(horizontally: Bool, vertically: Bool) -> CornerRadii {
        var r = self
        if horizontally { r = CornerRadii(topLeft: r.topRight, topRight: r.topLeft, bottomRight: r.bottomLeft, bottomLeft: r.bottomRight) }
        if vertically { r = CornerRadii(topLeft: r.bottomLeft, topRight: r.bottomRight, bottomRight: r.topRight, bottomLeft: r.topLeft) }
        return r
    }
}

/// A rectangle with its own radius on each corner and, like Figma's corner smoothing,
/// corners that can ease into the sides instead of meeting them in a plain quarter circle.
/// At 0 smoothing the corners are circular; at 60% they look like iOS app icons.
struct SmoothRoundedRectangle: Shape {
    var radii: CornerRadii
    /// 0 for circular corners, up to 1 for the smoothest.
    var smoothing: CGFloat

    func path(in rect: CGRect) -> Path {
        let budget = max(min(rect.width, rect.height) / 2, 0)
        let r = radii.clamped(to: budget)
        guard r.largest > 0 else { return Path(rect) }

        // Each corner is drawn as if it were the top-right one, then turned into place:
        // `along` is the way the path runs into the corner, `onward` the way it leaves.
        let corners: [(point: CGPoint, along: CGPoint, onward: CGPoint, radius: CGFloat)] = [
            (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), r.topRight),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0), r.bottomRight),
            (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1), r.bottomLeft),
            (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), r.topLeft),
        ]

        var path = Path()
        for (index, corner) in corners.enumerated() {
            func place(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                CGPoint(x: corner.point.x + u * corner.along.x + v * corner.onward.x,
                        y: corner.point.y + u * corner.along.y + v * corner.onward.y)
            }
            let shape = Self.cornerShape(radius: corner.radius, smoothing: smoothing, budget: budget)
            let start = place(-shape.p, 0)
            if index == 0 { path.move(to: start) } else { path.addLine(to: start) }
            guard corner.radius > 0 else { continue }
            for curve in shape.curves {
                path.addCurve(to: place(curve.to.x, curve.to.y),
                              control1: place(curve.c1.x, curve.c1.y),
                              control2: place(curve.c2.x, curve.c2.y))
            }
        }
        path.closeSubpath()
        return path
    }

    /// One cubic curve: two control points and where it ends.
    struct Curve { var c1, c2, to: CGPoint }

    /// The top-right corner of a shape whose corner sits at (0, 0), with the path coming in
    /// from the left along y = 0 and leaving downward along x = 0. `p` is how far from the
    /// corner the curve starts on each side. Follows Figma's corner smoothing: a shorter
    /// circular arc in the middle, with gentle curves either side that reach further along
    /// the edges. Smoothing gives way when there isn't room for it.
    static func cornerShape(radius: CGFloat, smoothing: CGFloat, budget: CGFloat) -> (p: CGFloat, curves: [Curve]) {
        guard radius > 0 else { return (0, []) }
        var smoothing = min(max(smoothing, 0), 1)
        var p = (1 + smoothing) * radius
        if p > budget {
            smoothing = max(min(smoothing, budget / radius - 1), 0)
            p = min(p, budget)
        }
        let degrees = CGFloat.pi / 180
        let arcMeasure = 90 * (1 - smoothing)
        let arcLength = sin(arcMeasure / 2 * degrees) * radius * 2.squareRoot()
        let alpha = (90 - arcMeasure) / 2
        let p3ToP4 = radius * tan(alpha / 2 * degrees)
        let beta = 45 * smoothing
        let c = p3ToP4 * cos(beta * degrees)
        let d = c * tan(beta * degrees)
        let b = (p - arcLength - c - d) / 3
        let a = 2 * b

        // In from the edge.
        let inStart = CGPoint(x: -p, y: 0)
        let inEnd = CGPoint(x: -p + a + b + c, y: d)
        let lead = Curve(c1: CGPoint(x: inStart.x + a, y: 0), c2: CGPoint(x: inStart.x + a + b, y: 0), to: inEnd)

        // The circular part, around the circle of `radius` tucked into the corner.
        let center = CGPoint(x: -radius, y: radius)
        let from = (-45 - arcMeasure / 2) * degrees, to = (-45 + arcMeasure / 2) * degrees
        let k = 4 / 3 * tan((to - from) / 4) * radius
        let arcStart = CGPoint(x: center.x + radius * cos(from), y: center.y + radius * sin(from))
        let arcEnd = CGPoint(x: center.x + radius * cos(to), y: center.y + radius * sin(to))
        let arc = Curve(c1: CGPoint(x: arcStart.x - k * sin(from), y: arcStart.y + k * cos(from)),
                        c2: CGPoint(x: arcEnd.x + k * sin(to), y: arcEnd.y - k * cos(to)),
                        to: arcEnd)

        // Out along the next edge, mirroring the way in.
        let trail = Curve(c1: CGPoint(x: 0, y: p - a - b),
                          c2: CGPoint(x: 0, y: p - a),
                          to: CGPoint(x: 0, y: p))
        // A smoothed corner's arc is shorter, so it needs the lead and trail; a plain one is just the arc.
        if smoothing == 0 { return (p, [arc]) }
        return (p, [lead, arc, trail])
    }
}

/// A named amount of corner smoothing, such as iOS's 60%.
struct CornerSmoothingPreset: Hashable {
    var name: String
    /// From 0 to 1.
    var amount: CGFloat

    /// "iOS 60%".
    var title: String { "\(name) \(Int((amount * 100).rounded()))%" }
}
