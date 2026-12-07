import CoreGraphics
import Foundation

/// A named set of shapes and groups that select and move together, shown as a folder
/// in the Layers panel. Groups can sit inside other groups.
struct LayerGroup: Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// The group this one sits in, or nil at the top level of its artboard.
    var parentID: LayerGroup.ID? = nil
    /// Hides everything in the group.
    var isHidden = false
    /// Locks everything in the group.
    var isLocked = false
}

extension LayerGroup: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, parentID, isHidden, isLocked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            parentID: try c.decodeIfPresent(UUID.self, forKey: .parentID),
            isHidden: try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
            isLocked: try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encode(isHidden, forKey: .isHidden)
        try c.encode(isLocked, forKey: .isLocked)
    }
}

/// An artboard's layers as a tree: shapes, and groups holding more of the same.
/// Children run bottom to top, the order they're drawn in.
///
/// Artboards store their layers as a flat list, drawn in order, with each layer naming the
/// group it's in, and every group's members kept next to each other in that list. The tree
/// is built from the list for the Layers panel and for structural edits, then flattened back.
indirect enum LayerNode: Identifiable, Hashable {
    case shape(Layer)
    case group(LayerGroup, children: [LayerNode])

    var id: UUID {
        switch self {
        case .shape(let layer): layer.id
        case .group(let group, _): group.id
        }
    }

    var name: String {
        switch self {
        case .shape(let layer): layer.name
        case .group(let group, _): group.name
        }
    }

    /// A group's members, bottom to top; empty for a shape.
    var members: [LayerNode] {
        if case .group(_, let children) = self { children } else { [] }
    }

    /// For the Layers panel's outline: a group's members topmost first, or nil for a shape.
    var outlineChildren: [LayerNode]? {
        if case .group(_, let children) = self { children.reversed() } else { nil }
    }

    /// The same node, IDs and all, moved by `offset`.
    func moved(by offset: CGSize) -> LayerNode {
        switch self {
        case .shape(var layer):
            layer.frame = layer.frame.offsetBy(dx: offset.width, dy: offset.height)
            return .shape(layer)
        case .group(let group, let children):
            return .group(group, children: children.map { $0.moved(by: offset) })
        }
    }

    /// The same node with new IDs throughout, moved by `offset`.
    func copied(offset: CGSize) -> LayerNode {
        switch self {
        case .shape(let layer):
            .shape(Layer(
                name: layer.name,
                kind: layer.kind,
                frame: layer.frame.offsetBy(dx: offset.width, dy: offset.height),
                fill: layer.fill,
                isHidden: layer.isHidden,
                isLocked: layer.isLocked,
                imageID: layer.imageID,
                rotation: layer.rotation,
                flipX: layer.flipX,
                flipY: layer.flipY,
                opacity: layer.opacity,
                cornerRadii: layer.cornerRadii,
                separateCorners: layer.separateCorners,
                smoothCorners: layer.smoothCorners,
                cornerSmoothing: layer.cornerSmoothing,
                vector: layer.vector,
                text: layer.text
            ))
        case .group(let group, let children):
            .group(LayerGroup(name: group.name, isHidden: group.isHidden, isLocked: group.isLocked),
                   children: children.map { $0.copied(offset: offset) })
        }
    }
}

extension Array where Element == LayerNode {
    /// The node with this ID, at any depth.
    func node(withID id: UUID) -> LayerNode? {
        for node in self {
            if node.id == id { return node }
            if let found = node.members.node(withID: id) { return found }
        }
        return nil
    }

    /// Takes out the nodes with these IDs, at any depth. Also returns what was taken, bottom to top.
    func removing(_ ids: Set<UUID>) -> (remaining: [LayerNode], removed: [LayerNode]) {
        var remaining: [LayerNode] = []
        var removed: [LayerNode] = []
        for node in self {
            if ids.contains(node.id) {
                removed.append(node)
            } else if case .group(let group, let children) = node {
                let inner = children.removing(ids)
                remaining.append(.group(group, children: inner.remaining))
                removed += inner.removed
            } else {
                remaining.append(node)
            }
        }
        return (remaining, removed)
    }

    /// Changes the children of group `parent`, or the top level when `parent` is nil.
    func updatingChildren(of parent: LayerGroup.ID?, _ change: ([LayerNode]) -> [LayerNode]) -> [LayerNode] {
        guard let parent else { return change(self) }
        return map { node in
            guard case .group(let group, let children) = node else { return node }
            return .group(group, children: group.id == parent ? change(children) : children.updatingChildren(of: parent, change))
        }
    }
}

extension Artboard {
    /// The layers as a tree, bottom to top.
    var tree: [LayerNode] {
        let groupsByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = layers.map { layer in (layer, Array(ancestors(of: layer.id).reversed())) }

        // Consecutive layers sharing the same group at this depth become one group node.
        func build(_ entries: ArraySlice<(Layer, [LayerGroup.ID])>, depth: Int) -> [LayerNode] {
            var result: [LayerNode] = []
            var i = entries.startIndex
            while i < entries.endIndex {
                let (layer, chain) = entries[i]
                guard depth < chain.count, let group = groupsByID[chain[depth]] else {
                    result.append(.shape(layer))
                    i += 1
                    continue
                }
                var j = i
                while j < entries.endIndex, depth < entries[j].1.count, entries[j].1[depth] == group.id { j += 1 }
                result.append(.group(group, children: build(entries[i..<j], depth: depth + 1)))
                i = j
            }
            return result
        }
        return build(entries[...], depth: 0)
    }

    /// Replaces the layers and groups with a tree's. Groups left empty are dropped.
    mutating func setTree(_ nodes: [LayerNode]) {
        var newLayers: [Layer] = []
        var newGroups: [LayerGroup] = []
        func flatten(_ nodes: [LayerNode], parent: LayerGroup.ID?) {
            for node in nodes {
                switch node {
                case .shape(var layer):
                    layer.groupID = parent
                    newLayers.append(layer)
                case .group(var group, let children):
                    let layerCount = newLayers.count
                    let index = newGroups.count
                    group.parentID = parent
                    newGroups.append(group)
                    flatten(children, parent: group.id)
                    if newLayers.count == layerCount { newGroups.removeSubrange(index...) }
                }
            }
        }
        flatten(nodes, parent: nil)
        layers = newLayers
        groups = newGroups
    }

    func group(withID id: LayerGroup.ID) -> LayerGroup? {
        groups.first { $0.id == id }
    }

    /// Whether a shape or group with this ID is on this artboard.
    func contains(item id: UUID) -> Bool {
        layers.contains { $0.id == id } || groups.contains { $0.id == id }
    }

    /// The group a shape or group sits in, or nil at the top level.
    func parentID(of item: UUID) -> LayerGroup.ID? {
        if let layer = layers.first(where: { $0.id == item }) { return layer.groupID }
        return group(withID: item)?.parentID
    }

    /// The groups a shape or group sits in, innermost first.
    func ancestors(of item: UUID) -> [LayerGroup.ID] {
        var result: [LayerGroup.ID] = []
        var next = parentID(of: item)
        while let id = next, !result.contains(id) {
            result.append(id)
            next = group(withID: id)?.parentID
        }
        return result
    }

    /// The shapes that are hidden, by themselves or by a group they're in. Worked out for
    /// every shape at once, which is much faster than asking `isHidden` of each.
    var hiddenLayerIDs: Set<Layer.ID> { layerIDs(where: \.isHidden, group: \.isHidden) }

    /// The shapes that are locked, by themselves or by a group they're in.
    var lockedLayerIDs: Set<Layer.ID> { layerIDs(where: \.isLocked, group: \.isLocked) }

    /// The shapes that are showing, bottom first.
    var visibleLayers: [Layer] {
        let hidden = hiddenLayerIDs
        return hidden.isEmpty ? layers : layers.filter { !hidden.contains($0.id) }
    }

    /// The shapes with `flag` set on themselves or on a group they're in, in one pass over
    /// the shapes and groups.
    private func layerIDs(where flag: KeyPath<Layer, Bool>, group groupFlag: KeyPath<LayerGroup, Bool>) -> Set<Layer.ID> {
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var known: [LayerGroup.ID: Bool] = [:]
        func isSet(_ id: LayerGroup.ID, depth: Int) -> Bool {
            if let answer = known[id] { return answer }
            guard let group = byID[id] else { return false }
            // The depth limit guards against a group that's somehow its own ancestor.
            let answer = group[keyPath: groupFlag] || (depth < 100 && group.parentID.map { isSet($0, depth: depth + 1) } == true)
            known[id] = answer
            return answer
        }
        var result: Set<Layer.ID> = []
        for layer in layers where layer[keyPath: flag] || layer.groupID.map({ isSet($0, depth: 0) }) == true {
            result.insert(layer.id)
        }
        return result
    }

    /// The topmost showing, unlocked shape at `point`, in the artboard's points, with
    /// turned shapes tested in their turned box and thin ones given a little extra room.
    func layer(at point: CGPoint) -> Layer? {
        let hidden = hiddenLayerIDs
        let locked = lockedLayerIDs
        return layers.last { layer in
            guard !hidden.contains(layer.id), !locked.contains(layer.id) else { return false }
            let frame = layer.frame
            var local = CGPoint(x: point.x - frame.midX, y: point.y - frame.midY)
            if layer.rotation != 0 {
                let angle = -layer.rotation * .pi / 180
                local = CGPoint(x: local.x * cos(angle) - local.y * sin(angle), y: local.x * sin(angle) + local.y * cos(angle))
            }
            let slack: CGFloat = frame.height < 8 ? 4 : 0
            return abs(local.x) <= frame.width / 2 + slack && abs(local.y) <= frame.height / 2 + slack
        }
    }

    /// Whether a shape or group is hidden, by itself or by a group it's in.
    func isHidden(_ item: UUID) -> Bool {
        flag(item, layer: \.isHidden, group: \.isHidden)
    }

    /// Whether a shape or group is locked, by itself or by a group it's in.
    func isLocked(_ item: UUID) -> Bool {
        flag(item, layer: \.isLocked, group: \.isLocked)
    }

    /// A shape's or group's own hidden setting, ignoring the groups it's in.
    func layerOrGroupHidden(_ item: UUID) -> Bool {
        layers.first { $0.id == item }?.isHidden ?? group(withID: item)?.isHidden ?? false
    }

    /// A shape's or group's own locked setting, ignoring the groups it's in.
    func layerOrGroupLocked(_ item: UUID) -> Bool {
        layers.first { $0.id == item }?.isLocked ?? group(withID: item)?.isLocked ?? false
    }

    private func flag(_ item: UUID, layer: KeyPath<Layer, Bool>, group: KeyPath<LayerGroup, Bool>) -> Bool {
        if let shape = layers.first(where: { $0.id == item }), shape[keyPath: layer] { return true }
        if let own = self.group(withID: item), own[keyPath: group] { return true }
        return ancestors(of: item).contains { self.group(withID: $0)?[keyPath: group] == true }
    }

    /// The shape itself, or every shape inside a group.
    func layers(in item: UUID) -> [Layer] {
        layers.filter { $0.id == item || ancestors(of: $0.id).contains(item) }
    }

    /// The rectangle around a shape, or around everything in a group.
    func bounds(of item: UUID) -> CGRect? {
        let frames = layers(in: item).map(\.visualBounds)
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// What a click on a shape picks: its outermost group, or the shape when it isn't grouped.
    func outermostItem(containing layerID: Layer.ID) -> UUID {
        ancestors(of: layerID).last ?? layerID
    }

    /// The items that are on this artboard and not inside another of the items.
    func normalized(_ items: Set<UUID>) -> Set<UUID> {
        items.filter { contains(item: $0) && !ancestors(of: $0).contains(where: items.contains) }
    }

    /// Puts the items into a new group, placed where the topmost of them was in the stacking
    /// order, inside the innermost group that holds them all. Returns the new group's ID.
    mutating func group(_ items: Set<UUID>, name: String) -> LayerGroup.ID? {
        let items = normalized(items)
        guard !items.isEmpty else { return nil }

        // The innermost group holding every item, or nil for the top level.
        let chains = items.map { Array(ancestors(of: $0).reversed()) }
        var container: LayerGroup.ID?
        var depth = 0
        while let first = chains.first, depth < first.count,
              chains.allSatisfy({ $0.count > depth && $0[depth] == first[depth] }) {
            container = first[depth]
            depth += 1
        }

        let nodes = tree
        let siblings = container.flatMap { nodes.node(withID: $0)?.members } ?? nodes
        guard let top = siblings.lastIndex(where: { sibling in
            items.contains(sibling.id) || items.contains { sibling.members.node(withID: $0) != nil }
        }) else { return nil }
        // Above the topmost item, counting only the siblings that stay.
        let position = siblings[...top].filter { !items.contains($0.id) }.count

        let (remaining, removed) = nodes.removing(items)
        let newGroup = LayerGroup(name: name)
        setTree(remaining.updatingChildren(of: container) { children in
            var children = children
            children.insert(.group(newGroup, children: removed), at: Swift.min(position, children.count))
            return children
        })
        return newGroup.id
    }

    /// Takes a group's members out of it, in its place, and removes the group.
    /// Returns the members' IDs.
    mutating func ungroup(_ id: LayerGroup.ID) -> [UUID] {
        let nodes = tree
        guard let group = group(withID: id), let members = nodes.node(withID: id)?.members else { return [] }
        setTree(nodes.updatingChildren(of: group.parentID) { children in
            children.flatMap { $0.id == id ? $0.members : [$0] }
        })
        return members.map(\.id)
    }

    /// Moves items to a new place in the stacking order: into group `parent` (or the top
    /// level when nil) at `index` among its children, counted bottom to top as they are
    /// before the move. Moved items keep their order. A group can't go inside itself.
    /// Returns whether anything changed.
    @discardableResult
    mutating func move(_ items: Set<UUID>, into parent: LayerGroup.ID?, at index: Int) -> Bool {
        var items = normalized(items)
        if let parent {
            guard group(withID: parent) != nil else { return false }
            let enclosing = Set(ancestors(of: parent) + [parent])
            items = items.filter { !enclosing.contains($0) }
        }
        guard !items.isEmpty else { return false }

        let nodes = tree
        let siblings = parent.flatMap { nodes.node(withID: $0)?.members } ?? nodes
        // Where the drop lands, counting only the siblings that stay put.
        let position = siblings.prefix(Swift.max(index, 0)).filter { !items.contains($0.id) }.count
        let (remaining, removed) = nodes.removing(items)
        let before = (layers, groups)
        setTree(remaining.updatingChildren(of: parent) { children in
            var children = children
            children.insert(contentsOf: removed, at: Swift.min(position, children.count))
            return children
        })
        return layers != before.0 || groups != before.1
    }

    /// Copies each item directly above itself, moved by `offset`. Returns the copies' IDs.
    mutating func duplicate(_ items: Set<UUID>, offset: CGSize) -> [UUID] {
        var nodes = tree
        var copies: [UUID] = []
        for item in normalized(items) {
            guard let node = nodes.node(withID: item) else { continue }
            let copy = node.copied(offset: offset)
            copies.append(copy.id)
            nodes = nodes.updatingChildren(of: parentID(of: item)) { children in
                var children = children
                let index = children.firstIndex { $0.id == item } ?? children.count - 1
                children.insert(copy, at: index + 1)
                return children
            }
        }
        setTree(nodes)
        return copies
    }
}
