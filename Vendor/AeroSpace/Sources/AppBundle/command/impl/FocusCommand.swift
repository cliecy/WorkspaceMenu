import AppKit
import Common

struct FocusCommand: Command {
    let args: FocusCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if let window = target.windowOrNil, await shouldFailBecauseFullscreen_nonCancellable(
            window: window,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        // WorkspaceMenu: in Arrange-by-layout and Manual workspaces, windows live in 2D space (Grid,
        // Main-and-stack, Rows, or free-floating). Use true 2D spatial focus for directional focus so
        // focus up/down works cleanly alongside left/right, then fall back to monitor boundaries.
        if args.floatingAsTiling,
           case .direction(let direction) = args.target,
           target.workspace.floatsByMode,
           target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.isEmpty
        {
            var surroundings = Surroundings(target.windowOrNil, in: target.workspace)
            surroundings.goByFrames(await framesOfFloatingWindows(target.workspace))
            let seen = surroundings.look(direction)
            if let next = seen.window { return .from(bool: next.focusWindow()) }
            return hitWorkspaceBoundaries(seen, surroundings, io, args, direction)
        }
        // WorkspaceMenu: before floating windows are put into the tree
        let surroundings: Surroundings? = if case .direction = args.target { Surroundings(target.windowOrNil, in: target.workspace) } else { nil }
        // todo bug: floating windows break mru
        let floatingWindows = args.floatingAsTiling ? await makeFloatingWindowsSeenAsTiling(workspace: target.workspace) : []
        defer {
            if args.floatingAsTiling {
                restoreFloatingWindows(floatingWindows: floatingWindows, workspace: target.workspace)
            }
        }
        return _run(target, surroundings, io)
    }

    @MainActor private func _run(_ target: LiveFocus, _ surroundings: Surroundings?, _ io: CmdIo) -> BinaryExitCode {
        switch args.target {
            case .direction(let direction):
                guard let surroundings else { return .fail(io.err(bugPrompt())) }
                let seen = surroundings.look(direction)
                if let next = seen.window { return .from(bool: next.focusWindow()) }
                return hitWorkspaceBoundaries(seen, surroundings, io, args, direction)
            case .windowId(let windowId):
                if let windowToFocus = Window.get(byId: windowId) {
                    if windowToFocus.inNativeSpace { SwitchIntent.current?.fullscreen = windowId }
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with ID \(windowId)"))
                }
            case .dfsIndex(let dfsIndex):
                if let windowToFocus = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.getOrNil(atIndex: Int(dfsIndex)) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with DFS index \(dfsIndex)"))
                }
            case .dfsRelative(let nextPrev):
                let windows = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    switch args.boundariesAction {
                        case .stop: return .succ
                        case .fail: return .fail
                        case .wrapAroundTheWorkspace: targetIndex = (targetIndex + windows.count) % windows.count
                        case .wrapAroundAllMonitors: return .fail(io.err(bugPrompt("Must be discarded by args parser")))
                    }
                }
                return .from(bool: windows[targetIndex].focusWindow())
        }
    }
}

@MainActor private func hitWorkspaceBoundaries(
    _ seen: InDirection,
    _ surroundings: Surroundings,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            return switch args.boundariesAction {
                case .stop: .succ
                case .fail: .fail
                case .wrapAroundTheWorkspace: wrapAroundTheWorkspace(seen, io)
                case .wrapAroundAllMonitors: .fail(io.err("Must be discarded by args parser"))
            }
        case .allMonitorsOuterFrame:
            guard let wrapped = seen.wrappedDisplay else {
                return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
            }
            if let targetMonitor = seen.display {
                let landing = surroundings.landing(on: targetMonitor, direction)
                let isFocused = landing?.focusWindow() ?? targetMonitor.visibleWorkspace.focusWorkspace()
                DisplayPath.shared.crossed(direction, surroundings, to: targetMonitor, leaving: surroundings.window)
                return .from(bool: isFocused)
            } else {
                return hitAllMonitorsOuterFrameBoundaries(seen, surroundings, io, args, direction, wrapped)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ seen: InDirection,
    _ surroundings: Surroundings,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
    _ wrappedMonitor: MonitorInfo,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop:
            return .succ
        case .fail:
            return .fail
        case .wrapAroundTheWorkspace:
            return wrapAroundTheWorkspace(seen, io)
        case .wrapAroundAllMonitors:
            wrappedMonitor.visibleWorkspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)?.markAsMostRecentChild()
            let isFocused = wrappedMonitor.visibleWorkspace.focusWorkspace()
            DisplayPath.shared.crossed(direction, surroundings, to: wrappedMonitor, leaving: surroundings.window)
            return .from(bool: isFocused)
    }
}

@MainActor private func wrapAroundTheWorkspace(_ seen: InDirection, _ io: CmdIo) -> BinaryExitCode {
    guard let windowToFocus = seen.wrappedWindow else {
        return .fail(io.err(noWindowIsFocused))
    }
    return .from(bool: windowToFocus.focusWindow())
}

/// WorkspaceMenu: a window whose app doesn't answer isn't there.
@MainActor private func framesOfFloatingWindows(_ workspace: Workspace) async -> [(window: Window, frame: Rect)] {
    var result: [(window: Window, frame: Rect)] = []
    for window in workspace.floatingWindows {
        guard window.lifeStatus.isInhabited, !((window as? MacWindow)?.isHiddenInCorner ?? false) else { continue }
        guard let frame = try? await window.getAxRect(.nonCancellable) else { continue }
        result.append((window, frame))
    }
    return result
}

@MainActor private func makeFloatingWindowsSeenAsTiling(workspace: Workspace) async -> [FloatingWindowData] {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    let floatingWindowsWithTheirCenters = try? await workspace.floatingWindows
        .mapConcurrentlyOnMain(.nonCancellable) { @MainActor @Sendable window in
            // todo bug: we shouldn't access ax api here. What if the window was moved but it wasn't committed to ax yet?
            (try? await window.getCenter(.nonCancellable)).map { (window, $0) }
        }
        .filterNotNil()
    guard let floatingWindowsWithTheirCenters else { return [] }

    let floatingWindows: [FloatingWindowData] = floatingWindowsWithTheirCenters
        .filter { $0.0.parent === workspace.floatingWindowsContainer }
        .compactMap { (window, center) -> FloatingWindowData? in
            let tilingParent: TilingContainer
            let index: Int
            if let target = center.coerce(in: workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)?
                .findWindowRecursively(in: workspace.rootTilingContainer, virtual: true, fullscreenCoversAll: false)
            {
                guard let targetCenter = target.lastAppliedLayoutVirtualRect?.center else { return nil }
                guard let _tilingParent = target.parent as? TilingContainer else { return nil }
                tilingParent = _tilingParent
                index = switch tilingParent.layout {
                    case .tiles:
                        center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                            ? target.ownIndex(in: .all).orDie() + 1
                            : target.ownIndex(in: .all).orDie()
                    case .accordion:
                        center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                            ? tilingParent.children.count
                            : 0
                }
            } else {
                index = 0
                tilingParent = workspace.rootTilingContainer
            }

            let data = window.unbindFromParent()
            return FloatingWindowData(
                window: window,
                center: center,
                tilingParent: tilingParent,
                adaptiveWeight: data.adaptiveWeight,
                index: index,
            )
        }
        .sortedBy { $0.center.getProjection($0.tilingParent.orientation) }
        .reversed()

    for floating in floatingWindows { // Make floating windows be seen as tiling
        floating.window.bind(to: floating.tilingParent, adaptiveWeight: 1, index: floating.index)
    }
    return floatingWindows
}

@MainActor private func restoreFloatingWindows(floatingWindows: [FloatingWindowData], workspace: Workspace) {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    for floating in floatingWindows {
        floating.window.bind(to: workspace.floatingWindowsContainer, adaptiveWeight: floating.adaptiveWeight, index: INDEX_BIND_LAST)
    }
}

private struct FloatingWindowData {
    let window: Window
    let center: Point

    let tilingParent: TilingContainer
    let adaptiveWeight: CGFloat
    let index: Int
}

extension TreeNode {
    @MainActor func findInhabitedLeafWindowRecursive(snappedTo direction: CardinalDirection) -> Window? {
        switch nodeCases {
            case .workspace(let workspace):
                return workspace.rootTilingContainer.findInhabitedLeafWindowRecursive(snappedTo: direction)
            case .window(let window):
                return window.lifeStatus.isInhabited ? window : nil
            case .tilingContainer(let container):
                if direction.orientation == container.orientation {
                    return (direction.isPositive ? container.inhabitedChildren.last : container.inhabitedChildren.first)?
                        .findInhabitedLeafWindowRecursive(snappedTo: direction)
                } else {
                    return container.mostRecentInhabitedChild?.findInhabitedLeafWindowRecursive(snappedTo: direction)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer,
                 .monitor, .workspacesContainer,
                 .floatingWindowsContainer:
                die("Impossible")
        }
    }
}
