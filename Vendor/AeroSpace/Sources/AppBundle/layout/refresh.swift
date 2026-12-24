import AppKit
import Common

@MainActor
private var activeRefreshTask: Task<(), any Error>? = nil

@MainActor
func scheduleCancellableCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) {
    activeRefreshTask?.cancel()
    let prev = activeRefreshTask
    activeRefreshTask = Task.startUnstructured { @MainActor in
        _ = await prev?.result
        try checkCancellation(.cancellable)
        await runHeavyCompleteRefreshSession(
            event,
            assumeCancellable: true,
            optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces,
        )
    }
}

@MainActor
func runHeavyCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    assumeCancellable: Bool,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) async {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if !TrayMenuModel.shared.isEnabled { return }
    if !WindowPermission.shared.mayRefresh(event) { return } // WorkspaceMenu
    let res = await Result {
        try await $refreshSessionEvent.withValue(event) {
            let nativeFocused = try await getNativeFocusedWindow(.cancellable)
            if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
            updateFocusCache(nativeFocused)

            if shouldLayoutWorkspaces && optimisticallyPreLayoutWorkspaces { try await layoutWorkspaces() }

            await refreshModel_nonCancellable()
            try await refresh()
            gcMonitors()

            updateTrayText()
            SecureInputPanel.shared.refresh()
            try await normalizeLayoutReason()
            publishNativeSpaceChanges()
            if shouldLayoutWorkspaces { try await layoutWorkspaces() }
        }
    }
    switch res {
        case .success(()): break
        case .failure(let err as CancellationError): check(assumeCancellable, "Non cancellable refresh session was canceled: \(err) (\(type(of: err)))")
        case .failure(let err): die("Illegal error: \(err)")
    }
}

@MainActor
func runLightSession<T>(
    _ event: RefreshSessionEvent,
    _: RunSessionGuard,
    body: @MainActor () async throws -> T,
) async throws -> T {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if !WindowPermission.shared.mayRun(event) { throw WindowPermissionMissing() } // WorkspaceMenu
    activeRefreshTask?.cancel() // Give priority to runSession
    return try await $refreshSessionEvent.withValue(event) {
        let nativeFocused = try await getNativeFocusedWindow(.cancellable)
        if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
        updateFocusCache(nativeFocused)
        let focusBefore = globalFocus.windowOrNil

        await refreshModel_nonCancellable()
        let intent = SwitchIntent()
        let result = try await SwitchIntent.$current.withValue(intent) { try await body() }
        await refreshModel_nonCancellable()

        let focusAfter = globalFocus.windowOrNil

        updateTrayText()
        SecureInputPanel.shared.refresh()
        // WorkspaceMenu: the focus goes out behind the frames of the windows to show and before the old ones are
        // hidden, which can wait for a slow app. Keys typed right after a switch must not go to the old window.
        let syncFocusToMacOs: @MainActor () -> Void = {
            if intent.desktop != nil || intent.fullscreen != nil {
                let empty = intent.desktop == globalFocus.workspace.name && focusAfter == nil
                workspaceMenuSwitchRequested?(empty ? globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId : nil)
            }
            // A later session may have moved the focus on while this one read frames
            guard globalFocus.windowOrNil == focusAfter else { return }
            if let window = focusAfter as? MacWindow, intent.desktop != nil && focusBefore?.inNativeSpace == true {
                window.macApp.nativeFocus(window.windowId, forceRaise: true)
            } else if focusBefore != focusAfter || (intent.fullscreen != nil && intent.fullscreen == focusAfter?.windowId) {
                focusAfter?.nativeFocus()
            }
        }
        if event.isFocusFollowsMouse {
            syncFocusToMacOs()
        } else {
            // From a native fullscreen Space macOS switches the Space first. Nothing slides in sight there.
            let focusing = focusBefore != focusAfter && focusBefore?.inNativeSpace != true ? focusAfter : nil
            try await layoutWorkspaces(focusing: focusing, afterShowing: syncFocusToMacOs)
        }
        if !event.isFocusFollowsMouse { scheduleCancellableCompleteRefreshSession(event) }
        return result
    }
}

enum RunSessionGuard: Sendable {
    case forceRun

    @MainActor
    static var isServerEnabled: Self? { TrayMenuModel.shared.isEnabled ? forceRun : nil }
    @MainActor
    static func isServerEnabled(orIsEnableCommand command: (any Command)?) -> Self? {
        command is EnableCommand ? .forceRun : .isServerEnabled
    }
    @MainActor
    static func checkServerIsEnabledOrDie(fileId: MyFileId = #myFileId) -> Self {
        .isServerEnabled ?? dieT("server is disabled", fileId: fileId)
    }
}

@MainActor
func refreshModel_nonCancellable() async {
    if refreshSessionEvent?.isFocusFollowsMouse == true {
        await checkOnFocusChangedCallbacks_nonCancellable()
    } else {
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        await checkOnFocusChangedCallbacks_nonCancellable()
        normalizeContainers()
        noteWorkspaceMonitorShapes() // WorkspaceMenu: layouts that follow the screen
    }
}

@MainActor
private func refresh() async throws {
    // Garbage collect terminated apps and windows before working with all windows
    let mapping: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] = try await MacApp
        .refreshAllAndGetAliveWindowIds(frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    let aliveWindowIds = mapping.values.compactMap(\.valueOrNilIfTimeout).flatMap(\.keys).toSet()
    let timedOutApps = mapping.filter { $0.value == .timeout }.keys.toSet()

    for window in MacWindow.allWindows {
        if !aliveWindowIds.contains(window.windowId) && !timedOutApps.contains(window.macApp) {
            window.lifeStatus = .dead
            window.garbageCollect(skipClosedWindowsCache: false)
        }
    }
    for (app, windows) in mapping {
        for (windowId, lifeStatus) in windows.valueOrNilIfTimeout ?? [:] {
            try await MacWindow.getOrRegister(windowId: windowId, macApp: app)?.lifeStatus = lifeStatus
        }
    }

    // Garbage collect workspaces after apps, because workspaces contain apps.
    Workspace.garbageCollectUnusedWorkspaces()
}

func refreshObs(_: AXObserver, _: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    Task.startUnstructured { @MainActor in
        if !TrayMenuModel.shared.isEnabled { return }
        scheduleCancellableCompleteRefreshSession(.ax(notif))
    }
}

enum OptimalHideCorner {
    case bottomLeftCorner, bottomRightCorner
}

/// `afterShowing` runs once, when the frames of the windows to show are on their way and nothing is hidden yet. If
/// `focusing` is coming out of its corner, its app has taken the frame by then, or its time was up.
@MainActor
func layoutWorkspaces(focusing: Window? = nil, afterShowing: @MainActor () -> Void = {}) async throws {
    CornerArrivals.shared.forgetGone()
    if !TrayMenuModel.shared.isEnabled {
        for workspace in Workspace.all {
            for window in workspace.allLeafWindowsRecursive where !window.inNativeSpace { window.unhideFromCorner() }
            try await workspace.layoutWorkspace() // Unhide tiling windows from corner
        }
        CornerArrivals.shared.forgetAll() // Nothing gets hidden while paused
        afterShowing()
        return
    }
    try await enforceWorkspaceWindowModes() // WorkspaceMenu: apply per-workspace modes before any frame
    conformWorkspaceLayouts() // WorkspaceMenu: keep shaped workspaces in their layout's shape
    // to reduce flicker, first unhide visible workspaces, then hide invisible ones
    for monitor in globalUnsortedMonitorInfos {
        // WorkspaceMenu: the display may be gone since the pass waited for an app
        guard globalUnsortedMonitorInfos.contains(where: { $0.rect.topLeftCorner == monitor.rect.topLeftCorner }) else { continue }
        let workspace = monitor.visibleWorkspace
        for window in workspace.allLeafWindowsRecursive where !window.inNativeSpace { window.unhideFromCorner() }
        try await workspace.layoutWorkspace()
    }
    if let focusing { await CornerArrivals.shared.waitToFocus(focusing) }
    afterShowing()
    // WorkspaceMenu: hide the old windows only once the new ones are out, or the desktop shows in between
    let hasWindowsToHide = Workspace.all.contains { workspace in
        !workspace.isVisible && workspace.allLeafWindowsRecursive.contains { !$0.inNativeSpace && !$0.isHiddenInCorner }
    }
    if hasWindowsToHide { try await CornerArrivals.shared.wait() }

    // The displays may have changed during the wait
    let monitors = globalUnsortedMonitorInfos
    var monitorToOptimalHideCorner: [Point: OptimalHideCorner] = [:]
    for monitor in monitors {
        let xOff = monitor.width * 0.1
        let yOff = monitor.height * 0.1
        // brc = bottomRightCorner
        let brc1 = monitor.rect.bottomRightCorner + Point(x: 2, y: -yOff)
        let brc2 = monitor.rect.bottomRightCorner + Point(x: -xOff, y: 2)
        let brc3 = monitor.rect.bottomRightCorner + Point(x: 2, y: 2)

        // blc = bottomLeftCorner
        let blc1 = monitor.rect.bottomLeftCorner + Point(x: -2, y: -yOff)
        let blc2 = monitor.rect.bottomLeftCorner + Point(x: xOff, y: 2)
        let blc3 = monitor.rect.bottomLeftCorner + Point(x: -2, y: 2)

        func contains(_ monitor: MonitorInfo, _ point: Point) -> Int { monitor.rect.contains(point) ? 1 : 0 }
        let important = 10

        let corner: OptimalHideCorner =
            monitors.sumOfInt { contains($0, blc1) + contains($0, blc2) + important * contains($0, blc3) } <
            monitors.sumOfInt { contains($0, brc1) + contains($0, brc2) + important * contains($0, brc3) }
            ? .bottomLeftCorner
            : .bottomRightCorner
        monitorToOptimalHideCorner[monitor.rect.topLeftCorner] = corner
    }

    var windowsToHide: [(window: Window, corner: OptimalHideCorner)] = []
    for workspace in Workspace.all where !workspace.isVisible {
        guard let monitorInfo = workspace.nodeMonitorInfo else { continue }
        let corner = monitorToOptimalHideCorner[monitorInfo.rect.topLeftCorner] ?? .bottomRightCorner
        windowsToHide += workspace.allLeafWindowsRecursive.filter { !$0.inNativeSpace }.map { ($0, corner) }
    }
    // WorkspaceMenu: all at once, so an app that doesn't answer only holds up its own windows
    _ = try await windowsToHide.mapConcurrentlyOnMain(.cancellable) { window, corner in
        // A concurrent session may show the workspace, pause tiling or close the window in the meantime
        let isWanted: @MainActor () -> Bool = { TrayMenuModel.shared.isEnabled && window.nodeWorkspace?.isVisible == false }
        if isWanted() { try await window.hideInCorner(corner, isWanted: isWanted) }
    }
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}
