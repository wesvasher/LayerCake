import SwiftUI

/// Layers drawn straight into a graphics context, all into one picture, the same way
/// `LayerArtwork` draws each as its own view. One picture is far cheaper for the canvas
/// to keep and move around than thousands of views, so artboards nobody is working on
/// are drawn this way; see `FlatArtboardView`.
@MainActor
enum LayerDrawing {
    /// Draws `layers` bottom first, each in its own box on the artboard.
    static func draw(_ layers: [Layer], images: [UUID: ImageAsset], library: ComponentLibrary = .empty,
                     depth: Int = 0, in context: GraphicsContext) {
        for layer in layers { draw(layer, images: images, library: library, depth: depth, in: context) }
    }

    /// Draws one layer: moved to its place, mirrored inside its box, then turned around
    /// its middle, as the canvas places a layer's view.
    static func draw(_ layer: Layer, images: [UUID: ImageAsset], library: ComponentLibrary = .empty,
                     depth: Int = 0, in context: GraphicsContext) {
        guard layer.opacity > 0 else { return }
        let frame = layer.frame
        var context = context
        context.translateBy(x: frame.midX, y: frame.midY)
        if layer.rotation != 0 { context.rotate(by: .degrees(layer.rotation)) }
        if layer.flipX || layer.flipY { context.scaleBy(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1) }
        context.translateBy(x: -frame.width / 2, y: -frame.height / 2)
        let box = CGRect(origin: .zero, size: frame.size)

        // Fills and strokes that overlap fade as one, as a view with opacity would.
        if layer.opacity < 1, layer.kind == .vector || layer.kind == .image || layer.kind == .instance {
            context.opacity *= layer.opacity
            context.drawLayer { inner in
                drawContent(of: layer, in: box, images: images, library: library, depth: depth, context: inner)
            }
        } else {
            context.opacity *= layer.opacity
            drawContent(of: layer, in: box, images: images, library: library, depth: depth, context: context)
        }
    }

    private static func drawContent(of layer: Layer, in box: CGRect, images: [UUID: ImageAsset],
                                    library: ComponentLibrary, depth: Int, context: GraphicsContext) {
        var context = context
        switch layer.kind {
        case .instance:
            drawInstance(layer, in: box, images: images, library: library, depth: depth, context: context)
        case .rectangle:
            context.fill(layer.cornerShape.path(in: box), with: .color(layer.fill))
        case .line:
            context.fill(Path(box), with: .color(layer.fill))
        case .ellipse:
            context.fill(Path(ellipseIn: box), with: .color(layer.fill))
        case .arrow:
            context.fill(ArrowShape().path(in: box), with: .color(layer.fill))
        case .vector:
            guard let graphic = layer.vector else { return }
            let scale = CGSize(width: graphic.size.width > 0 ? box.width / graphic.size.width : 1,
                               height: graphic.size.height > 0 ? box.height / graphic.size.height : 1)
            let strokeScale = (scale.width * scale.height).squareRoot()
            for shape in graphic.shapes {
                let path = shape.path(scale: scale)
                if let fill = shape.fill {
                    context.fill(path, with: .color(fill.color), style: FillStyle(eoFill: shape.evenOdd))
                }
                if let stroke = shape.stroke, shape.strokeWidth > 0 {
                    context.stroke(path, with: .color(stroke.color),
                                   style: StrokeStyle(lineWidth: shape.strokeWidth * strokeScale,
                                                      lineCap: shape.lineCap.cgLineCap,
                                                      lineJoin: shape.lineJoin.cgLineJoin))
                }
            }
        case .image:
            context.clip(to: layer.cornerShape.path(in: box))
            if let id = layer.imageID, let asset = images[id], let image = ImageCache.shared.image(id, asset: asset) {
                context.draw(Image(decorative: image, scale: 1).interpolation(.high), in: box)
            } else {
                context.fill(Path(box), with: .color(Color.secondary.opacity(0.2)))
            }
        case .text:
            guard let style = layer.text else { return }
            let layout = TextLayout.cached(style: style, width: style.sizing == .autoWidth ? nil : box.width)
            context.fill(layout.path, with: .color(layer.fill))
        }
    }
}

extension LayerDrawing {
    /// An instance: its component's background and layers, stretched to its box and cut
    /// off at its edges, as the component's frame cuts them off. A missing component shows
    /// as a grey box with a dashed edge.
    static func drawInstance(_ layer: Layer, in box: CGRect, images: [UUID: ImageAsset], library: ComponentLibrary,
                             depth: Int, context: GraphicsContext) {
        var context = context
        guard depth < ComponentLibrary.maxDepth, let contents = library.contents(of: layer) else {
            context.fill(Path(box), with: .color(Color.secondary.opacity(0.15)))
            context.stroke(Path(box), with: .color(Color.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            return
        }
        context.clip(to: Path(box))
        context.fill(Path(box), with: .color(contents.background))
        draw(contents.visibleLayers, images: images, library: library, depth: depth + 1, in: context)
    }
}

/// An instance drawn as one picture, for the canvas's live layers.
struct InstanceArtwork: View {
    let layer: Layer
    let images: [UUID: ImageAsset]
    @Environment(\.componentLibrary) private var library

    var body: some View {
        Canvas { context, size in
            LayerDrawing.drawInstance(layer, in: CGRect(origin: .zero, size: size), images: images,
                                      library: library, depth: 0, context: context)
        }
    }
}

extension EnvironmentValues {
    /// The document's components, which instances draw from.
    @Entry var componentLibrary = ComponentLibrary.empty
}

/// An artboard's background and showing layers as one picture, with no clicks of their
/// own. Redrawn only when the artboard itself changes, not when the canvas pans or zooms.
/// A frame is cut off at its edges; the canvas's loose shapes cover the box around them,
/// placed where they are.
struct FlatArtboardView: View, Equatable {
    let artboard: Artboard
    let images: [UUID: ImageAsset]
    /// The components its instances draw from.
    var library: ComponentLibrary = .empty
    /// Whether it has instances, which change when their components do.
    private let hasInstances: Bool

    init(artboard: Artboard, images: [UUID: ImageAsset], library: ComponentLibrary = .empty) {
        self.artboard = artboard
        self.images = images
        self.library = library
        hasInstances = artboard.layers.contains { $0.kind == .instance }
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        // A layer showing a new picture changes the layer too, so pictures needn't be compared.
        a.artboard == b.artboard && a.images.count == b.images.count
            && (!a.hasInstances || a.library == b.library)
    }

    /// What the picture covers, in the artboard's points.
    private var box: CGRect {
        artboard.isCanvas ? (artboard.contentBounds ?? .zero) : CGRect(origin: .zero, size: artboard.size)
    }

    var body: some View {
        let box = box
        Canvas { context, _ in
            if !artboard.isCanvas {
                context.fill(Path(box), with: .color(artboard.background))
            }
            context.translateBy(x: -box.minX, y: -box.minY)
            LayerDrawing.draw(artboard.visibleLayers, images: images, library: library, in: context)
        }
        .frame(width: max(box.width, 1), height: max(box.height, 1))
        .offset(x: box.minX, y: box.minY)
    }
}
