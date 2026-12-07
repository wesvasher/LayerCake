import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A gradient saved in the file under a name, to use again on any shape.
struct SavedGradient: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var gradient: LayerGradient
}

extension DesignDocument {
    /// Replaces the file's saved gradients as one undo step.
    func setSavedGradients(_ new: [SavedGradient], actionName: String, undoManager: UndoManager?) {
        let old = savedGradients
        guard new != old else { return }
        savedGradients = new
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.setSavedGradients(old, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Saves `gradient` under the next free "Gradient N" name, or `name`. Returns its ID.
    @discardableResult
    func saveGradient(_ gradient: LayerGradient, name: String? = nil, undoManager: UndoManager?) -> SavedGradient.ID {
        let saved = SavedGradient(name: name ?? Self.nextName("Gradient", existing: savedGradients.map(\.name)),
                                  gradient: gradient)
        setSavedGradients(savedGradients + [saved], actionName: "Save Gradient", undoManager: undoManager)
        return saved.id
    }
}

/// A gradient as a text file of its own, to share between files and apps: readable JSON
/// with colors as hex, like
///
///     {
///       "format" : "LayerCake Gradient",
///       "version" : 1,
///       "name" : "Sunset",
///       "type" : "linear",
///       "start" : [0, 0.5],
///       "end" : [1, 0.5],
///       "stops" : [
///         { "position" : 0, "color" : "#FF5E3AFF" },
///         { "position" : 1, "color" : "#FFD452FF" }
///       ]
///     }
///
/// Positions run from 0 to 1. `start` and `end` are fractions of the shape's box, from its
/// top-left corner; for a radial gradient, `start` is the middle and `end` is on its edge.
/// Colors may leave out the last two digits, the opacity, to be solid.
struct GradientFile: Codable, Equatable {
    static let formatName = "LayerCake Gradient"
    static let currentVersion = 1

    struct Stop: Codable, Equatable {
        var position: Double
        var color: String
    }

    var format = GradientFile.formatName
    var version = GradientFile.currentVersion
    var name: String
    var type: LayerGradient.Kind
    var start: [Double]
    var end: [Double]
    var stops: [Stop]

    init(name: String, gradient: LayerGradient) {
        self.name = name
        type = gradient.kind
        start = [gradient.start.x, gradient.start.y]
        end = [gradient.end.x, gradient.end.y]
        stops = gradient.sortedStops.map { Stop(position: $0.location, color: Self.hex($0.color)) }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Reads a gradient file, checking it's one and that it makes sense.
    static func read(_ data: Data) throws -> SavedGradient {
        let file: GradientFile
        do {
            file = try JSONDecoder().decode(GradientFile.self, from: data)
        } catch {
            throw GradientFileError.unreadable
        }
        guard file.format == formatName else { throw GradientFileError.unreadable }
        guard file.version <= currentVersion else { throw GradientFileError.newerVersion }
        guard file.start.count == 2, file.end.count == 2 else { throw GradientFileError.unreadable }
        let stops = try file.stops.map { stop -> LayerGradient.Stop in
            guard let color = color(fromHex: stop.color) else { throw GradientFileError.badColor(stop.color) }
            return LayerGradient.Stop(location: min(max(stop.position, 0), 1), color: color)
        }
        guard stops.count >= 2 else { throw GradientFileError.tooFewStops }
        let gradient = LayerGradient(kind: file.type, stops: stops,
                                     start: CGPoint(x: file.start[0], y: file.start[1]),
                                     end: CGPoint(x: file.end[0], y: file.end[1]))
        return SavedGradient(name: file.name, gradient: gradient)
    }

    /// #RRGGBBAA.
    static func hex(_ color: VectorColor) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", byte(color.red), byte(color.green), byte(color.blue), byte(color.alpha))
    }

    /// #RRGGBB or #RRGGBBAA, the # optional.
    static func color(fromHex text: String) -> VectorColor? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        let full = digits.count == 6 ? value << 8 | 0xFF : value
        func part(_ shift: UInt32) -> Double { Double((full >> shift) & 0xFF) / 255 }
        return VectorColor(red: part(24), green: part(16), blue: part(8), alpha: part(0))
    }
}

enum GradientFileError: LocalizedError {
    case unreadable, newerVersion, tooFewStops, badColor(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "This isn't a LayerCake gradient file."
        case .newerVersion: "This gradient was saved by a newer version of LayerCake."
        case .tooFewStops: "A gradient needs at least two stops."
        case .badColor(let text): "“\(text)” isn't a color. Colors are written as hex, like #FF8800 or #FF8800CC."
        }
    }
}

/// The saved gradients, as the gradient editor uses them: what's saved in the file, and
/// saving, renaming, deleting, importing and exporting them.
@MainActor
struct GradientLibrary {
    let document: DesignDocument
    let undoManager: UndoManager?

    var items: [SavedGradient] { document.savedGradients }

    func save(_ gradient: LayerGradient) {
        document.saveGradient(gradient, undoManager: undoManager)
    }

    func rename(_ id: SavedGradient.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        document.setSavedGradients(items.map { $0.id == id ? SavedGradient(id: id, name: name, gradient: $0.gradient) : $0 },
                                   actionName: "Rename Gradient", undoManager: undoManager)
    }

    func delete(_ id: SavedGradient.ID) {
        document.setSavedGradients(items.filter { $0.id != id }, actionName: "Delete Gradient", undoManager: undoManager)
    }

    /// Asks where to write `gradient` as a gradient file.
    func export(_ gradient: LayerGradient, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(name).json"
        panel.message = "Export the gradient as a text file"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try GradientFile(name: name, gradient: gradient).encoded().write(to: url, options: .atomic)
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Asks for gradient files and saves each in the file. Returns the first, to use.
    func importFiles() -> LayerGradient? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose gradient files to import"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return nil }
        var imported: [SavedGradient] = []
        for url in panel.urls {
            do {
                imported.append(try GradientFile.read(Data(contentsOf: url)))
            } catch {
                NSApp.presentError(error)
            }
        }
        guard !imported.isEmpty else { return nil }
        document.setSavedGradients(items + imported, actionName: imported.count == 1 ? "Import Gradient" : "Import Gradients",
                                   undoManager: undoManager)
        return imported.first?.gradient
    }
}

/// The file's saved gradients at the bottom of the gradient editor: a scrolling grid with a
/// swatch for each, which puts it on the shape when clicked, a button to save the current
/// gradient, and a ••• menu to import gradient files or export the current one.
/// Right-click a swatch to rename, export or delete it.
struct SavedGradientsSection: View {
    @Binding var gradient: LayerGradient
    let library: GradientLibrary
    @State private var renaming: SavedGradient?
    /// Three rows of swatches.
    private static let gridHeight: CGFloat = 3 * 24 + 2 * 6 + 4
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("Saved Gradients").font(.system(size: InspectorMetrics.fontSize, weight: .semibold))
                Spacer()
                Menu {
                    Button("Import Gradients…") {
                        if let imported = library.importFiles() { gradient = imported }
                    }
                    Button("Export This Gradient…") {
                        library.export(gradient, name: library.items.first { $0.gradient == gradient }?.name ?? "Gradient")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Import or export gradient files")
                button("plus", help: "Save this gradient in the file") { library.save(gradient) }
            }
            // A steady height, however many there are; more scroll.
            Group {
                if library.items.isEmpty {
                    Text("Save a gradient to use it again on other shapes in this file.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 32, maximum: 40), spacing: 6)],
                                  alignment: .leading, spacing: 6) {
                            ForEach(library.items) { swatch($0) }
                        }
                        // Room for the current swatch's ring.
                        .padding(2)
                    }
                    .scrollIndicators(.automatic)
                }
            }
            .frame(height: Self.gridHeight)
        }
        .alert("Rename Gradient", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                if let renaming { library.rename(renaming.id, to: newName) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func swatch(_ saved: SavedGradient) -> some View {
        let isCurrent = saved.gradient == gradient
        return Button { gradient = saved.gradient } label: {
            ZStack {
                Checkerboard(square: 4)
                Rectangle().fill(LinearGradient(gradient: saved.gradient.gradient, startPoint: .leading, endPoint: .trailing))
            }
            .frame(height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isCurrent ? 2 : 0.5)
            }
        }
        .buttonStyle(.plain)
        .help(saved.name)
        .contextMenu {
            Button("Rename…") {
                newName = saved.name
                renaming = saved
            }
            Button("Export…") { library.export(saved.gradient, name: saved.name) }
            Divider()
            Button("Delete", role: .destructive) { library.delete(saved.id) }
        }
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
