import CoreGraphics
import SwiftUI
import Testing
@testable import LayerCake

/// Frames drawn as bitmaps in the background.
@MainActor
struct ArtboardRasterTests {
    @Test func bitmapsAreDrawnAtTheNextPowerOfTwo() {
        #expect(ArtboardRasterCache.pixelScale(zoom: 1, displayScale: 2) == 2)
        #expect(ArtboardRasterCache.pixelScale(zoom: 1.2, displayScale: 2) == 4)
        #expect(ArtboardRasterCache.pixelScale(zoom: 0.26, displayScale: 2) == 1)
        #expect(ArtboardRasterCache.pixelScale(zoom: 0.24, displayScale: 2) == 0.5)
        #expect(ArtboardRasterCache.pixelScale(zoom: 0.25, displayScale: 1) == 0.25)
        #expect(ArtboardRasterCache.pixelScale(zoom: 0.0001, displayScale: 2) == 1.0 / 64)
    }

    @Test func hugeBitmapsAreDrawnAsShapesInstead() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(ArtboardRasterCache.fits(frame, scale: 4))
        #expect(!ArtboardRasterCache.fits(frame, scale: 8))
    }

    /// The colour of the pixel at (x, y) from the top-left.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        let i = (y * image.width + x) * 4
        return (data[i], data[i + 1], data[i + 2], data[i + 3])
    }

    @Test func aFrameIsDrawnTheRightWayUpAtItsScale() throws {
        let red = Layer(name: "Red", kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 25), fill: .red)
        let frame = Artboard(name: "F", origin: CGPoint(x: 500, y: 500), size: CGSize(width: 100, height: 50),
                             background: .white, layers: [red])
        let request = ArtboardRasterCache.Request(artboard: frame, images: [:], library: .empty, scale: 2)
        let image = try #require(ArtboardRasterCache.render(request))
        #expect(image.width == 200 && image.height == 100)
        // The red square is in the top-left corner; the rest is the white background.
        let topLeft = pixel(image, 10, 10)
        #expect(topLeft.r > 200 && topLeft.g < 80 && topLeft.b < 80)
        let bottomRight = pixel(image, 190, 90)
        #expect(bottomRight.r > 240 && bottomRight.g > 240 && bottomRight.b > 240)
        let bottomLeft = pixel(image, 10, 90)
        #expect(bottomLeft.g > 240)
    }

    @Test func theSameRequestIsDrawnOnceAndAnEditIsDrawnAgain() async throws {
        let cache = ArtboardRasterCache()
        var frame = Artboard(name: "F", size: CGSize(width: 10, height: 10), layers: [])
        let request = ArtboardRasterCache.Request(artboard: frame, images: [:], library: .empty, scale: 1)
        let first = try #require(await cache.image(for: request))
        #expect(cache.cachedImage(for: request) === first)
        // Another zoom of the same frame stands in while its own bitmap is drawn.
        var sharper = request
        sharper.scale = 2
        #expect(cache.cachedImage(for: sharper) == nil)
        #expect(cache.anyImage(for: sharper) === first)

        frame.background = .black
        let edited = ArtboardRasterCache.Request(artboard: frame, images: [:], library: .empty, scale: 1)
        #expect(cache.cachedImage(for: edited) == nil)
        #expect(cache.anyImage(for: edited) == nil)
        #expect(cache.hasOutdatedImage(for: edited))
        _ = await cache.image(for: edited)
        #expect(!cache.hasOutdatedImage(for: edited))
    }
}
