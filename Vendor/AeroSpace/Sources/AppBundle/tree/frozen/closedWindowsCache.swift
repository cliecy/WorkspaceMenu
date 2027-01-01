import AppKit
import Common

/// First line of defence against lock screen
///
/// When you lock the screen, all accessibility API becomes unobservable (all attributes become empty, window id
/// becomes nil, etc.) which tricks AeroSpace into thinking that all windows were closed.
/// That's why every time a window dies AeroSpace caches the "entire world" (unless window is already presented in the cache)
/// so that once the screen is unlocked, AeroSpace could restore windows to where they were
@MainActor private var closedWindowsCache = FrozenWorld(workspaces: [], windowIds: [])

struct FrozenWorkspace: Sendable {
    let name: String
    let rootTilingNode: FrozenContainer
    let floatingWindows: [FrozenWindow]
    let macosUnconventionalWindows: [FrozenWindow]
    let mostRecentWindowId: OpaqueWindowId?
    /// WorkspaceMenu: the columns of a workspace that scrolls.
    let strip: KeptStrip?

    @MainActor init(_ workspace: Workspace) {
        name = workspace.name
        mostRecentWindowId = workspace.mostRecentWindowRecursive?.windowId
        strip = strips[workspace.name]
        rootTilingNode = FrozenContainer(workspace.rootTilingContainer)
        floatingWindows = workspace.floatingWindows.map(FrozenWindow.init)
        macosUnconventionalWindows =
            workspace.macOsNativeHiddenAppsWindowsContainer.children.map { FrozenWindow($0 as! Window) } +
            workspace.macOsNativeFullscreenWindowsContainer.children.map { FrozenWindow($0 as! Window) }
    }
}

@MainActor func cacheClosedWindowIfNeeded() {
    let allWs = Workspace.all
    SavedPlaces.shared.keepHomes(allWs.flatMap(\.allLeafWindowsRecursive)) // Those that return will be new objects
    let allWindowIds = allWs.flatMap { collectAllWindowIdsRecursive($0) }.toSet()
    if allWindowIds.isSubset(of: closedWindowsCache.windowIds) {
        return // already cached
    }
    SavedPlaces.shared.beforeWindowsVanish()
    closedWindowsCache = FrozenWorld(workspaces: allWs.map(FrozenWorkspace.init), windowIds: allWindowIds)
}

/// WorkspaceMenu: `SavedPlaces` takes those out that have closed. If one of them opens again, it is new.
@MainActor var windowsThatMayComeBack: Set<OpaqueWindowId> {
    get { closedWindowsCache.windowIds }
    set { closedWindowsCache.windowIds = newValue }
}

@MainActor func isInClosedWindowsCache(_ windowId: OpaqueWindowId) -> Bool {
    closedWindowsCache.windowIds.contains(windowId)
}

@MainActor func restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: Window) async throws -> Bool {
    if !isInClosedWindowsCache(newlyDetectedWindow.windowId) {
        return false
    }
    // WorkspaceMenu: one window that comes back brings the whole tree back, but not what the displays showed. That may
    // be older than what the user has chosen since, also while other apps are still coming back.
    for frozenWorkspace in closedWindowsCache.workspaces {
        let workspace = SavedPlaces.shared.workspace(frozenWorkspace.name)
        for frozenWindow in frozenWorkspace.floatingWindows + frozenWorkspace.macosUnconventionalWindows { // The latter will get fixed by normalizations
            getWindow(frozenWindow.id)?.bindAsFloatingWindow(to: workspace)
        }
        if let strip = frozenWorkspace.strip { strips[frozenWorkspace.name] = strip }
        let prevRoot = workspace.rootTilingContainer // Save prevRoot into a variable to avoid it being garbage collected earlier than needed
        let potentialOrphans = prevRoot.allLeafWindowsRecursive
        prevRoot.unbindFromParent()
        restoreTreeRecursive(frozenContainer: frozenWorkspace.rootTilingNode, parent: workspace)
        for window in (potentialOrphans - workspace.rootTilingContainer.allLeafWindowsRecursive) {
            _ = try await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
        }
        if let mostRecentWindow = frozenWorkspace.mostRecentWindowId.flatMap(getWindow), mostRecentWindow.nodeWorkspace == workspace {
            mostRecentWindow.markAsMostRecentChild()
        }
    }
    return true
}

/// The windows of the test bench are not `MacWindow`s, and not all of them are in a workspace here.
@MainActor var windowsForTests: [OpaqueWindowId: Window] = [:]

/// Whatever a popup was when the others closed, now it has no place in a workspace.
@MainActor private func getWindow(_ id: OpaqueWindowId) -> Window? {
    if !isInClosedWindowsCache(id) { return nil }
    let window = isUnitTest ? windowsForTests[id] : MacWindow.get(byId: id)
    return window?.parent is MacosPopupWindowsContainer ? nil : window
}

/// WorkspaceMenu: windows that are not back, or that were closed before the screen was locked, are left out. Upstream stops
/// at the first one, and those behind it stay where they were found.
@discardableResult
@MainActor
private func restoreTreeRecursive(frozenContainer: FrozenContainer, parent: NonLeafTreeNodeObject) -> TreeNode? {
    let container = TilingContainer(
        parent: parent,
        adaptiveWeight: frozenContainer.weight,
        frozenContainer.orientation,
        frozenContainer.layout,
        index: INDEX_BIND_LAST,
    )
    let children = frozenContainer.children.map { child -> TreeNode? in
        switch child {
            case .window(let w):
                let window = getWindow(w.id)
                window?.bind(to: container, adaptiveWeight: w.weight, index: INDEX_BIND_LAST)
                return window
            case .container(let c): return restoreTreeRecursive(frozenContainer: c, parent: container)
        }
    }
    if container.children.isEmpty, !container.isRootContainer {
        container.unbindFromParent()
        return nil
    }
    for index in frozenContainer.childIndicesInMruOrder.reversed() { children[index]?.markAsMostRecentChild() }
    return container
}

// Consider the following case:
// 1. Close window
// 2. The previous step lead to caching the whole world
// 3. Change something in the layout
// 4. Lock the screen
// 5. The cache won't be updated because all alive windows are already cached
// 6. Unlock the screen
// 7. The wrong cache is used
//
// That's why we have to reset the cache every time layout changes. The layout can only be changed by running commands
// and with mouse manipulations
@MainActor func resetClosedWindowsCache() {
    closedWindowsCache = FrozenWorld(workspaces: [], windowIds: [])
    RefreshOwner.shared.layoutChanged() // WorkspaceMenu: nor does one that its app doesn't close bring the old sizes back
}
