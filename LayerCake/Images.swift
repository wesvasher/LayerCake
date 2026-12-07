import ImageIO
import Synchronization
import SwiftUI
import UniformTypeIdentifiers

/// A bitmap image in a design: the original file's bytes, kept unchanged so the
/// image is saved and shown at full resolution however small it's drawn.
struct ImageAsset: Codable, Sendable, Hashable {
    var data: Data
    /// Its size in pixels, the right way up.
    var pixelSize: CGSize
}

/// An image file read in and ready to place: its bytes, the size it should take up
/// on the canvas, and the file's name.
struct ImportedImage: Sendable {
    var asset: ImageAsset
    /// Its size in points: its pixel size, or half or a third of it for a screenshot
    /// from a 2× or 3× screen, so it appears the size it was on that screen.
    var pointSize: CGSize
    var name: String
}

enum ImageImport {
    /// How many pixels make one point, from an image's dots per inch.
    ///
    /// macOS saves screenshots of a 2× (Retina) screen at 144 DPI, and of a 3× screen at
    /// 216, so a whole multiple of 72 above 1× means a high-DPI screen capture. Other
    /// values, such as a print image's 300 DPI, keep one pixel per point.
    static func pointScale(dpi: CGFloat?) -> CGFloat {
        guard let dpi, dpi > 72 else { return 1 }
        let ratio = dpi / 72
        let whole = ratio.rounded()
        guard (2...3).contains(whole), abs(ratio - whole) < 0.01 else { return 1 }
        return whole
    }

    /// Reads an image file, or nil when it isn't a bitmap image.
    static func read(url: URL) -> ImportedImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return read(data: data, name: url.deletingPathExtension().lastPathComponent)
    }

    /// Reads image bytes such as a PNG or JPEG file's, or nil when they aren't an image.
    static func read(data: Data, name: String) -> ImportedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else { return nil }
        // Orientations 5 to 8 turn the picture a quarter turn, so width and height swap.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let pixels = orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber).map { CGFloat($0.doubleValue) }
        let scale = pointScale(dpi: dpi)
        return ImportedImage(
            asset: ImageAsset(data: data, pixelSize: pixels),
            pointSize: CGSize(width: pixels.width / scale, height: pixels.height / scale),
            name: name
        )
    }

    /// Whether a file looks like an image this app can place, going by its extension.
    static func isImageFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
}

/// Decoded images for drawing, kept so each is decoded only once. Image IDs never
/// change what they point at, so entries never go stale.
/// Safe to use from any thread, as artboards are drawn in the background.
final class ImageCache: Sendable {
    nonisolated static let shared = ImageCache()
    private let images = Mutex<[UUID: CGImage]>([:])

    /// The full-resolution picture, turned the right way up.
    nonisolated func image(_ id: UUID, asset: ImageAsset) -> CGImage? {
        if let image = images.withLock({ $0[id] }) { return image }
        guard let source = CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(asset.pixelSize.width, asset.pixelSize.height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        images.withLock { $0[id] = image }
        return image
    }
}

/// How bitmap images look when zoomed in past their own pixels, set in Settings.
enum ImageZoomStyle: String, CaseIterable, Identifiable {
    /// Each pixel a crisp square, like a pixel editor. The default.
    case sharp
    /// Blended between pixels.
    case smooth

    var id: String { rawValue }
    static let storageKey = "imageZoomStyle"

    var title: String {
        switch self {
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        }
    }

    var systemImage: String {
        switch self {
        case .sharp: "square.grid.3x3.fill"
        case .smooth: "circle.fill"
        }
    }

    var help: String {
        switch self {
        case .sharp: "Show each pixel as a crisp square when zoomed in"
        case .smooth: "Blend between pixels when zoomed in"
        }
    }

    /// How to draw an image whose pixels each cover `screenPixelsPerImagePixel` screen
    /// pixels across. Shrunk images are always smoothed, so they don't look jagged.
    func interpolation(screenPixelsPerImagePixel ratio: CGFloat) -> Image.Interpolation {
        self == .sharp && ratio > 1 ? .none : .high
    }
}

/// An image layer's picture, stretched to fill the layer's frame. Drawn from the full-
/// resolution bitmap, so it stays sharp when zoomed in as far as its pixels allow, and
/// past that shows crisp pixels or blends them, as set in Settings.
struct ImageLayerView: View {
    let layer: Layer
    let asset: ImageAsset?
    /// The canvas zoom, to tell whether the image is drawn larger than its pixels.
    var zoom: CGFloat = 1
    @AppStorage(ImageZoomStyle.storageKey) private var zoomStyle = ImageZoomStyle.sharp
    @Environment(\.displayScale) private var displayScale

    /// The size to draw a picture at so that none of its `pixels` are lost on a screen of
    /// `displayScale`: the layer's `size`, or larger on each side the picture has more
    /// pixels than the layer has screen pixels.
    static func drawingSize(for size: CGSize, pixels: CGSize, displayScale: CGFloat) -> CGSize {
        let scale = max(displayScale, 1)
        return CGSize(width: max(size.width, pixels.width / scale, 1),
                      height: max(size.height, pixels.height / scale, 1))
    }

    var body: some View {
        if let id = layer.imageID, let asset, let image = ImageCache.shared.image(id, asset: asset) {
            let ratio = asset.pixelSize.width > 0
                ? layer.frame.width * zoom * displayScale / asset.pixelSize.width : 1
            let size = layer.frame.size
            let full = Self.drawingSize(for: size, pixels: asset.pixelSize, displayScale: displayScale)
            // The canvas draws each view once at its own size and then magnifies that copy
            // as it zooms. So the picture is drawn at no less than its own pixels and then
            // shrunk to the layer's size: zooming in on a shrunk image still shows every pixel.
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(zoomStyle.interpolation(screenPixelsPerImagePixel: ratio))
                .frame(width: full.width, height: full.height)
                .scaleEffect(x: size.width / full.width, y: size.height / full.height, anchor: .topLeading)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
        } else {
            // The picture is missing or couldn't be read.
            Rectangle()
                .fill(Color.secondary.opacity(0.2))
                .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
    }
}
