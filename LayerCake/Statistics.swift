import SwiftUI

/// Counts for one canvas (a page in the code), shown in the Design panel when nothing is selected.
struct PageStatistics: Equatable {
    var frames = 0
    /// Every shape and image on the page, in frames or loose on the canvas.
    var layers = 0
    var looseLayers = 0
    var groups = 0
    /// Hidden or locked themselves, or inside a hidden or locked group.
    var hidden = 0
    var locked = 0
    /// How many of each kind, for the kinds there are any of.
    var kinds: [Layer.Kind: Int] = [:]
    /// The size of the box around every frame and everything showing on the canvas.
    var extent: CGSize?
    /// The frame with the most layers, and how many.
    var busiestFrame: (name: String, layers: Int)?

    var layersInFrames: Int { layers - looseLayers }

    init(page: Page) {
        var boxes: [CGRect] = []
        for board in page.artboards {
            layers += board.layers.count
            groups += board.groups.count
            hidden += board.layers.count { board.isHidden($0.id) }
            locked += board.layers.count { board.isLocked($0.id) }
            for layer in board.layers { kinds[layer.kind, default: 0] += 1 }
            if board.isCanvas {
                looseLayers += board.layers.count
                // The canvas board sits at the canvas's origin.
                if let content = board.contentBounds { boxes.append(content) }
            } else {
                frames += 1
                boxes.append(board.canvasFrame)
                if board.layers.count > (busiestFrame?.layers ?? 0) {
                    busiestFrame = (board.name, board.layers.count)
                }
            }
        }
        if let first = boxes.first {
            extent = boxes.dropFirst().reduce(first) { $0.union($1) }.size
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.frames == rhs.frames && lhs.layers == rhs.layers && lhs.looseLayers == rhs.looseLayers
            && lhs.groups == rhs.groups && lhs.hidden == rhs.hidden && lhs.locked == rhs.locked
            && lhs.kinds == rhs.kinds && lhs.extent == rhs.extent
            && lhs.busiestFrame?.name == rhs.busiestFrame?.name && lhs.busiestFrame?.layers == rhs.busiestFrame?.layers
    }
}

/// Counts for the whole file.
struct FileStatistics: Equatable {
    var pages = 0
    var frames = 0
    var layers = 0
    /// The images in use, and how much room their original files take up.
    var images = 0
    var imageBytes = 0

    init(pages: [Page], images: [UUID: ImageAsset]) {
        self.pages = pages.count
        var used = Set<UUID>()
        for board in pages.flatMap(\.artboards) {
            if !board.isCanvas { frames += 1 }
            layers += board.layers.count
            used.formUnion(board.layers.compactMap(\.imageID))
        }
        let stored = used.compactMap { images[$0] }
        self.images = stored.count
        imageBytes = stored.reduce(0) { $0 + $1.data.count }
    }
}

/// The canvas's numbers in the Design panel: what's on this canvas, then in the whole file.
struct CanvasStatisticsSections: View {
    let document: DesignDocument

    var body: some View {
        let page = PageStatistics(page: document.currentPage)
        let file = FileStatistics(pages: document.pages, images: document.images)
        InspectorSection("This Canvas") {
            StatisticRows {
                StatisticRow("Frames", page.frames)
                StatisticRow("Layers", page.layers)
                if page.layers > 0 {
                    StatisticRow("In frames", page.layersInFrames, indent: true)
                    StatisticRow("Loose on canvas", page.looseLayers, indent: true)
                }
                ForEach(Layer.Kind.allCases.filter { page.kinds[$0] != nil }, id: \.self) { kind in
                    StatisticRow(kind.pluralTitle, page.kinds[kind] ?? 0, indent: true, systemImage: kind.systemImage)
                }
                if page.groups > 0 { StatisticRow("Groups", page.groups) }
                if page.hidden > 0 { StatisticRow("Hidden", page.hidden) }
                if page.locked > 0 { StatisticRow("Locked", page.locked) }
                if let busiest = page.busiestFrame, page.frames > 1 {
                    StatisticRow("Most layers", value: "\(busiest.name) (\(busiest.layers))")
                }
                if let extent = page.extent {
                    StatisticRow("Content size", value: "\(Int(extent.width.rounded())) × \(Int(extent.height.rounded()))")
                        .help("The box around every frame and everything loose on the canvas, in points")
                }
            }
        }
        InspectorSection("This File") {
            StatisticRows {
                StatisticRow("Canvases", file.pages)
                StatisticRow("Frames", file.frames)
                StatisticRow("Layers", file.layers)
                StatisticRow("Images", file.images)
                if file.imageBytes > 0 {
                    StatisticRow("Image data", value: Int64(file.imageBytes).formatted(.byteCount(style: .file)))
                        .help("The images' original files, saved whole inside this file")
                }
            }
        }
    }
}

/// Statistic rows, closer together than the inspector's fields.
private struct StatisticRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(.trailing, InspectorMetrics.leadingMargin - InspectorMetrics.trailingMargin)
    }
}

/// A name on the left and its number on the right.
private struct StatisticRow: View {
    let title: String
    let value: String
    var indent = false
    var systemImage: String? = nil

    init(_ title: String, _ count: Int, indent: Bool = false, systemImage: String? = nil) {
        self.init(title, value: count.formatted(), indent: indent, systemImage: systemImage)
    }

    init(_ title: String, value: String, indent: Bool = false, systemImage: String? = nil) {
        self.title = title
        self.value = value
        self.indent = indent
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
                    .frame(width: 12)
            }
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
        .padding(.leading, indent ? 12 : 0)
        .frame(minHeight: 16)
    }
}

extension Layer.Kind {
    /// "Rectangles", "Ellipses" and so on.
    var pluralTitle: String { title + "s" }
}
