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
/// Arrangeable floating windows already seen in each on-demand workspace, so startup and mode switches do
/// not rearrange existing windows while newly opened or moved-in windows can auto-snap to the layout.
@MainActor private var knownOnDemandWindows: [String: Set<OpaqueWindowId>] = [:]

/// Called when a visible on-demand workspace gains a new arrangeable window. Installed by the host.
@MainActor public var workspaceMenuOnDemandWindowAdded: (@MainActor (_ workspace: String) -> Void)? = nil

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

/// An explicit float request (`layout floating`, a config rule or toggle floating) wins over the mode.
@MainActor func recordExplicitFloating(_ id: OpaqueWindowId) {
    modeFloatedWindows.remove(id)
    pinnedWindows.insert(id)
}

/// An explicit tiling request clears every reason to float.
@MainActor func recordExplicitTiling(_ id: OpaqueWindowId) {
    modeFloatedWindows.remove(id)
    pinnedWindows.remove(id)
    dialogWindows.remove(id)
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
    let alive = Set(MacWindow.allWindowsMap.keys)
    // Keep flags of windows that may come back from the closed-windows cache (lock screen, display sleep).
    let keep = { (id: OpaqueWindowId) in alive.contains(id) || isInClosedWindowsCache(id) }
    modeFloatedWindows = modeFloatedWindows.filter(keep)
    dialogWindows = dialogWindows.filter(keep)
    pinnedWindows = pinnedWindows.filter(keep)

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
                let current = Set(workspace.floatingWindows.compactMap { window -> OpaqueWindowId? in
                    guard window.isFloating, !window.isFullscreen,
                          !dialogWindows.contains(window.windowId), !pinnedWindows.contains(window.windowId),
                          !((window as? MacWindow)?.isHiddenInCorner ?? false) else { return nil }
                    return window.windowId
                })
                if let previous = knownOnDemandWindows[workspace.name] {
                    knownOnDemandWindows[workspace.name] = current
                    if workspace.isVisible, !current.subtracting(previous).isEmpty {
                        workspaceMenuOnDemandWindowAdded?(workspace.name)
                    }
                } else {
                    // First observation after startup or mode switch: seed without moving existing windows.
                    knownOnDemandWindows[workspace.name] = current
                }
            }
            continue
        }
        applyPreferredTilingLayout(workspace)
        let candidates = workspace.floatingWindows.filter {
            modeFloatedWindows.contains($0.windowId) && !pinnedWindows.contains($0.windowId)
        }
        if candidates.isEmpty { continue }
        let mru = workspace.mostRecentWindowRecursive
        // Tile in reading order so the new tree resembles the floating arrangement.
        var ordered: [(window: Window, x: CGFloat, y: CGFloat, index: Int)] = []
        for (index, window) in candidates.enumerated() {
            if let hidden = (window as? MacWindow)?.hiddenProportionalPosition {
                // A hidden window sits in a screen corner. Use where it will reappear.
                ordered.append((window, hidden.x, hidden.y, index))
            } else {
                let rect = try await window.getAxRect(.cancellable)
                let monitor = workspace.workspaceMonitorInfo.rect
                ordered.append((window, ((rect?.topLeftX ?? monitor.maxX) - monitor.topLeftX) / max(1, monitor.width),
                                ((rect?.topLeftY ?? 0) - monitor.topLeftY) / max(1, monitor.height), index))
            }
        }
        ordered.sort { ($0.x, $0.y, $0.index) < ($1.x, $1.y, $1.index) }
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

@MainActor public func workspaceMenuWorkspaceInfo(_ name: String) async -> WorkspaceMenuWorkspaceInfo? {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return nil }
    let monitor = workspace.workspaceMonitorInfo
    let rect = monitor.visibleRectPaddedByOuterGaps
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
    let focused = globalFocus.windowOrNil
    var windows: [WorkspaceMenuWindowInfo] = []
    for window in workspace.floatingWindows where isArrangeable(window) {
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
    window.isFloating && !window.isFullscreen && !window.isHiddenInCorner
        && !dialogWindows.contains(window.windowId) && !pinnedWindows.contains(window.windowId)
}

/// Applies frames to floating windows of one workspace. Each window gets one combined position and size
/// request. Windows that changed workspace or stopped floating are skipped. Returns the number moved.
@MainActor @discardableResult
public func workspaceMenuSetFrames(_ frames: [UInt64: CGRect], workspace name: String) -> Int {
    guard let workspace = Workspace.all.first(where: { $0.name == name }) else { return 0 }
    var moved = 0
    for window in workspace.floatingWindows {
        guard let frame = frames[window.windowId.rawId], !window.isHiddenInCorner else { continue }
        window.setAxFrame(Point(x: frame.minX, y: frame.minY), CGSize(width: frame.width, height: frame.height))
        window.lastFloatingSize = frame.size
        moved += 1
    }
    return moved
}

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
                    floatKeepingGeometry(window, in: workspace, byMode: false)
                    recordExplicitFloating(window.windowId)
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
    let title = try? await window.getTitle(.cancellable)
    return (state, app, bundleId, title)
}

/// Used on quit, where the tree may be inconsistent and parents must not be read.
@MainActor func keepsGeometryOnQuit(_ id: OpaqueWindowId) -> Bool {
    modeFloatedWindows.contains(id) || pinnedWindows.contains(id)
}
