import AppKit
import Common

// WorkspaceMenu extension: what tiling commands mean in a workspace that keeps a layout (LayoutConform.swift).
//
// The layout owns the tree's shape there, so commands that would reshape the tree act on the layout instead:
//   move / swap / drag a window   swap two windows' slots
//   layout tiles|accordion|h|v    choose Columns, Rows, Maximize all or the other direction
//   join-with, split              the user takes the tree over: the workspace becomes a free tree
//   balance-sizes                 the layout's own proportions again
// The engine applies the change at once and reports it with `workspaceMenuTilingLayoutChosen`, so the host can
// store it.

/// Called when a command changed which layout a tiling workspace keeps. Installed by the host.
@MainActor public var workspaceMenuTilingLayoutChosen: (@MainActor (_ workspace: String, _ layout: WorkspaceMenuTilingLayout) -> Void)? = nil

/// Called when the set of windows in a workspace changed (opened, closed, moved in or out). Installed by the host.
@MainActor public var workspaceMenuWorkspaceWindowsChanged: (@MainActor (_ workspace: String) -> Void)? = nil
@MainActor private var workspaceWindowSets: [String: Set<OpaqueWindowId>] = [:]
/// The first pass only records what each workspace holds; after it every change is reported.
@MainActor private var workspaceWindowSetsSeeded = false

extension Workspace {
    /// The recipe this workspace keeps, when it is a tiling workspace that keeps one.
    @MainActor var keptRecipe: LayoutRecipe? {
        guard !floatsByMode, case .shaped(let recipe) = tilingLayout(of: name) else { return nil }
        return recipe
    }

    /// Changes the layout this workspace keeps and tells the host.
    @MainActor func chooseTilingLayout(_ layout: WorkspaceMenuTilingLayout) {
        setTilingLayout(layout, for: name)
        workspaceMenuTilingLayoutChosen?(name, layout)
    }
}

/// Swaps two windows' slots when they are in the same workspace that keeps a layout. `swapWindows` calls it,
/// so the swap command and dropping a window on another one keep the slot order in step with the tree.
@MainActor func swapSlots(_ first: Window, _ second: Window) {
    if let workspace = first.scrollingWorkspace, workspace === second.nodeWorkspace {
        workspace.conformToLayout()
        strips[workspace.name]?.strip.swap(first.windowId.rawId, second.windowId.rawId) // The caller swaps them in the tree
        return
    }
    guard let workspace = first.nodeWorkspace, workspace === second.nodeWorkspace,
          workspace.keptRecipe != nil, var order = slotOrders[workspace.name],
          let i = order.firstIndex(of: first.windowId), let j = order.firstIndex(of: second.windowId)
    else { return }
    order.swapAt(i, j)
    slotOrders[workspace.name] = order
}

/// Two tiled windows of different workspaces take each other's places. False if one of them has no tile of its own now.
@MainActor func swapAcrossWorkspaces(_ first: Window, _ second: Window) -> Bool {
    guard let one = first.nodeWorkspace, let other = second.nodeWorkspace, one !== other,
          first.parent is TilingContainer, second.parent is TilingContainer, !first.isFullscreen, !second.isFullscreen
    else { return false }
    for (workspace, old, new) in [(one, first, second), (other, second, first)] {
        slotOrders[workspace.name] = slotOrders[workspace.name]?.map { $0 == old.windowId ? new.windowId : $0 }
        noteReplaced(old.windowId, by: new.windowId, workspace.name)
        strips[workspace.name]?.strip.renumber { $0 == old.windowId.rawId ? new.windowId.rawId : $0 }
    }
    swapWindows(mruDominant: first, second)
    return true
}

/// `move <direction>` in a workspace that keeps a layout: swap with the nearest window in that direction.
/// Returns nil when there is none, so the command can fall back to its usual boundary handling.
/// In a scrolling workspace the strip knows what moving means.
@MainActor func moveBySwappingSlots(_ window: Window, _ direction: CardinalDirection) -> Bool? {
    if let workspace = window.scrollingWorkspace { return moveInStrip(window, direction, workspace) }
    guard let workspace = window.nodeWorkspace, case let seen = Surroundings(window, in: workspace).look(direction), var target = seen.window else { return nil }
    if let back = DisplayPath.shared.swappedWith(window, direction), let (parent, index) = seen.neighbour,
       let other = parent.children[index].allLeafWindowsRecursive.first(where: { $0.windowId == back && $0.lifeStatus.isInhabited }) { target = other }
    DisplayPath.shared.swapped(window, target, direction)
    swapWindows(mruDominant: window, target)
    return true
}

/// `layout …` in a workspace that keeps a layout chooses a layout instead of reshaping the tree. Returns false when
/// nothing changes.
@MainActor func applyLayoutDescriptions(_ requested: [LayoutCmdArgs.LayoutDescription], to workspace: Workspace) -> Bool {
    guard let recipe = workspace.keptRecipe else { return false }
    let portrait = workspace.isPortrait
    let stacked = recipe.isStacked(portrait: portrait)
    func matches(_ description: LayoutCmdArgs.LayoutDescription) -> Bool {
        switch description {
            case .tiles: recipe != .maximize
            case .accordion, .h_accordion, .v_accordion: recipe == .maximize
            case .horizontal: stacked == false
            case .vertical: stacked == true
            case .h_tiles: recipe != .maximize && stacked != true
            case .v_tiles: recipe != .maximize && stacked == true
            case .tiling, .floating: true
        }
    }
    guard let target = requested.first(where: { !matches($0) }) ?? requested.first else { return false }
    // A toggle (⌥\, `layout horizontal vertical`) turns like ⇆: back in the display's direction it follows the
    // display again. A command naming one direction keeps that direction fixed.
    let other: () -> LayoutRecipe? = requested.count > 1
        ? { recipe.turned(portrait: portrait) } : { recipe.flipped(portrait: portrait) }
    let chosen: LayoutRecipe? = switch target {
        case .accordion, .h_accordion, .v_accordion: .maximize
        case .tiles: recipe == .maximize ? .columns : recipe
        case .h_tiles: recipe == .maximize ? .columns : stacked == true ? other() : recipe
        case .v_tiles: recipe == .maximize ? .rows : stacked == false ? other() : recipe
        case .horizontal: stacked == true ? other() : recipe
        case .vertical: stacked == false ? other() : recipe
        case .tiling, .floating: recipe
    }
    guard let chosen, chosen != recipe else { return false }
    workspace.chooseTilingLayout(.shaped(chosen))
    return true
}

/// Puts the focused window in the main slot (slot 0) of its workspace's layout. The next layout pass moves it.
@MainActor public func workspaceMenuPromoteFocusedWindow() -> Bool {
    // A floating window keeps its slot id but has no tile to move until it tiles again.
    guard let window = globalFocus.windowOrNil, window.parent is TilingContainer,
          let workspace = window.nodeWorkspace, workspace.keptRecipe != nil,
          var order = slotOrders[workspace.name], let index = order.firstIndex(of: window.windowId), index != 0
    else { return false }
    order.remove(at: index)
    order.insert(window.windowId, at: 0)
    slotOrders[workspace.name] = order
    return true
}

/// The first slot order of a workspace whose floating windows are about to tile: each window goes to the slot
/// nearest to where it floats. Positions are fractions of the workspace, top-left origin.
@MainActor func seedSlotOrderFromFloating(_ workspace: Workspace, _ positions: [(id: OpaqueWindowId, x: CGFloat, y: CGFloat)]) {
    if tilingLayout(of: workspace.name) == .scrolling, strips[workspace.name] == nil {
        slotOrders[workspace.name] = positions.sorted { ($0.x, $0.y) < ($1.x, $1.y) }.map(\.id) // Columns from left to right
        return
    }
    guard let recipe = workspace.keptRecipe, slotOrders[workspace.name] == nil, positions.count > 1,
          let order = recipe.order(of: positions, portrait: workspace.isPortrait) else { return }
    slotOrders[workspace.name] = order
}

/// Reports workspaces whose windows changed since the last layout pass: windows opened, closed, moved in or out,
/// including a workspace created for a window moved there and one collected after losing its last window. The
/// very first pass only records what each workspace holds.
@MainActor func noteWorkspaceWindowSets() {
    var seen: Set<String> = []
    for workspace in Workspace.all {
        seen.insert(workspace.name)
        let ids = Set(workspace.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }.map(\.windowId))
        let before = workspaceWindowSets.updateValue(ids, forKey: workspace.name) ?? []
        if workspaceWindowSetsSeeded, before != ids { workspaceMenuWorkspaceWindowsChanged?(workspace.name) }
    }
    for (name, before) in workspaceWindowSets where !seen.contains(name) {
        workspaceWindowSets.removeValue(forKey: name)
        if workspaceWindowSetsSeeded, !before.isEmpty { workspaceMenuWorkspaceWindowsChanged?(name) }
    }
    workspaceWindowSetsSeeded = true
}

/// A native tab took over another one's place: the workspace still holds the same window.
@MainActor func replaceInWindowSet(_ old: OpaqueWindowId, by new: OpaqueWindowId, _ name: String) {
    if workspaceWindowSets[name]?.remove(old) != nil { workspaceWindowSets[name]?.insert(new) }
}

@MainActor func resetWorkspaceWindowSetsForTests() {
    workspaceWindowSets = [:]
    workspaceWindowSetsSeeded = false
    workspaceMenuTilingLayoutChosen = nil
    workspaceMenuWorkspaceWindowsChanged = nil
}
