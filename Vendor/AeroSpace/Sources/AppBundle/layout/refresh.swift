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
            let read = FocusOwner.shared.nextRead()
            let nativeFocused = try await getNativeFocusedWindow(.cancellable)
            if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
            await FocusOwner.shared.reported(nativeFocused, read: read)
            try checkCancellation(.cancellable)

            return try await FocusTurn.$cause.withValue(read) {
                await refreshModel_nonCancellable()
                let isFocusedAway = nativeFocused != nil && nativeFocused?.visualWorkspace == nil // WorkspaceMenu
                var unsettled = try await RefreshOwner.shared.take(work, from: source)
                // Garbage collect workspaces after apps, because workspaces contain apps.
                Workspace.garbageCollectUnusedWorkspaces()
                normalizeContainers()

                updateTrayText()
                SecureInputPanel.shared.refresh()
                unsettled.unread.formUnion(try await normalizeLayoutReason(of: Window.all.filter { work.answers[$0.app.pid] != nil || work.windows[$0.windowId] != nil }))
                // WorkspaceMenu: it has just come out of the Dock. It had no workspace when this pass asked who has the keyboard
                if isFocusedAway, let nativeFocused, nativeFocused.visualWorkspace != nil { unsettled.inDoubt.insert(nativeFocused.app.pid) }
                publishNativeSpaceChanges()
                try checkCancellation(.cancellable)
                FocusOwner.shared.askIfUnasked()
                if shouldLayoutWorkspaces { try await layoutWorkspaces() }
                return unsettled
            }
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
    picksWorkspace: WorkspacePick? = nil, // WorkspaceMenu: see FocusTurn
    picksFocus: Bool = false,
    closes: Bool = false,
    body: @MainActor () async throws -> T,
) async throws -> T {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if !WindowPermission.shared.mayRun(event) { throw WindowPermissionMissing() } // WorkspaceMenu
    if !event.isFocusFollowsMouse { RefreshOwner.shared.commandBegan() } // Give priority to runSession
    defer { if !event.isFocusFollowsMouse { RefreshOwner.shared.commandEnded(event) } }
    cancelFocusFollowsMouse(event) // WorkspaceMenu: it is older
    return try await $refreshSessionEvent.withValue(event) {
        let turn = FocusTurn(picksWorkspace: picksWorkspace, picksFocus: picksFocus || event.isFocusFollowsMouse, closes: closes)
        defer { turn.end() }
        let result = try await FocusTurn.$cause.withValue(turn.number) {
            try await turn.readFront()
            await refreshModel_nonCancellable()
            let intent = SwitchIntent(), workspace = globalFocus.workspace.name
            SwitchLog.shared?.reached(.begun)
            do {
                let result = try await turn.run {
                    try await SwitchIntent.$current.withValue(intent) { try await body() }
                }
                SwitchLog.shared?.reached(.done)
                if !event.isStartup, globalFocus.workspace.name != workspace { SavedPlaces.shared.userWentElsewhere() } // WorkspaceMenu
                await refreshModel_nonCancellable()
                // WorkspaceMenu: `SwitchOwner` says when it goes out
                turn.ask(intent)

                updateTrayText()
                SecureInputPanel.shared.refresh()
                if event.isFocusFollowsMouse {
                    FocusOwner.shared.sendNow()
                } else {
                    let tellHost: @MainActor () -> Void = {
                        let empty = intent.desktop == globalFocus.workspace.name && globalFocus.windowOrNil == nil
                        workspaceMenuSwitchRequested?(empty ? globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId : nil)
                    }
                    // Without an intent, the one of an earlier command still counts
                    let hasIntent = intent.desktop != nil || intent.fullscreen != nil
                    try await layoutWorkspaces(isCommand: true, beforeFocus: hasIntent ? tellHost : nil)
                }
                return result
            } catch {
                turn.ask(intent)
                FocusOwner.shared.sendNow()
                throw error
            }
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

/// WorkspaceMenu: the window modes are the only step that can wait for an app. Everything after it is `SwitchDriver`'s.
/// `beforeFocus` runs right before the focus goes out.
@MainActor
func layoutWorkspaces(isCommand: Bool = false, beforeFocus: (@MainActor () -> Void)? = nil) async throws {
    if TrayMenuModel.shared.isEnabled { try await enforceWorkspaceWindowModes() }
    if isCommand { SwitchLog.shared?.reached(.rules) }
    SwitchDriver.shared.wish(isCommand: isCommand, beforeFocus: beforeFocus)
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}
