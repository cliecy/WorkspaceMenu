import AppKit
import Common

@MainActor
private var moveWithMouseTask: Task<(), any Error>? = nil

func movedObs(_: AXObserver, _: AXUIElement, notif: CFString, context: UnsafeMutableRawPointer?) {
    let nativeWindowId = unsafe noticedWindow(context) // WorkspaceMenu
    let notif = notif as String
    let pid = axTaskLocalAppThreadToken.orDie().pid
    Task.startUnstructured { @MainActor in try await windowMoved(nativeWindowId.flatMap { Window.get(byNativeId: $0, pid: pid) }, of: pid, notif) }
}

/// WorkspaceMenu: without the Accessibility part, so that tests can tell the engine the same
@MainActor
func windowMoved(_ window: Window?, of pid: pid_t, _ notif: String) async throws {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    // WorkspaceMenu: a late notice of a frame we asked for is no drag, also while a file is dragged
    let isOthers = window.map { !RefreshOwner.shared.isOurs($0) && mousePress.mayHold($0) } ?? false
    // WorkspaceMenu: nil if an earlier step of the same move is still asking. What it finds goes for this one too
    guard let isInHand = isOthers ? try await isManipulatedWithMouse(window.orDie(), notif) : false else { return }
    guard let window, isInHand else {
        RefreshOwner.shared.moved(window, of: pid, .ax(notif))
        return
    }
    SwitchDriver.shared.drags()
    let press = mousePress.number
    moveWithMouseTask?.cancel()
    moveWithMouseTask = Task.startUnstructured {
        try checkCancellation(.cancellable)
        try await runLightSession(.ax(notif), token) {
            try await moveWithMouse(window, press)
        }
    }
}

@MainActor
private func moveWithMouse(_ window: Window, _ press: Int) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.windowParentCases {
        case .floatingWindowsContainer:
            if isLeftMouseButtonDown, press == mousePress.number { currentlyManipulatedWithMouseWindowId = window.windowId } // WorkspaceMenu: nobody else moves it now
            carriesToItsDisplay(window)
        case .macosFullscreenWindowsContainer, .macosMinimizedWindowsContainer, .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
            return // Unconventional windows can't be moved with mouse
        case .tilingContainer:
            if press == mousePress.number { moveTilingWindow(window) } // WorkspaceMenu: else it was let go, and the button is down for something else
        case nil: return
    }
}

/// WorkspaceMenu: a free window belongs to what the display under it shows. True if it does so only since now. Displays are
/// compared and not workspaces: if a command has shown another workspace on its display, nobody has dragged it there.
@MainActor @discardableResult
func carriesToItsDisplay(_ window: Window) -> Bool {
    guard window.isFloating, !window.isHiddenInCorner, let own = window.nodeMonitorInfo,
          let display = SwitchDriver.shared.frameInHand(of: window)?.center.monitorApproximation,
          display.rect.topLeftCorner != own.rect.topLeftCorner else { return false }
    let hasFocus = globalFocus.windowOrNil == window
    window.bindAsFloatingWindow(to: display.visibleWorkspace)
    if hasFocus { _ = window.focusWindow() }
    SwitchDriver.shared.carried()
    return true
}

@MainActor
private func moveTilingWindow(_ window: Window) {
    noAwait {
        guard isLeftMouseButtonDown else { return } // The mouse was released while runLightSession was awaiting. The drag is already finished
        currentlyManipulatedWithMouseWindowId = window.windowId
        window.lastAppliedLayoutPhysicalRect = nil
        let mouseLocation = mouseLocation
        let targetWorkspace = mouseLocation.monitorApproximation.visibleWorkspace
        let swapTarget = mouseLocation
            .findWindowRecursively(in: targetWorkspace.rootTilingContainer, virtual: false, fullscreenCoversAll: false)?
            .takeIf { $0 != window }
        if targetWorkspace != window.nodeWorkspace { // Move window to a different monitor
            let hasFocus = globalFocus.windowOrNil == window
            let width = prepareStrip(of: targetWorkspace, for: window) // WorkspaceMenu
            let parent: TilingContainer
            let index: Int
            if let swapTarget,
               let (_parent, _index) = swapTarget.nearestAliveTilingParent(),
               let targetRect = swapTarget.lastAppliedLayoutPhysicalRect
            {
                parent = _parent
                index = mouseLocation.getProjection(_parent.orientation) >= targetRect.center.getProjection(_parent.orientation)
                    ? _index + 1
                    : _index
            } else {
                parent = targetWorkspace.rootTilingContainer
                index = 0
            }
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index)
            if targetWorkspace.scrolls { // WorkspaceMenu
                let isBefore = swapTarget?.lastAppliedLayoutPhysicalRect.map { mouseLocation.x < $0.center.x } ?? false
                enterStrip(window, width: width, moving: nil, beside: swapTarget, before: isBefore)
            }
            if hasFocus { _ = window.focusWindow() } // WorkspaceMenu: the keys stay with the window in the hand
        } else if let swapTarget {
            swapWindows(mruDominant: window, swapTarget)
        }
    }
}

@MainActor
func swapWindows(mruDominant window1: Window, _ window2: Window) {
    if window1 == window2 { return }
    swapSlots(window1, window2) // WorkspaceMenu: keep the slot order of a workspace that keeps a layout in step

    let binding2 = window2.unbindFromParent()
    let binding1 = window1.unbindFromParent()

    // WorkspaceMenu: a container left with one window and a tab in the background is marked to be flattened, and takes
    // windows all the same
    for parent in [binding1.parent, binding2.parent] { (parent as? TilingContainer)?.lifeStatus = .alive }
    window2.bind(to: binding1.parent, adaptiveWeight: binding1.adaptiveWeight, index: binding1.index)
    window1.bind(to: binding2.parent, adaptiveWeight: binding2.adaptiveWeight, index: binding2.index)
    if globalFocus.windowOrNil == window1 { window1.markAsMostRecentChild() } // WorkspaceMenu: also if others have opened since it got the focus
}

extension Point {
    @MainActor
    func findWindowRecursively(
        in tree: TilingContainer,
        virtual: Bool,
        fullscreenCoversAll: Bool,
    ) -> Window? {
        if fullscreenCoversAll {
            if let window = tree.mostRecentWindowRecursive, window.isFullscreen {
                return window
            }
        }
        return _findWindowRecursively(in: tree, virtual: virtual)
    }

    @MainActor
    private func _findWindowRecursively(in tree: TilingContainer, virtual: Bool) -> Window? {
        let point = self
        let targets: [TreeNode] = switch tree.layout {
            case .tiles:
                tree.inhabitedChildren.filter {
                    (virtual ? $0.lastAppliedLayoutVirtualRect : $0.lastAppliedLayoutPhysicalRect)?.contains(point) == true
                }
            case .accordion:
                [tree.mostRecentInhabitedChild].compactMap(\.self)
        }
        // WorkspaceMenu: the next one, if a container has no window there. Upstream looks only into the first
        return targets.lazy.compactMap { target in
            switch target.tilingTreeNodeCasesOrDie() {
                case .window(let window): window
                case .tilingContainer(let container): self._findWindowRecursively(in: container, virtual: virtual)
            }
        }.first
    }
}
