import AppKit
import Common

@MainActor
private var resizeWithMouseTask: Task<(), any Error>? = nil

func resizedObs(_: AXObserver, _: AXUIElement, notif: CFString, context: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let nativeWindowId = unsafe noticedWindow(context) // WorkspaceMenu
    let pid = axTaskLocalAppThreadToken.orDie().pid
    Task.startUnstructured { @MainActor in try await windowResized(nativeWindowId.flatMap { Window.get(byNativeId: $0, pid: pid) }, of: pid, notif) }
}

/// WorkspaceMenu: without the Accessibility part, so that tests can tell the engine the same
@MainActor
func windowResized(_ window: Window?, of pid: pid_t, _ notif: String) async throws {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    // WorkspaceMenu: a late notice of a frame we asked for is no drag, also while a file is dragged
    let isOthers = window.map { !RefreshOwner.shared.isOurs($0) } ?? false
    if isOthers, let window { windowResizes(window) } // WorkspaceMenu
    // WorkspaceMenu: nil if an earlier step of the same move is still asking. What it finds goes for this one too
    guard let isInHand = isOthers ? try await isManipulatedWithMouse(window.orDie(), notif) : false else { return }
    guard let window, isInHand else {
        RefreshOwner.shared.moved(window, of: pid, .ax(notif))
        return
    }
    SwitchDriver.shared.drags()
    let press = mousePress.number
    resizeWithMouseTask?.cancel()
    resizeWithMouseTask = Task.startUnstructured {
        try checkCancellation(.cancellable)
        try await runLightSession(.ax(notif), token) {
            try await resizeWithMouse(window, press)
        }
    }
}

/// WorkspaceMenu: what a slow app has said of its window while the mouse had an edge of it is where the edge was a moment before. So it is
/// asked once more after the button is up, and until it has answered nobody touches the window. False if it has the size it had.
@MainActor private func takesLastSize(of windows: [Window], _ token: RunSessionGuard) async -> Bool {
    let isKnown = windows.count == 1 && windows[0].windowId == currentlyManipulatedWithMouseWindowId
    for window in windows {
        let before = currentlyManipulatedWithMouseWindowId, old = SwitchDriver.shared.frame(of: window)?.size, press = mousePress.number
        currentlyManipulatedWithMouseWindowId = window.windowId
        let rect = await lastFrame(of: window)
        if currentlyManipulatedWithMouseWindowId != window.windowId { return true } // Somebody else has taken over
        if press != mousePress.number, isLeftMouseButtonDown, mousePress.isOn(window) { return true } // It is in the hand again
        guard isKnown || rect.map({ rect in old.map { abs(rect.width - $0.width) > 5 || abs(rect.height - $0.height) > 5 } ?? false }) ?? false else {
            currentlyManipulatedWithMouseWindowId = before
            continue
        }
        try? await runLightSession(.resetManipulatedWithMouse, token) {
            if let rect { takeSize(of: window, rect) }
            letGoOfWindow()
        }
        return true
    }
    return false
}

/// WorkspaceMenu: an app that hangs has half a second.
@MainActor private func lastFrame(of window: Window) async -> Rect? {
    await withCheckedContinuation { answer in
        var isOpen = true
        func tell(_ rect: Rect?) {
            if isOpen { answer.resume(returning: rect) }
            isOpen = false
        }
        let limit = Task.startUnstructured { @MainActor in
            await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(500))
            tell(nil)
        }
        Task.startUnstructured { @MainActor in
            tell((try? await window.askAxRect(.cancellable)) ?? nil)
            limit.cancel()
        }
    }
}

@MainActor private func letGoOfWindow() {
    currentlyManipulatedWithMouseWindowId = nil
    for workspace in Workspace.all {
        workspace.resetResizeWeightBeforeResizeRecursive()
    }
    releaseEdge() // WorkspaceMenu
}

@MainActor private var takingSize: Task<(), Never>?

@MainActor
func resetManipulatedWithMouseIfPossible() async throws {
    // WorkspaceMenu
    await takingSize?.value
    let resized = takeResized()
    if !resized.isEmpty, TrayMenuModel.shared.isEnabled, let token: RunSessionGuard = .isServerEnabled {
        resizeWithMouseTask?.cancel()
        var isDone = false
        let task = Task.startUnstructured { @MainActor in isDone = await takesLastSize(of: resized, token) }
        takingSize = task
        await task.value
        takingSize = nil
        if isDone { return }
    }
    let held = currentlyManipulatedWithMouseWindowId
    // WorkspaceMenu: a slow app has not said yet that its window was moved, or only the beginning
    let inHand = held.flatMap { id in Window.all.first { $0.windowId == id } } ?? globalFocus.windowOrNil
    let isCarried = TrayMenuModel.shared.isEnabled && inHand.map(carriesToItsDisplay) ?? false
    if held != nil || isCarried {
        letGoOfWindow()
        // WorkspaceMenu: the user let go, so the windows go to their places at once
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        Task.startUnstructured { @MainActor in try await runLightSession(.resetManipulatedWithMouse, token) {} }
    }
}

private let adaptiveWeightBeforeResizeWithMouseKey = TreeNodeLocal<CGFloat>()

@MainActor
private func resizeWithMouse(_ window: Window, _ press: Int) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.windowParentCases {
        case nil: return
        case .floatingWindowsContainer:
            if isLeftMouseButtonDown, press == mousePress.number { currentlyManipulatedWithMouseWindowId = window.windowId } // WorkspaceMenu: nobody else resizes it now
        case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
             .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
            return // Nothing to do for unconventional windows
        case .tilingContainer:
            guard let rect = try await window.getAxRect(.cancellable) else { return }
            noAwait {
                guard isLeftMouseButtonDown, press == mousePress.number else { return } // The mouse was released while we were awaiting. The drag is already finished
                takeSize(of: window, rect)
            }
    }
}

/// The edges are where the mouse has them now.
@MainActor
private func takeSize(of window: Window, _ rect: Rect) {
    if let workspace = window.scrollingWorkspace { // WorkspaceMenu
        currentlyManipulatedWithMouseWindowId = window.windowId
        return dragEdge(of: window, to: rect.cgRect, in: workspace)
    }
    guard let lastAppliedLayoutRect = window.lastAppliedLayoutPhysicalRect else { return }
    let (lParent, lOwnIndex, _) = window.closestParent(hasInhabitedChildrenInDirection: .left, withLayout: .tiles) ?? (nil, nil, nil)
    let (dParent, dOwnIndex, _) = window.closestParent(hasInhabitedChildrenInDirection: .down, withLayout: .tiles) ?? (nil, nil, nil)
    let (uParent, uOwnIndex, _) = window.closestParent(hasInhabitedChildrenInDirection: .up, withLayout: .tiles) ?? (nil, nil, nil)
    let (rParent, rOwnIndex, _) = window.closestParent(hasInhabitedChildrenInDirection: .right, withLayout: .tiles) ?? (nil, nil, nil)
    let table: [(CGFloat, TilingContainer?, Int?, Int?)] = [
        (lastAppliedLayoutRect.minX - rect.minX, lParent, 0,                        lOwnIndex),               // Horizontal, to the left of the window
        (rect.maxY - lastAppliedLayoutRect.maxY, dParent, dOwnIndex.map { $0 + 1 }, dParent?.children.count), // Vertical, to the down of the window
        (lastAppliedLayoutRect.minY - rect.minY, uParent, 0,                        uOwnIndex),               // Vertical, to the up of the window
        (rect.maxX - lastAppliedLayoutRect.maxX, rParent, rOwnIndex.map { $0 + 1 }, rParent?.children.count), // Horizontal, to the right of the window
    ]
    for (diff, parent, startIndex, untilIndex) in table {
        if let parent, let startIndex, let untilIndex, untilIndex - startIndex > 0 && abs(diff) > 5 { // 5 pixels should be enough to fight with accumulated floating precision error
            let orientation = parent.orientation

            window.parentsWithSelf.lazy
                .prefix(while: { $0 != parent })
                .filter {
                    let parent = $0.parent as? TilingContainer
                    return parent?.orientation == orientation && parent?.layout == .tiles
                }
                .forEach { $0.setWeight(orientation, $0.getWeightBeforeResize(orientation) + diff) }
            let inhabitedSiblings = (parent.children.slice(startIndex ..< untilIndex) ?? [])
                .filter { $0.tilingTreeNodeCasesOrDie().isInhabited }
            guard let siblingDiff = diff.div(inhabitedSiblings.count) else { return }
            for sibling in inhabitedSiblings {
                sibling.setWeight(orientation, sibling.getWeightBeforeResize(orientation) - siblingDiff)
            }
        }
    }
    currentlyManipulatedWithMouseWindowId = window.windowId
}

extension TreeNode {
    @MainActor
    fileprivate func getWeightBeforeResize(_ orientation: Orientation) -> CGFloat {
        let currentWeight = getWeight(orientation) // Check assertions
        return getUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
            ?? (lastAppliedLayoutVirtualRect?.getDimension(orientation) ?? currentWeight)
            .also { putUserData(key: adaptiveWeightBeforeResizeWithMouseKey, data: $0) }
    }

    fileprivate func resetResizeWeightBeforeResizeRecursive() {
        cleanUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
        for child in children {
            child.resetResizeWeightBeforeResizeRecursive()
        }
    }
}
