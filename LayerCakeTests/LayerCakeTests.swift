import Testing
@testable import LayerCake

struct LayerCakeTests {
    @Test func sampleArtboardHasLayers() {
        let document = DesignDocument()
        #expect(document.artboards.count == 1)
        #expect(document.artboards[0].layers.count == 2)
    }
}
