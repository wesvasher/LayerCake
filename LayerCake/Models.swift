import SwiftUI

/// A single shape on an artboard.
struct Layer: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case rectangle, ellipse
    }

    let id = UUID()
    var name: String
    var kind: Kind
    var frame: CGRect
    var fill: Color
}

/// A fixed-size canvas that holds layers, like a Figma frame or Sketch artboard.
struct Artboard: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var size: CGSize
    var layers: [Layer]
}

/// The open design: its artboards plus what's currently selected.
@Observable
final class DesignDocument {
    var artboards: [Artboard]
    var selectedLayerID: Layer.ID?

    init(artboards: [Artboard] = [.sample]) {
        self.artboards = artboards
    }
}

extension Artboard {
    static let sample = Artboard(
        name: "Desktop",
        size: CGSize(width: 800, height: 600),
        layers: [
            Layer(name: "Background Card", kind: .rectangle,
                  frame: CGRect(x: 80, y: 80, width: 400, height: 260), fill: .blue),
            Layer(name: "Circle", kind: .ellipse,
                  frame: CGRect(x: 420, y: 260, width: 200, height: 200), fill: .orange),
        ]
    )
}
