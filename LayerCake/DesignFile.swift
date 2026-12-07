import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A LayerCake design, saved as a .layercake file.
    static let layerCakeDesign = UTType(exportedAs: "com.wesvasher.layercake")
}

/// Everything a .layercake file holds: every page, which page was showing, and the
/// images. Stored as JSON, so files stay readable and easy to repair. Images are kept
/// whole, as their original file's bytes in base64.
struct DesignFile: Codable, Sendable, Equatable {
    /// Raised when the file format changes in a way older versions can't read.
    /// Version 2 added images; a file without any is still written as version 1.
    /// Version 3 added component instances; a file without any is written as before.
    static let currentVersion = 3

    var version = DesignFile.currentVersion
    var pages: [Page]
    var currentPageID: Page.ID
    /// Images by ID (as text, so they save as a JSON object). Missing in version 1.
    var images: [String: ImageAsset]? = nil
    /// Identifies the file across saves. Missing in older files.
    var documentID: UUID? = nil
    /// The window's layout when it was saved. Missing in older files.
    var viewState: ViewState? = nil
    /// Gradients saved to use again. Missing in older files, and left out when there are none.
    var gradients: [SavedGradient]? = nil

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decoded(from data: Data) throws -> DesignFile {
        let file = try JSONDecoder().decode(DesignFile.self, from: data)
        guard file.version <= currentVersion else { throw DesignFileError.newerVersion }
        guard !file.pages.isEmpty else { throw DesignFileError.noPages }
        return file
    }
}

enum DesignFileError: LocalizedError {
    case unreadable, newerVersion, noPages

    var errorDescription: String? {
        switch self {
        case .unreadable: "The file couldn't be read."
        case .newerVersion: "This file was made by a newer version of LayerCake."
        case .noPages: "The file has no canvases."
        }
    }
}

extension DesignDocument: @MainActor Document {
    static var readableContentTypes: [UTType] { [.layerCakeDesign] }

    /// What's saved: every page, the current page, and the images still in use.
    /// The selection isn't saved.
    var file: DesignFile {
        let layers = pages.flatMap(\.artboards).flatMap(\.layers)
        // Instances can show their own picture in place of their component's.
        let used = Set(layers.compactMap(\.imageID) + layers.flatMap { $0.overrides.values.compactMap(\.imageID) })
        let saved = images.filter { used.contains($0.key) }
        let hasInstances = pages.contains { $0.artboards.contains { $0.layers.contains { $0.kind == .instance } } }
        return DesignFile(
            // Older apps can open files without the newer things in them.
            version: hasInstances ? 3 : saved.isEmpty ? 1 : 2,
            pages: pages,
            currentPageID: currentPageID,
            images: saved.isEmpty ? nil : Dictionary(uniqueKeysWithValues: saved.map { ($0.key.uuidString, $0.value) }),
            documentID: documentID,
            viewState: viewState,
            gradients: savedGradients.isEmpty ? nil : savedGradients
        )
    }

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<DesignFile> {
        FileWrapperDocumentReader(configuration) { wrapper in
            guard let data = wrapper.regularFileContents else { throw DesignFileError.unreadable }
            return try DesignFile.decoded(from: data)
        }
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<DesignFile> {
        FileWrapperDocumentWriter(configuration) { file, _ in
            FileWrapper(regularFileWithContents: try file.encoded())
        }
    }

    func snapshot(contentType: UTType) async throws -> sending DesignFile {
        file
    }

    func apply(snapshot: sending DesignFile, previous: sending DesignFile?) async throws {
        load(snapshot)
    }
}

// Colors are saved as their sRGB components, so Layer and Artboard spell out their coding.

extension Layer: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, frame, fill, groupID, isHidden, isLocked, imageID, rotation, flipX, flipY, opacity, cornerRadius, cornerRadii, separateCorners, smoothCorners, cornerSmoothing, vector, text, componentID, overrides, gradient, solidFill
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            kind: try c.decode(Kind.self, forKey: .kind),
            frame: try c.decode(CGRect.self, forKey: .frame),
            fill: Color(try c.decode(Color.Resolved.self, forKey: .fill)),
            groupID: try c.decodeIfPresent(UUID.self, forKey: .groupID),
            isHidden: try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
            isLocked: try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false,
            imageID: try c.decodeIfPresent(UUID.self, forKey: .imageID),
            rotation: try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0,
            flipX: try c.decodeIfPresent(Bool.self, forKey: .flipX) ?? false,
            flipY: try c.decodeIfPresent(Bool.self, forKey: .flipY) ?? false,
            opacity: try c.decodeIfPresent(CGFloat.self, forKey: .opacity) ?? 1,
            // Older files have one radius for all four corners.
            cornerRadii: try c.decodeIfPresent(CornerRadii.self, forKey: .cornerRadii)
                ?? CornerRadii(all: try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? 0),
            separateCorners: try c.decodeIfPresent(Bool.self, forKey: .separateCorners) ?? false,
            smoothCorners: try c.decodeIfPresent(Bool.self, forKey: .smoothCorners) ?? false,
            cornerSmoothing: try c.decodeIfPresent(CGFloat.self, forKey: .cornerSmoothing) ?? Layer.iOSCornerSmoothing,
            vector: try c.decodeIfPresent(VectorGraphic.self, forKey: .vector),
            text: try c.decodeIfPresent(TextStyle.self, forKey: .text),
            componentID: try c.decodeIfPresent(UUID.self, forKey: .componentID),
            overrides: try c.decodeIfPresent([String: LayerOverride].self, forKey: .overrides) ?? [:]
        )
        gradient = try c.decodeIfPresent(LayerGradient.self, forKey: .gradient)
        solidFill = try c.decodeIfPresent(Bool.self, forKey: .solidFill) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encode(frame, forKey: .frame)
        try c.encode(fill.resolve(in: EnvironmentValues()), forKey: .fill)
        try c.encodeIfPresent(groupID, forKey: .groupID)
        try c.encode(isHidden, forKey: .isHidden)
        try c.encode(isLocked, forKey: .isLocked)
        try c.encodeIfPresent(imageID, forKey: .imageID)
        // Left out when unset, so files of unturned shapes stay as they were.
        if rotation != 0 { try c.encode(rotation, forKey: .rotation) }
        if flipX { try c.encode(flipX, forKey: .flipX) }
        if flipY { try c.encode(flipY, forKey: .flipY) }
        if opacity != 1 { try c.encode(opacity, forKey: .opacity) }
        // Equal corners keep the old single radius, so older copies of the app can read them.
        if cornerRadii.areEqual {
            if cornerRadius != 0 { try c.encode(cornerRadius, forKey: .cornerRadius) }
        } else {
            try c.encode(cornerRadii, forKey: .cornerRadii)
        }
        if separateCorners { try c.encode(separateCorners, forKey: .separateCorners) }
        if smoothCorners { try c.encode(smoothCorners, forKey: .smoothCorners) }
        if cornerSmoothing != Layer.iOSCornerSmoothing { try c.encode(cornerSmoothing, forKey: .cornerSmoothing) }
        try c.encodeIfPresent(vector, forKey: .vector)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(gradient, forKey: .gradient)
        if solidFill { try c.encode(solidFill, forKey: .solidFill) }
        try c.encodeIfPresent(componentID, forKey: .componentID)
        if !overrides.isEmpty { try c.encode(overrides, forKey: .overrides) }
    }
}


extension Artboard: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, origin, size, background, layers, groups, isCanvas
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            origin: try c.decode(CGPoint.self, forKey: .origin),
            size: try c.decode(CGSize.self, forKey: .size),
            background: Color(try c.decode(Color.Resolved.self, forKey: .background)),
            layers: try c.decode([Layer].self, forKey: .layers),
            groups: try c.decodeIfPresent([LayerGroup].self, forKey: .groups) ?? [],
            isCanvas: try c.decodeIfPresent(Bool.self, forKey: .isCanvas) ?? false
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(origin, forKey: .origin)
        try c.encode(size, forKey: .size)
        try c.encode(background.resolve(in: EnvironmentValues()), forKey: .background)
        try c.encode(layers, forKey: .layers)
        try c.encode(groups, forKey: .groups)
        if isCanvas { try c.encode(isCanvas, forKey: .isCanvas) }
    }
}
