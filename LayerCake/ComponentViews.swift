import SwiftUI

/// Components sorted into folders by the "/" in their names, as Figma's assets panel
/// does: "button / primary" sits in a "button" folder.
struct ComponentFolder: Identifiable {
    let id: String
    let name: String
    var folders: [ComponentFolder] = []
    var components: [(id: Artboard.ID, name: String)] = []

    init(_ components: [Artboard]) {
        self.init(id: "", name: "", entries: components.map { ($0.id, Self.pathParts($0.name)) })
    }

    private init(id: String, name: String, entries: [(Artboard.ID, [String])]) {
        self.id = id
        self.name = name
        var order: [String] = []
        var inside: [String: [(Artboard.ID, [String])]] = [:]
        for (componentID, parts) in entries {
            if parts.count <= 1 {
                components.append((componentID, parts.first ?? ""))
            } else {
                if inside[parts[0]] == nil { order.append(parts[0]) }
                inside[parts[0], default: []].append((componentID, Array(parts.dropFirst())))
            }
        }
        folders = order.map { ComponentFolder(id: id + "/" + $0, name: $0, entries: inside[$0] ?? []) }
    }

    /// A name's parts between slashes, trimmed, without empty ones.
    static func pathParts(_ name: String) -> [String] {
        let parts = name.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? [name] : parts
    }
}

/// Menu items for a folder of components: a submenu per folder, then its components.
struct ComponentMenuItems: View {
    let folder: ComponentFolder
    let pick: (Artboard.ID) -> Void

    var body: some View {
        ForEach(folder.folders) { inner in
            Menu(inner.name) {
                ComponentMenuItems(folder: inner, pick: pick)
            }
        }
        ForEach(folder.components, id: \.id) { component in
            Button(component.name, systemImage: Layer.Kind.componentSymbol) { pick(component.id) }
        }
    }
}

/// The Design panel's section for an instance: which component it shows, with buttons
/// to go to the component, put back what the instance changes, or detach it.
struct InstanceSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let component = layer.componentID.flatMap { document.componentLibrary.boards[$0] }
        InspectorSection("Component") {
            Label(component?.name ?? "Missing component", systemImage: Layer.Kind.componentSymbol)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(component == nil ? .secondary : .primary)
            HStack {
                Button("Go to Component") {
                    if let id = layer.componentID { document.showComponent(id) }
                }
                .disabled(component == nil)
                Button("Detach") { document.detachInstance(layer.id, undoManager: undoManager) }
                    .disabled(component == nil)
                    .help("Turn this instance into a group of its own layers (⌥⌘B)")
            }
            .controlSize(.small)
            if !layer.overrides.isEmpty {
                Button("Reset Changes") { document.resetOverrides(layer.id, undoManager: undoManager) }
                    .controlSize(.small)
                    .help("Show the component as it is, without this instance's changes")
            }
        }
    }
}

/// The top bar's + menu: an artboard, a shape, or an instance of a component.
struct AddMenu: View {
    let document: DesignDocument
    let camera: CanvasCamera
    /// Turns on the frame tool, like pressing F.
    let drawArtboard: () -> Void
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Menu {
            Button("Artboard", systemImage: LayersPanel.frameSymbol, action: drawArtboard)
            Divider()
            ForEach(Layer.Kind.shapes, id: \.self) { kind in
                // Into the frame the Layers panel shows, or loose in the middle of the view.
                Button(kind.title, systemImage: kind.systemImage) {
                    document.addShape(kind, canvasMiddle: camera.visibleMiddle, undoManager: undoManager)
                }
            }
            Divider()
            // An instance of any component, in menus following "/" in their names.
            let components = document.componentsByName
            Menu("Component", systemImage: Layer.Kind.componentSymbol) {
                ComponentMenuItems(folder: ComponentFolder(components)) { id in
                    document.insertInstance(of: id, canvasMiddle: camera.visibleMiddle, undoManager: undoManager)
                }
            }
            .disabled(components.isEmpty)
        } label: {
            Label("Add", systemImage: "plus")
        }
        .help("Add an artboard (F), a shape or a component")
    }
}
