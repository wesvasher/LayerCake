import SwiftUI

/// A color stored as sRGB components, for vector shapes. Plain numbers, so vectors can
/// be saved, compared and copied without going through SwiftUI.
struct VectorColor: Hashable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let black = VectorColor(red: 0, green: 0, blue: 0)

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: Color) {
        let resolved = color.resolve(in: EnvironmentValues())
        self.init(red: Double(resolved.red), green: Double(resolved.green),
                  blue: Double(resolved.blue), alpha: Double(resolved.opacity))
    }
}

/// One anchor point on a path, with the handles that shape the curves on either side.
/// A nil handle means the curve leaves or arrives straight, so two nil handles make a
/// straight line between points.
struct VectorNode: Hashable, Codable, Sendable {
    var point: CGPoint
    /// The handle shaping the curve arriving from the previous point.
    var handleIn: CGPoint? = nil
    /// The handle shaping the curve leaving for the next point.
    var handleOut: CGPoint? = nil

    /// Moved by `offset`, handles and all.
    func offset(by offset: CGSize) -> VectorNode {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offset.width, y: p.y + offset.height) }
        return VectorNode(point: move(point), handleIn: handleIn.map(move), handleOut: handleOut.map(move))
    }

    /// Whether it has handles on both sides pointing in opposite directions, so the curve
    /// runs smoothly through it.
    var isSmooth: Bool {
        guard let a = handleIn, let b = handleOut else { return false }
        let u = CGVector(dx: point.x - a.x, dy: point.y - a.y)
        let v = CGVector(dx: b.x - point.x, dy: b.y - point.y)
        let lu = hypot(u.dx, u.dy), lv = hypot(v.dx, v.dy)
        guard lu > 0.001, lv > 0.001 else { return false }
        return abs(u.dx * v.dy - u.dy * v.dx) / (lu * lv) < 0.02 && u.dx * v.dx + u.dy * v.dy > 0
    }
}

/// A run of points joined by straight lines and curves, open or closed into a loop.
struct VectorSubpath: Hashable, Codable, Sendable {
    var nodes: [VectorNode]
    var isClosed = false

    /// The segment from node `i` to the next one, wrapping round when closed.
    var segmentCount: Int { isClosed ? nodes.count : max(nodes.count - 1, 0) }
}

/// One shape in a vector graphic, such as a single `<path>` from an SVG file: its outline,
/// which may have holes, and how it's filled and stroked.
struct VectorShape: Hashable, Codable, Sendable {
    var subpaths: [VectorSubpath]
    var fill: VectorColor? = .black
    var stroke: VectorColor? = nil
    var strokeWidth: CGFloat = 1
    /// Holes by the even-odd rule rather than nonzero winding.
    var evenOdd = false
    /// How stroke ends and corners look, as SVG's stroke-linecap and stroke-linejoin say.
    var lineCap: LineCap = .butt
    var lineJoin: LineJoin = .miter

    enum LineCap: String, Codable, Sendable {
        case butt, round, square
        var cgLineCap: CGLineCap {
            switch self { case .butt: .butt; case .round: .round; case .square: .square }
        }
    }

    enum LineJoin: String, Codable, Sendable {
        case miter, round, bevel
        var cgLineJoin: CGLineJoin {
            switch self { case .miter: .miter; case .round: .round; case .bevel: .bevel }
        }
    }

    /// The outline as a path, in the graphic's own points.
    var path: Path { path(scale: CGSize(width: 1, height: 1)) }

    /// The outline stretched by `scale`.
    func path(scale: CGSize) -> Path {
        func s(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale.width, y: p.y * scale.height) }
        var path = Path()
        for subpath in subpaths where !subpath.nodes.isEmpty {
            let nodes = subpath.nodes
            path.move(to: s(nodes[0].point))
            for i in 0..<subpath.segmentCount {
                let from = nodes[i], to = nodes[(i + 1) % nodes.count]
                if from.handleOut == nil && to.handleIn == nil {
                    path.addLine(to: s(to.point))
                } else {
                    path.addCurve(to: s(to.point), control1: s(from.handleOut ?? from.point), control2: s(to.handleIn ?? to.point))
                }
            }
            if subpath.isClosed { path.closeSubpath() }
        }
        return path
    }
}

/// Which point, in which subpath, of which shape.
struct VectorNodeRef: Hashable, Sendable {
    var shape: Int
    var subpath: Int
    var node: Int
}

/// The drawing inside a vector layer, such as an imported SVG file. Its points are in its
/// own space, `size` across; the layer stretches that to fill its frame.
struct VectorGraphic: Hashable, Codable, Sendable {
    var shapes: [VectorShape]
    var size: CGSize

    /// The box around every shape's outline, curves included, in the graphic's points.
    var outlineBounds: CGRect? {
        var box: CGRect?
        for shape in shapes {
            let bounds = shape.path.boundingRect
            guard !bounds.isNull, !bounds.isInfinite else { continue }
            box = box.map { $0.union(bounds) } ?? bounds
        }
        return box
    }

    /// The node at `ref`, if it exists.
    subscript(ref: VectorNodeRef) -> VectorNode? {
        get {
            guard shapes.indices.contains(ref.shape),
                  shapes[ref.shape].subpaths.indices.contains(ref.subpath),
                  shapes[ref.shape].subpaths[ref.subpath].nodes.indices.contains(ref.node) else { return nil }
            return shapes[ref.shape].subpaths[ref.subpath].nodes[ref.node]
        }
        set {
            guard let newValue, self[ref] != nil else { return }
            shapes[ref.shape].subpaths[ref.subpath].nodes[ref.node] = newValue
        }
    }

    /// Every node, with where it is.
    var allNodes: [(ref: VectorNodeRef, node: VectorNode)] {
        var result: [(VectorNodeRef, VectorNode)] = []
        for (s, shape) in shapes.enumerated() {
            for (p, subpath) in shape.subpaths.enumerated() {
                for (n, node) in subpath.nodes.enumerated() {
                    result.append((VectorNodeRef(shape: s, subpath: p, node: n), node))
                }
            }
        }
        return result
    }

    /// With the nodes at `refs` taken out. A subpath left with fewer than two points goes,
    /// and so does a shape left with no subpaths.
    func removingNodes(_ refs: Set<VectorNodeRef>) -> VectorGraphic {
        var result = self
        for s in result.shapes.indices.reversed() {
            for p in result.shapes[s].subpaths.indices.reversed() {
                var subpath = result.shapes[s].subpaths[p]
                subpath.nodes = subpath.nodes.enumerated()
                    .filter { !refs.contains(VectorNodeRef(shape: s, subpath: p, node: $0.offset)) }
                    .map(\.element)
                if subpath.nodes.count < 2 {
                    result.shapes[s].subpaths.remove(at: p)
                } else {
                    if subpath.nodes.count == 2 { subpath.isClosed = false }
                    result.shapes[s].subpaths[p] = subpath
                }
            }
            if result.shapes[s].subpaths.isEmpty { result.shapes.remove(at: s) }
        }
        return result
    }

    /// Turns a corner point into a smooth one, with handles along the line between its
    /// neighbours, or a smooth or curved point into a sharp corner with no handles.
    func togglingSmooth(_ ref: VectorNodeRef) -> VectorGraphic {
        guard var node = self[ref] else { return self }
        var result = self
        if node.handleIn != nil || node.handleOut != nil {
            node.handleIn = nil
            node.handleOut = nil
        } else {
            let subpath = shapes[ref.shape].subpaths[ref.subpath]
            let count = subpath.nodes.count
            let hasPrevious = subpath.isClosed || ref.node > 0
            let hasNext = subpath.isClosed || ref.node < count - 1
            let previous = hasPrevious ? subpath.nodes[(ref.node - 1 + count) % count].point : node.point
            let next = hasNext ? subpath.nodes[(ref.node + 1) % count].point : node.point
            var direction = CGVector(dx: next.x - previous.x, dy: next.y - previous.y)
            let length = hypot(direction.dx, direction.dy)
            guard length > 0 else { return self }
            direction = CGVector(dx: direction.dx / length, dy: direction.dy / length)
            // A third of the way to each neighbour, the usual length for a smooth curve.
            let inLength = hypot(node.point.x - previous.x, node.point.y - previous.y) / 3
            let outLength = hypot(next.x - node.point.x, next.y - node.point.y) / 3
            node.handleIn = CGPoint(x: node.point.x - direction.dx * inLength, y: node.point.y - direction.dy * inLength)
            node.handleOut = CGPoint(x: node.point.x + direction.dx * outLength, y: node.point.y + direction.dy * outLength)
        }
        result[ref] = node
        return result
    }

    /// The point on the outline nearest `target`, within `tolerance`: which segment it's
    /// on and how far along, from 0 to 1.
    func nearestSegmentPoint(to target: CGPoint, tolerance: CGFloat) -> (shape: Int, subpath: Int, segment: Int, t: CGFloat)? {
        var best: (Int, Int, Int, CGFloat, CGFloat)?
        for (s, shape) in shapes.enumerated() {
            for (p, subpath) in shape.subpaths.enumerated() {
                for i in 0..<subpath.segmentCount {
                    let curve = Self.segment(subpath, i)
                    // Sampled, then refined around the closest sample.
                    var bestT: CGFloat = 0
                    var bestDistance = CGFloat.infinity
                    let steps = 64
                    for k in 0...steps {
                        let t = CGFloat(k) / CGFloat(steps)
                        let d = Self.distance(Self.point(on: curve, at: t), target)
                        if d < bestDistance { bestDistance = d; bestT = t }
                    }
                    var step = 1 / CGFloat(steps)
                    for _ in 0..<12 {
                        step /= 2
                        for t in [bestT - step, bestT + step] where (0...1).contains(t) {
                            let d = Self.distance(Self.point(on: curve, at: t), target)
                            if d < bestDistance { bestDistance = d; bestT = t }
                        }
                    }
                    if bestDistance <= tolerance, bestDistance < (best?.4 ?? .infinity) {
                        best = (s, p, i, bestT, bestDistance)
                    }
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2, $0.3) }
    }

    /// With a new point added on a segment `t` of the way along, splitting its curve in two
    /// without changing the outline's shape. Returns the new point's place too.
    func insertingNode(shape s: Int, subpath p: Int, segment i: Int, t: CGFloat) -> (VectorGraphic, VectorNodeRef)? {
        guard shapes.indices.contains(s), shapes[s].subpaths.indices.contains(p) else { return nil }
        var subpath = shapes[s].subpaths[p]
        guard i < subpath.segmentCount else { return nil }
        let count = subpath.nodes.count
        let j = (i + 1) % count
        var from = subpath.nodes[i], to = subpath.nodes[j]
        let new: VectorNode
        if from.handleOut == nil && to.handleIn == nil {
            new = VectorNode(point: Self.lerp(from.point, to.point, t))
        } else {
            // De Casteljau: the curve split at t gives the handles either side of the new point.
            let p0 = from.point, p1 = from.handleOut ?? from.point, p2 = to.handleIn ?? to.point, p3 = to.point
            let a = Self.lerp(p0, p1, t), b = Self.lerp(p1, p2, t), c = Self.lerp(p2, p3, t)
            let d = Self.lerp(a, b, t), e = Self.lerp(b, c, t)
            let mid = Self.lerp(d, e, t)
            from.handleOut = a
            to.handleIn = c
            new = VectorNode(point: mid, handleIn: d, handleOut: e)
        }
        subpath.nodes[i] = from
        subpath.nodes[j] = to
        subpath.nodes.insert(new, at: i + 1)
        var result = self
        result.shapes[s].subpaths[p] = subpath
        return (result, VectorNodeRef(shape: s, subpath: p, node: i + 1))
    }

    /// The four points of segment `i`'s cubic curve. A straight segment's handles sit on its ends.
    static func segment(_ subpath: VectorSubpath, _ i: Int) -> [CGPoint] {
        let from = subpath.nodes[i], to = subpath.nodes[(i + 1) % subpath.nodes.count]
        return [from.point, from.handleOut ?? from.point, to.handleIn ?? to.point, to.point]
    }

    static func point(on c: [CGPoint], at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, d = 3 * u * t * t, e = t * t * t
        return CGPoint(x: a * c[0].x + b * c[1].x + d * c[2].x + e * c[3].x,
                       y: a * c[0].y + b * c[1].y + d * c[2].y + e * c[3].y)
    }

    static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// Every point and handle moved by `offset`.
    func offset(by offset: CGSize) -> VectorGraphic {
        var result = self
        for s in result.shapes.indices {
            for p in result.shapes[s].subpaths.indices {
                result.shapes[s].subpaths[p].nodes = result.shapes[s].subpaths[p].nodes.map { $0.offset(by: offset) }
            }
        }
        return result
    }
}

extension Layer {
    /// How much a vector layer's frame stretches its graphic, across and down.
    var vectorScale: CGSize {
        guard let size = vector?.size, size.width > 0, size.height > 0 else { return CGSize(width: 1, height: 1) }
        return CGSize(width: frame.width / size.width, height: frame.height / size.height)
    }

    /// Fits a vector layer's frame snugly around its outline again after its points have
    /// moved, keeping everything where it appears, turned and flipped or not. Points move
    /// so the outline starts at the graphic's corner.
    mutating func fitFrameToVector() {
        guard var graphic = vector, let bounds = graphic.outlineBounds else { return }
        let scale = vectorScale
        // At least a point across, so a straight line still has a box to click.
        var box = bounds
        if box.width < 1 { box = box.insetBy(dx: (box.width - 1) / 2, dy: 0) }
        if box.height < 1 { box = box.insetBy(dx: 0, dy: (box.height - 1) / 2) }
        guard box.origin != .zero || box.size != graphic.size else { return }

        // The middle's move in the frame's own points, then mirrored and turned the way
        // the frame is drawn, to find where the middle ends up on the artboard.
        var shift = CGPoint(x: (box.midX - graphic.size.width / 2) * scale.width,
                            y: (box.midY - graphic.size.height / 2) * scale.height)
        if flipX { shift.x = -shift.x }
        if flipY { shift.y = -shift.y }
        shift = shift.rotated(by: rotation, around: .zero)
        let middle = CGPoint(x: frame.midX + shift.x, y: frame.midY + shift.y)
        let size = CGSize(width: box.width * scale.width, height: box.height * scale.height)

        graphic = graphic.offset(by: CGSize(width: -box.minX, height: -box.minY))
        graphic.size = box.size
        vector = graphic
        frame = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
    }
}

/// A vector layer's shapes, stretched to fill its frame.
struct VectorLayerView: View {
    let graphic: VectorGraphic
    let size: CGSize
    /// Paints every filled shape in place of its own color, laid across the whole layer.
    var gradient: AnyShapeStyle? = nil

    var body: some View {
        let scale = CGSize(width: graphic.size.width > 0 ? size.width / graphic.size.width : 1,
                           height: graphic.size.height > 0 ? size.height / graphic.size.height : 1)
        // Strokes thicken with the shape, as they would scaling the SVG.
        let strokeScale = (scale.width * scale.height).squareRoot()
        ZStack(alignment: .topLeading) {
            ForEach(graphic.shapes.indices, id: \.self) { i in
                let shape = graphic.shapes[i]
                let path = shape.path(scale: scale)
                if let fill = shape.fill {
                    if let gradient {
                        path.fill(gradient, style: FillStyle(eoFill: shape.evenOdd))
                    } else {
                        path.fill(fill.color, style: FillStyle(eoFill: shape.evenOdd))
                    }
                }
                if let stroke = shape.stroke, shape.strokeWidth > 0 {
                    path.stroke(stroke.color, style: StrokeStyle(lineWidth: shape.strokeWidth * strokeScale,
                                                                 lineCap: shape.lineCap.cgLineCap,
                                                                 lineJoin: shape.lineJoin.cgLineJoin))
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
