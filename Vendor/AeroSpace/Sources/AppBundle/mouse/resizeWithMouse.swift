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

@MainActor
func resetManipulatedWithMouseIfPossible() async throws {
    let held = currentlyManipulatedWithMouseWindowId
    // WorkspaceMenu: a slow app has not said yet that its window was moved, or only the beginning
    let inHand = held.flatMap { id in Window.all.first { $0.windowId == id } } ?? globalFocus.windowOrNil
    let isCarried = TrayMenuModel.shared.isEnabled && inHand.map(carriesToItsDisplay) ?? false
    if held != nil || isCarried {
        currentlyManipulatedWithMouseWindowId = nil
        for workspace in Workspace.all {
            workspace.resetResizeWeightBeforeResizeRecursive()
        }
        releaseEdge() // WorkspaceMenu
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
    }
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
