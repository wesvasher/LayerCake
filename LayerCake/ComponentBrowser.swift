import SwiftUI

/// Where the component browser puts what it inserts. Each request is new, so the browser
/// opens again for the same spot.
struct ComponentInsertSpot: Identifiable, Equatable {
    let point: CGPoint
    let id = UUID()
}

/// A dialog for picking a component to insert: every component as a picture with its
/// name, in sections following the "/" in their names, with a search field. Double-click
/// one, or pick one and press Insert (Return), to add an instance; Escape cancels.
struct ComponentBrowser: View {
    let document: DesignDocument
    let spot: ComponentInsertSpot
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @State private var search = ""
    @State private var selectedID: Artboard.ID?

    static let cardSize = CGSize(width: 148, height: 104)

    var body: some View {
        let sections = Self.sections(document.componentsByName, matching: search)
        VStack(spacing: 0) {
            HStack {
                Text("Insert Component")
                    .font(.headline)
                Spacer()
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            .padding(16)
            Divider()
            ScrollView {
                if sections.isEmpty {
                    Text(search.isEmpty ? "No components yet." : "No components match “\(search)”.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(sections, id: \.title) { section in
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cardSize.width), spacing: 14, alignment: .top)],
                                      alignment: .leading, spacing: 14) {
                                ForEach(section.components) { component in
                                    card(component, name: section.names[component.id] ?? component.name)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Insert") { insert(selectedID) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedID == nil)
            }
            .padding(16)
        }
        .frame(width: 660, height: 520)
        .environment(\.componentLibrary, document.componentLibrary)
    }

    private func card(_ component: Artboard, name: String) -> some View {
        let isSelected = selectedID == component.id
        return VStack(spacing: 6) {
            ComponentThumbnail(component: component, images: document.images, size: Self.cardSize)
                .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                                      lineWidth: isSelected ? 2 : 1)
                }
            Text(name)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.cardSize.width)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = component.id
            if RenamableName.isDoubleClick { insert(component.id) }
        }
        .help(component.name)
    }

    private func insert(_ id: Artboard.ID?) {
        guard let id else { return }
        document.insertInstance(of: id, at: spot.point, undoManager: undoManager)
        dismiss()
    }

    struct Section {
        let title: String
        var components: [Artboard]
        /// Each component's name within its section: the part after the last "/".
        var names: [Artboard.ID: String]
    }

    /// The components whose names contain `search`, in sections by the folders in their
    /// names ("Buttons / Primary" goes under "Buttons"), loose ones first.
    static func sections(_ components: [Artboard], matching search: String) -> [Section] {
        let query = search.trimmingCharacters(in: .whitespaces)
        var order: [String] = []
        var byTitle: [String: Section] = [:]
        for component in components where query.isEmpty || component.name.localizedCaseInsensitiveContains(query) {
            let parts = ComponentFolder.pathParts(component.name)
            let title = parts.dropLast().joined(separator: " / ")
            if byTitle[title] == nil {
                order.append(title)
                byTitle[title] = Section(title: title, components: [], names: [:])
            }
            byTitle[title]?.components.append(component)
            byTitle[title]?.names[component.id] = parts.last ?? component.name
        }
        order.sort { $0.isEmpty != $1.isEmpty ? $0.isEmpty : $0.localizedStandardCompare($1) == .orderedAscending }
        return order.compactMap { byTitle[$0] }
    }
}

/// A component drawn to fit a box, keeping its shape, in the middle.
struct ComponentThumbnail: View {
    let component: Artboard
    let images: [UUID: ImageAsset]
    let size: CGSize
    var inset: CGFloat = 10

    var body: some View {
        let box = CGSize(width: size.width - inset * 2, height: size.height - inset * 2)
        let scale = min(box.width / max(component.size.width, 1), box.height / max(component.size.height, 1), 1)
        ArtboardPreview(artboard: component, images: images, zoom: scale)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: component.size.width * scale, height: component.size.height * scale, alignment: .topLeading)
            .clipped()
            .frame(width: size.width, height: size.height)
    }
}
