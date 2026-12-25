import AppKit
import Common

/// WorkspaceMenu: takes what the apps have said, brings the tree up to date and lays the windows out. Nil if it was cut short.
/// Only `RefreshOwner` starts one.
@MainActor
func runRefreshPass(
    _ work: RefreshRequests.Work,
    from source: RefreshSource,
    _ event: RefreshSessionEvent,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
) async -> RefreshRequests.Unsettled? {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    let res = await Result {
        try await $refreshSessionEvent.withValue(event) {
            gcMonitors()
            let read = RefreshOwner.shared.nextFocusRead()
            let nativeFocused = try await getNativeFocusedWindow(.cancellable)
            if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
            if RefreshOwner.shared.isNews(read) { updateFocusCache(nativeFocused) }

            await refreshModel_nonCancellable()
            let unsettled = try await RefreshOwner.shared.take(work, from: source)
            // Garbage collect workspaces after apps, because workspaces contain apps.
            Workspace.garbageCollectUnusedWorkspaces()
            normalizeContainers()

            updateTrayText()
            SecureInputPanel.shared.refresh()
            try await normalizeLayoutReason(of: Window.all.filter { work.answers[$0.app.pid] != nil || work.windows[$0.windowId] != nil })
            publishNativeSpaceChanges()
            if shouldLayoutWorkspaces { try await layoutWorkspaces() }
            return unsettled
        }
    }
    switch res {
        case .success(let unsettled): return unsettled
        case .failure(is CancellationError): return nil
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
    if !event.isFocusFollowsMouse { RefreshOwner.shared.commandBegan() } // Give priority to runSession
    defer { if !event.isFocusFollowsMouse { RefreshOwner.shared.commandEnded(event) } }
    return try await $refreshSessionEvent.withValue(event) {
        let read = RefreshOwner.shared.nextFocusRead()
        let nativeFocused = try await getNativeFocusedWindow(.cancellable)
        if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
        if RefreshOwner.shared.isNews(read) { updateFocusCache(nativeFocused) }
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
        keepFocusedWorkspaceVisible() // WorkspaceMenu
        await checkOnFocusChangedCallbacks_nonCancellable()
        normalizeContainers()
        noteWorkspaceMonitorShapes() // WorkspaceMenu: layouts that follow the screen
    }
}

func refreshObs(_: AXObserver, _: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let pid = axTaskLocalAppThreadToken.orDie().pid
    Task.startUnstructured { @MainActor in RefreshOwner.shared.request(.app(pid), .ax(notif)) }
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
