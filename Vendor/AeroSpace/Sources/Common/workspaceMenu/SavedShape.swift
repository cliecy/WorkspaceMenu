import CoreGraphics

// WorkspaceMenu: putting a saved tiling tree and the one on screen together. A saved tree is a `LayoutShape` whose
// slots are window numbers. The engine uses this when a window comes back after a restart, and also when it saves
// while windows are still missing: the missing ones keep the places they will come back to.

/// The outermost container of a tiling tree, which is there even with one window or none.
public struct LayoutRoot: Equatable, Sendable {
    public var vertical: Bool
    public var accordion: Bool

    public init(vertical: Bool = false, accordion: Bool = false) {
        self.vertical = vertical
        self.accordion = accordion
    }

    func holding(_ first: LayoutShape, _ second: LayoutShape) -> LayoutShape {
        accordion ? .accordion(vertical: vertical, [first, second]) : .tiles(vertical: vertical, equal: [first, second])
    }
}

extension LayoutShape {
    /// The slots from left to right and top to bottom.
    public var slots: [Int] {
        switch self {
            case .slot(let index): [index]
            case .tiles(_, let parts): parts.flatMap(\.shape.slots)
            case .accordion(_, let children): children.flatMap(\.slots)
        }
    }

    /// The same shape with other slot numbers. A slot without a new number leaves, as in `only`.
    public func renamed(_ name: (Int) -> Int?) -> LayoutShape? {
        switch self {
            case .slot(let index): return name(index).map(LayoutShape.slot)
            case .tiles(let vertical, let parts):
                let kept = parts.compactMap { part in part.shape.renamed(name).map { LayoutShapePart(weight: part.weight, shape: $0) } }
                return kept.isEmpty ? nil : .tiles(vertical: vertical, weighted: kept)
            case .accordion(let vertical, let children):
                let kept = children.compactMap { $0.renamed(name) }
                return kept.count > 1 ? .accordion(vertical: vertical, kept) : kept.first
        }
    }

    /// What is left when only these slots stay. The others' neighbours share their space, and a container with one
    /// child left gives way to it, as in a tiling tree.
    public func only(_ slots: Set<Int>) -> LayoutShape? { renamed { slots.contains($0) ? $0 : nil } }

    /// The same shape in the directions the tree gives it when containers inside each other must alternate.
    public func alternating(_ vertical: Bool? = nil) -> LayoutShape {
        switch self {
            case .slot: self
            case .tiles(let own, let parts):
                .tiles(vertical: vertical ?? own, parts.map { LayoutShapePart(weight: $0.weight, shape: $0.shape.alternating(!(vertical ?? own))) })
            case .accordion(let own, let children):
                .accordion(vertical: vertical ?? own, children.map { $0.alternating(!(vertical ?? own)) })
        }
    }

    /// Whether both split the same windows the same way, whatever their sizes.
    public func hasStructure(of other: LayoutShape) -> Bool { even == other.even }

    private var even: LayoutShape {
        switch self {
            case .slot: self
            case .tiles(let vertical, let parts): .tiles(vertical: vertical, parts.map { LayoutShapePart(weight: 1, shape: $0.shape.even) })
            case .accordion(let vertical, let children): .accordion(vertical: vertical, children.map(\.even))
        }
    }

    /// This shape in the proportions of `other` wherever both split the same windows. Parts `other` doesn't have keep
    /// their share of the whole.
    public func inProportions(of other: LayoutShape) -> LayoutShape {
        switch self {
            case .slot: return self
            case .accordion(let vertical, let children): return .accordion(vertical: vertical, children.map { $0.inProportions(of: other) })
            case .tiles(let vertical, var parts):
                let there = Set(other.slots)
                let slots = parts.map { Set($0.shape.slots).intersection(there) }
                let known = parts.indices.filter { !slots[$0].isEmpty }
                if known.count > 1, let twin = other.tiles(vertical, splitting: known.map { slots[$0] }) {
                    let own = known.reduce(0) { $0 + parts[$1].weight }, total = twin.reduce(0, +)
                    if own > 0, total > 0 { for (index, weight) in zip(known, twin) { parts[index].weight = weight / total * own } }
                }
                return .tiles(vertical: vertical, parts.map { LayoutShapePart(weight: $0.weight, shape: $0.shape.inProportions(of: other)) })
        }
    }

    /// The weights of the container that splits exactly these groups of windows.
    private func tiles(_ vertical: Bool, splitting groups: [Set<Int>]) -> [Double]? {
        switch self {
            case .slot: return nil
            case .accordion(_, let children): return children.lazy.compactMap { $0.tiles(vertical, splitting: groups) }.first
            case .tiles(let own, let parts):
                if own == vertical, parts.map({ Set($0.shape.slots) }) == groups { return parts.map(\.weight) }
                return parts.lazy.compactMap { $0.shape.tiles(vertical, splitting: groups) }.first
        }
    }

    /// With `slot` beside the one it stands beside in `order`, sharing the space evenly. At the end if `order` doesn't
    /// say.
    public func adding(_ slot: Int, by order: [Int], root: LayoutRoot) -> LayoutShape {
        let neighbour = order.neighbour(of: slot, in: Set(slots))
        switch (self, neighbour) {
            case (.slot, .before?): return root.holding(.slot(slot), self)
            case (.slot, _): return root.holding(self, .slot(slot))
            case (_, .after(let other)?): return placing(slot, beside: other, after: true)
            case (_, .before(let other)?): return placing(slot, beside: other, after: false)
            case (.tiles(let vertical, let parts), nil):
                return .tiles(vertical: vertical, parts + [LayoutShapePart(weight: parts.averageWeight, shape: .slot(slot))])
            case (.accordion(let vertical, let children), nil): return .accordion(vertical: vertical, children + [.slot(slot)])
        }
    }

    private func placing(_ slot: Int, beside other: Int, after: Bool) -> LayoutShape {
        func isOther(_ shape: LayoutShape) -> Bool { shape == .slot(other) }
        switch self {
            case .slot: return self
            case .tiles(let vertical, var parts):
                if let index = parts.firstIndex(where: { isOther($0.shape) }) {
                    parts.insert(LayoutShapePart(weight: parts.averageWeight, shape: .slot(slot)), at: after ? index + 1 : index)
                    return .tiles(vertical: vertical, parts)
                }
                return .tiles(vertical: vertical, parts.map { LayoutShapePart(weight: $0.weight, shape: $0.shape.placing(slot, beside: other, after: after)) })
            case .accordion(let vertical, var children):
                if let index = children.firstIndex(where: isOther) {
                    children.insert(.slot(slot), at: after ? index + 1 : index)
                    return .accordion(vertical: vertical, children)
                }
                return .accordion(vertical: vertical, children.map { $0.placing(slot, beside: other, after: after) })
        }
    }

    /// The tree with the windows in `arriving` back in their places. `current` is the tree without them, `saved` the one
    /// they come from.
    ///
    /// While nobody has rearranged the windows that are there, the saved tree says where everything goes, and `current`
    /// how large it is. After that the user's tree stays, and each window goes beside the one it stood beside. Windows
    /// that are not in `saved` stay behind the window they follow now.
    public static func bringing(_ arriving: Set<Int>, into current: LayoutShape?, from saved: LayoutShape, root: LayoutRoot) -> LayoutShape? {
        let savedSlots = saved.slots
        let known = Set(current?.slots ?? []).intersection(savedSlots)
        // Compared as the engine turns containers when a window between them leaves
        if let current, let there = current.only(known), let before = saved.only(known),
           !there.alternating().hasStructure(of: before.alternating())
        {
            return savedSlots.filter(arriving.contains).reduce(current) { $0.adding($1, by: savedSlots, root: root) }
        }
        guard let whole = saved.only(known.union(arriving)) else { return current }
        guard let current else { return whole }
        let order = current.slots
        return order.filter { !known.contains($0) }.reduce(whole.inProportions(of: current)) { $0.adding($1, by: order, root: root) }
    }
}

extension [LayoutShapePart] {
    fileprivate var averageWeight: Double { isEmpty ? 1 : reduce(0) { $0 + $1.weight } / Double(count) }
}

public enum Neighbour<Element: Equatable>: Equatable { case after(Element), before(Element) }

extension Array where Element: Hashable {
    /// Where an element of this order belongs among the elements that are `there`: after the nearest one in front of
    /// it, or before the nearest one behind it. Nil when this order doesn't say.
    public func neighbour(of element: Element, in there: Set<Element>) -> Neighbour<Element>? {
        guard let index = firstIndex(of: element) else { return nil }
        if let other = self[..<index].last(where: there.contains) { return .after(other) }
        return self[(index + 1)...].first(where: there.contains).map(Neighbour.before)
    }

    /// This list with those of `arriving` that are in `order` where they stand there. Elements that are not in `order`
    /// stay behind the one they follow, and behind all others when they follow none.
    public func bringing(_ arriving: Set<Element>, by order: [Element]) -> [Element] {
        var result = self
        for element in order where arriving.contains(element) && !result.contains(element) {
            switch order.neighbour(of: element, in: Set(result)) {
                case .after(let other)?: result.insert(element, at: result.firstIndex(of: other)! + 1)
                case .before(let other)?: result.insert(element, at: result.firstIndex(of: other)!)
                case nil: result.insert(element, at: 0)
            }
        }
        return result
    }
}

// MARK: - Workspaces

extension LayoutRecipe {
    /// The shape for these windows, in slot order. Where one of `trees` splits the same windows the same way, its
    /// proportions replace the layout's own; the later trees count more.
    public func shape(of windows: [Int], portrait: Bool, inProportionsOf trees: [LayoutShape?] = []) -> LayoutShape? {
        guard let own = shape(windows.count, portrait: portrait)?.renamed({ windows[$0] }) else { return nil }
        return trees.reduce(own) { shape, tree in tree?.only(Set(windows)).map(shape.inProportions) ?? shape }
    }

    /// The windows in slot order when each goes to the slot nearest to where it is. Positions are fractions of the
    /// workspace, top-left origin.
    public func order<ID>(of positions: [(id: ID, x: CGFloat, y: CGFloat)], portrait: Bool) -> [ID]? {
        guard let slots = shape(positions.count, portrait: portrait)?.unitRects else { return nil }
        let cost = positions.map { position in
            slots.map { slot in
                let dx = Double(position.x - slot.minX), dy = Double(position.y - slot.minY)
                return dx * dx + dy * dy
            }
        }
        var bySlot = [ID?](repeating: nil, count: positions.count)
        for (row, slot) in LayoutShapes.assignment(cost).enumerated() { bySlot[slot] = positions[row].id }
        return bySlot.compactMap(\.self)
    }
}

extension SavedWorkspace {
    /// This workspace as it will be with the windows in `arriving` back in the places they had in `before`: the engine
    /// uses it to bring windows back, and to save while windows are still missing.
    /// - Parameter settled: this workspace's tree as far as its proportions are the user's or the layout's, and not just
    ///   where windows happened to be put.
    public func bringing(_ arriving: Set<UInt64>, from before: SavedWorkspace, portrait: Bool, settled: LayoutShape?) -> SavedWorkspace {
        var result = self
        result.order = order.bringing(arriving, by: before.order)
        result.recent = recent.bringing(arriving, by: before.recent)
        guard keeps else { return result }
        if layout == nil, Set(tree?.slots ?? []).isDisjoint(with: before.tree?.slots ?? []) {
            // The first ones back: the tree is still nobody's
            (result.root, result.followsDisplay) = (before.root, before.followsDisplay)
        }
        guard let saved = before.tree else { return result }

        let coming = Set(saved.slots).intersection(arriving.map(Int.init))
        if let layout {
            let tiled = coming.union(tree?.slots ?? [])
            let windows = result.order.map(Int.init).filter(tiled.contains)
            // A layout chosen since has its own proportions
            if windows.count == tiled.count,
               let shape = layout.shape(of: windows, portrait: portrait, inProportionsOf: before.layout == layout ? [saved, settled] : [settled])
            {
                result.tree = shape
                return result
            }
        }
        result.tree = LayoutShape.bringing(coming, into: tree, from: saved, root: result.root)
        return result
    }

    /// What versions before 3.0 saved: only where its tiled windows were. Fractions of the workspace.
    public init(name: String, layout: LayoutRecipe?, root: LayoutRoot, tiled: [(id: UInt64, x: CGFloat, y: CGFloat)], portrait: Bool) {
        let reading = tiled.sorted { ($0.x, $0.y, $0.id) < ($1.x, $1.y, $1.id) }
        self.init(name: name, layout: layout, root: root)
        order = layout?.order(of: reading, portrait: portrait) ?? reading.map(\.id)
        guard !order.isEmpty else { return }
        let windows = order.map(Int.init)
        tree = layout?.shape(of: windows, portrait: portrait)
            ?? (root.accordion ? .accordion(vertical: root.vertical, windows.map(LayoutShape.slot))
                               : .tiles(vertical: root.vertical, equal: windows.map(LayoutShape.slot)))
    }
}

extension SavedArrangement {
    /// With those of `missing` that are not here, in the places they had in `before` and will come back to.
    public func keeping(_ missing: [SavedWindow], from before: SavedArrangement) -> SavedArrangement {
        let there = Set(windows.map(\.id))
        let missing = missing.filter { !there.contains($0.id) }.sorted { $0.id < $1.id }
        if missing.isEmpty { return self }
        var result = self
        result.windows += missing
        for (name, windows) in Dictionary(grouping: missing.filter { !$0.minimized }, by: \.workspace).sorted(by: { $0.key < $1.key }) {
            guard let old = before.workspaces.first(where: { $0.name == name }) else { continue }
            let display = displays.first { !$0.isAway && $0.workspaces.contains(name) }
            let index = workspaces.firstIndex { $0.name == name }
            // Nothing else is known of a workspace that has no window now
            let now = index.map { workspaces[$0] } ?? SavedWorkspace(name: name, keeps: old.keeps, layout: old.layout)
            let whole = now.bringing(Set(windows.map(\.id)), from: old, portrait: display?.isPortrait ?? false, settled: now.tree)
            if let index { result.workspaces[index] = whole } else { result.workspaces.append(whole) }
        }
        return result
    }
}
