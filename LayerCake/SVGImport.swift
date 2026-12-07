import Foundation
import UniformTypeIdentifiers

/// An SVG file read in and ready to place: its drawing, the size it takes up, and the
/// file's name.
struct ImportedVector: Sendable {
    var graphic: VectorGraphic
    var pointSize: CGSize { graphic.size }
    var name: String
}

/// Reads SVG files into editable vector shapes: paths, rectangles, circles, ellipses,
/// lines, polylines and polygons, in groups with transforms, styled by attributes, inline
/// styles or simple CSS class rules. Gradient fills become their average color. Text,
/// embedded images, clipping and masks are left out.
enum SVGImport {
    static func isSVGFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .svg)
    }

    static func read(url: URL) -> ImportedVector? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return read(data: data, name: url.deletingPathExtension().lastPathComponent)
    }

    /// Reads SVG text, or nil when it isn't SVG or draws nothing.
    static func read(data: Data, name: String) -> ImportedVector? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        guard parser.parse() || !reader.shapes.isEmpty, reader.sawSVG else { return nil }
        // Resolve gradient fills now that every gradient has been read.
        let shapes = reader.shapes.compactMap { pending -> VectorShape? in
            var shape = pending.shape
            shape.fill = reader.resolve(pending.fill, opacity: pending.fillOpacity)
            shape.stroke = reader.resolve(pending.stroke, opacity: pending.strokeOpacity)
            return shape.fill == nil && shape.stroke == nil ? nil : shape
        }
        var graphic = VectorGraphic(shapes: shapes, size: .zero)
        guard var bounds = graphic.outlineBounds else { return nil }
        if bounds.width < 1 { bounds = bounds.insetBy(dx: (bounds.width - 1) / 2, dy: 0) }
        if bounds.height < 1 { bounds = bounds.insetBy(dx: 0, dy: (bounds.height - 1) / 2) }
        graphic = graphic.offset(by: CGSize(width: -bounds.minX, height: -bounds.minY))
        graphic.size = bounds.size
        return ImportedVector(graphic: graphic, name: name)
    }

    // MARK: - Reading the XML

    /// A shape read before gradients are known: its paint is kept as written.
    struct PendingShape {
        var shape: VectorShape
        var fill: Paint
        var stroke: Paint
        var fillOpacity: Double
        var strokeOpacity: Double
    }

    enum Paint: Equatable {
        case none
        case color(VectorColor)
        case reference(String)
    }

    /// The styles one element passes down to the elements inside it.
    struct Style {
        var fill: Paint = .color(.black)
        var stroke: Paint = .none
        var strokeWidth: CGFloat = 1
        var evenOdd = false
        var fillOpacity: Double = 1
        var strokeOpacity: Double = 1
        /// Group opacities multiplied together.
        var opacity: Double = 1
        var lineCap: VectorShape.LineCap = .butt
        var lineJoin: VectorShape.LineJoin = .miter
        var transform = CGAffineTransform.identity
        var hidden = false
    }

    final class Reader: NSObject, XMLParserDelegate {
        var shapes: [PendingShape] = []
        var sawSVG = false
        private var styles = [Style()]
        /// Elements whose contents aren't drawn, such as `<defs>`, counted while inside them.
        private var skipDepth = 0
        private var cssRules: [String: [String: String]] = [:]
        private var styleText: String?
        private var gradients: [String: [VectorColor]] = [:]
        private var gradientLinks: [String: String] = [:]
        private var currentGradient: String?

        private static let skipped: Set<String> = ["defs", "clipPath", "mask", "symbol", "pattern", "marker",
                                                    "title", "desc", "metadata", "text", "image", "filter", "foreignObject"]

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            // Gradients may sit inside <defs>, so they're read even while skipping.
            if element == "linearGradient" || element == "radialGradient" {
                currentGradient = attributes["id"]
                if let id = attributes["id"], let link = (attributes["href"] ?? attributes["xlink:href"]), link.hasPrefix("#") {
                    gradientLinks[id] = String(link.dropFirst())
                }
                return
            }
            if element == "stop", let id = currentGradient {
                let props = properties(of: attributes)
                if var color = props["stop-color"].flatMap(SVGImport.color(from:)) {
                    color.alpha *= props["stop-opacity"].flatMap(Double.init) ?? 1
                    gradients[id, default: []].append(color)
                }
                return
            }
            if element == "style" { styleText = "" ; return }
            if skipDepth > 0 || Self.skipped.contains(element) {
                skipDepth += 1
                return
            }
            if element == "svg" { sawSVG = true }

            var style = styles.last ?? Style()
            let props = properties(of: attributes)
            apply(props, to: &style)
            if let transform = attributes["transform"] {
                style.transform = SVGImport.transform(from: transform).concatenating(style.transform)
            }
            if element == "svg" {
                style.transform = SVGImport.viewBoxTransform(attributes).concatenating(style.transform)
            }
            styles.append(style)

            guard !style.hidden, let subpaths = SVGImport.subpaths(element: element, attributes: attributes),
                  !subpaths.isEmpty else { return }
            let t = style.transform
            let transformed = subpaths.map { subpath in
                VectorSubpath(nodes: subpath.nodes.map { node in
                    VectorNode(point: node.point.applying(t),
                               handleIn: node.handleIn?.applying(t),
                               handleOut: node.handleOut?.applying(t))
                }, isClosed: subpath.isClosed)
            }
            let shape = VectorShape(
                subpaths: transformed,
                strokeWidth: style.strokeWidth * sqrt(abs(t.a * t.d - t.b * t.c)),
                evenOdd: style.evenOdd,
                lineCap: style.lineCap,
                lineJoin: style.lineJoin
            )
            shapes.append(PendingShape(
                shape: shape,
                // A single line has nothing inside to fill.
                fill: element == "line" ? .none : style.fill,
                stroke: style.stroke,
                fillOpacity: style.fillOpacity * style.opacity,
                strokeOpacity: style.strokeOpacity * style.opacity
            ))
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            if element == "linearGradient" || element == "radialGradient" { currentGradient = nil; return }
            if element == "stop" { return }
            if element == "style" {
                if let text = styleText { parseCSS(text) }
                styleText = nil
                return
            }
            if skipDepth > 0 { skipDepth -= 1; return }
            if styles.count > 1 { styles.removeLast() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            styleText? += string
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            styleText? += String(decoding: data, as: UTF8.self)
        }

        /// An element's style properties: CSS class rules, then attributes, then its inline style.
        private func properties(of attributes: [String: String]) -> [String: String] {
            var props: [String: String] = [:]
            for name in (attributes["class"] ?? "").split(separator: " ") {
                props.merge(cssRules[String(name)] ?? [:]) { $1 }
            }
            for key in ["fill", "stroke", "stroke-width", "fill-rule", "fill-opacity", "stroke-opacity", "opacity",
                        "stroke-linecap", "stroke-linejoin", "display", "visibility", "stop-color", "stop-opacity"] {
                if let value = attributes[key] { props[key] = value }
            }
            props.merge(SVGImport.declarations(attributes["style"] ?? "")) { $1 }
            return props
        }

        private func apply(_ props: [String: String], to style: inout Style) {
            if let fill = props["fill"] { style.fill = SVGImport.paint(from: fill) ?? style.fill }
            if let stroke = props["stroke"] { style.stroke = SVGImport.paint(from: stroke) ?? style.stroke }
            if let width = props["stroke-width"].flatMap(SVGImport.length) { style.strokeWidth = width }
            if let rule = props["fill-rule"] { style.evenOdd = rule.trimmingCharacters(in: .whitespaces) == "evenodd" }
            if let value = props["fill-opacity"].flatMap(SVGImport.number) { style.fillOpacity = value }
            if let value = props["stroke-opacity"].flatMap(SVGImport.number) { style.strokeOpacity = value }
            if let value = props["opacity"].flatMap(SVGImport.number) { style.opacity *= value }
            if let cap = props["stroke-linecap"].flatMap({ VectorShape.LineCap(rawValue: $0.trimmingCharacters(in: .whitespaces)) }) {
                style.lineCap = cap
            }
            if let join = props["stroke-linejoin"].flatMap({ VectorShape.LineJoin(rawValue: $0.trimmingCharacters(in: .whitespaces)) }) {
                style.lineJoin = join
            }
            if props["display"]?.trimmingCharacters(in: .whitespaces) == "none" { style.hidden = true }
            if props["visibility"]?.trimmingCharacters(in: .whitespaces) == "hidden" { style.hidden = true }
        }

        /// Reads class rules such as `.cls-1, .cls-2 { fill: #fff; }`. Other selectors are skipped.
        private func parseCSS(_ text: String) {
            var rest = Substring(text.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression))
            while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
                let selectors = rest[..<open].split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let body = SVGImport.declarations(String(rest[rest.index(after: open)..<close]))
                for selector in selectors where selector.hasPrefix(".") && !selector.contains(" ") {
                    cssRules[String(selector.dropFirst()), default: [:]].merge(body) { $1 }
                }
                rest = rest[rest.index(after: close)...]
            }
        }

        /// A paint as a color: a gradient becomes the average of its stops.
        func resolve(_ paint: Paint, opacity: Double) -> VectorColor? {
            var color: VectorColor
            switch paint {
            case .none: return nil
            case .color(let c): color = c
            case .reference(var id):
                var stops = gradients[id] ?? []
                var hops = 0
                while stops.isEmpty, let next = gradientLinks[id], hops < 8 {
                    id = next
                    stops = gradients[id] ?? []
                    hops += 1
                }
                guard !stops.isEmpty else { return VectorColor(red: 0.5, green: 0.5, blue: 0.5) }
                let n = Double(stops.count)
                color = VectorColor(red: stops.map(\.red).reduce(0, +) / n, green: stops.map(\.green).reduce(0, +) / n,
                                    blue: stops.map(\.blue).reduce(0, +) / n, alpha: stops.map(\.alpha).reduce(0, +) / n)
            }
            color.alpha *= min(max(opacity, 0), 1)
            return color
        }
    }

    // MARK: - Shapes

    /// The outline an element draws, in its own coordinates, or nil for an element that
    /// draws nothing itself.
    static func subpaths(element: String, attributes a: [String: String]) -> [VectorSubpath]? {
        func value(_ key: String) -> CGFloat { a[key].flatMap(length) ?? 0 }
        switch element {
        case "path":
            return PathData.parse(a["d"] ?? "")
        case "rect":
            let x = value("x"), y = value("y"), w = value("width"), h = value("height")
            guard w > 0, h > 0 else { return nil }
            var rx = a["rx"].flatMap(length), ry = a["ry"].flatMap(length)
            if rx == nil { rx = ry }
            if ry == nil { ry = rx }
            let cx = min(rx ?? 0, w / 2), cy = min(ry ?? 0, h / 2)
            if cx <= 0 || cy <= 0 {
                return [VectorSubpath(nodes: [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y),
                                              CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)].map { VectorNode(point: $0) },
                                      isClosed: true)]
            }
            return [roundedRect(CGRect(x: x, y: y, width: w, height: h), rx: cx, ry: cy)]
        case "circle":
            let r = value("r")
            guard r > 0 else { return nil }
            return [ellipse(center: CGPoint(x: value("cx"), y: value("cy")), rx: r, ry: r)]
        case "ellipse":
            let rx = value("rx"), ry = value("ry")
            guard rx > 0, ry > 0 else { return nil }
            return [ellipse(center: CGPoint(x: value("cx"), y: value("cy")), rx: rx, ry: ry)]
        case "line":
            return [VectorSubpath(nodes: [VectorNode(point: CGPoint(x: value("x1"), y: value("y1"))),
                                          VectorNode(point: CGPoint(x: value("x2"), y: value("y2")))])]
        case "polyline", "polygon":
            let numbers = PathData.numbers(in: a["points"] ?? "")
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            guard points.count >= 2 else { return nil }
            return [VectorSubpath(nodes: points.map { VectorNode(point: $0) }, isClosed: element == "polygon")]
        default:
            return nil
        }
    }

    /// How far along a quarter circle's tangent its Bézier handles reach, per unit of radius.
    static let kappa: CGFloat = 0.5522847498

    static func ellipse(center c: CGPoint, rx: CGFloat, ry: CGFloat) -> VectorSubpath {
        let kx = rx * kappa, ky = ry * kappa
        return VectorSubpath(nodes: [
            VectorNode(point: CGPoint(x: c.x + rx, y: c.y), handleIn: CGPoint(x: c.x + rx, y: c.y - ky), handleOut: CGPoint(x: c.x + rx, y: c.y + ky)),
            VectorNode(point: CGPoint(x: c.x, y: c.y + ry), handleIn: CGPoint(x: c.x + kx, y: c.y + ry), handleOut: CGPoint(x: c.x - kx, y: c.y + ry)),
            VectorNode(point: CGPoint(x: c.x - rx, y: c.y), handleIn: CGPoint(x: c.x - rx, y: c.y + ky), handleOut: CGPoint(x: c.x - rx, y: c.y - ky)),
            VectorNode(point: CGPoint(x: c.x, y: c.y - ry), handleIn: CGPoint(x: c.x - kx, y: c.y - ry), handleOut: CGPoint(x: c.x + kx, y: c.y - ry)),
        ], isClosed: true)
    }

    static func roundedRect(_ r: CGRect, rx: CGFloat, ry: CGFloat) -> VectorSubpath {
        let kx = rx * kappa, ky = ry * kappa
        return VectorSubpath(nodes: [
            VectorNode(point: CGPoint(x: r.minX + rx, y: r.minY), handleIn: CGPoint(x: r.minX + rx - kx, y: r.minY)),
            VectorNode(point: CGPoint(x: r.maxX - rx, y: r.minY), handleOut: CGPoint(x: r.maxX - rx + kx, y: r.minY)),
            VectorNode(point: CGPoint(x: r.maxX, y: r.minY + ry), handleIn: CGPoint(x: r.maxX, y: r.minY + ry - ky)),
            VectorNode(point: CGPoint(x: r.maxX, y: r.maxY - ry), handleOut: CGPoint(x: r.maxX, y: r.maxY - ry + ky)),
            VectorNode(point: CGPoint(x: r.maxX - rx, y: r.maxY), handleIn: CGPoint(x: r.maxX - rx + kx, y: r.maxY)),
            VectorNode(point: CGPoint(x: r.minX + rx, y: r.maxY), handleOut: CGPoint(x: r.minX + rx - kx, y: r.maxY)),
            VectorNode(point: CGPoint(x: r.minX, y: r.maxY - ry), handleIn: CGPoint(x: r.minX, y: r.maxY - ry + ky)),
            VectorNode(point: CGPoint(x: r.minX, y: r.minY + ry), handleOut: CGPoint(x: r.minX, y: r.minY + ry - ky)),
        ], isClosed: true)
    }

    // MARK: - Values

    /// `name: value; …` pairs, as in a style attribute.
    static func declarations(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for part in text.split(separator: ";") {
            let pair = part.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else { continue }
            result[pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] =
                pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("%") { return Double(trimmed.dropLast()).map { $0 / 100 } }
        return Double(trimmed)
    }

    /// A length in points, from a number with or without a unit.
    static func length(_ text: String) -> CGFloat? {
        var t = text.trimmingCharacters(in: .whitespaces).lowercased()
        var factor: CGFloat = 1
        for (unit, f) in [("px", 1.0), ("pt", 4.0 / 3), ("pc", 16), ("mm", 96 / 25.4), ("cm", 96 / 2.54), ("in", 96), ("em", 16)]
            where t.hasSuffix(unit) {
            t = String(t.dropLast(unit.count))
            factor = CGFloat(f)
            break
        }
        guard !t.hasSuffix("%"), let n = Double(t) else { return nil }
        return CGFloat(n) * factor
    }

    static func paint(from text: String) -> Paint? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t == "none" || t == "transparent" { return Paint.none }
        if t.hasPrefix("url(") {
            let inner = t.dropFirst(4).prefix { $0 != ")" }.trimmingCharacters(in: CharacterSet(charactersIn: "'\" #"))
            return .reference(inner)
        }
        return color(from: t).map(Paint.color)
    }

    static func color(from text: String) -> VectorColor? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("#") {
            let hex = Array(t.dropFirst())
            func pair(_ i: Int) -> Double? { Int(String(hex[i...i + 1]), radix: 16).map { Double($0) / 255 } }
            func single(_ i: Int) -> Double? { Int(String(repeating: hex[i], count: 2), radix: 16).map { Double($0) / 255 } }
            switch hex.count {
            case 3, 4:
                guard let r = single(0), let g = single(1), let b = single(2) else { return nil }
                return VectorColor(red: r, green: g, blue: b, alpha: hex.count == 4 ? single(3) ?? 1 : 1)
            case 6, 8:
                guard let r = pair(0), let g = pair(2), let b = pair(4) else { return nil }
                return VectorColor(red: r, green: g, blue: b, alpha: hex.count == 8 ? pair(6) ?? 1 : 1)
            default: return nil
            }
        }
        if t.hasPrefix("rgb") {
            guard let open = t.firstIndex(of: "("), let close = t.firstIndex(of: ")") else { return nil }
            let parts = t[t.index(after: open)..<close].split(whereSeparator: { ", /".contains($0) }).map(String.init)
            guard parts.count >= 3 else { return nil }
            func channel(_ s: String) -> Double? {
                s.hasSuffix("%") ? Double(s.dropLast()).map { $0 / 100 } : Double(s).map { $0 / 255 }
            }
            guard let r = channel(parts[0]), let g = channel(parts[1]), let b = channel(parts[2]) else { return nil }
            let a = parts.count > 3 ? number(parts[3]) ?? 1 : 1
            return VectorColor(red: r, green: g, blue: b, alpha: a)
        }
        if t == "currentcolor" { return .black }
        return namedColors[t].map { VectorColor(red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255,
                                                 blue: Double($0 & 0xFF) / 255) }
    }

    static let namedColors: [String: Int] = [
        "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF,
        "yellow": 0xFFFF00, "cyan": 0x00FFFF, "aqua": 0x00FFFF, "magenta": 0xFF00FF, "fuchsia": 0xFF00FF,
        "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0, "maroon": 0x800000, "olive": 0x808000,
        "lime": 0x00FF00, "teal": 0x008080, "navy": 0x000080, "purple": 0x800080, "orange": 0xFFA500,
        "pink": 0xFFC0CB, "brown": 0xA52A2A, "gold": 0xFFD700, "indigo": 0x4B0082, "violet": 0xEE82EE,
        "darkgray": 0xA9A9A9, "darkgrey": 0xA9A9A9, "lightgray": 0xD3D3D3, "lightgrey": 0xD3D3D3,
        "dimgray": 0x696969, "dimgrey": 0x696969, "whitesmoke": 0xF5F5F5, "gainsboro": 0xDCDCDC,
        "crimson": 0xDC143C, "tomato": 0xFF6347, "coral": 0xFF7F50, "salmon": 0xFA8072, "khaki": 0xF0E68C,
        "beige": 0xF5F5DC, "tan": 0xD2B48C, "chocolate": 0xD2691E, "steelblue": 0x4682B4, "skyblue": 0x87CEEB,
        "royalblue": 0x4169E1, "dodgerblue": 0x1E90FF, "deepskyblue": 0x00BFFF, "darkblue": 0x00008B,
        "darkgreen": 0x006400, "forestgreen": 0x228B22, "seagreen": 0x2E8B57, "limegreen": 0x32CD32,
        "darkred": 0x8B0000, "firebrick": 0xB22222, "orangered": 0xFF4500, "darkorange": 0xFF8C00,
        "turquoise": 0x40E0D0, "slategray": 0x708090, "slategrey": 0x708090, "lavender": 0xE6E6FA,
    ]

    /// An SVG transform list such as `translate(10 20) rotate(45)`, as one transform.
    static func transform(from text: String) -> CGAffineTransform {
        var result = CGAffineTransform.identity
        let pattern = #"([a-zA-Z]+)\s*\(([^)]*)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1))
            let v = PathData.numbers(in: ns.substring(with: match.range(at: 2)))
            var t = CGAffineTransform.identity
            switch name {
            case "matrix" where v.count == 6:
                t = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            case "translate" where !v.isEmpty:
                t = CGAffineTransform(translationX: v[0], y: v.count > 1 ? v[1] : 0)
            case "scale" where !v.isEmpty:
                t = CGAffineTransform(scaleX: v[0], y: v.count > 1 ? v[1] : v[0])
            case "rotate" where !v.isEmpty:
                let angle = v[0] * .pi / 180
                if v.count == 3 {
                    t = CGAffineTransform(translationX: v[1], y: v[2]).rotated(by: angle).translatedBy(x: -v[1], y: -v[2])
                } else {
                    t = CGAffineTransform(rotationAngle: angle)
                }
            case "skewX" where !v.isEmpty:
                t = CGAffineTransform(a: 1, b: 0, c: tan(v[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY" where !v.isEmpty:
                t = CGAffineTransform(a: 1, b: tan(v[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default:
                continue
            }
            // Each transform in the list applies inside the ones before it.
            result = t.concatenating(result)
        }
        return result
    }

    /// The `<svg>` element's viewBox stretched into its width and height, centred and
    /// keeping proportions, as SVG does by default.
    static func viewBoxTransform(_ a: [String: String]) -> CGAffineTransform {
        let box = PathData.numbers(in: a["viewBox"] ?? "")
        guard box.count == 4, box[2] > 0, box[3] > 0 else { return .identity }
        let width = a["width"].flatMap(length) ?? box[2]
        let height = a["height"].flatMap(length) ?? box[3]
        let scale = min(width / box[2], height / box[3])
        let tx = (width - box[2] * scale) / 2 - box[0] * scale
        let ty = (height - box[3] * scale) / 2 - box[1] * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
    }
}

/// Reads an SVG path's `d` attribute into subpaths of points and handles.
enum PathData {
    /// The numbers in a list such as `10,20 -5.5.5e2`, where signs and second decimal
    /// points also start new numbers.
    static func numbers(in text: String) -> [CGFloat] {
        var scanner = Scanner(Array(text.utf8))
        var result: [CGFloat] = []
        while let n = scanner.number() { result.append(n) }
        return result
    }

    static func parse(_ d: String) -> [VectorSubpath] {
        var scanner = Scanner(Array(d.utf8))
        var subpaths: [VectorSubpath] = []
        var current = VectorSubpath(nodes: [])
        var point = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var lastQuad: CGPoint?
        var command: UInt8 = 0

        func finish() {
            if current.nodes.count >= 2 || (current.nodes.count == 1 && current.isClosed) { subpaths.append(current) }
            current = VectorSubpath(nodes: [])
        }
        func ensureStarted() {
            if current.nodes.isEmpty { current.nodes.append(VectorNode(point: point)) }
        }
        func lineTo(_ p: CGPoint) {
            ensureStarted()
            current.nodes.append(VectorNode(point: p))
            point = p
        }
        func curveTo(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) {
            ensureStarted()
            current.nodes[current.nodes.count - 1].handleOut = c1
            current.nodes.append(VectorNode(point: p, handleIn: c2))
            point = p
        }
        /// A quadratic curve, raised to the cubic with the same shape.
        func quadTo(_ q: CGPoint, _ end: CGPoint) {
            let c1 = CGPoint(x: point.x + 2 / 3 * (q.x - point.x), y: point.y + 2 / 3 * (q.y - point.y))
            let c2 = CGPoint(x: end.x + 2 / 3 * (q.x - end.x), y: end.y + 2 / 3 * (q.y - end.y))
            curveTo(c1, c2, end)
        }
        func finishAll() -> [VectorSubpath] {
            finish()
            return subpaths
        }

        while true {
            scanner.skipSeparators()
            if let c = scanner.command() {
                command = c
            } else if command == 0 || scanner.atEnd {
                break
            }
            // After a moveto, more pairs of numbers are linetos.
            let relative = command >= 97
            let upper = relative ? command - 32 : command
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                relative ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
            }
            switch upper {
            case UInt8(ascii: "M"):
                guard let x = scanner.number(), let y = scanner.number() else { return finishAll() }
                finish()
                point = p(x, y)
                start = point
                current.nodes.append(VectorNode(point: point))
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
                lastControl = nil; lastQuad = nil
            case UInt8(ascii: "L"):
                guard let x = scanner.number(), let y = scanner.number() else { return finishAll() }
                lineTo(p(x, y))
                lastControl = nil; lastQuad = nil
            case UInt8(ascii: "H"):
                guard let x = scanner.number() else { return finishAll() }
                lineTo(CGPoint(x: relative ? point.x + x : x, y: point.y))
                lastControl = nil; lastQuad = nil
            case UInt8(ascii: "V"):
                guard let y = scanner.number() else { return finishAll() }
                lineTo(CGPoint(x: point.x, y: relative ? point.y + y : y))
                lastControl = nil; lastQuad = nil
            case UInt8(ascii: "C"):
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(),
                      let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return finishAll() }
                let c1 = p(x1, y1), c2 = p(x2, y2), end = p(x, y)
                curveTo(c1, c2, end)
                lastControl = c2; lastQuad = nil
            case UInt8(ascii: "S"):
                guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(),
                      let y = scanner.number() else { return finishAll() }
                let c1 = lastControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                let c2 = p(x2, y2), end = p(x, y)
                curveTo(c1, c2, end)
                lastControl = c2; lastQuad = nil
            case UInt8(ascii: "Q"):
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(),
                      let y = scanner.number() else { return finishAll() }
                let q = p(x1, y1), end = p(x, y)
                quadTo(q, end)
                lastQuad = q; lastControl = nil
            case UInt8(ascii: "T"):
                guard let x = scanner.number(), let y = scanner.number() else { return finishAll() }
                let q = lastQuad.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                let end = p(x, y)
                quadTo(q, end)
                lastQuad = q; lastControl = nil
            case UInt8(ascii: "A"):
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return finishAll() }
                let end = p(x, y)
                for curve in arc(from: point, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep) {
                    curveTo(curve.0, curve.1, curve.2)
                }
                point = end
                lastControl = nil; lastQuad = nil
            case UInt8(ascii: "Z"):
                if !current.nodes.isEmpty {
                    current.isClosed = true
                    // A last point on top of the first is the same point: join them.
                    if current.nodes.count > 1, let last = current.nodes.last,
                       VectorGraphic.distance(last.point, current.nodes[0].point) < 0.001 {
                        current.nodes[0].handleIn = last.handleIn
                        current.nodes.removeLast()
                    }
                }
                finish()
                point = start
                lastControl = nil; lastQuad = nil
                // A command after Z without a moveto starts again from the subpath's start.
                command = 0
                scanner.skipSeparators()
                if let next = scanner.peekCommand(), next != UInt8(ascii: "M"), next != UInt8(ascii: "m") {
                    current.nodes.append(VectorNode(point: start))
                }
            default:
                return finishAll()
            }
        }
        return finishAll()
    }

    /// An elliptical arc as cubic curves, each (control 1, control 2, end), following the
    /// SVG spec's endpoint-to-centre conversion.
    static func arc(from p0: CGPoint, to p1: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat,
                    large: Bool, sweep: Bool) -> [(CGPoint, CGPoint, CGPoint)] {
        var rx = abs(rx), ry = abs(ry)
        guard rx > 0, ry > 0, p0 != p1 else { return [(p0, p1, p1)] }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = den == 0 ? 0 : sqrt(max(num / den, 0))
        if large == sweep { coef = -coef }
        let cxp = coef * rx * y1 / ry
        let cyp = -coef * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }

        let pieces = max(Int(ceil(abs(delta) / (.pi / 2))), 1)
        let step = delta / CGFloat(pieces)
        let k = 4 / 3 * tan(step / 4)
        func onEllipse(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi, y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi)
        }
        func derivative(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cosPhi - ry * cos(t) * sinPhi, y: -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi)
        }
        var result: [(CGPoint, CGPoint, CGPoint)] = []
        for i in 0..<pieces {
            let t1 = theta1 + CGFloat(i) * step, t2 = t1 + step
            let a = onEllipse(t1), b = onEllipse(t2)
            let da = derivative(t1), db = derivative(t2)
            let end = i == pieces - 1 ? p1 : b
            result.append((CGPoint(x: a.x + k * da.x, y: a.y + k * da.y), CGPoint(x: b.x - k * db.x, y: b.y - k * db.y), end))
        }
        return result
    }

    /// Steps through path data a character at a time.
    struct Scanner {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { index >= bytes.count }

        mutating func skipSeparators() {
            while index < bytes.count, [32, 9, 10, 13, 44].contains(bytes[index]) { index += 1 }
        }

        func peekCommand() -> UInt8? {
            guard index < bytes.count else { return nil }
            let b = bytes[index]
            return Self.isCommand(b) ? b : nil
        }

        mutating func command() -> UInt8? {
            guard let c = peekCommand() else { return nil }
            index += 1
            return c
        }

        static func isCommand(_ b: UInt8) -> Bool {
            "MmLlHhVvCcSsQqTtAaZz".utf8.contains(b)
        }

        /// An arc flag: a single 0 or 1, which needn't be followed by a separator.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < bytes.count else { return nil }
            let b = bytes[index]
            guard b == UInt8(ascii: "0") || b == UInt8(ascii: "1") else { return nil }
            index += 1
            return b == UInt8(ascii: "1")
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let begin = index
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            var digits = 0
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1; digits += 1 }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                index += 1
                while index < bytes.count, (48...57).contains(bytes[index]) { index += 1; digits += 1 }
            }
            guard digits > 0 else { index = begin; return nil }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                let save = index
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
                var expDigits = 0
                while index < bytes.count, (48...57).contains(bytes[index]) { index += 1; expDigits += 1 }
                if expDigits == 0 { index = save }
            }
            let text = String(decoding: bytes[begin..<index], as: UTF8.self)
            return Double(text).map { CGFloat($0) }
        }
    }
}

/// A file read in to place on the canvas: a bitmap image or an SVG drawing.
enum ImportedItem: Sendable {
    case image(ImportedImage)
    case vector(ImportedVector)

    var pointSize: CGSize {
        switch self {
        case .image(let image): image.pointSize
        case .vector(let vector): vector.pointSize
        }
    }

    /// Reads the files that can be placed, SVGs as vectors and other images as bitmaps,
    /// skipping the rest.
    static func read(_ urls: [URL]) -> [ImportedItem] {
        urls.compactMap { url in
            if SVGImport.isSVGFile(url) { return SVGImport.read(url: url).map(ImportedItem.vector) }
            if ImageImport.isImageFile(url) { return ImageImport.read(url: url).map(ImportedItem.image) }
            return nil
        }
    }

    /// The undo name for placing `items`.
    static func actionName(for items: [ImportedItem]) -> String {
        let vectors = items.count { if case .vector = $0 { true } else { false } }
        switch (vectors, items.count) {
        case (0, 1): return "Add Image"
        case (0, _): return "Add Images"
        case (1, 1): return "Add Vector"
        case (let v, let n) where v == n: return "Add Vectors"
        default: return "Add Files"
        }
    }
}
