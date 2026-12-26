import CoreGraphics

// WorkspaceMenu: putting a saved tiling tree and the one on screen together. A saved tree is a `LayoutShape` whose
// slots are window numbers. The engine uses this when a window comes back after a restart, from native fullscreen, from
// the Dock or with its hidden app, and also when it saves while windows are still missing: the missing ones keep the
// places they will come back to.

/// The outermost container of a tiling tree, which is there even with one window or none.
public struct LayoutRoot: Equatable, Sendable {
    public var vertical: Bool
    public var accordion: Bool

    public init(vertical: Bool = false, accordion: Bool = false) {
        self.vertical = vertical
        self.accordion = accordion
    }

    func holding(_ parts: [LayoutShapePart]) -> LayoutShape {
        accordion ? .accordion(vertical: vertical, parts.map(\.shape)) : .tiles(vertical: vertical, weighted: parts)
    }
}

extension LayoutShape {
    /// Its outermost container, and what is in that. Nil and empty for a single window.
    public var root: LayoutRoot? {
        switch self {
            case .slot: nil
            case .tiles(let vertical, _): LayoutRoot(vertical: vertical)
            case .accordion(let vertical, _): LayoutRoot(vertical: vertical, accordion: true)
        }
    }

    private var parts: [LayoutShapePart] {
        switch self {
            case .slot: []
            case .tiles(_, let parts): parts
            case .accordion(_, let children): children.map { LayoutShapePart(weight: 1, shape: $0) }
        }
    }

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

    /// Whether both split the same windows the same way and in about the same sizes.
    public func isAbout(_ other: LayoutShape) -> Bool {
        func shares(_ parts: [LayoutShapePart]) -> [Double] {
            let total = parts.reduce(0) { $0 + $1.weight }
            return parts.map { $0.weight / total }
        }
        guard hasStructure(of: other) else { return false }
        return zip(shares(parts), shares(other.parts)).allSatisfy { abs($0 - $1) < 0.00001 } && zip(parts, other.parts).allSatisfy { $0.shape.isAbout($1.shape) }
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

    /// With `slot` beside the one it stands beside in `order`, as large as the others there are on average. At the end if
    /// `order` doesn't say.
    public func adding(_ slot: Int, by order: [Int], root: LayoutRoot) -> LayoutShape {
        let neighbour = order.neighbour(of: slot, in: slots)
        let place = neighbour.flatMap { container(of: .slot($0.element)) } ?? self
        return replacing(place, by: (place.root ?? root).holding(place.members, and: slot, at: place.members.index(neighbour), weight: place.members.averageWeight))
    }

    /// With `slot` back although the others are no longer as they are in `saved`. It goes to those it shared a container
    /// with there, the innermost first: with as many of them in front of it as before, and as large against them. If they
    /// share none of that kind any more, it gets one with them.
    private func returning(_ slot: Int, from saved: LayoutShape, root: LayoutRoot, gone: Set<Int>) -> LayoutShape {
        let there = Set(slots), known = there.intersection(saved.slots)
        for home in saved.containers(of: slot) {
            let neighbour = home.slots.neighbour(of: slot, in: slots)
            if neighbour == nil, home != saved { continue }
            var siblings = neighbour == nil ? there : known.intersection(home.slots)
            var place = self // Everything is in the outermost one
            if home != saved {
                place = smallest(with: siblings)
                if let neighbour, !known.isDisjoint(with: Set(place.slots).subtracting(siblings)) { // They were separated
                    (place, siblings) = (.slot(neighbour.element), [neighbour.element])
                }
                if place.root != home.root, let outer = container(of: place), outer.root == home.root { place = outer }
            }
            let others = home.parts.filter { !$0.shape.slots.contains(slot) }, still = others.filter { !siblings.isDisjoint(with: $0.shape.slots) }
            let own = home.parts.first { $0.shape.slots.contains(slot) }!.weight / (still.isEmpty ? others : still).total
            let isWithin = place.root == home.root
            let members = isWithin ? place.parts : [LayoutShapePart(weight: 1, shape: place)]
            // If none of them is left, only its place among them says something
            let index = neighbour.map(members.index) ?? min(members.count, saved.slots.prefix { $0 != slot }.count(where: gone.contains))
            let size = members.filter { !siblings.isDisjoint(with: $0.shape.slots) }.total
            return replacing(place, by: home.root!.holding(members, and: slot, at: index, weight: own * size))
        }
        return (self.root ?? root).holding(members, and: slot, at: 0, weight: members.averageWeight) // It was alone
    }

    /// What `root` holds, or the only window.
    private var members: [LayoutShapePart] { root == nil ? [LayoutShapePart(weight: 1, shape: self)] : parts }

    private func replacing(_ part: LayoutShape, by new: LayoutShape) -> LayoutShape {
        if self == part { return new }
        return root?.holding(parts.map { LayoutShapePart(weight: $0.weight, shape: $0.shape.replacing(part, by: new)) }) ?? self
    }

    private func container(of part: LayoutShape) -> LayoutShape? {
        parts.contains { $0.shape == part } ? self : parts.lazy.compactMap { $0.shape.container(of: part) }.first
    }

    /// The innermost first.
    private func containers(of slot: Int) -> [LayoutShape] {
        parts.first { $0.shape.slots.contains(slot) }.map { $0.shape.containers(of: slot) + [self] } ?? []
    }

    private func smallest(with slots: Set<Int>) -> LayoutShape {
        parts.first { slots.isSubset(of: $0.shape.slots) }?.shape.smallest(with: slots) ?? self
    }

    /// The tree with the windows in `arriving` back in their places. `current` is the tree without them, `saved` the one
    /// they come from.
    ///
    /// While nobody has rearranged the windows that are there, the saved tree says where everything goes, and `current`
    /// how large it is. Windows that are not in `saved` stay behind the window they follow now. After that the user's tree
    /// stays, and each window goes to those it was with. `gone` are windows of `saved` that won't come any more.
    public static func bringing(_ arriving: Set<Int>, into current: LayoutShape?, from saved: LayoutShape, root: LayoutRoot, gone: Set<Int> = []) -> LayoutShape? {
        saved.slots.filter(arriving.contains).reduce(current) { current, slot in
            guard let current else { return .slot(slot) }
            let there = current.slots, known = Set(there).intersection(saved.slots)
            func withNew(_ shape: LayoutShape) -> LayoutShape {
                there.filter { !known.contains($0) }.reduce(shape) { $0.adding($1, by: there, root: saved.root ?? root) }
            }
            // Compared as the engine turns containers when a window between them leaves
            if let before = saved.only(known), withNew(before).alternating().hasStructure(of: current.alternating()), let whole = saved.only(known.union([slot])) {
                return withNew(whole).inProportions(of: current)
            }
            return current.returning(slot, from: saved, root: root, gone: gone)
        }
    }
}

extension LayoutRoot {
    fileprivate func holding(_ parts: [LayoutShapePart], and slot: Int, at index: Int, weight: Double) -> LayoutShape {
        var parts = parts
        parts.insert(LayoutShapePart(weight: weight, shape: .slot(slot)), at: index)
        return holding(parts)
    }
}

extension [LayoutShapePart] {
    fileprivate var total: Double { reduce(0) { $0 + $1.weight } }
    fileprivate var averageWeight: Double { isEmpty ? 1 : total / Double(count) }

    /// Where something goes that belongs beside this window.
    fileprivate func index(_ neighbour: Neighbour<Int>?) -> Int {
        guard let neighbour, let index = firstIndex(where: { $0.shape.slots.contains(neighbour.element) }) else { return count }
        return if case .after = neighbour { index + 1 } else { index }
    }
}

public enum Neighbour<Element: Equatable>: Equatable {
    case after(Element), before(Element)

    var element: Element {
        switch self {
            case .after(let element), .before(let element): element
        }
    }
}

extension Array where Element: Hashable {
    /// Where an element of this order belongs among `others`, which may be in another order now: with as many of them in
    /// front of it as here. Nil when this order knows none of them.
    public func neighbour(of element: Element, in others: [Element]) -> Neighbour<Element>? {
        guard let index = firstIndex(of: element) else { return nil }
        let there = Set(others), before = self[..<index].count(where: there.contains)
        let known = others.filter { $0 != element && contains($0) }
        return before == 0 ? known.first.map(Neighbour.before) : .after(known[before - 1])
    }

    /// This list with those of `arriving` that are in `order` where they stand there. Elements that are not in `order`
    /// stay behind the one they follow. When none of the others is left, those that are `gone` count.
    public func bringing(_ arriving: Set<Element>, by order: [Element], gone: Set<Element> = []) -> [Element] {
        var result = self
        for (place, element) in order.enumerated() where arriving.contains(element) && !result.contains(element) {
            switch order.neighbour(of: element, in: result) {
                case .after(let other)?: result.insert(element, at: result.firstIndex(of: other)! + 1)
                case .before(let other)?: result.insert(element, at: result.firstIndex(of: other)!)
                case nil: result.insert(element, at: Swift.min(result.count, order[..<place].count(where: gone.contains)))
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
    /// - Parameters:
    ///   - settled: this workspace's tree as far as its proportions are the user's or the layout's, and not just where
    ///     windows happened to be put.
    ///   - gone: windows of `before` that won't come any more.
    public func bringing(_ arriving: Set<UInt64>, from before: SavedWorkspace, portrait: Bool, settled: LayoutShape?, gone: Set<UInt64> = []) -> SavedWorkspace {
        var result = self
        // A free tree has its order in itself
        let places = layout != nil && before.layout == nil ? (before.whole ?? before.tree)?.slots.map(UInt64.init) ?? [] : before.order
        result.order = order.bringing(arriving, by: places, gone: gone)
        result.recent = recent.bringing(arriving, by: before.recent, gone: gone)
        guard keeps else { return result }
        let isSameLayout = before.layout == layout
        func brought(into tree: LayoutShape?, from saved: LayoutShape) -> LayoutShape? {
            let coming = Set(saved.slots).intersection(arriving.map(Int.init))
            if let layout {
                let tiled = coming.union(tree?.slots ?? [])
                let windows = result.order.map(Int.init).filter(tiled.contains)
                // A layout chosen since has its own proportions
                if windows.count == tiled.count,
                   let shape = layout.shape(of: windows, portrait: portrait, inProportionsOf: isSameLayout ? [saved, settled] : [settled]) { return shape }
            }
            return LayoutShape.bringing(coming, into: tree, from: saved, root: root, gone: Set(gone.map(Int.init)))
        }
        if let whole = before.whole ?? (whole == nil ? nil : before.tree) { result.whole = brought(into: self.whole ?? tree, from: whole) }
        if let saved = before.tree { result.tree = brought(into: tree, from: saved) }
        // The outermost container is the one it was, or there is one window at most: it doesn't say
        if layout == nil, result.tree?.root == nil || result.tree?.root == before.tree?.root {
            (result.root, result.followsDisplay) = (before.root, before.followsDisplay)
        } else if layout == nil, tree?.root == nil, let root = result.tree?.root {
            // Only the windows of a container further in are here yet. It keeps its direction, or it would count as rearranged
            // when the others come
            (result.root, result.followsDisplay) = (root, false)
        }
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
        for (name, windows) in Dictionary(grouping: missing, by: \.workspace).sorted(by: { $0.key < $1.key }) {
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
