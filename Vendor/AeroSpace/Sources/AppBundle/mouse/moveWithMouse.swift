import AppKit
import Common

@MainActor
private var moveWithMouseTask: Task<(), any Error>? = nil

func movedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let nativeWindowId = ax.containingNativeWindowId().valueOrNil
    let notif = notif as String
    let pid = axTaskLocalAppThreadToken.orDie().pid
    Task.startUnstructured { @MainActor in try await windowMoved(nativeWindowId.flatMap { Window.get(byNativeId: $0, pid: pid) }, of: pid, notif) }
}

/// WorkspaceMenu: without the Accessibility part, so that tests can tell the engine the same
@MainActor
func windowMoved(_ window: Window?, of pid: pid_t, _ notif: String) async throws {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    // WorkspaceMenu: a late notice of a frame we asked for is no drag, also while a file is dragged
    guard let window, !RefreshOwner.shared.isOurs(window), try await isManipulatedWithMouse(window) else {
        RefreshOwner.shared.moved(window, of: pid, .ax(notif))
        return
    }
    SwitchDriver.shared.drags()
    moveWithMouseTask?.cancel()
    moveWithMouseTask = Task.startUnstructured {
        try checkCancellation(.cancellable)
        try await runLightSession(.ax(notif), token) {
            try await moveWithMouse(window)
        }
    }
}

@MainActor
private func moveWithMouse(_ window: Window) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.windowParentCases {
        case .floatingWindowsContainer:
            try await moveFloatingWindow(window)
        case .macosFullscreenWindowsContainer, .macosMinimizedWindowsContainer, .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
            return // Unconventional windows can't be moved with mouse
        case .tilingContainer:
            moveTilingWindow(window)
        case nil: return
    }
}

@MainActor
private func moveFloatingWindow(_ window: Window) async throws {
    guard let targetWorkspace = try await window.getCenter(.cancellable)?.monitorApproximation.visibleWorkspace else { return }
    guard let parent = window.parent else { return }
    if isLeftMouseButtonDown { currentlyManipulatedWithMouseWindowId = window.windowId } // WorkspaceMenu: nobody else moves it now
    if targetWorkspace != parent {
        let hasFocus = globalFocus.windowOrNil == window
        window.bindAsFloatingWindow(to: targetWorkspace)
        if hasFocus { _ = window.focusWindow() } // WorkspaceMenu: the keys stay with the window in the hand
    }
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
