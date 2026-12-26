import AppKit
import Common

final class MacWindow: Window {
    let macApp: MacApp

    @MainActor private init(
        _ id: OpaqueWindowId,
        _ actor: MacApp,
        lastFloatingSize: CGSize?,
        parent: NonLeafTreeNodeObject,
        adaptiveWeight: CGFloat,
        index: Int,
    ) {
        self.macApp = actor
        super.init(id: id, actor, lastFloatingSize: lastFloatingSize, parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static var allWindowsMap: [OpaqueWindowId: MacWindow] = [:]
    @MainActor static var allWindows: [MacWindow] { Array(allWindowsMap.values) }

    @MainActor
    @discardableResult
    static func getOrRegister(windowId: OpaqueWindowId, macApp: MacApp) async throws -> MacWindow? {
        if let existing = allWindowsMap[windowId] {
            if existing.isNewSince != nil { try await RefreshOwner.shared.settle(existing) } // WorkspaceMenu
            return existing
        }
        let rect = try await macApp.getAxRect(windowId, .cancellable)

        // atomic synchronous section
        if let existing = allWindowsMap[windowId] { return existing }
        let window = MacWindow(windowId, macApp, lastFloatingSize: rect?.size, parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        allWindowsMap[windowId] = window

        try await RefreshOwner.shared.appeared(window, at: rect) // WorkspaceMenu: gives it its place, or leaves it among the popups
        try await debugWindowsIfRecording(window, .cancellable)
        return window
    }

    // var description: String {
    //     let description = [
    //         ("title", title),
    //         ("role", axWindow.get(Ax.roleAttr)),
    //         ("subrole", axWindow.get(Ax.subroleAttr)),
    //         ("identifier", axWindow.get(Ax.identifierAttr)),
    //         ("modal", axWindow.get(Ax.modalAttr).map { String($0) } ?? ""),
    //         ("windowId", String(windowId)),
    //     ].map { "\($0.0): '\(String(describing: $0.1))'" }.joined(separator: ", ")
    //     return "Window(\(description))"
    // }

    func isWindowHeuristic(_ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> { // todo cache
        try await macApp.isWindowHeuristic(windowId, windowLevel, cm)
    }

    func isDialogHeuristic(_ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> { // todo cache
        try await macApp.isDialogHeuristic(windowId, windowLevel, cm)
    }

    func dumpAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await macApp.dumpWindowAxInfo(windowId: windowId, cm)
    }

    /// WorkspaceMenu: as it is now. An app can change it at any time.
    @MainActor var windowLevel: MacOsWindowLevel? { SwitchDriver.shared.glance(at: self).map { .new(windowLevel: $0.layer) } }

    @MainActor override func getWindowType(_ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType>? {
        try await macApp.getAxUiElementWindowType(windowId, windowLevel, cm)
    }

    func setNativeMinimized(_ value: Bool) {
        macApp.setNativeMinimized(windowId, value)
    }

    @MainActor override func garbageCollect() {
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return
        }
        unbindFromParent()
    }

    override func getTitle(_ cm: CancellationMode) async throws -> String {
        if await !WindowPermission.shared.mayAsk { return "" } // WorkspaceMenu: `list-windows` also asks outside a session
        return try await macApp.getAxTitle(windowId, cm) ?? ""
    }

    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { try await macApp.isMacosNativeFullscreen(windowId, cm) == true }
    override func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { try await macApp.isMacosNativeMinimized(windowId, cm) == true }
    override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await macApp.getMacosWindowNativeState(windowId, cm)
    }

    /// WorkspaceMenu: the app no longer has it, or the user put it away.
    @MainActor override func hasEnded() async -> Bool {
        if macApp.nsApp.isTerminated || macApp.nsApp.isHidden { return true }
        return (try? await macApp.hasEnded(windowId, .cancellable)) ?? false
    }

    /// WorkspaceMenu
    @MainActor override func isListedAlone() async -> Bool {
        if (try? await macApp.getAxWindowsCount(.nonCancellable)) != 1 { return false }
        return (try? await macApp.getTabsCount(windowId, .nonCancellable)) ?? 0 <= 1
    }
    @MainActor override func quitApp() -> Bool { isUnitTest || macApp.nsApp.terminate() } // WorkspaceMenu

    @MainActor override func nativeFocus(raise: Bool) {
        macApp.nativeFocus(windowId, forceRaise: raise || inNativeSpace)
    }

    override func closeAxWindow() {
        RefreshOwner.shared.closing(self) // WorkspaceMenu: it keeps its place, because its app can refuse
        macApp.closeAndUnregisterAxWindow(windowId)
    }

    /// WorkspaceMenu: where it is as far as commands are concerned, hidden or on its way as it may be (`SwitchDriver`). While the
    /// mouse moves it, only the app knows.
    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        if !isLeftMouseButtonDown, let frame = SwitchDriver.shared.frame(of: self) { return frame }
        return try await askAxRect(cm)
    }

    @MainActor override func askAxRect(_ cm: CancellationMode) async throws -> Rect? { try await macApp.getAxRect(windowId, cm) }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { try await getAxRect(cm)?.size }
}

extension Window {
    @MainActor
    func relayoutWindow(on workspace: Workspace, _ cm: CancellationMode, forceTile: Bool = false) async throws -> ResOrTimeout<Void> {
        if forceTile && workspace.floatsByMode {
            // WorkspaceMenu: on-demand and native workspaces never tile.
            floatKeepingGeometry(self, in: workspace, byMode: true)
            return .succ(())
        }
        if forceTile {
            relayoutWindow(unbindAndGetBindingDataForNewTilingWindow(workspace, window: self))
        } else {
            guard case .succ(let type) = try await getWindowType(cm) ?? .succ(.window) else { return .timeout }
            // WorkspaceMenu: an empty workspace that the user left while the app took its time doesn't exist any more
            relayoutWindow(as: type, on: Workspace.get(byName: workspace.name))
        }
        return .succ(())
    }

    /// WorkspaceMenu: without asking its app.
    @MainActor func relayoutWindow(as type: AxUiElementWindowType, on workspace: Workspace) {
        relayoutWindow(unbindAndGetBindingDataForNewWindow(type, workspace, window: self))
    }

    @MainActor private func relayoutWindow(_ data: BindingData) {
        if data.parent is TilingContainer { lastPlaced = ({ [weak self] in self }, Window.uses) }
        bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        recordNewWindowOrigin(windowId, data.origin)
    }
}

/// WorkspaceMenu: windows that are tiled again one after the other stand in that order, until another one is used.
@MainActor private var lastPlaced: (window: () -> Window?, uses: Int)?

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewWindow(_ windowType: AxUiElementWindowType, _ workspace: Workspace, window: Window?) -> BindingData {
    switch windowType {
        case .popup: BindingData(parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .dialog: BindingData(parent: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST, origin: .dialog)
        // WorkspaceMenu: a window placed in an on-demand or native workspace floats from the start.
        case .window where workspace.floatsByMode:
            BindingData(parent: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST, origin: .modeFloat)
        case .window: unbindAndGetBindingDataForNewTilingWindow(workspace, window: window)
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewTilingWindow(_ workspace: Workspace, window: Window?) -> BindingData {
    window?.unbindFromParent() // It's important to unbind to get correct data from below
    let placed = lastPlaced.flatMap { $0.uses == Window.uses ? $0.window() : nil }
    let neighbour = placed?.nodeWorkspace === workspace ? placed : workspace.mostRecentWindowRecursive
    if let (tilingParent, index) = neighbour?.nearestAliveTilingParent() {
        return BindingData(parent: tilingParent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
    } else {
        return BindingData(
            parent: workspace.rootTilingContainer,
            adaptiveWeight: WEIGHT_AUTO,
            index: INDEX_BIND_LAST,
        )
    }
}

@MainActor
func runOnWindowDetected(ifConventional window: Window) async {
    switch window.windowParentCases {
        case .tilingContainer, .floatingWindowsContainer, .macosMinimizedWindowsContainer,
             .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
            let layout = global_layoutForNextDetectedWindow
            global_layoutForNextDetectedWindow = nil
            defer {
                if let layout {
                    await LayoutCommand(args: LayoutCmdArgs(rawArgs: [], toggleBetween: [layout]))
                        .run(.defaultEnv.withWindowId(window.windowId), .emptyStdin)
                }
            }
            if let layout {
                await LayoutCommand(args: LayoutCmdArgs(rawArgs: [], toggleBetween: [layout]))
                    .run(.defaultEnv.withWindowId(window.windowId), .emptyStdin)
            }
            await FocusTurn.followUp { _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, window) }
        case .macosPopupWindowsContainer, nil:
            break
    }
}

@MainActor
func onWindowDetected(_ env: CmdEnv, _ io: CmdIo, _ window: Window) async -> Int32ExitCode {
    workspaceMenuRulesBegin(window.windowId) // WorkspaceMenu: floats requested by these callbacks are a rule's
    defer { workspaceMenuRulesEnd(window.windowId) }
    broadcastEvent(.windowDetected(
        windowId: window.windowId,
        workspace: window.nodeWorkspace?.name,
        appBundleId: window.app.rawAppBundleId,
        appName: window.app.name,
    ))
    var lastExitCode = Int32ExitCode.succ
    for callback in config.onWindowDetected where await callback.matches(window) {
        lastExitCode = await callback.run.run(env.withWindowId(window.windowId), io)
        if !callback.checkFurtherCallbacks {
            return lastExitCode
        }
    }
    return lastExitCode
}

extension WindowDetectedCallback {
    @MainActor
    func matches(_ window: Window) async -> Bool {
        switch self.matcher {
            case .legacy(let matcher):
                if let startupMatcher = matcher.duringAeroSpaceStartup, startupMatcher != isStartup {
                    return false
                }
                if let regex = matcher.windowTitleRegexSubstring, (try? await window.getTitle(.nonCancellable))?.contains(caseInsensitiveRegex: regex) != true {
                    return false
                }
                if let appId = matcher.appId, appId != window.app.rawAppBundleId {
                    return false
                }
                if let regex = matcher.appNameRegexSubstring, !(window.app.name ?? "").contains(caseInsensitiveRegex: regex) {
                    return false
                }
                if let workspace = matcher.workspace, workspace != window.nodeWorkspace?.name {
                    return false
                }
                return true
            case .command(let command):
                return await command.run(.defaultEnv.withWindowId(window.windowId), .emptyStdin).exitCode.rawValue == 0
        }
    }
}
