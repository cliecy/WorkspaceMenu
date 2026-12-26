import AppKit
import Common

enum EffectiveLeaf {
    case window(Window)
    case emptyWorkspace(Workspace)
}
extension LiveFocus {
    var asLeaf: EffectiveLeaf {
        if let windowOrNil { .window(windowOrNil) } else { .emptyWorkspace(workspace) }
    }
}

/// This object should be only passed around but never memorized
/// Alternative name: ResolvedFocus
struct LiveFocus: AeroAny, Equatable {
    let windowOrNil: Window?
    var workspace: Workspace

    @MainActor var frozen: FrozenFocus {
        return FrozenFocus(
            windowId: windowOrNil?.windowId,
            workspaceName: workspace.name,
            monitorId_oneBased: workspace.workspaceMonitorInfo.monitorId_oneBased ?? 0,
        )
    }
}

/// "old", "captured", "frozen in time" Focus
/// It's safe to keep a hard reference to this object.
/// Unlike in LiveFocus, information inside FrozenFocus isn't guaranteed to be self-consistent.
/// window - workspace - monitor relation could change since the moment object was created
struct FrozenFocus: AeroAny, Equatable, Sendable {
    let windowId: OpaqueWindowId?
    let workspaceName: String
    // monitorId is not part of the focus. We keep it here only for 'on-focused-monitor-changed' to work
    let monitorId_oneBased: Int

    @MainActor var live: LiveFocus { // Important: don't access focus.monitorId here. monitorId is not part of the focus. Always prefer workspace
        let window: Window? = windowId.flatMap { Window.get(byId: $0) }?.takeIf { $0.lifeStatus != .dead }
        let workspace = Workspace.get(byName: workspaceName)

        let workspaceFocus = workspace.toLiveFocus()
        let windowFocus = window?.toLiveFocusOrNil() ?? workspaceFocus

        return workspaceFocus.workspace != windowFocus.workspace
            ? workspaceFocus // If window and workspace become separated prefer workspace
            : windowFocus
    }
}

@MainActor private var _focus: FrozenFocus = {
    let monitor = mainMonitorInfo
    return FrozenFocus(windowId: nil, workspaceName: monitor.visibleWorkspace.name, monitorId_oneBased: monitor.monitorId_oneBased ?? 0)
}()

/// Global focus.
/// Commands must be cautious about accessing this property directly. There are legitimate cases.
/// But, in general, commands must firstly check --window-id, --workspace, AEROSPACE_WINDOW_ID env and
/// AEROSPACE_WORKSPACE env before accessing the global focus.
/// WorkspaceMenu: an older command that a newer one has overruled sees the focus as it was for it (FocusOwner.swift).
@MainActor var globalFocus: LiveFocus { (FocusTurn.overruled?.focus ?? _focus).live }
@MainActor var currentFocus: FrozenFocus { _focus }
/// WorkspaceMenu: when the focused window has left the workspace, the next one there has the focus for good. Otherwise
/// each window that registers there would take it over.
@MainActor func settleFocus() { _focus = _focus.live.frozen }

@MainActor func setFocus(to newFocus: LiveFocus) -> Bool {
    guard FocusTurn.decide(newFocus.frozen) else { return true } // WorkspaceMenu: a newer command has decided
    if _focus == newFocus.frozen { return true }
    let oldFocus = globalFocus
    // Normalize mruWindow when focus away from a workspace
    if oldFocus.workspace != newFocus.workspace {
        oldFocus.windowOrNil?.markAsMostRecentChild()
        RefreshOwner.shared.leaves(oldFocus.workspace) // WorkspaceMenu
    }

    _focus = newFocus.frozen
    if FocusCallback.isRunning { toldFocus = _focus } // WorkspaceMenu
    let status = newFocus.workspace.workspaceMonitorInfo.setVisibleWorkspace(newFocus.workspace)

    DisplayPath.shared.use(newFocus) // WorkspaceMenu
    newFocus.windowOrNil?.markAsMostRecentChild()
    return status
}
extension Window {
    @MainActor func focusWindow() -> Bool {
        if let focus = toLiveFocusOrNil() {
            return setFocus(to: focus)
        } else {
            // todo We should also exit-native-hidden/unminimize[/exit-native-fullscreen?] window if we want to fix ID-B6E178F2
            //      and retry to focus the window. Otherwise, it's not possible to focus minimized/hidden windows
            return false
        }
    }

    @MainActor func toLiveFocusOrNil() -> LiveFocus? { visualWorkspace.map { LiveFocus(windowOrNil: self, workspace: $0) } }

    /// WorkspaceMenu: call it when the window has just been closed. The focus stays on its workspace, and `FocusOwner` says who
    /// gets the keyboard now.
    @MainActor func handOverFocus() {
        guard let workspace = nodeWorkspace, let parent else { return }
        switch parent.cases {
            case .tilingContainer, .floatingWindowsContainer, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer:
                // A focused window that is still there keeps the focus, also if a newer one has come beside it
                if workspace == globalFocus.workspace { _ = setFocus(to: globalFocus) }
                FocusOwner.shared.closed(self, on: workspace)
            case .macosPopupWindowsContainer, // Don't switch back on popup destruction
                 .workspace, // Workspace is invalid parent for windows
                 .monitor, // Monitor is invalid parent for windows
                 .workspacesContainer, // WorkspacesContainer is invalid parent for windows
                 .macosMinimizedWindowsContainer: // Don't switch back on minimized windows destruction
                break
        }
    }
}

/// WorkspaceMenu: displays came or went, or a workspace has to be on another one. The keyboard must not stay in a window that
/// nobody can see.
@MainActor func keepFocusedWorkspaceVisible() {
    let workspace = globalFocus.workspace
    if !workspace.isVisible { _ = workspace.workspaceMonitorInfo.setVisibleWorkspace(workspace) }
}
extension Workspace {
    @MainActor func focusWorkspace(explicit: Bool = false) -> Bool {
        let selected = setFocus(to: toLiveFocus())
        if selected && explicit { SwitchIntent.current?.desktop = name }
        return selected
    }

    @MainActor func toLiveFocus() -> LiveFocus {
        if let wd = desktopMRU {
            LiveFocus(windowOrNil: wd, workspace: self)
        } else {
            LiveFocus(windowOrNil: nil, workspace: self) // emptyWorkspace
        }
    }
}

@MainActor private var _lastKnownFocus: FrozenFocus = _focus

// Keep desktop history independent of the origin workspace of a native Space.
@MainActor private var lastDesktop = _lastKnownFocus.workspaceName

// Used by workspace-back-and-forth
@MainActor var _prevFocusedWorkspaceName: String? = nil {
    didSet {
        prevFocusedWorkspaceDate = .now
    }
}
@MainActor var prevFocusedWorkspaceDate: Date = .distantPast
/// WorkspaceMenu: from a native Space, the last desktop is the one to go back to, and not the one before it.
@MainActor var prevFocusedWorkspace: Workspace? {
    if currentFocus.live.windowOrNil?.inNativeSpace == true { return Workspace.get(byName: lastDesktop) }
    return _prevFocusedWorkspaceName.map { Workspace.get(byName: $0) }
}

// Used by focus-back-and-forth
@MainActor private var _prevFocus: FrozenFocus? = nil
@MainActor var prevFocus: LiveFocus? { _prevFocus?.live.takeIf { $0 != globalFocus } }

@MainActor private var onFocusChangedRecursionGuard = false
/// WorkspaceMenu: what the callbacks and events have told last. A callback can wait for a slow app, and what other
/// commands change in the meantime is told after it. What it changes itself isn't.
@MainActor private var toldFocus: FrozenFocus = _focus
enum FocusCallback { @TaskLocal static var isRunning = false }

/// WorkspaceMenu identifies its own clicks. A shortcut or explicit command still owns its pointer policy.
@MainActor public var workspaceMenuHandlingClick: (@MainActor () -> Bool)?

/// While a window is in the user's hand, and when they let go of it, the pointer stays there too.
@MainActor func automaticFocusEnv(_ event: RefreshSessionEvent?) -> CmdEnv {
    switch event {
        case .resetManipulatedWithMouse: return CmdEnv(keepMenuPointer: true)
        case .globalObserver, .globalObserverLeftMouseUp, .ax, .menuBarButton,
             .socketServer(is ListWindowsCmdArgs), .socketServer(is ListWorkspacesCmdArgs), .socketServer(is ListMonitorsCmdArgs):
            return CmdEnv(keepMenuPointer: workspaceMenuHandlingClick?() == true || currentlyManipulatedWithMouseWindowId != nil)
        default: return .defaultEnv
    }
}

// Should be called in refreshSession
@MainActor func checkOnFocusChangedCallbacks_nonCancellable() async {
    if refreshSessionEvent?.isStartup == true {
        return
    }
    let focus = currentFocus.live
    let frozenFocus = focus.frozen
    if frozenFocus != _lastKnownFocus {
        _prevFocus = _lastKnownFocus
    }
    if focus.windowOrNil?.inNativeSpace != true, frozenFocus.workspaceName != lastDesktop {
        _prevFocusedWorkspaceName = lastDesktop
        lastDesktop = frozenFocus.workspaceName
    }
    _lastKnownFocus = frozenFocus

    if FocusCallback.isRunning { toldFocus = frozenFocus }
    if onFocusChangedRecursionGuard { return }
    onFocusChangedRecursionGuard = true
    defer { onFocusChangedRecursionGuard = false }
    while toldFocus != currentFocus.live.frozen {
        let previous = toldFocus
        let focus = currentFocus.live
        toldFocus = focus.frozen
        await FocusCallback.$isRunning.withValue(true) {
            await FocusTurn.followUp { await tellFocusChanged(from: previous, to: focus) }
        }
    }
}

@MainActor private func tellFocusChanged(from previous: FrozenFocus, to focus: LiveFocus) async {
    let frozenFocus = focus.frozen
    let env = automaticFocusEnv(refreshSessionEvent)
    var focusEnv = env
    // Out of a native full screen it is another Space, also back to the workspace that the window came from
    let isSwitch = frozenFocus.workspaceName != previous.workspaceName || previous.live.windowOrNil?.inNativeSpace == true && focus.windowOrNil?.inNativeSpace != true
    if workspaceMenuPointerStaysOnSwitch, isSwitch,
       frozenFocus.monitorId_oneBased == previous.monitorId_oneBased { focusEnv.keepMenuPointer = true }
    _ = await onFocusChanged(focusEnv, CmdIoImpl.emptyStdinIgnoringOut, focus)
    if frozenFocus.workspaceName != previous.workspaceName {
        onWorkspaceChanged(previous.workspaceName, frozenFocus.workspaceName, focus)
    }
    if frozenFocus.monitorId_oneBased != previous.monitorId_oneBased {
        _ = await onFocusedMonitorChanged(env, CmdIoImpl.emptyStdinIgnoringOut, focus)
    }
}

@MainActor func onFocusedMonitorChanged(_ env: CmdEnv, _ io: CmdIo, _ focus: LiveFocus) async -> Int32ExitCode {
    broadcastEvent(.focusedMonitorChanged(
        workspace: focus.workspace.name,
        monitorId_oneBased: focus.workspace.workspaceMonitorInfo.monitorId_oneBased ?? 0,
    ))
    return await config.onFocusedMonitorChanged.run(env.withFocus(focus), io)
}

@MainActor func onFocusChanged(_ env: CmdEnv, _ io: CmdIo, _ focus: LiveFocus) async -> Int32ExitCode {
    broadcastEvent(.focusChanged(
        windowId: focus.windowOrNil?.windowId,
        workspace: focus.workspace.name,
    ))
    return await config.onFocusChanged.run(env.withFocus(focus), io)
}

@MainActor private func onWorkspaceChanged(_ oldWorkspace: String, _ newWorkspace: String, _ focus: LiveFocus) {
    broadcastEvent(.workspaceChanged(
        workspace: newWorkspace,
        prevWorkspace: oldWorkspace,
    ))
    if !isUnitTest, let exec = config.execOnWorkspaceChange.first { // WorkspaceMenu: a test starts nothing on this Mac
        let process = Process()
        process.executableURL = URL(filePath: exec)
        process.arguments = Array(config.execOnWorkspaceChange.dropFirst())
        var environment = config.execConfig.envVariables
        environment[AEROSPACE_FOCUSED_WORKSPACE] = newWorkspace
        environment[AEROSPACE_PREV_WORKSPACE] = oldWorkspace
        switch focus.asLeaf {
            case .emptyWorkspace(let w):
                environment[AEROSPACE_WORKSPACE] = w.name
                environment[AEROSPACE_WINDOW_ID] = nil
            case .window(let w):
                environment[AEROSPACE_WORKSPACE] = nil
                environment[AEROSPACE_WINDOW_ID] = w.windowId.description
        }
        process.environment = environment
        _ = Result { try process.run() }
    }
}
