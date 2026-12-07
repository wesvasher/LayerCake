import CoreGraphics
import SwiftUI

/// Bitmaps of whole artboards, drawn in the background and kept for the canvas to show.
///
/// Drawing thousands of shapes and letters is slow, and the canvas would otherwise redraw
/// every one of them each time the zoom changes, all on the main thread. Instead each
/// artboard is drawn once into a bitmap, off the main thread, at a resolution that's a
/// power of two pixels per point: enough for the zoom it's seen at. Panning just moves
/// the bitmaps; zooming stretches them until the next power of two, when sharper ones
/// are drawn in the background. The least recently shown bitmaps are let go once they
/// take up more than `byteBudget`.
@MainActor
final class ArtboardRasterCache {
    static let shared = ArtboardRasterCache()

    /// What to draw: an artboard as it is now, at `scale` pixels per point.
    struct Request: Equatable, Sendable {
        var artboard: Artboard
        var images: [UUID: ImageAsset]
        /// Only for artboards with instances; empty otherwise, so component edits leave the rest alone.
        var library: ComponentLibrary
        var scale: CGFloat

        /// Whether it would draw the same picture as `other`, at any scale.
        func sameContent(as other: Request) -> Bool {
            // A layer showing a new picture changes the layer too, so pictures needn't be compared.
            artboard == other.artboard && images.count == other.images.count && library == other.library
        }

        nonisolated static func == (a: Request, b: Request) -> Bool {
            a.scale == b.scale && a.sameContent(as: b)
        }
    }

    private struct Key: Hashable {
        var artboard: Artboard.ID
        var scale: CGFloat
    }

    private struct Entry {
        var request: Request
        var image: CGImage
        var bytes: Int
        var lastUse: UInt64
    }

    /// How much memory the bitmaps may take, all together.
    nonisolated static let byteBudget = 768 * 1024 * 1024
    /// The longest side a bitmap may have. Frames zoomed in further than this allows are
    /// drawn as shapes instead, which is quick then, with only a few of them in view.
    nonisolated static let maxSide: CGFloat = 4096

    private var entries: [Key: Entry] = [:]
    private var inFlight: [Key: (request: Request, task: Task<CGImage?, Never>)] = [:]
    private var totalBytes = 0
    private var clock: UInt64 = 0

    /// Pixels per point for a canvas zoom on a screen of `displayScale`: the next power of
    /// two up, so a bitmap is never blurry, and is drawn again only every doubling.
    nonisolated static func pixelScale(zoom: CGFloat, displayScale: CGFloat) -> CGFloat {
        let wanted = max(zoom * max(displayScale, 1), 1.0 / 64)
        return pow(2, ceil(log2(wanted) - 0.001))
    }

    /// What a picture of `artboard` covers, in its own points: a frame's rectangle, or the
    /// box around everything loose on the canvas.
    nonisolated static func box(of artboard: Artboard) -> CGRect {
        artboard.isCanvas ? (artboard.contentBounds ?? .zero) : CGRect(origin: .zero, size: artboard.size)
    }

    /// Whether a bitmap of `box` at `scale` is small enough to keep.
    nonisolated static func fits(_ box: CGRect, scale: CGFloat) -> Bool {
        box.width * scale <= maxSide && box.height * scale <= maxSide
    }

    /// The bitmap for exactly this request, if it's been drawn.
    func cachedImage(for request: Request) -> CGImage? {
        let key = Key(artboard: request.artboard.id, scale: request.scale)
        guard let entry = entries[key], entry.request == request else { return nil }
        clock += 1
        entries[key]?.lastUse = clock
        return entry.image
    }

    /// The sharpest bitmap of this artboard as it is now, at any scale, to stand in while
    /// one at the wanted scale is drawn.
    func anyImage(for request: Request) -> CGImage? {
        entries.values
            .filter { $0.request.artboard.id == request.artboard.id && $0.request.sameContent(as: request) }
            .max { $0.request.scale < $1.request.scale }?.image
    }

    /// Whether a bitmap of this artboard was drawn before it last changed.
    func hasOutdatedImage(for request: Request) -> Bool {
        entries.values.contains { $0.request.artboard.id == request.artboard.id && !$0.request.sameContent(as: request) }
    }

    /// The bitmap for this request, drawing it in the background if need be. Requests for
    /// the same bitmap share one drawing.
    func image(for request: Request) async -> CGImage? {
        if let image = cachedImage(for: request) { return image }
        let key = Key(artboard: request.artboard.id, scale: request.scale)
        if let running = inFlight[key], running.request == request { return await running.task.value }
        let task = Task.detached(priority: .userInitiated) { Self.render(request) }
        inFlight[key] = (request, task)
        let image = await task.value
        if inFlight[key]?.request == request { inFlight[key] = nil }
        if let image { store(image, for: request, key: key) }
        return image
    }

    private func store(_ image: CGImage, for request: Request, key: Key) {
        // Bitmaps of how this artboard looked before are no use any more.
        for (oldKey, entry) in entries where oldKey.artboard == key.artboard && !entry.request.sameContent(as: request) {
            totalBytes -= entry.bytes
            entries[oldKey] = nil
        }
        if let old = entries[key] { totalBytes -= old.bytes }
        clock += 1
        let bytes = image.bytesPerRow * image.height
        entries[key] = Entry(request: request, image: image, bytes: bytes, lastUse: clock)
        totalBytes += bytes
        while totalBytes > Self.byteBudget, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            guard oldest.key != key else { break }
            totalBytes -= oldest.value.bytes
            entries[oldest.key] = nil
        }
    }

    /// Draws the request into a new bitmap. Runs on any thread.
    nonisolated static func render(_ request: Request) -> CGImage? {
        let box = box(of: request.artboard)
        let width = Int((box.width * request.scale).rounded(.up))
        let height = Int((box.height * request.scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Points with y down, as SwiftUI draws.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: request.scale, y: -request.scale)
        draw(request.artboard, box: box, images: request.images, library: request.library, in: context)
        return context.makeImage()
    }

    /// Draws an artboard's background and showing layers into `context`, whose origin is
    /// `box`'s top-left corner.
    nonisolated static func draw(_ artboard: Artboard, box: CGRect, images: [UUID: ImageAsset],
                                 library: ComponentLibrary, in context: CGContext) {
        if !artboard.isCanvas {
            context.setFillColor(artboard.background.resolve(in: EnvironmentValues()).cgColor)
            context.fill(CGRect(origin: .zero, size: box.size))
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        LayerDrawing.draw(artboard.visibleLayers, images: images, library: library, in: context)
    }
}
