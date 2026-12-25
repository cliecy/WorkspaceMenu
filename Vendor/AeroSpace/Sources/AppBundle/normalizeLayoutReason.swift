import Common

/// WorkspaceMenu: only these windows. Nothing is new about the others.
@MainActor func normalizeLayoutReason(of windows: [Window]) async throws {
    let (popups, others) = (windows.filter { $0.parent is MacosPopupWindowsContainer }, windows.filter { !($0.parent is MacosPopupWindowsContainer) })
    try await _normalizeLayoutReason(windows: others)
    try await validateStillPopups(popups)
}

@MainActor private func validateStillPopups(_ popups: [Window]) async throws {
    for popup in popups.filterIsInstance(of: MacWindow.self) {
        let windowLevel = try await popup.getWindowLevel(.cancellable)
        if try await popup.isWindowHeuristic(windowLevel, .cancellable) == .succ(true) {
            if case .succ = try await popup.relayoutWindow(on: globalFocus.workspace, .cancellable) {
                await runOnWindowDetected(ifConventional: popup)
            }
        }
    }
}

@MainActor private func _normalizeLayoutReason(windows: [Window]) async throws {
    let cm = CancellationMode.cancellable
    let states = try await windows.mapConcurrentlyOnMain(cm) { try await $0.getMacosWindowNativeState(cm) }
    for (window, state) in zip(windows, states) where window.isBound && window.lifeStatus != .dead {
        // A minimized window has none. Taken only now, because an empty one can go while the apps answer
        let workspace = window.nodeWorkspace ?? globalFocus.workspace
        let isMacosFullscreen = state == .nativeFullscreen
        let isMacosMinimized = state == .nativeMinimized
        let isAppHidden = window.app.isHidden
        // WorkspaceMenu: an app that hid itself on `close` stays hidden even with automatic unhide on
        // (workspaceMenu/CloseHides.swift).
        let keptHiddenByClose = CloseHides.shared.keepsHidden(pid: window.app.pid, isHidden: isAppHidden)
        let isMacosWindowOfHiddenApp = !isMacosFullscreen && !isMacosMinimized && isAppHidden &&
            (!config.automaticallyUnhideMacosHiddenApps || keptHiddenByClose)
        switch window.layoutReason {
            case .standard:
                guard let parent = window.windowParentCases else { continue }
                switch true {
                    case isMacosFullscreen:
                        window.enterNativeSpace(on: workspace)
                    case isMacosMinimized:
                        window.layoutReason = .macos(prevParentKind: parent.kind)
                        window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    case isMacosWindowOfHiddenApp:
                        window.layoutReason = .macos(prevParentKind: parent.kind)
                        window.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
                    // The app has made it so small. One in a stack of others can get that small from us, but then we asked for it
                    case SwitchDriver.shared.hasShrunk(window):
                        window.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                    default: break
                }
            case .macos(let prevParentKind):
                if isMacosFullscreen && !window.inNativeSpace {
                    window.enterNativeSpace(on: workspace)
                } else if !isMacosFullscreen && !isMacosMinimized && !isMacosWindowOfHiddenApp {
                    try await exitMacOsNativeUnconventionalState(window: window, prevParentKind: prevParentKind, workspace: workspace, .cancellable)
                }
        }
    }
}

@MainActor func exitMacOsNativeUnconventionalState(
    window: Window,
    prevParentKind: WindowParentCases.Kind,
    workspace: Workspace,
    _ cm: CancellationMode,
) async throws {
    var relayoutResult: ResOrTimeout<Void> = .succ(())
    switch prevParentKind {
        case .floatingWindowsContainer:
            window.bindAsFloatingWindow(to: workspace)
        case .tilingContainer:
            relayoutResult = try await window.relayoutWindow(on: workspace, cm, forceTile: true)
        case .macosPopupWindowsContainer: // Since the window was minimized/fullscreened it was mistakenly detected as popup. Relayout the window
            relayoutResult = try await window.relayoutWindow(on: workspace, cm)
        case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer: // wtf case, should never be possible. But If encounter it, let's just re-layout window
            relayoutResult = try await window.relayoutWindow(on: workspace, cm)
    }
    if case .succ = relayoutResult { window.layoutReason = .standard } // WorkspaceMenu: not if a command cut it short
}
