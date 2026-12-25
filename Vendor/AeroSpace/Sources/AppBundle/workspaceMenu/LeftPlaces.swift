import Common

/// WorkspaceMenu: a window that comes back from native fullscreen, from the Dock or with its hidden app goes back to its own
/// place. While it is away the tree has none for it, so this keeps each workspace as it is with those windows in it. What
/// becomes of a place when the others change meanwhile: Common/workspaceMenu/SavedShape.swift.
@MainActor
enum LeftPlaces {
    private struct Place {
        /// The workspace with all its windows.
        var whole: SavedWorkspace
        /// Its tree without those that are away. As long as it stays like that, the others have only shared the space, and get
        /// their sizes back too.
        var rest: LayoutShape?
        /// The shape of the display at that time.
        var isPortrait: Bool
    }

    private static var places: [String: Place] = [:]

    static func resetForTests() { places = [:] }

    // MARK: Leaving and coming back

    static func leave(_ window: Window, from workspace: Workspace, to parent: NonLeafTreeNodeObject) {
        defer { if window.parent !== parent { window.bind(to: parent, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST) } }
        guard window.layoutReason == .standard, let kind = window.windowParentCases?.kind else { return }
        let whole = whole(workspace)
        forget(window.windowId)
        window.layoutReason = .macos(prevParentKind: kind)
        window.bind(to: parent, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        remember(whole, workspace)
    }

    /// Right before each layout, also a command's: another window has the focus by now, and a maximized one of these would no
    /// longer be maximized. No app has to be asked for it.
    static func leaveHiddenApps() {
        for workspace in Workspace.all {
            for window in workspace.allLeafWindowsRecursive where window.layoutReason == .standard && window.lifeStatus != .dead && window.isOfHiddenApp {
                leave(window, from: workspace, to: workspace.macOsNativeHiddenAppsWindowsContainer)
            }
        }
    }

    /// `layOut` puts the window into the layout, and returns whether it has.
    static func comeBack(_ window: Window, to workspace: Workspace, _ layOut: () async throws -> Bool) async throws {
        let id = window.windowId.rawId, place = place(workspace)
        let whole = whole(workspace), (now, settled) = now(workspace)
        guard try await layOut() else { return }
        window.layoutReason = .standard
        guard let place, place.whole.recent.contains(id) else { return forget(window.windowId) }
        var target = now.bringing([id], from: place.whole, portrait: workspace.isPortrait, settled: settled, gone: gone(place.whole, workspace))
        if window.parent is TilingContainer, target.tree?.slots.contains(Int(id)) == true {
            target.recent = SavedWorkspace(workspace).recent // It is the one used last
            workspace.take(target)
        } else if let order = slotOrders[workspace.name] {
            slotOrders[workspace.name] = order.map(\.rawId).bringing([id], by: place.whole.order).map(OpaqueWindowId.init)
        }
        remember(whole, workspace)
    }

    /// Of several that come back at once the one that was used last is the last, so that it still is afterwards.
    static func inOrder(_ windows: [Window]) -> [Window] {
        let ranks = Dictionary(places.values.flatMap { $0.whole.recent.enumerated().map { ($1, $0) } }, uniquingKeysWith: min)
        func rank(_ window: Window) -> Int { ranks[window.windowId.rawId] ?? .max }
        return windows.enumerated().sorted { (rank($1.element), $0.offset) < (rank($0.element), $1.offset) }.map(\.element)
    }

    /// Another tab shows in its window.
    static func replace(_ old: OpaqueWindowId, by new: OpaqueWindowId) { renumber([old.rawId: new.rawId, new.rawId: old.rawId]) }

    // MARK: Over a restart

    /// What the file says about the workspace, apart from windows that were found but aren't in their places yet.
    static func saved(_ workspace: Workspace, without unplaced: Set<UInt64>) -> SavedWorkspace {
        var result = SavedWorkspace(workspace, without: unplaced)
        if place(workspace) == nil { return result }
        let whole = whole(workspace)
        result.whole = whole.tree?.renamed { unplaced.contains(UInt64($0)) ? nil : $0 }
        if result.layout != nil { result.order = whole.order.filter { !unplaced.contains($0) } }
        result.recent = whole.recent.filter { !unplaced.contains($0) }
        return result
    }

    /// Windows of it are away now, `arriving` among them. The others were already in here.
    static func restore(_ saved: SavedWorkspace, in workspace: Workspace, arriving: Set<UInt64>, portrait: Bool?) {
        var whole = saved
        whole.tree = saved.whole ?? saved.tree
        let away = away(whole, workspace)
        if away.isEmpty || place(workspace) != nil && away.isDisjoint(with: arriving) { return }
        places[workspace.name] = Place(whole: whole, isPortrait: portrait ?? workspace.isPortrait)
        let rest = SavedWorkspace(workspace).tree
        if Set(rest?.slots ?? []) == Set(whole.tree?.slots ?? []).subtracting(away.map(Int.init)) { places[workspace.name]?.rest = rest }
    }

    static func renumber(_ numbers: [UInt64: UInt64]) {
        for (name, place) in places {
            let renumbered = SavedArrangement(workspaces: [place.whole]).renumbered(numbers).workspaces[0]
            places[name] = Place(whole: renumbered, rest: place.rest?.renamed { Int(numbers[UInt64($0)] ?? UInt64($0)) }, isPortrait: place.isPortrait)
        }
    }

    /// The workspace that a window in the Dock was on.
    static func workspace(of window: OpaqueWindowId) -> String? { places.first { $0.value.whole.recent.contains(window.rawId) }?.key }

    // MARK: Remembering

    /// Nil when nothing of it is away.
    private static func place(_ workspace: Workspace) -> Place? {
        guard var place = places[workspace.name], !away(place.whole, workspace).isEmpty else { return nil }
        if place.isPortrait != workspace.isPortrait, place.whole.followsDisplay, let tree = place.whole.tree { // The engine has turned the others
            place.whole.root.vertical.toggle()
            place.whole.tree = tree.alternating(tree.root.map { !$0.vertical })
        }
        return place
    }

    private static func away(_ whole: SavedWorkspace, _ workspace: Workspace) -> Set<UInt64> {
        let containers: [TreeNode] = workspace.children.filter { $0 is MacosFullscreenWindowsContainer || $0 is MacosHiddenAppsWindowsContainer } + [macosMinimizedWindowsContainer]
        return Set(containers.flatMap(\.children).compactMap { ($0 as? Window)?.windowId.rawId }).intersection(whole.recent)
    }

    private static func gone(_ whole: SavedWorkspace, _ workspace: Workspace) -> Set<UInt64> {
        Set(whole.recent).subtracting(away(whole, workspace)).subtracting(SavedWorkspace(workspace).recent)
    }

    /// The workspace without those that are away, and its tree as far as its sizes are the user's or the layout's.
    private static func now(_ workspace: Workspace) -> (SavedWorkspace, settled: LayoutShape?) {
        guard let place = place(workspace) else { return (SavedWorkspace(workspace), workspace.settledShape) }
        var now = SavedWorkspace(workspace, without: away(place.whole, workspace))
        guard let rest = place.rest, now.layout == place.whole.layout, now.tree?.isAbout(rest) == true else { return (now, workspace.settledShape) }
        now.tree = place.whole.tree?.only(Set(rest.slots))
        return (now, nil)
    }

    private static func whole(_ workspace: Workspace) -> SavedWorkspace {
        let (now, settled) = now(workspace)
        guard let place = place(workspace) else { return now }
        return now.bringing(away(place.whole, workspace), from: place.whole, portrait: workspace.isPortrait, settled: settled, gone: gone(place.whole, workspace))
    }

    private static func remember(_ whole: SavedWorkspace, _ workspace: Workspace) {
        places[workspace.name] = nil
        if away(whole, workspace).isEmpty { return }
        let recent = workspace.windowsByRecency // Moving them into other containers changes which one was used last
        workspace.normalizeContainers()
        workspace.conformToLayout()
        for window in recent.reversed() { window.markAsMostRecentChild() }
        places[workspace.name] = Place(whole: whole, rest: SavedWorkspace(workspace).tree, isPortrait: workspace.isPortrait)
    }

    private static func forget(_ window: OpaqueWindowId) {
        for name in places.keys { places[name]?.whole.recent.removeAll { $0 == window.rawId } }
    }
}
