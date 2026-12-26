import AppKit
import Common
import Strip

// WorkspaceMenu extension: layouts the engine keeps.
//
// A tiling workspace either has a free tree (stock AeroSpace: the user and the config decide its shape) or a
// shaped layout: a `LayoutRecipe` such as Main and stack. In a shaped workspace the engine keeps the tiling tree
// in the recipe's shape on every layout pass. Windows keep an order (`slotOrders`): slot 0 is the main slot of
// layouts that have one, new windows join at the end, and a window that leaves and comes back (floated and
// tiled again, native fullscreen) gets its place back while it stays in the workspace.
//
// The pass only changes the tree. Frames are applied by the layout that follows it in the same refresh, so a new
// window appears in its slot without first showing up somewhere else. When the tree already has the shape,
// nothing changes, so the weights the user resized are kept and the pass never fights itself.

public enum WorkspaceMenuTilingLayout: Equatable, Sendable {
    /// Stock AeroSpace: the tree is the user's.
    case free
    /// The engine keeps the tree in this recipe's shape.
    case shaped(LayoutRecipe)
    /// Columns on a strip that can be wider than the display (StripWorkspace.swift).
    case scrolling
}

@MainActor private var defaultTilingLayout: WorkspaceMenuTilingLayout = .free
@MainActor private var workspaceTilingLayoutTable: [String: WorkspaceMenuTilingLayout] = [:]
/// Window order of each shaped workspace: index i holds slot i's window. Only ids of windows still in the
/// workspace are kept.
@MainActor var slotOrders: [String: [OpaqueWindowId]] = [:]
/// The recipe and display shape each workspace was last brought into. A different one is a new layout: its own
/// proportions replace the old tree's, even where the old tree happens to have the same structure.
@MainActor private var conformedRecipes: [String: ConformedRecipe] = [:]
/// The windows each shaped workspace tiled after its last pass. A window missing from it arrived since (opened,
/// moved in, or tiled again after floating), so its weight is AeroSpace's guess, not the user's.
@MainActor private var conformedWindows: [String: Set<OpaqueWindowId>] = [:]

/// How each shaped workspace shares its length among the parts at the top level, by the number of parts, since it has the layout.
/// Centered main has two parts with two windows and three with more: a third window that opens and closes leaves the
/// two as they were.
@MainActor private var knownShares: [String: KnownShares] = [:]

private struct KnownShares {
    /// The number of parts after the last pass
    var last = 0
    var byCount: [Int: [Double]] = [:]
    /// Somebody has changed them since the layout was chosen.
    var areResized = false
}

private struct ConformedRecipe: Equatable {
    let recipe: LayoutRecipe
    let portrait: Bool
}

/// Installs which tiling workspaces keep a layout. Workspaces not listed use `default`. Changes take effect at the
/// next layout pass; call it inside workspaceMenuSession for an immediate relayout.
@MainActor public func workspaceMenuSetTilingLayouts(
    default layout: WorkspaceMenuTilingLayout,
    workspaces: [String: WorkspaceMenuTilingLayout],
) {
    for workspace in Workspace.all where tilingLayout(of: workspace.name) != (workspaces[workspace.name] ?? layout) {
        // A free tree has no order. Coming back to a layout starts again from where the windows are.
        if (workspaces[workspace.name] ?? layout) == .free { slotOrders.removeValue(forKey: workspace.name) }
    }
    defaultTilingLayout = layout
    workspaceTilingLayoutTable = workspaces
}

/// Changes one workspace's layout, as a command does. The host hears about it through `workspaceMenuTilingLayoutChosen`.
@MainActor func setTilingLayout(_ layout: WorkspaceMenuTilingLayout, for name: String) {
    if layout == .free { slotOrders.removeValue(forKey: name) }
    workspaceTilingLayoutTable[name] = layout
}

/// Makes the next layout pass use the layout's own proportions again, as `balance-sizes` asks.
@MainActor func forgetConformedProportions(_ name: String) {
    conformedRecipes.removeValue(forKey: name)
    knownShares.removeValue(forKey: name)
}

@MainActor func tilingLayout(of workspace: String) -> WorkspaceMenuTilingLayout {
    workspaceTilingLayoutTable[workspace] ?? defaultTilingLayout
}

@MainActor func resetTilingLayoutsForTests() {
    defaultTilingLayout = .free
    workspaceTilingLayoutTable = [:]
    slotOrders = [:]
    strips = [:]
    conformedRecipes = [:]
    knownShares = [:]
    conformedWindows = [:]
}

/// Forgets everything kept for a workspace, as when it stops keeping a layout or no longer exists.
@MainActor private func forgetConformState(_ name: String) {
    slotOrders.removeValue(forKey: name)
    conformedRecipes.removeValue(forKey: name)
    knownShares.removeValue(forKey: name)
    conformedWindows.removeValue(forKey: name)
}

/// A native tab takes over another one's slot (NativeTabs.swift). `order` and `strip` are from before the old tab closed.
@MainActor func replaceSlot(_ old: OpaqueWindowId, by new: OpaqueWindowId, _ name: String, order before: [OpaqueWindowId]?,
                            strip: ColumnStrip?) {
    strips[name]?.strip.replace(old.rawId, by: new.rawId, before: strip)
    renameInPan(old.rawId, new.rawId)
    RowGlides.shared.rename(old.rawId, new.rawId)
    if var order = slotOrders[name] {
        order.removeAll { $0 == new }
        if let index = order.firstIndex(of: old) {
            order[index] = new
            order.append(old)
        } else if let index = before?.filter({ $0 != new }).firstIndex(of: old) {
            order.insert(new, at: min(index, order.count))
        }
        slotOrders[name] = order
    }
    noteReplaced(old, by: new, name)
}

/// The new window has the place of the old one and its size, so it isn't new to the tree.
@MainActor func noteReplaced(_ old: OpaqueWindowId, by new: OpaqueWindowId, _ name: String) {
    if conformedWindows[name]?.remove(old) != nil { conformedWindows[name]?.insert(new) }
}

/// The tree was put back as it was: these windows are not new to it.
@MainActor func noteConformed(_ name: String, _ windows: Set<OpaqueWindowId>) {
    if conformedWindows[name] != nil { conformedWindows[name] = windows }
}

/// The slot order of a workspace, for the host and for tests.
@MainActor public func workspaceMenuSlotOrder(_ name: String) -> [UInt64] {
    if let strip = scrollingStrip(of: name) { return strip.orderWithAway }
    return (slotOrders[name] ?? []).map(\.rawId)
}

/// Keeps every shaped tiling workspace in its layout's shape. Runs in each layout pass, after the window modes
/// are enforced and before any frame is applied.
@MainActor func conformWorkspaceLayouts() {
    let names = Set(Workspace.all.map(\.name))
    // A workspace that was garbage-collected and later recreated under the same name starts afresh.
    for name in Set(slotOrders.keys).union(conformedRecipes.keys).union(conformedWindows.keys) where !names.contains(name) {
        forgetConformState(name)
    }
    if !SavedPlaces.shared.isWaiting { strips = strips.filter { names.contains($0.key) } } // Else its windows may still come back
    for workspace in Workspace.all where !workspace.isPannedBeforeTabsAreKnown { workspace.conformToLayout() }
    noteWorkspaceWindowSets()
    workspaceMenuArrangementNoted?()
}

extension Workspace {
    @MainActor func conformToLayout() {
        if floatsByMode {
            forgetConformState(name)
            strips[name]?.isWaiting = true
            return
        }
        switch tilingLayout(of: name) {
            case .free:
                forgetConformState(name)
                strips[name]?.isCurrent = false
            case .shaped(let recipe): conform(to: recipe)
            case .scrolling:
                let order = slotOrders[name]
                forgetConformState(name)
                conformToStrip(order: order)
        }
    }

    @MainActor private func conform(to recipe: LayoutRecipe) {
        // Closing a window leaves empty or one-child containers until the next normalization. Do it now, so the
        // tree is compared in its normal form.
        normalizeContainers()
        let root = rootTilingContainer
        let live = root.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }

        let present = Set(allLeafWindowsRecursive.map(\.windowId))
        let stripOrder = takeStripOrder()
        var order = (slotOrders[name] ?? stripOrder ?? seedSlotOrder(live, recipe)).filter(present.contains)
        let known = Set(order)
        order += live.map(\.windowId).filter { !known.contains($0) } // New windows join at the end
        slotOrders[name] = order
        let settledIds = conformedWindows[name] ?? []
        conformedWindows[name] = Set(live.map(\.windowId))

        let byId = Dictionary(live.map { ($0.windowId, $0) }, uniquingKeysWith: { first, _ in first })
        let windows = order.compactMap { byId[$0] }
        guard let shape = recipe.shape(windows.count, portrait: isPortrait) else { return }
        let applied = ConformedRecipe(recipe: recipe, portrait: isPortrait)
        let sameLayout = conformedRecipes[name] == applied
        conformedRecipes[name] = applied
        // A window that arrived since the last pass carries a weight AeroSpace guessed, even where the structure
        // already matches; rebuilding gives it its slot's share.
        let arrived = windows.contains { !settledIds.contains($0.windowId) }
        let kept = sameLayout ? knownShares[name] ?? KnownShares() : KnownShares()
        let count = shape.topWeights.count
        // With another number of parts the weights in the tree are what a part that is gone has left to the others
        let hasOtherParts = kept.last != 0 && kept.last != count
        if !sameLayout || arrived || hasOtherParts || !root.matches(shape, windows) {
            rebuild(root, shape, windows, keepingProportions: sameLayout && (!hasOtherParts || kept.areResized && kept.byCount[count] == nil),
                    otherwise: kept.byCount[count], settled: settledIds)
        }
        noteShares(kept, shape)
    }

    /// `kept` with the shares in the tree. `shape`: the layout's own.
    @MainActor private func noteShares(_ kept: KnownShares, _ shape: LayoutShape) {
        var kept = kept
        let count = shape.topWeights.count, root = rootTilingContainer
        // With one window there is nothing to share, and the layout begins again
        if count < 2 { knownShares[name] = nil; return }
        let weights = root.inhabitedChildren.map { Double($0.getWeight(root.orientation)) }
        guard weights.count == count, weights.allSatisfy({ $0 > 0 }) else { return }
        let shares = weights.map { $0 / weights.reduce(0, +) }, own = shape.topWeights.map { $0 / shape.topWeights.reduce(0, +) }
        kept.areResized = zip(shares, own).contains { abs($0 - $1) > 0.005 }
        kept.byCount[count] = shares
        kept.last = count
        knownShares[name] = kept
    }

    @MainActor var isPortrait: Bool { nodeMonitorInfo?.autoRootOrientation == .v }

    /// The tree as far as its sizes are the kept layout's or the user's. A window that arrived since the last pass has a
    /// weight AeroSpace guessed.
    @MainActor var settledShape: LayoutShape? {
        guard let recipe = keptRecipe, conformedRecipes[name] == ConformedRecipe(recipe: recipe, portrait: isPortrait),
              let settled = conformedWindows[name] else { return nil }
        return tilingShape(settled.contains)
    }

    /// Gives the windows the order, tree and recency worked out for them (SavedPlaces.swift). Tiled windows it doesn't
    /// name go to the end.
    @MainActor func take(_ target: SavedWorkspace) {
        let windows = Dictionary(allLeafWindowsRecursive.map { ($0.windowId.rawId, $0) }, uniquingKeysWith: { first, _ in first })
        if !floatsByMode {
            let recipe = keptRecipe
            if recipe != nil { slotOrders[name] = target.order.map(OpaqueWindowId.init) }
            let root = rootTilingContainer
            root.layout = target.root.accordion ? .accordion : .tiles
            root.changeOrientation(target.root.vertical ? .v : .h)
            var tiled: [Window] = []
            let shape = target.tree?.renamed { id in
                guard let window = windows[UInt64(id)], window.parent is TilingContainer else { return nil }
                tiled.append(window)
                return tiled.count - 1
            }
            if let shape { rebuild(root, shape, tiled, keepingProportions: false, settled: []) }
            if let recipe {
                let applied = ConformedRecipe(recipe: recipe, portrait: isPortrait)
                // The tree brings its own. Windows of hidden apps may join it for a moment after a restart, and leave again
                let kept = conformedRecipes[name] == applied ? knownShares[name] ?? KnownShares() : KnownShares()
                conformedRecipes[name] = applied
                knownShares[name] = kept
                if let own = recipe.shape(tiled.count, portrait: isPortrait) { noteShares(kept, own) }
                knownShares[name]?.last = 0
                conformedWindows[name] = Set(tiled.map(\.windowId))
            } else {
                root.autoRootOrientation = target.followsDisplay ? root.orientation : nil
                alignAutoRootOrientationWithMonitorShape()
                noteTilingLayoutKept(self)
            }
        }
        for id in target.recent.reversed() { windows[id]?.markAsMostRecentChild() }
    }

    /// The first order for a workspace that starts keeping a layout: windows go to the slot nearest to where they
    /// were last laid out. Windows the engine never laid out follow, in tree order.
    @MainActor private func seedSlotOrder(_ live: [Window], _ recipe: LayoutRecipe) -> [OpaqueWindowId] {
        guard let monitor = nodeMonitorInfo else { return live.map(\.windowId) }
        let area = monitor.visibleRectPaddedByOuterGaps
        let placed = live.filter { $0.lastAppliedLayoutPhysicalRect != nil }
        let rest = live.filter { $0.lastAppliedLayoutPhysicalRect == nil }
        guard placed.count > 1, area.width > 0, area.height > 0 else { return live.map(\.windowId) }
        let positions = placed.map { window in
            let rect = window.lastAppliedLayoutPhysicalRect!
            return (id: window.windowId, x: (rect.topLeftX - area.topLeftX) / area.width, y: (rect.topLeftY - area.topLeftY) / area.height)
        }
        guard let order = recipe.order(of: positions, portrait: isPortrait) else { return live.map(\.windowId) }
        return order + rest.map(\.windowId)
    }

    /// Rebuilds the tiling tree in the given shape. Windows that are not alive (closed, on another macOS Space)
    /// stay in the root so they can come back; they take no space. Focus history is kept. `known`: the shares of the parts if
    /// the tree's are not kept, else the shape's own.
    @MainActor func rebuild(_ root: TilingContainer, _ shape: LayoutShape, _ windows: [Window],
                            keepingProportions: Bool = false, otherwise known: [Double]? = nil, settled settledIds: Set<OpaqueWindowId> = []) {
        // Keep the user's proportions at the top level when it keeps its direction and number of parts, so a
        // widened main window stays wide as windows come and go. Only children whose settled windows all belong to
        // the part they map to count: a window that arrived this pass (new, moved in, tiled again after
        // floating) has a weight AeroSpace guessed, and a child holding other windows has another part's share.
        // A child counts when it holds windows that were tiled at the last pass. A window that arrived inside a
        // container (AeroSpace binds new windows next to the focused one) has a weight within that container, not
        // the child's top-level share, so it doesn't disqualify the child; a child that *is* an arrived window does.
        func settledWindows(_ child: TreeNode) -> Set<OpaqueWindowId> {
            Set(child.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited && settledIds.contains($0.windowId) }.map(\.windowId))
        }
        let settled = root.inhabitedChildren.filter { !settledWindows($0).isEmpty }
        let treeShares: [CGFloat]? = switch shape {
            case .tiles(let vertical, let parts)
                where keepingProportions && root.layout == .tiles && root.orientation == (vertical ? .v : .h)
                && settled.count == parts.count
                && zip(settled, parts).allSatisfy({ child, part in
                    settledWindows(child).isSubset(of: part.shape.slots.map { windows[$0].windowId })
                }):
                settled.map { $0.getWeight(root.orientation) }
            default: nil
        }
        let keptShares = treeShares ?? known?.map { CGFloat($0) }
        let liveIds = Set(windows.map(\.windowId))
        let resting = root.allLeafWindowsRecursive.filter { !liveIds.contains($0.windowId) }
        for window in root.allLeafWindowsRecursive { window.unbindFromParent() }
        for container in root.children { container.unbindFromParent() }

        let area = nodeMonitorInfo?.visibleRectPaddedByOuterGaps
        let size = CGSize(width: area?.width ?? 1000, height: max(1, (area?.height ?? 1000) - 1)) // As layoutWorkspace
        root.autoRootOrientation = nil // The layout decides the direction, also when the display turns
        switch shape {
            case .slot(let index):
                windows[index].bind(to: root, adaptiveWeight: root.orientation == .h ? size.width : size.height, index: INDEX_BIND_LAST)
            case .tiles(let vertical, var parts):
                root.layout = .tiles
                root.changeOrientation(vertical ? .v : .h)
                if let keptShares, keptShares.count == parts.count, keptShares.allSatisfy({ $0 > 0 }) {
                    for i in parts.indices { parts[i].weight = Double(keptShares[i]) }
                }
                build(parts, vertical: vertical, in: root, size: size, windows)
            case .accordion(let vertical, let children):
                root.layout = .accordion
                root.changeOrientation(vertical ? .v : .h)
                for child in children { child.bind(into: root, weight: vertical ? size.height : size.width, size: size, windows) }
        }
        for window in resting { window.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST) }
    }
}

extension LayoutShape {
    /// What the parts at the top level share its length by. Empty if they don't lie side by side.
    fileprivate var topWeights: [Double] { if case .tiles(_, let parts) = self { parts.map(\.weight) } else { [] } }

    /// Binds this shape's windows (and containers) as the last child of `parent`.
    @MainActor fileprivate func bind(into parent: TilingContainer, weight: CGFloat, size: CGSize, _ windows: [Window]) {
        switch self {
            case .slot(let index):
                windows[index].bind(to: parent, adaptiveWeight: weight, index: INDEX_BIND_LAST)
            case .tiles(let vertical, let parts):
                let container = TilingContainer(parent: parent, adaptiveWeight: weight, vertical ? .v : .h, .tiles, index: INDEX_BIND_LAST)
                build(parts, vertical: vertical, in: container, size: size, windows)
            case .accordion(let vertical, let children):
                let container = TilingContainer(parent: parent, adaptiveWeight: weight, vertical ? .v : .h, .accordion, index: INDEX_BIND_LAST)
                for child in children { child.bind(into: container, weight: vertical ? size.height : size.width, size: size, windows) }
        }
    }
}

/// Binds tiles children with weights in points, the unit AeroSpace's layout uses: each child's share of the
/// container's length along its direction.
@MainActor private func build(_ parts: [LayoutShapePart], vertical: Bool, in container: TilingContainer, size: CGSize, _ windows: [Window]) {
    let total = parts.reduce(0) { $0 + $1.weight }
    guard total > 0 else { return }
    for part in parts {
        let share = CGFloat(part.weight / total)
        let childSize = vertical ? CGSize(width: size.width, height: size.height * share) : CGSize(width: size.width * share, height: size.height)
        part.shape.bind(into: container, weight: vertical ? childSize.height : childSize.width, size: childSize, windows)
    }
}

extension TreeNode {
    /// Whether this node already has the shape, with the windows in their slots. Only inhabited children count.
    @MainActor func matches(_ shape: LayoutShape, _ windows: [Window]) -> Bool {
        if let root = self as? TilingContainer, root.isRootContainer, case .slot = shape {
            guard let only = root.inhabitedChildren.singleOrNil() else { return false }
            return only.matches(shape, windows)
        }
        switch shape {
            case .slot(let index):
                return self === windows[index]
            case .tiles(let vertical, let parts):
                guard let container = self as? TilingContainer, container.layout == .tiles,
                      container.orientation == (vertical ? .v : .h) else { return false }
                let children = container.inhabitedChildren
                return children.count == parts.count && zip(children, parts).allSatisfy { $0.matches($1.shape, windows) }
            case .accordion(let vertical, let shapes):
                guard let container = self as? TilingContainer, container.layout == .accordion,
                      container.orientation == (vertical ? .v : .h) else { return false }
                let children = container.inhabitedChildren
                return children.count == shapes.count && zip(children, shapes).allSatisfy { $0.matches($1, windows) }
        }
    }

    /// Every window below this node, the one used last first.
    @MainActor var windowsByRecency: [Window] { allLeafWindowsRecursive.sorted { $0.usedAt > $1.usedAt } }
}
