import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A LayerCake design, saved as a .layercake file.
    static let layerCakeDesign = UTType(exportedAs: "com.wesvasher.layercake")
}

/// Everything a .layercake file holds: every page, and which page was showing.
/// Stored as JSON, so files stay readable and easy to repair.
struct DesignFile: Codable, Sendable, Equatable {
    /// Raised when the file format changes in a way older versions can't read.
    static let currentVersion = 1

    var version = DesignFile.currentVersion
    var pages: [Page]
    var currentPageID: Page.ID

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
        case .noPages: "The file has no pages."
        }
    }
}

extension DesignDocument: @MainActor Document {
    static var readableContentTypes: [UTType] { [.layerCakeDesign] }

    /// What's saved: every page and the current page. The selection isn't saved.
    var file: DesignFile {
        DesignFile(pages: pages, currentPageID: currentPageID)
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
        case id, name, kind, frame, fill, groupID, isHidden, isLocked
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
            isLocked: try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        )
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
    }
}


extension Artboard: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, origin, size, background, layers, groups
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
            groups: try c.decodeIfPresent([LayerGroup].self, forKey: .groups) ?? []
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
    }
}
