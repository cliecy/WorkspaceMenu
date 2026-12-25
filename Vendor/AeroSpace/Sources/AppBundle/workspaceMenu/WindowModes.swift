import AppKit
import Common

// WorkspaceMenu extension: per-workspace window management modes.
//
// automatic  Stock AeroSpace tiling.
// on-demand  Normal windows live in the workspace's floating container. AeroSpace never sets their
//            frames, except to hide and unhide them for workspace switching. The host arranges them once
//            when asked and then leaves them alone.
// native     Like on-demand, without arrangement commands.
//
// One engine places every window, so two layout engines never compete. The mode table lives only in
// memory. The host persists it and installs it before initAppBundle() so startup never tiles a window
// that belongs to a floating workspace.

public enum WorkspaceMenuWindowMode: String, Sendable, CaseIterable {
    case automatic
    case onDemand = "on-demand"
    case native
}

@MainActor private var defaultWindowMode: WorkspaceMenuWindowMode = .automatic
@MainActor private var workspaceWindowModes: [String: WorkspaceMenuWindowMode] = [:]
/// Preferred automatic root layouts, such as "v_accordion", keyed by workspace name.
@MainActor private var workspaceTilingLayouts: [String: String] = [:]
/// The root container a preferred tiling layout was last applied to, so a recreated workspace gets it again
/// while later manual `layout` commands are left alone.
@MainActor private var appliedTilingLayouts: [String: (root: WeakTilingContainer, layout: String)] = [:]
/// Normal windows that float only because their workspace is not in automatic mode. Recomputed for
/// on-demand and native workspaces on every layout pass, so it converges whatever path moved a window.
@MainActor private var modeFloatedWindows: Set<OpaqueWindowId> = []
/// Windows AeroSpace classified as dialogs. They are never arranged or tiled by mode changes.
@MainActor private var dialogWindows: Set<OpaqueWindowId> = []
/// Windows the user floated on purpose: toggle floating, `layout floating` or an on-window-detected rule.
/// They stay floating in automatic mode and are not moved by on-demand layouts.
@MainActor private var pinnedWindows: Set<OpaqueWindowId> = []
/// Windows floated on purpose by a person (toggle floating, `layout floating` from a key, the CLI or the host),
/// not by an on-window-detected rule. The host offers to return these to the layout; rule-floated ones stay.
@MainActor private var handFloatedWindows: Set<OpaqueWindowId> = []
/// Windows whose on-window-detected callbacks are running now (`workspaceMenuRulesBegin`), with a depth count,
/// so a float those callbacks request counts as a rule's.
@MainActor private var windowsInRules: [OpaqueWindowId: Int] = [:]

/// Called when a person floats a tiled window, or tiles a floating one, in an automatic workspace: from a key,
/// the CLI, the host or toggle floating, never from a rule, a mode change or for a dialog. Installed by the host,
/// which announces it, naming the toggle key when the window is the focused one. Runs before the window moves.
@MainActor public var workspaceMenuWindowFloatingChanged: (@MainActor (_ windowId: UInt64, _ app: String, _ floating: Bool, _ focused: Bool) -> Void)? = nil

/// Arrangeable floating windows already seen in each on-demand workspace, so startup and mode switches do
/// not rearrange existing windows while newly opened or moved-in windows can auto-snap to the layout.
@MainActor private var knownOnDemandWindows: [String: Set<OpaqueWindowId>] = [:]
/// Pre-fullscreen frames for floating windows toggled with `fullscreen` (e.g. Option+F), so pressing
/// fullscreen a second time restores the window cleanly without triggering on-demand auto-snap.
@MainActor private var floatingFullscreenRestoreFrames: [OpaqueWindowId: CGRect] = [:]

/// Called when a visible on-demand workspace gains a new arrangeable window. Installed by the host.
@MainActor public var workspaceMenuOnDemandWindowAdded: (@MainActor (_ workspace: String) -> Void)? = nil

/// Called when a workspace lands on a monitor of the other shape (landscape ⇄ portrait), for example after a
/// display is unplugged, the lid is closed, the Mac wakes or `move-workspace-to-monitor`. Installed by the host,
/// so layouts that follow the screen can follow the new shape.
@MainActor public var workspaceMenuWorkspaceShapeChanged: (@MainActor (_ workspace: String) -> Void)? = nil
/// The monitor shape each workspace was last seen on, by the same rule as `default-root-container-orientation = 'auto'`
@MainActor private var workspaceMonitorShapes: [String: Orientation] = [:]

/// Reports visible workspaces whose monitor shape changed since they were last seen. The first sighting only
/// records the shape. Hidden workspaces are reported once they become visible, because the windows of a hidden
/// workspace sit in a screen corner and can't be arranged.
@MainActor func noteWorkspaceMonitorShapes() {
    NativeTabs.shared.beforeModelChanges() // This runs in every model refresh, before any command
    SavedPlaces.shared.beforeCommands()
    var changed: [String] = []
    for workspace in Workspace.all {
        guard let shape = workspace.nodeMonitorInfo?.autoRootOrientation else { continue }
        let previous = workspaceMonitorShapes[workspace.name]
        guard previous == nil || workspace.isVisible else { continue }
        workspaceMonitorShapes[workspace.name] = shape
        if let previous, previous != shape { changed.append(workspace.name) }
    }
    for name in changed { workspaceMenuWorkspaceShapeChanged?(name) }
}

@MainActor func resetWorkspaceMonitorShapesForTests() {
    check(isUnitTest)
    workspaceMonitorShapes = [:]
    workspaceMenuWorkspaceShapeChanged = nil
}

private struct WeakTilingContainer {
    weak var value: TilingContainer?
}

/// Installs the complete mode table. Changes take effect at the next layout pass. Call it inside
/// workspaceMenuSession for an immediate, single relayout.
@MainActor public func workspaceMenuSetWindowModes(
    default mode: WorkspaceMenuWindowMode,
    workspaces: [String: WorkspaceMenuWindowMode],
    tiling: [String: String] = [:],
) {
    if mode != defaultWindowMode || workspaces != workspaceWindowModes {
        // A frozen world from before the change would restore windows into the old arrangement.
        resetClosedWindowsCache()
        // Re-seed on-demand tracking so switching a workspace into on-demand keeps its windows where they are.
        for name in Set(knownOnDemandWindows.keys).union(workspaces.keys) {
            let before = workspaceWindowModes[name] ?? defaultWindowMode
            let after = workspaces[name] ?? mode
            if before != after { knownOnDemandWindows.removeValue(forKey: name) }
        }
        if mode != defaultWindowMode { knownOnDemandWindows = [:] }
    }
    defaultWindowMode = mode
    workspaceWindowModes = workspaces
    workspaceTilingLayouts = tiling
}

extension Workspace {
    @MainActor var windowMode: WorkspaceMenuWindowMode { workspaceWindowModes[name] ?? defaultWindowMode }
    @MainActor var floatsByMode: Bool { windowMode != .automatic }
}

enum NewWindowOrigin {
    case dialog, modeFloat, tiling
}

@MainActor func recordNewWindowOrigin(_ id: OpaqueWindowId, _ origin: NewWindowOrigin?) {
    switch origin {
        case .dialog: dialogWindows.insert(id)
        case .modeFloat: modeFloatedWindows.insert(id)
        case .tiling, nil:
            modeFloatedWindows.remove(id)
            dialogWindows.remove(id)
    }
}

/// A collection honors explicit floating exceptions, including dialogs.
/// Bind without activating individual apps while the batch is in progress.
@MainActor func collectDesktopWindow(_ window: Window, onto target: Workspace) {
    guard window.desktopMRU != nil else { return }
    let floating = target.floatsByMode || dialogWindows.contains(window.windowId) || pinnedWindows.contains(window.windowId)
    if window.nodeWorkspace === target && floating == window.isFloating { return }
    let parent: NonLeafTreeNodeObject = floating ? target.floatingWindowsContainer : target.rootTilingContainer
    window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
}

/// An explicit float request (`layout floating`, a config rule or toggle floating) wins over the mode.
/// Call it before the window moves, so a tiled window that starts floating can be announced.
@MainActor func recordExplicitFloating(_ id: OpaqueWindowId) {
    let byRule = windowsInRules[id] != nil
    let window = Window.get(byId: id)
    if !byRule, let window, window.nodeWorkspace?.windowMode == .automatic, !dialogWindows.contains(id),
       case .tilingContainer = window.windowParentCases
    {
        workspaceMenuWindowFloatingChanged?(id.rawId, window.app.name ?? "", true, globalFocus.windowOrNil === window)
    }
    modeFloatedWindows.remove(id)
    pinnedWindows.insert(id)
    if byRule { handFloatedWindows.remove(id) } else { handFloatedWindows.insert(id) }
}

/// An explicit tiling request clears every reason to float. Call it before the window moves.
@MainActor func recordExplicitTiling(_ id: OpaqueWindowId) {
    if windowsInRules[id] == nil, let window = Window.get(byId: id), window.nodeWorkspace?.windowMode == .automatic,
       !dialogWindows.contains(id), case .floatingWindowsContainer = window.windowParentCases
    {
        workspaceMenuWindowFloatingChanged?(id.rawId, window.app.name ?? "", false, globalFocus.windowOrNil === window)
    }
    modeFloatedWindows.remove(id)
    pinnedWindows.remove(id)
    dialogWindows.remove(id)
    handFloatedWindows.remove(id)
}

/// Brackets a window's on-window-detected callbacks (`onWindowDetected` in `tree/MacWindow.swift`), so the floats
/// they request count as a rule's, not a person's.
@MainActor func workspaceMenuRulesBegin(_ id: OpaqueWindowId) { windowsInRules[id, default: 0] += 1 }
@MainActor func workspaceMenuRulesEnd(_ id: OpaqueWindowId) {
    let depth = (windowsInRules[id] ?? 1) - 1
    windowsInRules[id] = depth > 0 ? depth : nil
}

/// The windows a person floated that still float in an automatic workspace, for the host's "Return all".
/// Rule-floated windows, dialogs and windows floating because of their workspace's mode are left out.
@MainActor public func workspaceMenuHandFloatedWindows() -> Set<UInt64> {
    Set(handFloatedWindows.filter { id in
        guard let window = Window.get(byId: id), window.nodeWorkspace?.windowMode == .automatic,
              !dialogWindows.contains(id) else { return false }
        if case .floatingWindowsContainer = window.windowParentCases { return true }
        return false
    }.map(\.rawId))
}

/// The host applied an app rule to an open window (`layout floating --window-id`): it floats by rule from now on.
@MainActor public func workspaceMenuNoteRuleFloated(_ id: UInt64) { handFloatedWindows.remove(OpaqueWindowId(id)) }

@MainActor func resetFloatingOriginsForTests() {
    // Window ids repeat between tests, so a flag left by one test (a dialog, a pin) must not reach the next.
    dialogWindows = []
    pinnedWindows = []
    modeFloatedWindows = []
    handFloatedWindows = []
    windowsInRules = [:]
    workspaceMenuWindowFloatingChanged = nil
    workspaceMenuWindowMaximizedChanged = nil
    floatingFullscreenRestoreFrames = [:]
}

/// A native tab takes over another one's flags (NativeTabs.swift), so it floats, tiles or is left alone like the old one.
@MainActor func replaceWindowFlags(_ old: OpaqueWindowId, by new: OpaqueWindowId, _ workspace: String) {
    func move(_ flags: inout Set<OpaqueWindowId>) {
        if flags.contains(old) { flags.insert(new) } else { flags.remove(new) }
    }
    move(&modeFloatedWindows)
    move(&pinnedWindows)
    move(&dialogWindows)
    move(&handFloatedWindows)
    floatingFullscreenRestoreFrames[new] = floatingFullscreenRestoreFrames.removeValue(forKey: old)
    // Never a new window for the on-demand arrangement
    for name in Array(knownOnDemandWindows.keys) { knownOnDemandWindows[name]?.remove(old) }
    knownOnDemandWindows[workspace]?.insert(new)
}

@MainActor func isDialog(_ id: OpaqueWindowId) -> Bool { dialogWindows.contains(id) }

/// Why a window floats where others are tiled. Nil when it doesn't, or only because of its workspace.
@MainActor func floatReason(_ id: OpaqueWindowId) -> SavedWindow.Float? {
    dialogWindows.contains(id) ? .dialog : !pinnedWindows.contains(id) ? nil : handFloatedWindows.contains(id) ? .hand : .rule
}

/// Where a floating window was before `fullscreen` maximized it.
@MainActor func frameBeforeMaximizing(_ id: OpaqueWindowId) -> CGRect? { floatingFullscreenRestoreFrames[id] }

/// A window is back after a restart (SavedPlaces.swift), about to go to `workspace`. Nobody asked for anything just now,
/// so nothing is announced, and its place counts more than what a rule or a guess made of it.
@MainActor func restoreWindowFlags(_ id: OpaqueWindowId, _ reason: SavedWindow.Float?, before: CGRect?, in workspace: Workspace) {
    func set(_ flags: inout Set<OpaqueWindowId>, _ value: Bool) { if value { flags.insert(id) } else { flags.remove(id) } }
    set(&dialogWindows, reason == .dialog)
    set(&pinnedWindows, reason == .hand || reason == .rule)
    set(&handFloatedWindows, reason == .hand)
    set(&modeFloatedWindows, reason == nil && workspace.floatsByMode)
    floatingFullscreenRestoreFrames[id] = before
    knownOnDemandWindows[workspace.name]?.insert(id) // Not a new window to arrange
}

/// Binds a window as floating without touching its frame, so its current geometry is kept.
@MainActor func floatKeepingGeometry(_ window: Window, in workspace: Workspace, byMode: Bool) {
    if let rect = window.lastAppliedLayoutPhysicalRect {
        // Corner unhiding clamps with lastFloatingSize, so record the size the user currently sees.
        window.lastFloatingSize = CGSize(width: rect.width, height: rect.height)
    }
    window.bindAsFloatingWindow(to: workspace)
    if byMode { modeFloatedWindows.insert(window.windowId) }
}

/// Keeps each workspace consistent with its mode. Runs at the start of every enabled layout pass,
/// before any frame is applied, so windows moved between workspaces by any path follow the target mode.
@MainActor func enforceWorkspaceWindowModes() async throws {
    LeftPlaces.leaveHiddenApps()
    try await NativeTabs.shared.beforeLayout()
    try await SavedPlaces.shared.beforeLayout()
    let alive = Set(Window.all.map(\.windowId))
    // Keep flags of windows that may come back from the closed-windows cache (lock screen, display sleep).
    let keep = { (id: OpaqueWindowId) in alive.contains(id) || isInClosedWindowsCache(id) }
    modeFloatedWindows = modeFloatedWindows.filter(keep)
    dialogWindows = dialogWindows.filter(keep)
    pinnedWindows = pinnedWindows.filter(keep)
    handFloatedWindows = handFloatedWindows.filter(keep)
    floatingFullscreenRestoreFrames = floatingFullscreenRestoreFrames.filter { keep($0.key) }

    let activeOnDemand = Set(Workspace.all.filter { $0.windowMode == .onDemand }.map(\.name))
    knownOnDemandWindows = knownOnDemandWindows.filter { activeOnDemand.contains($0.key) }

    for workspace in Workspace.all {
        if workspace.floatsByMode {
            let tiled = workspace.rootTilingContainer.allLeafWindowsRecursive
            let mru = workspace.mostRecentWindowRecursive
            for window in tiled {
                floatKeepingGeometry(window, in: workspace, byMode: true)
            }
            for window in workspace.floatingWindows
                where !dialogWindows.contains(window.windowId) && !pinnedWindows.contains(window.windowId)
            {
                modeFloatedWindows.insert(window.windowId)
            }
            // Rebinding marks each window most recent. Keep the user's focus memory.
            if !tiled.isEmpty { mru?.markAsMostRecentChild() }
            if workspace.windowMode == .onDemand {
                // Keep tracking windows that temporarily leave the visible floating set (hidden in corner on
                // workspace switch, macOS native fullscreen, or minimized) so returning to the workspace or
                // exiting fullscreen never falsely re-triggers auto-snap.
                let presentInWorkspace = Set(workspace.allLeafWindowsRecursive.map(\.windowId))
                let arrangeableVisible = Set(workspace.floatingWindows.compactMap { window -> OpaqueWindowId? in
                    guard window.isFloating, !window.isFullscreen, window.lifeStatus.isInhabited,
                          !dialogWindows.contains(window.windowId), !pinnedWindows.contains(window.windowId),
                          !((window as? MacWindow)?.isHiddenInCorner ?? false) else { return nil }
                    return window.windowId
                })
                if let previous = knownOnDemandWindows[workspace.name] {
                    let retained = previous.intersection(presentInWorkspace)
                    let added = arrangeableVisible.subtracting(retained)
                    knownOnDemandWindows[workspace.name] = retained.union(arrangeableVisible)
                    if workspace.isVisible, !added.isEmpty {
                        workspaceMenuOnDemandWindowAdded?(workspace.name)
                    }
                } else {
                    // First observation after startup or mode switch: seed all eligible windows on this
                    // workspace (including ones hidden in a corner on inactive workspaces) so switching to
                    // the workspace later does not rearrange existing windows.
                    let seeded = Set(workspace.floatingWindows.compactMap { window -> OpaqueWindowId? in
                        guard !dialogWindows.contains(window.windowId),
                              !pinnedWindows.contains(window.windowId) else { return nil }
                        return window.windowId
                    })
                    knownOnDemandWindows[workspace.name] = seeded
                }
            }
            continue
        }
        applyPreferredTilingLayout(workspace)
        let candidates = workspace.floatingWindows.filter {
            modeFloatedWindows.contains($0.windowId) && !pinnedWindows.contains($0.windowId) && $0.lifeStatus.isInhabited
        }
        if candidates.isEmpty { continue }
        let mru = workspace.mostRecentWindowRecursive
        // Tile in reading order so the new tree resembles the floating arrangement.
        var ordered: [(window: Window, x: CGFloat, y: CGFloat, index: Int)] = []
        for (index, window) in candidates.enumerated() {
            // Of a hidden window, where it will reappear
            let rect = try await window.getAxRect(.cancellable)
            let monitor = workspace.workspaceMonitorInfo.rect
            ordered.append((window, ((rect?.topLeftX ?? monitor.maxX) - monitor.topLeftX) / max(1, monitor.width),
                            ((rect?.topLeftY ?? 0) - monitor.topLeftY) / max(1, monitor.height), index))
        }
        ordered.sort { ($0.x, $0.y, $0.index) < ($1.x, $1.y, $1.index) }
        // A workspace that keeps a layout: each window goes to the slot nearest to where it floats.
        if workspace.rootTilingContainer.allLeafWindowsRecursive.isEmpty {
            seedSlotOrderFromFloating(workspace, ordered.map { ($0.window.windowId, $0.x, $0.y) })
        }
        var changed = false
        for (window, _, _, _) in ordered {
            // A suspension point above may have moved the window. Recheck before changing the tree.
            // A skipped window keeps its flag, so the next pass handles it wherever it now lives.
            guard window.parent === workspace.floatingWindowsContainer, !workspace.floatsByMode,
                modeFloatedWindows.contains(window.windowId), !pinnedWindows.contains(window.windowId)
            else { continue }
            modeFloatedWindows.remove(window.windowId)
            _ = try await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
            changed = true
        }
        if changed, let mru, mru.nodeWorkspace == workspace { mru.markAsMostRecentChild() }
    }
}

@MainActor private func applyPreferredTilingLayout(_ workspace: Workspace) {
    guard let layout = workspaceTilingLayouts[workspace.name] else { return }
    let root = workspace.rootTilingContainer
    if let applied = appliedTilingLayouts[workspace.name], applied.root.value === root, applied.layout == layout { return }
    if workspaceMenuSetRootLayout(layout, workspace: workspace.name) {
        appliedTilingLayouts[workspace.name] = (WeakTilingContainer(value: root), layout)
    }
}

/// The root layout from before a restart is back. It may be the preferred one, or what the user made of it since.
@MainActor func noteTilingLayoutKept(_ workspace: Workspace) {
    if let layout = workspaceTilingLayouts[workspace.name] { noteTilingLayoutApplied(workspace, layout) }
}

/// Records that a preferred tiling layout is in effect, for example after the host applied it.
@MainActor func noteTilingLayoutApplied(_ workspace: Workspace, _ layout: String) {
    appliedTilingLayouts[workspace.name] = (WeakTilingContainer(value: workspace.rootTilingContainer), layout)
}

// MARK: - Host API

/// Set once startup has finished. Host sessions before that would run against an unloaded config.
@MainActor var workspaceMenuEngineReady = false
/// Called once after startup, when configuration bindings are registered.
@MainActor public var workspaceMenuOnReady: (@MainActor () -> Void)? = nil

/// Called before the engine registers the bindings of a binding mode, at startup, on reload-config, on
/// `mode` and on `enable`. The host releases its own shortcuts that the new configuration binds, so the
/// configuration keeps priority.
@MainActor public var workspaceMenuBindingsWillChange: (@MainActor () -> Void)? = nil

/// Key combinations bound in the loaded configuration, in any binding mode, as Carbon key codes and
/// NSEvent modifier flags. The host avoids them for its own shortcuts.
@MainActor public func workspaceMenuConfiguredShortcuts() -> [(keyCode: UInt32, modifiers: UInt)] {
    config.modes.values.flatMap { $0.bindings.values }.map { ($0.keyCode.carbonKeyCode, $0.modifiers.rawValue) }
}

/// Runs host work inside one engine session: one model refresh, one layout pass and native focus sync.
/// Returns nil while the window manager is paused.
@MainActor public func workspaceMenuSession<T>(
    hotkey: Bool = false,
    _ body: @MainActor () async -> T,
) async -> T? {
    guard workspaceMenuEngineReady, let token: RunSessionGuard = .isServerEnabled else { return nil }
    return try? await runLightSession(hotkey ? .hotkeyBinding : .menuBarButton, token) { await body() }
}

/// Runs `list-workspaces` or `list-windows` for the host and returns what the command prints. It only reads: over the
/// socket, every command also gets a layout pass and a refresh, in the middle of the switch the host reads about.
/// Nil while the window manager is paused, for any other command, and when the command fails.
@MainActor public func workspaceMenuList(_ arguments: [String]) async -> Data? {
    guard workspaceMenuEngineReady || isUnitTest, TrayMenuModel.shared.isEnabled,
          let command = parseCommand(arguments).cmdOrNil, command is ListWorkspacesCommand || command is ListWindowsCommand
    else { return nil }
    let result = await command.run(.defaultEnv, .emptyStdin)
    return result.exitCode.rawValue == 0 ? Data(result.stdout.joined(separator: "\n").utf8) : nil
}

/// Handles the `window-mode` and `arrange` subcommands. Installed by the host.
@MainActor public var workspaceMenuActionHandler:
    (@MainActor (_ command: String, _ action: String, _ workspace: String) async -> (ok: Bool, message: String))? = nil

public struct WorkspaceMenuWindowInfo: Sendable {
    public let id: UInt64
    public let app: String
    /// Top-left origin, global screen coordinates.
    public let frame: CGRect
    public let isFocused: Bool
}

public struct WorkspaceMenuWorkspaceInfo: Sendable {
    public let name: String
    public let mode: WorkspaceMenuWindowMode
    /// The workspace's visible rect inside the outer gaps. Top-left origin, global coordinates.
    public let bounds: CGRect
    public let innerGapHorizontal: CGFloat
    public let innerGapVertical: CGFloat
    /// Normal floating windows that on-demand arrangement may move.
    public let windows: [WorkspaceMenuWindowInfo]
    /// The root tiling container layout, such as h_tiles or v_accordion.
    public let rootLayout: String
}

@MainActor public func workspaceMenuFocusedWorkspace() -> String { globalFocus.workspace.name }

public enum WorkspaceMenuShowResult: Sendable, Equatable {
    case shown
    case alreadyVisible
    /// The workspace lives on the focused display: showing it there would leave focus on a hidden workspace,
    /// so the host switches to it the normal way instead.
    case focusedMonitor
    /// `workspace-to-monitor-force-assignment` does not allow it on its display.
    case notAllowed
}

/// Shows a workspace on the display it belongs to without moving focus, for the panel's "look, don't go".
/// Calls the same `setVisibleWorkspace` that `summon-workspace` uses for the other display; focus, and so the
/// on-focus-changed and on-focused-monitor-changed callbacks, are untouched. Run it inside `workspaceMenuSession`
/// so the refresh lays the workspace out.
@MainActor public func workspaceMenuShowWorkspace(_ name: String) -> WorkspaceMenuShowResult {
    let workspace = Workspace.get(byName: name)
    if workspace.isVisible { return .alreadyVisible }
    let monitor = workspace.workspaceMonitorInfo
    if monitor.rect.topLeftCorner == globalFocus.workspace.workspaceMonitorInfo.rect.topLeftCorner { return .focusedMonitor }
    return monitor.setVisibleWorkspace(workspace) ? .shown : .notAllowed
}

@MainActor public func workspaceMenuWorkspaceInfo(_ name: String) async -> WorkspaceMenuWorkspaceInfo? {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return nil }
    let monitor = workspace.workspaceMonitorInfo
    let rect = monitor.visibleRectPaddedByOuterGaps
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
    let focused = globalFocus.windowOrNil
    var windows: [WorkspaceMenuWindowInfo] = []
    for window in workspace.floatingWindows where isArrangeable(window) ||
        (workspace.windowMode == .native && !window.isHiddenInCorner && !window.isFullscreen && window.lifeStatus.isInhabited) {
        guard let frame = try? await window.getAxRect(.cancellable) else { continue }
        // Recheck after the suspension point.
        guard window.parent === workspace.floatingWindowsContainer else { continue }
        windows.append(WorkspaceMenuWindowInfo(
            id: window.windowId.rawId,
            app: window.app.name ?? "",
            frame: CGRect(x: frame.topLeftX, y: frame.topLeftY, width: frame.width, height: frame.height),
            isFocused: window == focused,
        ))
    }
    let root = workspace.rootTilingContainer
    return WorkspaceMenuWorkspaceInfo(
        name: workspace.name,
        mode: workspace.windowMode,
        bounds: CGRect(x: rect.topLeftX, y: rect.topLeftY, width: rect.width, height: rect.height),
        innerGapHorizontal: CGFloat(gaps.inner.horizontal),
        innerGapVertical: CGFloat(gaps.inner.vertical),
        windows: windows,
        rootLayout: "\(root.orientation == .h ? "h" : "v")_\(root.layout.rawValue)",
    )
}

@MainActor private func isArrangeable(_ window: Window) -> Bool {
    window.isFloating && !window.isFullscreen && !window.isHiddenInCorner && window.lifeStatus.isInhabited
        && !dialogWindows.contains(window.windowId) && !pinnedWindows.contains(window.windowId)
}

/// Distinguish a hidden target from closed or relocated windows without requesting AX frames.
@MainActor public func workspaceMenuFramesHidden(_ ids: Set<UInt64>, workspace name: String) -> Bool {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return false }
    let ids = Set(ids.map { NativeTabs.shared.showing(OpaqueWindowId($0)).rawId })
    return workspace.floatingWindows.contains {
        ids.contains($0.windowId.rawId) && (!workspace.isVisible || $0.isHiddenInCorner)
    }
}

/// Applies frames to floating windows of one workspace. Each window gets one combined position and size
/// request. Windows that changed workspace or stopped floating are skipped. Returns the number moved.
@MainActor @discardableResult
public func workspaceMenuSetFrames(_ frames: [UInt64: CGRect], workspace name: String) -> Int {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return 0 }
    var moved = 0
    // Frames recorded for a tab (undo) move its window, whichever tab shows now. The shown tab's own frame wins.
    var frames = frames
    for (id, frame) in frames {
        let showing = NativeTabs.shared.showing(OpaqueWindowId(id)).rawId
        guard showing != id else { continue }
        frames.removeValue(forKey: id)
        if frames[showing] == nil { frames[showing] = frame }
    }
    for window in workspace.floatingWindows {
        guard let frame = frames[window.windowId.rawId], !window.isHiddenInCorner else { continue }
        window.setAxFrame(Point(x: frame.minX, y: frame.minY), CGSize(width: frame.width, height: frame.height))
        window.lastFloatingSize = frame.size
        floatingFullscreenRestoreFrames.removeValue(forKey: window.windowId)
        moved += 1
    }
    return moved
}

/// Whether windows are on their way to a place the engine asked for.
@MainActor public var workspaceMenuIsMovingWindows: Bool { SwitchDriver.shared.isMoving }

/// Returns when they have come to rest. What an app made of its size is known then.
@MainActor public func workspaceMenuWindowsAtRest() async { await SwitchDriver.shared.atRest() }

/// Sets the root tiling layout, for example "v_accordion". Returns false for unknown names.
@MainActor @discardableResult
public func workspaceMenuSetRootLayout(_ layout: String, workspace name: String) -> Bool {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return false }
    let parts = layout.split(separator: "_", omittingEmptySubsequences: false) // "h__tiles" is not a layout
    guard parts.count == 2, let kind = Layout(rawValue: String(parts[1])) else { return false }
    let orientation: Orientation
    switch parts[0] {
        case "h": orientation = .h
        case "v": orientation = .v
        default: return false
    }
    let root = workspace.rootTilingContainer
    root.layout = kind
    root.changeOrientation(orientation)
    root.autoRootOrientation = nil // A chosen tiling layout keeps its orientation on every monitor
    noteTilingLayoutApplied(workspace, layout)
    return true
}

public enum WorkspaceMenuFloatingToggle: Sendable {
    case floated, tiled, excluded, included, noWindow, unsupported
}

/// Toggles the focused window. Automatic: tiling and floating, keeping the current frame when floating.
/// On-demand: excludes the window from arrangement or includes it again.
@MainActor public func workspaceMenuToggleFocusedFloating() async -> WorkspaceMenuFloatingToggle {
    guard let window = globalFocus.windowOrNil, let workspace = window.nodeWorkspace else { return .noWindow }
    switch workspace.windowMode {
        case .native:
            return .unsupported
        case .onDemand:
            guard window.isFloating, !dialogWindows.contains(window.windowId) else { return .unsupported }
            if pinnedWindows.remove(window.windowId) != nil { return .included }
            pinnedWindows.insert(window.windowId)
            return .excluded
        case .automatic:
            switch window.windowParentCases {
                case .tilingContainer:
                    if let size = try? await window.getAxSize(.cancellable) { window.lastFloatingSize = size }
                    guard window.nodeWorkspace == workspace, !window.isFloating else { return .unsupported }
                    recordExplicitFloating(window.windowId) // Before it moves, so the change is announced
                    floatKeepingGeometry(window, in: workspace, byMode: false)
                    return .floated
                case .floatingWindowsContainer:
                    if let size = try? await window.getAxSize(.cancellable) { window.lastFloatingSize = size }
                    guard window.isFloating, window.nodeWorkspace == workspace else { return .unsupported }
                    recordExplicitTiling(window.windowId) // An explicit choice overrides the heuristic
                    _ = try? await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
                    return .tiled
                default:
                    return .unsupported
            }
    }
}

public enum WorkspaceMenuFocusedWindowState: Sendable {
    case none, tiled, floating, excluded, arranged, unsupported
}

/// Reads what workspaceMenuToggleFocusedFloating would act on, without changing anything. Mirrors its
/// branches: native is unsupported; on-demand dialogs and non-floating windows are unsupported, pinned
/// windows are excluded and the rest are arranged; automatic windows are tiled or floating by parent.
@MainActor public func workspaceMenuFocusedWindowState() async
    -> (state: WorkspaceMenuFocusedWindowState, app: String?, bundleId: String?, title: String?)
{
    guard let window = globalFocus.windowOrNil, let workspace = window.nodeWorkspace else { return (.none, nil, nil, nil) }
    let state: WorkspaceMenuFocusedWindowState
    switch workspace.windowMode {
        case .native:
            state = .unsupported
        case .onDemand:
            if !window.isFloating || dialogWindows.contains(window.windowId) {
                state = .unsupported
            } else {
                state = pinnedWindows.contains(window.windowId) ? .excluded : .arranged
            }
        case .automatic:
            switch window.windowParentCases {
                case .tilingContainer: state = .tiled
                case .floatingWindowsContainer: state = .floating
                default: state = .unsupported
            }
    }
    let app = window.app.name
    let bundleId = window.app.rawAppBundleId
    // The panel wants to know this each time it opens, also when it opens to say that the permission is missing
    var title: String?
    if WindowPermission.shared.mayRefresh() { title = try? await window.getTitle(.cancellable) }
    return (state, app, bundleId, title)
}

/// Used on quit, where the tree may be inconsistent and parents must not be read.
@MainActor func keepsGeometryOnQuit(_ id: OpaqueWindowId) -> Bool {
    modeFloatedWindows.contains(id) || pinnedWindows.contains(id)
}

// MARK: - Mode-aware floating window helpers

enum FloatingFullscreenOutcome: Equatable {
    case maximized
    case restored
    case noop(Bool)
}

/// Apps with character-cell or aspect-ratio size increments can sit slightly smaller than target.
private func approximatelyMatches(_ rect: Rect, _ expected: CGRect) -> Bool {
    abs(rect.topLeftX - expected.minX) <= 24
        && abs(rect.topLeftY - expected.minY) <= 24
        && abs(rect.width - expected.width) <= 48
        && abs(rect.height - expected.height) <= 48
}

/// Toggles maximize/restore on a floating window (used by `fullscreen` in Arrange-by-layout, Manual, and
/// floating windows in Auto-tile). Saves the pre-fullscreen frame and never flips `window.isFullscreen`,
/// so on-demand `autoSnap` never fights the user's maximize request and pressing fullscreen again restores.
@MainActor func workspaceMenuToggleFloatingFullscreen(
    window: Window,
    workspace: Workspace,
    noOuterGaps: Bool,
    toggle: ToggleEnum,
) async -> FloatingFullscreenOutcome {
    let monitor = workspace.workspaceMonitorInfo
    let target = noOuterGaps ? monitor.visibleRect : monitor.visibleRectPaddedByOuterGaps
    let targetFrame = CGRect(x: target.topLeftX, y: target.topLeftY, width: target.width, height: target.height)
    let currentRect = try? await window.getAxRect(.nonCancellable)

    let alreadyFull = currentRect.map { approximatelyMatches($0, targetFrame) } ?? false
    let hasRestoreFrame = floatingFullscreenRestoreFrames[window.windowId] != nil
    let currentlyMaximized: Bool = if hasRestoreFrame {
        // If the user manually dragged or resized the window away, treat it as no longer maximized so
        // pressing fullscreen maximizes from its new spot rather than jumping back to a stale frame.
        // A window that takes no such size is as large as it gets.
        currentRect.map { approximatelyMatches($0, targetFrame) } ?? true
            || SwitchDriver.shared.askedWhereItRests(window).map { approximatelyMatches(Rect($0), targetFrame) } ?? false
    } else {
        // A window already filling the workspace (e.g. Maximize all, 1-window Columns, or top-edge snap)
        // is already maximized, so toggling fullscreen should un-maximize cleanly instead of looping no-op.
        alreadyFull
    }

    let wantMaximize: Bool = switch toggle {
        case .on: true
        case .off: false
        case .toggle: !currentlyMaximized
    }

    if wantMaximize == currentlyMaximized {
        return .noop(wantMaximize)
    }

    if wantMaximize {
        if let rect = currentRect, !approximatelyMatches(rect, targetFrame) {
            floatingFullscreenRestoreFrames[window.windowId] = CGRect(
                x: rect.topLeftX, y: rect.topLeftY, width: rect.width, height: rect.height,
            )
        } else if !hasRestoreFrame, let size = window.lastFloatingSize,
                  abs(size.width - targetFrame.width) > 48 || abs(size.height - targetFrame.height) > 48
        {
            let x = targetFrame.minX + max(0, (targetFrame.width - size.width) / 2)
            let y = targetFrame.minY + max(0, (targetFrame.height - size.height) / 2)
            floatingFullscreenRestoreFrames[window.windowId] = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        }
        window.isFullscreen = false
        window.setAxFrame(target.topLeftCorner, target.size)
        window.lastFloatingSize = target.size
        window.markAsMostRecentChild()
        noteMaximizedChange(window, true)
        return .maximized
    } else {
        let saved = floatingFullscreenRestoreFrames.removeValue(forKey: window.windowId)
        window.isFullscreen = false
        let monitorRect = CGRect(
            x: monitor.visibleRect.topLeftX,
            y: monitor.visibleRect.topLeftY,
            width: monitor.visibleRect.width,
            height: monitor.visibleRect.height,
        )
        let restore: CGRect
        if let saved, monitorRect.intersects(saved),
           abs(saved.width - targetFrame.width) > 48 || abs(saved.height - targetFrame.height) > 48
        {
            restore = saved
        } else {
            // Fallback un-maximize frame when window started full-screen or moved to another display.
            let w = max(min(CGFloat(240), targetFrame.width), (targetFrame.width * 0.76).rounded())
            let h = max(min(CGFloat(180), targetFrame.height), (targetFrame.height * 0.82).rounded())
            let x = (targetFrame.minX + (targetFrame.width - w) / 2).rounded()
            let y = (targetFrame.minY + (targetFrame.height - h) / 2).rounded()
            restore = CGRect(x: x, y: y, width: w, height: h)
        }
        window.setAxFrame(Point(x: restore.minX, y: restore.minY), restore.size)
        window.lastFloatingSize = restore.size
        window.markAsMostRecentChild()
        noteMaximizedChange(window, false)
        return .restored
    }
}

// MARK: - Maximized windows

/// Called after `fullscreen` maximized or restored a window, from a key, the CLI or the host, tiled or floating.
/// Never from an on-window-detected rule, and never when the engine ends the state itself because another tiled
/// window got focus. Installed by the host, which announces a maximized window.
@MainActor public var workspaceMenuWindowMaximizedChanged: (@MainActor (_ windowId: UInt64, _ app: String, _ maximized: Bool, _ focused: Bool) -> Void)? = nil

@MainActor func noteMaximizedChange(_ window: Window, _ maximized: Bool) {
    guard windowsInRules[window.windowId] == nil else { return }
    workspaceMenuWindowMaximizedChanged?(window.windowId.rawId, window.app.name ?? "", maximized, globalFocus.windowOrNil === window)
}

public struct WorkspaceMenuMaximizedWindow: Sendable, Equatable {
    public let workspace: String
    public let id: UInt64
    public let app: String
    /// How many tiled windows it covers, at least 1.
    public let covered: Int
    public let focused: Bool
    /// `fullscreen off` works on it now. A floating window parked in a corner has to be on screen for that.
    public let restorable: Bool
}

/// The maximized window (`fullscreen`) of each automatic workspace that covers other tiled windows; hidden
/// workspaces too. Native fullscreen windows are not in the tiling tree, and windows stacked with the maximized one
/// in an accordion (Maximize all) were behind it anyway, so neither counts. Reads only; a frame is read only for a
/// floating window that `fullscreen` enlarged and that was used last in its workspace. Empty while paused.
@MainActor public func workspaceMenuMaximizedWindows() async -> [WorkspaceMenuMaximizedWindow] {
    guard TrayMenuModel.shared.isEnabled else { return [] }
    var result: [WorkspaceMenuMaximizedWindow] = []
    for workspace in Workspace.all where workspace.windowMode == .automatic {
        let root = workspace.rootTilingContainer
        let tiled = root.allInhabitedLeafWindowsRecursive.filter { !NativeTabs.shared.isLeftOut($0.windowId) }
        let window: Window
        let covered: Int
        if let floating = workspace.desktopMRU, floating.isFloating, await isFloatingMaximized(floating, workspace) {
            window = floating
            covered = root.layout == .accordion ? 0 : tiled.count
        } else if let tile = root.mostRecentWindowRecursive, tile.isFullscreen {
            window = tile
            let ancestors = tile.parents
            covered = tiled.filter { other in
                guard other !== tile,
                      let common = ancestors.first(where: { node in other.parents.contains { $0 === node } })
                else { return false }
                return (common as? TilingContainer)?.layout == .tiles
            }.count
        } else {
            continue
        }
        guard covered > 0 else { continue }
        result.append(WorkspaceMenuMaximizedWindow(
            workspace: workspace.name,
            id: window.windowId.rawId,
            app: window.app.name ?? "",
            covered: covered,
            focused: globalFocus.windowOrNil === window,
            restorable: !(window.isFloating && window.isHiddenInCorner),
        ))
    }
    return result
}

/// `fullscreen` enlarged this floating window and it still fills its display. A window parked in a corner keeps its
/// size, so only the size is compared there.
@MainActor private func isFloatingMaximized(_ window: Window, _ workspace: Workspace) async -> Bool {
    guard floatingFullscreenRestoreFrames[window.windowId] != nil,
          let rect = try? await window.getAxRect(.cancellable), window.isFloating else { return false }
    let monitor = workspace.workspaceMonitorInfo
    return [monitor.visibleRectPaddedByOuterGaps, monitor.visibleRect].contains { target in
        let origin = window.isHiddenInCorner ? rect.topLeftCorner : target.topLeftCorner
        return approximatelyMatches(rect, CGRect(x: origin.x, y: origin.y, width: target.width, height: target.height))
    }
}

/// Resizes a floating window directly inside its monitor's padded visible rect.
/// Smart resizing follows the window's free axis (height when nearly full-width, otherwise width).
@MainActor func workspaceMenuResizeFloatingWindow(
    _ window: Window,
    workspace: Workspace,
    dimension: ResizeCmdArgs.Dimension,
    units: ResizeCmdArgs.Units,
) async -> Bool {
    guard let rect = try? await window.getAxRect(.nonCancellable) else { return false }
    let bounds = workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
    guard bounds.width > 0, bounds.height > 0 else { return false }

    let nearlyFullWidth = rect.width >= bounds.width - 24 && rect.height < bounds.height - 24
    let resizeHeight: Bool = switch dimension {
        case .width: false
        case .height: true
        case .smart: nearlyFullWidth
        case .smartOpposite: !nearlyFullWidth
    }

    let minWidth = min(CGFloat(240), bounds.width)
    let minHeight = min(CGFloat(180), bounds.height)
    let currentSize = resizeHeight ? rect.height : rect.width
    let targetSize: CGFloat = switch units {
        case .set(let value): CGFloat(value)
        case .add(let value): currentSize + CGFloat(value)
        case .subtract(let value): currentSize - CGFloat(value)
    }

    let newWidth = resizeHeight ? rect.width : min(max(targetSize, minWidth), bounds.width)
    let newHeight = resizeHeight ? min(max(targetSize, minHeight), bounds.height) : rect.height
    var newX = rect.topLeftX - (newWidth - rect.width) / 2
    var newY = rect.topLeftY - (newHeight - rect.height) / 2
    newX = min(max(newX, bounds.minX), max(bounds.minX, bounds.maxX - newWidth))
    newY = min(max(newY, bounds.minY), max(bounds.minY, bounds.maxY - newHeight))

    let finalSize = CGSize(width: newWidth.rounded(), height: newHeight.rounded())
    window.setAxFrame(Point(x: newX.rounded(), y: newY.rounded()), finalSize)
    window.lastFloatingSize = finalSize
    floatingFullscreenRestoreFrames.removeValue(forKey: window.windowId)
    return true
}

/// True 2D spatial focus across visible floating windows in a workspace (works cleanly in Grid,
/// Main-and-stack, Rows, Columns, and Manual workspaces where 1D root projection fails for up/down).
@MainActor func workspaceMenuSpatialFocusFloating(
    workspace: Workspace,
    focused: Window?,
    direction: CardinalDirection,
    wrapAroundWorkspace: Bool,
) async -> Window? {
    var items: [(window: Window, rect: Rect)] = []
    for window in workspace.floatingWindows {
        guard window.lifeStatus.isInhabited, !((window as? MacWindow)?.isHiddenInCorner ?? false) else { continue }
        guard let rect = try? await window.getAxRect(.nonCancellable) else { continue }
        items.append((window, rect))
    }
    guard !items.isEmpty else { return nil }
    guard let focused, let current = items.first(where: { $0.window == focused }) else {
        return items.first?.window
    }

    let origin = current.rect.center
    var overlapping: [(window: Window, score: CGFloat)] = []
    var anyInDirection: [(window: Window, score: CGFloat)] = []

    for item in items where item.window != focused {
        let center = item.rect.center
        let primary: CGFloat
        let cross: CGFloat
        let perpOverlap: Bool
        switch direction {
            case .left:
                primary = origin.x - center.x
                cross = abs(center.y - origin.y)
                perpOverlap = min(current.rect.maxY, item.rect.maxY) > max(current.rect.minY, item.rect.minY)
            case .right:
                primary = center.x - origin.x
                cross = abs(center.y - origin.y)
                perpOverlap = min(current.rect.maxY, item.rect.maxY) > max(current.rect.minY, item.rect.minY)
            case .up:
                primary = origin.y - center.y
                cross = abs(center.x - origin.x)
                perpOverlap = min(current.rect.maxX, item.rect.maxX) > max(current.rect.minX, item.rect.minX)
            case .down:
                primary = center.y - origin.y
                cross = abs(center.x - origin.x)
                perpOverlap = min(current.rect.maxX, item.rect.maxX) > max(current.rect.minX, item.rect.minX)
        }
        guard primary > 1 else { continue }
        let score = primary + 2.5 * cross
        anyInDirection.append((item.window, score))
        if perpOverlap { overlapping.append((item.window, score)) }
    }

    if let best = (overlapping.isEmpty ? anyInDirection : overlapping).min(by: { $0.score < $1.score }) {
        return best.window
    }

    // Co-located / stacked windows (e.g. Maximize all): cycle deterministically instead of deadlocking focus.
    let colocated = items
        .filter { hypot($0.rect.center.x - origin.x, $0.rect.center.y - origin.y) <= 8 }
        .sorted { $0.window.windowId.rawId < $1.window.windowId.rawId }
    if colocated.count > 1, let idx = colocated.firstIndex(where: { $0.window == focused }) {
        let step = (direction == .right || direction == .down) ? 1 : -1
        let nextIdx = (idx + step + colocated.count) % colocated.count
        return colocated[nextIdx].window
    }

    guard wrapAroundWorkspace, items.count > 1 else { return nil }
    let others = items.filter { $0.window != focused }
    switch direction {
        case .left: return others.max(by: { $0.rect.center.x < $1.rect.center.x })?.window
        case .right: return others.min(by: { $0.rect.center.x < $1.rect.center.x })?.window
        case .up: return others.max(by: { $0.rect.center.y < $1.rect.center.y })?.window
        case .down: return others.min(by: { $0.rect.center.y < $1.rect.center.y })?.window
    }
}
