import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// What importing a Figma file made: a canvas per Figma page, the images they use, and
/// a note of what LayerCake couldn't bring across exactly.
struct FigmaImportResult {
    var pages: [Page]
    var images: [UUID: ImageAsset]
    var report: FigmaImportReport
}

/// What an import changed or left out, for the summary shown after importing.
struct FigmaImportReport: Equatable {
    /// How many times each thing LayerCake can't do yet came up, such as "Strokes on shapes".
    var unsupported: [String: Int] = [:]
    /// Font families the file uses that aren't installed; their text uses the system font.
    var missingFonts: Set<String> = []
    var layerCount = 0
    var artboardCount = 0

    mutating func note(_ what: String, _ count: Int = 1) {
        unsupported[what, default: 0] += count
    }

    /// The summary's lines, most common first.
    var lines: [String] {
        unsupported.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
    }
}

/// Turns a decoded Figma file into LayerCake pages. Pages become canvases, top-level
/// frames become artboards, frames inside them and Figma groups become groups,
/// components are copied in place of each instance, and shapes, vectors, text and images
/// become layers. What has no LayerCake equivalent yet is left out and counted.
struct FigmaImporter {
    private typealias Fields = [String: KiwiValue]

    private struct Node {
        let id: String
        let fields: Fields
        var type: String { fields["type"]?.string ?? "" }
        /// What overrides call this node: its override key, or its own ID.
        var key: String { FigmaImporter.guid(fields["overrideKey"]) ?? id }
    }

    private let file: FigmaFile
    private var nodes: [String: Node] = [:]
    private var children: [String: [Node]] = [:]
    private var blobs: [Data] = []
    private var imageIDs: [String: UUID] = [:]
    private var images: [UUID: ImageAsset] = [:]
    private var report = FigmaImportReport()
    private let installedFamilies = Set(NSFontManager.shared.availableFontFamilies)

    /// Figma's own families for Apple's system font, drawn with the system font here.
    static let systemFamilies: Set<String> = [
        "SF Pro", "SF Pro Text", "SF Pro Display", "SF Pro Rounded", "SF Compact", "SF Compact Text",
        "SF Compact Display", "SF Compact Rounded", ".SF NS", "System",
    ]

    /// Imports every page of the Figma file at `url` but Figma's internal one.
    static func importFile(at url: URL) throws -> FigmaImportResult {
        var importer = FigmaImporter(file: try FigmaFile(contentsOf: url))
        return importer.run()
    }

    init(file: FigmaFile) {
        self.file = file
        for value in file.document["nodeChanges"]?.array ?? [] {
            guard let fields = value.object, let id = Self.guid(fields["guid"]) else { continue }
            let node = Node(id: id, fields: fields)
            nodes[id] = node
            if let parent = Self.guid(fields["parentIndex"]?["guid"]) {
                children[parent, default: []].append(node)
            }
        }
        // Siblings are ordered by a position string, bottom first.
        for (parent, list) in children {
            children[parent] = list.sorted {
                ($0.fields["parentIndex"]?["position"]?.string ?? "") < ($1.fields["parentIndex"]?["position"]?.string ?? "")
            }
        }
        blobs = (file.document["blobs"]?.array ?? []).map { $0["bytes"]?.bytes ?? Data() }
    }

    mutating func run() -> FigmaImportResult {
        var pages: [Page] = []
        let documents = nodes.values.filter { $0.type == "DOCUMENT" }
        for document in documents {
            for page in children[document.id] ?? [] where page.type == "CANVAS" {
                guard page.fields["internalOnly"]?.bool != true else { continue }
                pages.append(importPage(page))
            }
        }
        return FigmaImportResult(pages: pages, images: images, report: report)
    }

    // MARK: - Pages and artboards

    private mutating func importPage(_ page: Node) -> Page {
        var frames: [Artboard] = []
        var canvas = Artboard(name: Artboard.canvasName, size: CGSize(width: 1, height: 1),
                              background: .clear, layers: [], isCanvas: true)
        for child in children[page.id] ?? [] {
            if Self.isArtboard(child) {
                frames.append(importArtboard(child))
            } else {
                var scope = OverrideScope()
                emit(child.fields, id: child.id, key: child.key, parent: .identity, group: nil,
                     opacity: 1, into: &canvas, scope: &scope, prefix: [], depth: 0)
            }
        }
        report.artboardCount += frames.count
        var background: Color.Resolved?
        if let color = page.fields["backgroundColor"], page.fields["backgroundEnabled"]?.bool != false {
            background = Self.color(color).resolve(in: EnvironmentValues())
        }
        return Page(name: page.fields["name"]?.string ?? "Page",
                    artboards: frames + (canvas.layers.isEmpty ? [] : [canvas]),
                    background: background)
    }

    /// Frames, components and instances at the top of a page become artboards; Figma
    /// groups and everything else sit loose on the canvas.
    private static func isArtboard(_ node: Node) -> Bool {
        switch node.type {
        case "FRAME": node.fields["resizeToFit"]?.bool != true
        case "SYMBOL", "INSTANCE", "SECTION": true
        default: false
        }
    }

    private mutating func importArtboard(_ node: Node) -> Artboard {
        let f = node.fields
        let size = Self.size(f)
        let t = Self.transform(f["transform"])
        if abs(t.b) > 0.001 || abs(t.c) > 0.001 { report.note("Turned frames (shown upright)") }
        var board = Artboard(name: f["name"]?.string ?? "Frame", origin: CGPoint(x: t.tx, y: t.ty),
                             size: CGSize(width: max(size.width, 1), height: max(size.height, 1)),
                             background: .clear, layers: [])
        // A solid fill is the artboard's color; an image fill becomes a picture at the bottom.
        let paints = Self.visiblePaints(f["fillPaints"])
        if let top = paints.last {
            if top["type"]?.string == "IMAGE" {
                if var layer = imageLayer(top, name: board.name, frame: CGRect(origin: .zero, size: board.size)) {
                    layer.cornerRadii = Self.cornerRadii(f)
                    board.layers.append(layer)
                }
            } else {
                board.background = paintColor(top) ?? .clear
            }
            if paints.count > 1 { report.note("Layers with several fills (topmost kept)") }
        }
        noteEffects(f)
        if f["visible"]?.bool == false { report.note("Hidden frames (shown)") }
        var scope = OverrideScope()
        let kids: [Node]
        if node.type == "INSTANCE" {
            scope.add(f, prefix: [])
            scope.properties = componentProperties(of: f)
            kids = symbolChildren(of: f, scope: scope, prefix: [])
        } else {
            kids = children[node.id] ?? []
        }
        let opacity = f["opacity"]?.double ?? 1
        for child in kids {
            let childFields = scope.resolve(child.fields, path: [child.key])
            emit(childFields, id: child.id, key: child.key, parent: .identity, group: nil,
                 opacity: opacity, into: &board, scope: &scope, prefix: [], depth: 0)
        }
        return board
    }

    // MARK: - Layers

    /// Adds `f`, already resolved against overrides, and anything inside it to `board`.
    /// `parent` takes the node's parent's points to the artboard's; `opacity` is what its
    /// groups' opacity multiplies it by.
    private mutating func emit(_ f: Fields, id: String, key: String, parent: CGAffineTransform,
                               group: LayerGroup.ID?, opacity: Double, into board: inout Artboard,
                               scope: inout OverrideScope, prefix: [String], depth: Int) {
        guard depth < 64 else { return }
        let type = f["type"]?.string ?? ""
        let toBoard = Self.transform(f["transform"]).concatenating(parent)
        let size = Self.size(f)
        let name = f["name"]?.string ?? type.capitalized
        let isHidden = f["visible"]?.bool == false
        let isLocked = f["locked"]?.bool == true
        let layerOpacity = (f["opacity"]?.double ?? 1) * opacity

        if f["mask"]?.bool == true { report.note("Masks (hidden)") }
        if let blend = f["blendMode"]?.string, !["NORMAL", "PASS_THROUGH"].contains(blend) {
            report.note("Blend modes")
        }

        switch type {
        case "FRAME", "GROUP", "SYMBOL", "INSTANCE", "SECTION":
            let groupRecord = LayerGroup(name: name, parentID: group, isHidden: isHidden, isLocked: isLocked)
            let start = board.layers.count
            board.groups.append(groupRecord)
            // The frame's own fill, as a rectangle or picture at the bottom of the group.
            if let background = backgroundLayer(f, name: name, transform: toBoard, size: size, opacity: layerOpacity) {
                var layer = background
                layer.groupID = groupRecord.id
                board.layers.append(layer)
            }
            noteStrokes(f, type: type)
            noteEffects(f)
            var innerScope = scope
            var innerPrefix = prefix
            let kids: [Node]
            if type == "INSTANCE" {
                innerPrefix = prefix + [key]
                innerScope.add(f, prefix: innerPrefix)
                innerScope.properties = componentProperties(of: f)
                kids = symbolChildren(of: f, scope: innerScope, prefix: innerPrefix)
            } else {
                kids = children[id] ?? []
            }
            let clips = type != "GROUP" && f["resizeToFit"]?.bool != true && f["frameMaskDisabled"]?.bool != true
            if clips && !kids.isEmpty { report.note("Frames that clip their contents (not clipped)") }
            for child in kids {
                let childFields = innerScope.resolve(child.fields, path: innerPrefix + [child.key])
                emit(childFields, id: child.id, key: child.key, parent: toBoard, group: groupRecord.id,
                     opacity: layerOpacity, into: &board, scope: &innerScope, prefix: innerPrefix, depth: depth + 1)
            }
            // An empty group would only clutter the Layers panel.
            let hasMembers = board.layers[start...].contains { $0.groupID == groupRecord.id }
                || board.groups.contains { $0.parentID == groupRecord.id }
            if !hasMembers {
                board.groups.removeAll { $0.id == groupRecord.id }
            }

        case "ROUNDED_RECTANGLE", "RECTANGLE":
            if let layer = backgroundLayer(f, name: name, transform: toBoard, size: size, opacity: layerOpacity,
                                           keepEmpty: true) {
                add(layer, f, group: group, hidden: isHidden, locked: isLocked, to: &board)
            }
            noteStrokes(f, type: type)
            noteEffects(f)

        case "ELLIPSE":
            let arc = f["arcData"]
            let isFullCircle = arc == nil || (abs((arc?["endingAngle"]?.double ?? 0) - (arc?["startingAngle"]?.double ?? 0)) >= 6.28
                                              && (arc?["innerRadius"]?.double ?? 0) == 0)
            if isFullCircle {
                var layer = shapeLayer(.ellipse, f, name: name, transform: toBoard, size: size, opacity: layerOpacity)
                layer.fill = topFill(f) ?? .clear
                add(layer, f, group: group, hidden: isHidden, locked: isLocked, to: &board)
                noteStrokes(f, type: type)
            } else if let layer = vectorLayer(f, name: name, transform: toBoard, size: size, opacity: layerOpacity) {
                add(layer, f, group: group, hidden: isHidden, locked: isLocked, to: &board)
            }
            noteEffects(f)

        case "LINE":
            // A line is a thin rectangle as long as the line and as thick as its stroke.
            let weight = max(f["strokeWeight"]?.double ?? 1, 0.5)
            let stroke = Self.visiblePaints(f["strokePaints"]).last.flatMap { paintColor($0) }
            var layer = shapeLayer(.line, f, name: name, transform: toBoard, size: CGSize(width: size.width, height: weight),
                                   opacity: layerOpacity, offsetY: -weight / 2)
            layer.fill = stroke ?? .black
            add(layer, f, group: group, hidden: isHidden, locked: isLocked, to: &board)
            noteEffects(f)

        case "VECTOR", "STAR", "REGULAR_POLYGON", "BOOLEAN_OPERATION", "BRUSH", "POLYGON":
            if let layer = vectorLayer(f, name: name, transform: toBoard, size: size, opacity: layerOpacity) {
                add(layer, f, group: group, hidden: isHidden, locked: isLocked, to: &board)
            }
            noteEffects(f)

        case "TEXT":
            add(textLayer(f, name: name, transform: toBoard, size: size, opacity: layerOpacity),
                f, group: group, hidden: isHidden, locked: isLocked, to: &board)
            noteEffects(f)

        default:
            report.note("Other Figma layers (\(type.lowercased()))")
        }
    }

    /// Adds a layer, hiding it when Figma hides it or uses it as a mask.
    private mutating func add(_ layer: Layer, _ f: Fields, group: LayerGroup.ID?, hidden: Bool, locked: Bool,
                              to board: inout Artboard) {
        var layer = layer
        layer.groupID = group
        layer.isHidden = hidden || f["mask"]?.bool == true
        layer.isLocked = locked
        board.layers.append(layer)
        report.layerCount += 1
    }

    /// A rectangle, or a picture for an image fill, filling the node's box: a frame's
    /// background or a rectangle layer. Nil for a frame without a visible fill, unless
    /// `keepEmpty`, which gives a clear rectangle.
    private mutating func backgroundLayer(_ f: Fields, name: String, transform: CGAffineTransform, size: CGSize,
                                          opacity: Double, keepEmpty: Bool = false) -> Layer? {
        let paints = Self.visiblePaints(f["fillPaints"])
        if paints.count > 1 { report.note("Layers with several fills (topmost kept)") }
        var layer = shapeLayer(.rectangle, f, name: name, transform: transform, size: size, opacity: opacity)
        layer.cornerRadii = Self.cornerRadii(f)
        layer.separateCorners = f["rectangleCornerRadiiIndependent"]?.bool == true
        if let smoothing = f["cornerSmoothing"]?.double, smoothing > 0 {
            layer.smoothCorners = true
            layer.cornerSmoothing = smoothing
        }
        if let top = paints.last, top["type"]?.string == "IMAGE",
           let image = imageLayer(top, name: name, frame: layer.frame) {
            var picture = image
            picture.rotation = layer.rotation
            picture.flipX = layer.flipX
            picture.flipY = layer.flipY
            picture.opacity = layer.opacity
            picture.cornerRadii = layer.cornerRadii
            picture.separateCorners = layer.separateCorners
            picture.smoothCorners = layer.smoothCorners
            picture.cornerSmoothing = layer.cornerSmoothing
            return picture
        }
        guard let color = paints.last.flatMap({ paintColor($0) }) else {
            return keepEmpty ? { var clear = layer; clear.fill = .clear; return clear }() : nil
        }
        layer.fill = color
        return layer
    }

    /// A layer of `kind` placed, turned and mirrored as the node is. `offsetY` moves it
    /// along its own up-down axis, before turning.
    private func shapeLayer(_ kind: Layer.Kind, _ f: Fields, name: String, transform: CGAffineTransform, size: CGSize,
                            opacity: Double, offsetY: CGFloat = 0) -> Layer {
        let placed = Self.place(transform, size: size, offsetY: offsetY)
        return Layer(name: name, kind: kind, frame: placed.frame, fill: kind.defaultFill,
                     rotation: placed.rotation, flipX: placed.flipX, flipY: placed.flipY,
                     opacity: min(max(opacity, 0), 1))
    }

    /// A vector layer from Figma's computed outlines: its fill shapes, and its strokes as
    /// filled outlines, so strokes look exactly as in Figma whatever their alignment.
    private mutating func vectorLayer(_ f: Fields, name: String, transform: CGAffineTransform, size: CGSize,
                                      opacity: Double) -> Layer? {
        var shapes: [VectorShape] = []
        let fill = Self.visiblePaints(f["fillPaints"]).last.flatMap { paintColor($0) }.map(VectorColor.init)
        let stroke = Self.visiblePaints(f["strokePaints"]).last.flatMap { paintColor($0) }.map(VectorColor.init)
        if let fill {
            for geometry in f["fillGeometry"]?.array ?? [] {
                let subpaths = path(geometry)
                guard !subpaths.isEmpty else { continue }
                shapes.append(VectorShape(subpaths: subpaths, fill: fill, evenOdd: geometry["windingRule"]?.string == "ODD"))
            }
        }
        if let stroke, (f["strokeWeight"]?.double ?? 1) > 0 {
            for geometry in f["strokeGeometry"]?.array ?? [] {
                let subpaths = path(geometry)
                guard !subpaths.isEmpty else { continue }
                shapes.append(VectorShape(subpaths: subpaths, fill: stroke, evenOdd: geometry["windingRule"]?.string == "ODD"))
            }
        }
        guard !shapes.isEmpty else { return nil }
        if Self.hasGradient(f["fillPaints"]) || Self.hasGradient(f["strokePaints"]) {
            report.note("Gradients (first color kept)")
        }
        // A straight line has no height; give the box a point so it can be drawn and picked.
        let box = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        var layer = shapeLayer(.vector, f, name: name, transform: transform, size: size, opacity: opacity)
        layer.frame.size = box
        layer.fill = Layer.Kind.vector.defaultFill
        layer.vector = VectorGraphic(shapes: shapes, size: box)
        return layer
    }

    private mutating func textLayer(_ f: Fields, name: String, transform: CGAffineTransform, size: CGSize,
                                    opacity: Double) -> Layer {
        var style = TextStyle()
        let fontName = f["fontName"]
        let family = fontName?["family"]?.string ?? ""
        let styleName = (fontName?["style"]?.string ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        if Self.systemFamilies.contains(family) || family.isEmpty {
            style.fontFamily = nil
        } else {
            style.fontFamily = family
            if !installedFamilies.contains(family) { report.missingFonts.insert(family) }
        }
        style.weight = Self.weight(styleName)
        style.italic = styleName.contains("italic") || styleName.contains("oblique")
        let fontSize = f["fontSize"]?.double ?? 12
        style.fontSize = fontSize
        if let spacing = f["letterSpacing"], let value = spacing["value"]?.double {
            style.letterSpacing = spacing["units"]?.string == "PERCENT" ? value / 100 * fontSize : value
        }
        if let lineHeight = f["lineHeight"], let value = lineHeight["value"]?.double {
            let measured = f["derivedTextData"]?["baselines"]?.array.first?["lineHeight"]?.double
            switch lineHeight["units"]?.string {
            case "PIXELS": style.lineHeight = value
            case "RAW": style.lineHeight = value * fontSize
            default:
                // 100% is the font's own spacing.
                style.lineHeight = abs(value - 100) < 0.5 ? nil : (measured ?? value / 100 * fontSize * 1.2)
            }
        }
        switch f["textAlignHorizontal"]?.string {
        case "CENTER": style.alignment = .center
        case "RIGHT": style.alignment = .right
        case "JUSTIFIED": report.note("Justified text (left aligned)")
        default: break
        }
        switch f["textAutoResize"]?.string {
        case "WIDTH_AND_HEIGHT": style.sizing = .autoWidth
        case "HEIGHT": style.sizing = .autoHeight
        default: style.sizing = .fixed
        }
        var string = f["textData"]?["characters"]?.string ?? ""
        switch f["textCase"]?.string {
        case "UPPER": string = string.uppercased()
        case "LOWER": string = string.lowercased()
        case "TITLE": string = string.capitalized
        case "SMALL_CAPS", "SMALL_CAPS_FORCED": report.note("Small caps")
        default: break
        }
        style.string = string
        if let alignV = f["textAlignVertical"]?.string, alignV != "TOP" { report.note("Text centered or bottom aligned (top aligned)") }
        if let decoration = f["textDecoration"]?.string, decoration != "NONE" { report.note("Underlined or struck-through text") }
        if (f["paragraphSpacing"]?.double ?? 0) > 0 { report.note("Paragraph spacing") }
        let styleIDs = Set((f["textData"]?["characterStyleIDs"]?.array ?? []).compactMap(\.int))
        if styleIDs.count > 1 { report.note("Text with mixed styles (first style kept)") }
        if (f["textData"]?["lines"]?.array ?? []).contains(where: { ($0["lineType"]?.string ?? "PLAIN") != "PLAIN" }) {
            report.note("Bulleted or numbered lists")
        }
        if !Self.visiblePaints(f["strokePaints"]).isEmpty, (f["strokeWeight"]?.double ?? 0) > 0 {
            report.note("Strokes on text")
        }
        if Self.hasGradient(f["fillPaints"]) { report.note("Gradients (first color kept)") }
        var layer = shapeLayer(.text, f, name: name, transform: transform, size: size, opacity: opacity)
        layer.fill = Self.visiblePaints(f["fillPaints"]).last.flatMap { paintColor($0) } ?? .black
        layer.text = style
        return layer
    }

    // MARK: - Components

    /// The children of the component an instance shows, swapped or not.
    private func symbolChildren(of f: Fields, scope: OverrideScope, prefix: [String]) -> [Node] {
        let symbolID = Self.guid(f["overriddenSymbolID"]) ?? Self.guid(f["symbolData"]?["symbolID"])
        guard let symbolID else { return [] }
        return children[symbolID] ?? []
    }

    /// The values of an instance's component properties, by property ID: the component's
    /// defaults, then what the instance sets.
    private func componentProperties(of f: Fields) -> [String: KiwiValue] {
        var values: [String: KiwiValue] = [:]
        let symbolID = Self.guid(f["overriddenSymbolID"]) ?? Self.guid(f["symbolData"]?["symbolID"])
        if let symbol = symbolID.flatMap({ nodes[$0] }) {
            // A variant's properties are defined on its component set, the symbol's parent.
            var defs = symbol.fields["componentPropDefs"]?.array ?? []
            if let parent = Self.guid(symbol.fields["parentIndex"]?["guid"]).flatMap({ nodes[$0] }) {
                defs += parent.fields["componentPropDefs"]?.array ?? []
            }
            for def in defs {
                guard let id = Self.guid(def["id"]) else { continue }
                if let value = def["varValue"]?["value"] ?? def["initialValue"] { values[id] = value }
            }
        }
        for assignment in f["componentPropAssignments"]?.array ?? [] {
            guard let id = Self.guid(assignment["defID"]) else { continue }
            if let value = assignment["value"] ?? assignment["varValue"]?["value"] { values[id] = value }
        }
        return values
    }

    // MARK: - Paints

    private static func visiblePaints(_ value: KiwiValue?) -> [KiwiValue] {
        (value?.array ?? []).filter { $0["visible"]?.bool != false && ($0["opacity"]?.double ?? 1) > 0 }
    }

    private static func hasGradient(_ value: KiwiValue?) -> Bool {
        visiblePaints(value).contains { ($0["type"]?.string ?? "").hasPrefix("GRADIENT") }
    }

    /// A paint's color with its own opacity folded in: a solid color, or a gradient's first stop.
    private func paintColor(_ paint: KiwiValue) -> Color? {
        let opacity = paint["opacity"]?.double ?? 1
        switch paint["type"]?.string {
        case "SOLID":
            return Self.color(paint["color"], opacity: opacity)
        case let type? where type.hasPrefix("GRADIENT"):
            guard let stop = paint["stops"]?.array.first else { return nil }
            return Self.color(stop["color"], opacity: opacity)
        default:
            return nil
        }
    }

    private func topFill(_ f: Fields) -> Color? {
        Self.visiblePaints(f["fillPaints"]).last.flatMap { paintColor($0) }
    }

    private static func color(_ value: KiwiValue?, opacity: Double = 1) -> Color {
        Color(.sRGB, red: value?["r"]?.double ?? 0, green: value?["g"]?.double ?? 0, blue: value?["b"]?.double ?? 0,
              opacity: (value?["a"]?.double ?? 1) * opacity)
    }

    /// A picture layer for an image paint, filling `frame`, or nil when the file lacks the image.
    private mutating func imageLayer(_ paint: KiwiValue, name: String, frame: CGRect) -> Layer? {
        guard let hash = Self.hashString(paint["image"]?["hash"]) else { return nil }
        let id: UUID
        if let known = imageIDs[hash] {
            id = known
        } else {
            guard let data = file.images[hash], let read = ImageImport.read(data: data, name: name) else {
                report.note("Missing images")
                return nil
            }
            id = UUID()
            imageIDs[hash] = id
            images[id] = read.asset
        }
        if paint["imageScaleMode"]?.string != "STRETCH", let asset = images[id] {
            let imageAspect = asset.pixelSize.width / max(asset.pixelSize.height, 1)
            let boxAspect = frame.width / max(frame.height, 1)
            if abs(imageAspect / boxAspect - 1) > 0.02 { report.note("Cropped or fitted images (stretched)") }
        }
        return Layer(name: name, kind: .image, frame: frame, fill: .clear, imageID: id,
                     opacity: min(max(paint["opacity"]?.double ?? 1, 0), 1))
    }

    private static func hashString(_ value: KiwiValue?) -> String? {
        if let bytes = value?.bytes { return bytes.map { String(format: "%02x", $0) }.joined() }
        return value?.string
    }

    // MARK: - Things to report

    private mutating func noteStrokes(_ f: Fields, type: String) {
        guard !Self.visiblePaints(f["strokePaints"]).isEmpty, (f["strokeWeight"]?.double ?? 0) > 0 else { return }
        report.note("Strokes on shapes and frames")
        if f["dashPattern"] != nil, !(f["dashPattern"]?.array.isEmpty ?? true) { report.note("Dashed strokes") }
    }

    private mutating func noteEffects(_ f: Fields) {
        for effect in f["effects"]?.array ?? [] where effect["visible"]?.bool != false {
            switch effect["type"]?.string {
            case "DROP_SHADOW": report.note("Drop shadows")
            case "INNER_SHADOW": report.note("Inner shadows")
            case "FOREGROUND_BLUR": report.note("Layer blurs")
            case "BACKGROUND_BLUR": report.note("Background blurs")
            default: report.note("Other effects")
            }
        }
    }

    // MARK: - Geometry

    /// Figma's 2×3 transform, which takes a node's own points to its parent's.
    private static func transform(_ value: KiwiValue?) -> CGAffineTransform {
        guard let value else { return .identity }
        return CGAffineTransform(a: value["m00"]?.double ?? 1, b: value["m10"]?.double ?? 0,
                                 c: value["m01"]?.double ?? 0, d: value["m11"]?.double ?? 1,
                                 tx: value["m02"]?.double ?? 0, ty: value["m12"]?.double ?? 0)
    }

    private static func size(_ f: Fields) -> CGSize {
        CGSize(width: f["size"]?["x"]?.double ?? 0, height: f["size"]?["y"]?.double ?? 0)
    }

    /// A box of `size` placed by `transform` as LayerCake places layers: an upright frame,
    /// mirrored left to right when the transform mirrors, then turned around its middle.
    static func place(_ t: CGAffineTransform, size: CGSize, offsetY: CGFloat = 0)
        -> (frame: CGRect, rotation: CGFloat, flipX: Bool, flipY: Bool) {
        let mirrored = t.a * t.d - t.b * t.c < 0
        let angle = mirrored ? atan2(-t.b, -t.a) : atan2(t.b, t.a)
        var degrees = angle * 180 / .pi
        if abs(degrees) < 0.001 { degrees = 0 }
        if degrees > 180 { degrees -= 360 }
        if degrees <= -180 { degrees += 360 }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2 + offsetY).applying(t)
        let frame = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2,
                           width: size.width, height: size.height)
        return (frame, degrees, mirrored, false)
    }

    private static func cornerRadii(_ f: [String: KiwiValue]) -> CornerRadii {
        if f["rectangleCornerRadiiIndependent"]?.bool == true {
            return CornerRadii(topLeft: f["rectangleTopLeftCornerRadius"]?.double ?? 0,
                               topRight: f["rectangleTopRightCornerRadius"]?.double ?? 0,
                               bottomRight: f["rectangleBottomRightCornerRadius"]?.double ?? 0,
                               bottomLeft: f["rectangleBottomLeftCornerRadius"]?.double ?? 0)
        }
        return CornerRadii(all: f["cornerRadius"]?.double ?? 0)
    }

    /// The outline in a geometry blob: commands, each followed by its float32 numbers.
    private func path(_ geometry: KiwiValue) -> [VectorSubpath] {
        guard let index = geometry["commandsBlob"]?.int, blobs.indices.contains(index) else { return [] }
        return Self.subpaths(fromCommands: blobs[index])
    }

    /// Reads Figma path commands: 0 close, 1 move, 2 line, 3 quadratic and 4 cubic curve.
    static func subpaths(fromCommands data: Data) -> [VectorSubpath] {
        let bytes = [UInt8](data)
        var i = 0
        func number() -> CGFloat? {
            guard i + 4 <= bytes.count else { return nil }
            let bits = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
            i += 4
            return CGFloat(Float(bitPattern: bits))
        }
        func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }
        var result: [VectorSubpath] = []
        var current: [VectorNode] = []
        func finish(closed: Bool) {
            guard !current.isEmpty else { return }
            var nodes = current
            if closed, nodes.count > 1, let first = nodes.first, let last = nodes.last,
               hypot(first.point.x - last.point.x, first.point.y - last.point.y) < 0.001 {
                // The last point is the first one again: fold its curve into the first.
                nodes[0].handleIn = last.handleIn
                nodes.removeLast()
            }
            result.append(VectorSubpath(nodes: nodes, isClosed: closed))
            current = []
        }
        while i < bytes.count {
            let command = bytes[i]
            i += 1
            switch command {
            case 0:
                finish(closed: true)
            case 1:
                finish(closed: false)
                guard let p = point() else { return result }
                current = [VectorNode(point: p)]
            case 2:
                guard let p = point() else { return result }
                if current.isEmpty { current = [VectorNode(point: p)] } else { current.append(VectorNode(point: p)) }
            case 3:
                guard let c = point(), let p = point(), let from = current.last?.point else { return result }
                // A quadratic curve as the cubic curve that draws it.
                current[current.count - 1].handleOut = CGPoint(x: from.x + 2 / 3 * (c.x - from.x), y: from.y + 2 / 3 * (c.y - from.y))
                current.append(VectorNode(point: p, handleIn: CGPoint(x: p.x + 2 / 3 * (c.x - p.x), y: p.y + 2 / 3 * (c.y - p.y))))
            case 4:
                guard let c1 = point(), let c2 = point(), let p = point(), !current.isEmpty else { return result }
                current[current.count - 1].handleOut = c1
                current.append(VectorNode(point: p, handleIn: c2))
            default:
                return result
            }
        }
        finish(closed: false)
        return result
    }

    // MARK: - Fonts

    /// The weight a Figma style name such as "Semi Bold Italic" names.
    static func weight(_ style: String) -> TextStyle.Weight {
        let s = style.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        if s.contains("extralight") || s.contains("ultralight") || s.contains("hairline") { return .ultraLight }
        if s.contains("thin") { return .thin }
        if s.contains("light") { return .light }
        if s.contains("semibold") || s.contains("demibold") { return .semibold }
        if s.contains("extrabold") || s.contains("ultrabold") || s.contains("heavy") { return .heavy }
        if s.contains("black") { return .black }
        if s.contains("bold") { return .bold }
        if s.contains("medium") { return .medium }
        return .regular
    }

    // MARK: - IDs

    /// "session:local", Figma's ID for a node.
    static func guid(_ value: KiwiValue?) -> String? {
        guard let value, let session = value["sessionID"]?.int, let local = value["localID"]?.int else { return nil }
        return "\(session):\(local)"
    }
}

/// Changes an instance makes to its component's contents, by the path of override keys
/// that leads to each one. Outer instances' changes win over inner ones'.
struct OverrideScope {
    private(set) var fields: [String: [String: KiwiValue]] = [:]
    /// The component properties of the instance being expanded, by property ID. Layers in
    /// the component can take their visibility, text or swapped component from them.
    var properties: [String: KiwiValue] = [:]

    /// Takes in an instance's overrides and Figma's laid-out results for it, under `prefix`.
    mutating func add(_ instance: [String: KiwiValue], prefix: [String]) {
        let lists = [instance["symbolData"]?["symbolOverrides"]?.array ?? [], instance["derivedSymbolData"]?.array ?? []]
        for list in lists {
            for entry in list {
                guard var changes = entry.object else { continue }
                let path = (changes["guidPath"]?["guids"]?.array ?? []).compactMap { FigmaImporter.guid($0) }
                guard !path.isEmpty else { continue }
                changes["guidPath"] = nil
                let key = (prefix + path).joined(separator: "/")
                // What's already there came from an outer instance, which wins.
                fields[key] = (fields[key] ?? [:]).merging(changes) { existing, _ in existing }
            }
        }
    }

    /// A node's fields with any changes for it applied.
    func resolve(_ base: [String: KiwiValue], path: [String]) -> [String: KiwiValue] {
        var resolved = base
        for ref in base["componentPropRefs"]?.array ?? [] {
            guard let id = FigmaImporter.guid(ref["defID"]), let value = properties[id] else { continue }
            switch ref["componentPropNodeField"]?.string {
            case "VISIBLE":
                if let visible = value["boolValue"]?.bool { resolved["visible"] = .bool(visible) }
            case "TEXT_DATA":
                let characters = value["textValue"]?["characters"]?.string ?? value["textValue"]?.string
                    ?? value["textDataValue"]?["characters"]?.string
                if let characters {
                    var text = resolved["textData"]?.object ?? [:]
                    text["characters"] = .string(characters)
                    resolved["textData"] = .object(text)
                }
            case "OVERRIDDEN_SYMBOL_ID":
                if let symbol = value["guidValue"] ?? value["symbolIdValue"]?["guid"] { resolved["overriddenSymbolID"] = symbol }
            default:
                break
            }
        }
        guard let changes = fields[path.joined(separator: "/")] else { return resolved }
        var merged = resolved.merging(changes) { _, new in new }
        // Property values are changed one by one, keeping the ones not mentioned.
        if let base = resolved["componentPropAssignments"]?.array, let new = changes["componentPropAssignments"]?.array {
            let changedIDs = Set(new.compactMap { FigmaImporter.guid($0["defID"]) })
            let kept = base.filter { FigmaImporter.guid($0["defID"]).map { !changedIDs.contains($0) } ?? true }
            merged["componentPropAssignments"] = .array(kept + new)
        }
        return merged
    }
}

/// The alert shown after importing a Figma file.
struct FigmaImportSummary: Equatable {
    let report: FigmaImportReport
    let pageCount: Int

    var title: String {
        "Imported \(pageCount) \(pageCount == 1 ? "canvas" : "canvases") from Figma"
    }

    var message: String {
        var parts = ["\(report.artboardCount) artboards and \(report.layerCount) layers."]
        if !report.unsupported.isEmpty {
            parts.append("Not imported exactly, as LayerCake can't do these yet:\n" + report.lines.joined(separator: "\n"))
        }
        if !report.missingFonts.isEmpty {
            parts.append("Fonts that aren't installed, shown in the system font until they are:\n"
                         + report.missingFonts.sorted().joined(separator: ", "))
        }
        return parts.joined(separator: "\n\n")
    }
}

extension UTType {
    /// A Figma file saved with File → Save local copy.
    static let figmaDocument = UTType(filenameExtension: "fig", conformingTo: .data) ?? .data
}
