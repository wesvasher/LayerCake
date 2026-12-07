import CoreGraphics
import SwiftUI

/// Layers drawn straight into a Core Graphics context, all into one picture, the same way
/// `LayerArtwork` draws each as its own view. One picture is far cheaper for the canvas
/// to keep and move around than thousands of views, so artboards nobody is working on
/// are drawn this way; see `FlatArtboardView`.
///
/// It works on any thread, so pictures of whole frames are drawn in the background; see
/// `ArtboardRasterCache`. The context's y axis must point down, as SwiftUI's does.
enum LayerDrawing {
    /// Draws `layers` bottom first, each in its own box on the artboard.
    nonisolated static func draw(_ layers: [Layer], images: [UUID: ImageAsset], library: ComponentLibrary = .empty,
                                 depth: Int = 0, alpha: CGFloat = 1, in context: CGContext) {
        for layer in layers { draw(layer, images: images, library: library, depth: depth, alpha: alpha, in: context) }
    }

    /// Draws one layer: moved to its place, mirrored inside its box, then turned around
    /// its middle, as the canvas places a layer's view. `alpha` is the opacity of what it's in.
    nonisolated static func draw(_ layer: Layer, images: [UUID: ImageAsset], library: ComponentLibrary = .empty,
                                 depth: Int = 0, alpha: CGFloat = 1, in context: CGContext) {
        guard layer.opacity > 0 else { return }
        let frame = layer.frame
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: frame.midX, y: frame.midY)
        if layer.rotation != 0 { context.rotate(by: layer.rotation * .pi / 180) }
        if layer.flipX || layer.flipY { context.scaleBy(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1) }
        context.translateBy(x: -frame.width / 2, y: -frame.height / 2)
        let box = CGRect(origin: .zero, size: frame.size)

        // Fills and strokes that overlap fade as one, as a view with opacity would.
        if layer.opacity < 1, layer.kind == .vector || layer.kind == .image || layer.kind == .instance {
            context.setAlpha(alpha * layer.opacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setAlpha(1)
            drawContent(of: layer, in: box, images: images, library: library, depth: depth, alpha: 1, context: context)
            context.endTransparencyLayer()
        } else {
            drawContent(of: layer, in: box, images: images, library: library, depth: depth,
                        alpha: alpha * layer.opacity, context: context)
        }
    }

    nonisolated private static func fill(_ path: Path, _ color: Color, alpha: CGFloat, eoFill: Bool = false,
                                         in context: CGContext) {
        context.setAlpha(alpha)
        context.setFillColor(color.resolve(in: EnvironmentValues()).cgColor)
        context.addPath(path.cgPath)
        context.fillPath(using: eoFill ? .evenOdd : .winding)
    }

    /// Fills a shape's outline with its gradient, or else its fill color.
    nonisolated private static func paint(_ path: Path, of layer: Layer, in box: CGRect, alpha: CGFloat,
                                          context: CGContext) {
        if let gradient = layer.activeGradient {
            gradient.fill(path.cgPath, in: box, alpha: alpha, context: context)
        } else {
            fill(path, layer.fill, alpha: alpha, in: context)
        }
    }

    nonisolated private static func drawContent(of layer: Layer, in box: CGRect, images: [UUID: ImageAsset],
                                                library: ComponentLibrary, depth: Int, alpha: CGFloat, context: CGContext) {
        switch layer.kind {
        case .instance:
            drawInstance(layer, in: box, images: images, library: library, depth: depth, alpha: alpha, context: context)
        case .rectangle:
            paint(layer.cornerShape.path(in: box), of: layer, in: box, alpha: alpha, context: context)
        case .line:
            paint(Path(box), of: layer, in: box, alpha: alpha, context: context)
        case .ellipse:
            paint(Path(ellipseIn: box), of: layer, in: box, alpha: alpha, context: context)
        case .arrow:
            paint(ArrowShape().path(in: box), of: layer, in: box, alpha: alpha, context: context)
        case .vector:
            guard let graphic = layer.vector else { return }
            let scale = CGSize(width: graphic.size.width > 0 ? box.width / graphic.size.width : 1,
                               height: graphic.size.height > 0 ? box.height / graphic.size.height : 1)
            let strokeScale = (scale.width * scale.height).squareRoot()
            context.setAlpha(alpha)
            // A layer gradient paints every filled shape, laid across the whole layer.
            let gradient = layer.activeGradient
            for shape in graphic.shapes {
                let path = shape.path(scale: scale).cgPath
                if let gradient, shape.fill != nil {
                    gradient.fill(path, in: box, alpha: alpha, evenOdd: shape.evenOdd, context: context)
                } else if let fill = shape.fill {
                    context.setFillColor(fill.cgColor)
                    context.addPath(path)
                    context.fillPath(using: shape.evenOdd ? .evenOdd : .winding)
                }
                if let stroke = shape.stroke, shape.strokeWidth > 0 {
                    context.setStrokeColor(stroke.cgColor)
                    context.setLineWidth(shape.strokeWidth * strokeScale)
                    context.setLineCap(shape.lineCap.cgLineCap)
                    context.setLineJoin(shape.lineJoin.cgLineJoin)
                    context.addPath(path)
                    context.strokePath()
                }
            }
        case .image:
            context.saveGState()
            defer { context.restoreGState() }
            context.addPath(layer.cornerShape.path(in: box).cgPath)
            context.clip()
            if let id = layer.imageID, let asset = images[id], let image = ImageCache.shared.image(id, asset: asset) {
                context.setAlpha(alpha)
                context.interpolationQuality = .high
                // Core Graphics draws pictures with y up; flip so it lands the right way up.
                context.translateBy(x: 0, y: box.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: CGRect(x: box.minX, y: 0, width: box.width, height: box.height))
            } else {
                fill(Path(box), Color.gray.opacity(0.2), alpha: alpha, in: context)
            }
        case .text:
            guard let style = layer.text else { return }
            let layout = TextLayout.cached(style: style, width: style.sizing == .autoWidth ? nil : box.width)
            fill(layout.path, layer.fill, alpha: alpha, in: context)
        }
    }

    /// An instance: its component's background and layers, stretched to its box and cut
    /// off at its edges, as the component's frame cuts them off. A missing component shows
    /// as a grey box with a dashed edge.
    nonisolated static func drawInstance(_ layer: Layer, in box: CGRect, images: [UUID: ImageAsset], library: ComponentLibrary,
                                         depth: Int, alpha: CGFloat = 1, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        guard depth < ComponentLibrary.maxDepth, let contents = library.contents(of: layer) else {
            fill(Path(box), Color.gray.opacity(0.15), alpha: alpha, in: context)
            context.setAlpha(alpha)
            context.setStrokeColor(Color.gray.resolve(in: EnvironmentValues()).cgColor)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(box)
            return
        }
        context.clip(to: box)
        fill(Path(box), contents.background, alpha: alpha, in: context)
        draw(contents.visibleLayers, images: images, library: library, depth: depth + 1, alpha: alpha, in: context)
    }
}

extension VectorColor {
    nonisolated var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// An instance drawn as one picture, for the canvas's live layers.
struct InstanceArtwork: View {
    let layer: Layer
    let images: [UUID: ImageAsset]
    @Environment(\.componentLibrary) private var library

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                LayerDrawing.drawInstance(layer, in: CGRect(origin: .zero, size: size), images: images,
                                          library: library, depth: 0, context: cg)
            }
        }
    }
}

extension EnvironmentValues {
    /// The document's components, which instances draw from.
    @Entry var componentLibrary = ComponentLibrary.empty
}

/// An artboard's background and showing layers as one picture, with no clicks of their
/// own. Redrawn only when the artboard itself changes or the zoom passes a power of two,
/// not when the canvas pans. A frame is cut off at its edges; the canvas's loose shapes
/// cover the box around them, placed where they are.
///
/// Given a `pixelScale`, the picture is a bitmap drawn in the background at that many
/// pixels per point (see `ArtboardRasterCache`), so moving around a canvas with thousands
/// of layers stays smooth. Until it's ready the last bitmap stands in, stretched. Without
/// one, or when a bitmap would be too big, the layers are drawn as shapes every time.
struct FlatArtboardView: View, Equatable {
    let artboard: Artboard
    let images: [UUID: ImageAsset]
    /// The components its instances draw from.
    var library: ComponentLibrary = .empty
    /// Pixels per artboard point to draw at, a power of two; nil to draw shapes.
    var pixelScale: CGFloat?
    /// Whether it has instances, which change when their components do.
    private let hasInstances: Bool

    init(artboard: Artboard, images: [UUID: ImageAsset], library: ComponentLibrary = .empty, pixelScale: CGFloat? = nil) {
        self.artboard = artboard
        self.images = images
        self.library = library
        self.pixelScale = pixelScale
        hasInstances = artboard.layers.contains { $0.kind == .instance }
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        // A layer showing a new picture changes the layer too, so pictures needn't be compared.
        a.artboard == b.artboard && a.images.count == b.images.count && a.pixelScale == b.pixelScale
            && (!a.hasInstances || a.library == b.library)
    }

    /// What the picture covers, in the artboard's points.
    private var box: CGRect { ArtboardRasterCache.box(of: artboard) }

    var body: some View {
        let box = box
        Group {
            if let pixelScale, ArtboardRasterCache.fits(box, scale: pixelScale) {
                RasterArtboardView(request: ArtboardRasterCache.Request(
                    artboard: artboard, images: images, library: hasInstances ? library : .empty, scale: pixelScale))
            } else {
                Canvas { context, _ in
                    context.withCGContext { cg in
                        ArtboardRasterCache.draw(artboard, box: box, images: images, library: library, in: cg)
                    }
                }
            }
        }
        .frame(width: max(box.width, 1), height: max(box.height, 1))
        .offset(x: box.minX, y: box.minY)
    }
}

/// The bitmap for one artboard, from `ArtboardRasterCache`, filling the view.
private struct RasterArtboardView: View {
    let request: ArtboardRasterCache.Request
    /// The bitmap drawn for an earlier request, shown stretched until this one's is ready.
    @State private var shown: Shown?

    private struct Shown {
        var request: ArtboardRasterCache.Request
        var image: CGImage
    }

    var body: some View {
        let cache = ArtboardRasterCache.shared
        // Ready already when the bitmap was drawn before, as when it scrolls back into view;
        // otherwise one at another zoom stands in.
        let image = cache.cachedImage(for: request)
            ?? shown.flatMap { $0.request.sameContent(as: request) ? $0.image : nil }
            ?? cache.anyImage(for: request)
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            } else if cache.hasOutdatedImage(for: request) {
                // Just changed, as when the pointer leaves a frame that was edited: drawn
                // as shapes this once, so the old picture doesn't flash up.
                let box = ArtboardRasterCache.box(of: request.artboard)
                Canvas { context, _ in
                    context.withCGContext { cg in
                        ArtboardRasterCache.draw(request.artboard, box: box, images: request.images,
                                                 library: request.library, in: cg)
                    }
                }
            } else if !request.artboard.isCanvas {
                // Never drawn yet: just its background, for a moment.
                Rectangle().fill(request.artboard.background)
            }
        }
        .task(id: request) {
            if let image = await cache.image(for: request) { shown = Shown(request: request, image: image) }
        }
    }
}
