import AppKit
import Common

struct SwapCommand: Command {
    let args: SwapCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else {
            return .fail
        }

        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }

        let targetWindow: Window?
        switch args.target.val {
            case .direction(let direction):
                if currentWindow.isFloating, target.workspace.windowMode == .onDemand,
                   let handler = workspaceMenuActionHandler
                {
                    let result = await handler("arrange", "move-\(direction.rawValue)", target.workspace.name)
                    return result.ok ? .succ : .fail(io.err(result.message))
                }
                let surroundings = Surroundings(currentWindow, in: target.workspace)
                let seen = surroundings.look(direction)
                if seen.window == nil, args.boundaries == .allMonitorsOuterFrame, let display = seen.display { // WorkspaceMenu
                    return swapOverDisplays(currentWindow, display, direction, surroundings, io, swapFocus: args.swapFocus)
                }
                targetWindow = seen.window ?? (args.wrapAround ? seen.wrappedWindow : nil)
            case .dfsNextPrev(let nextPrev):
                let windows = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    if !args.wrapAround {
                        return .fail
                    }
                    targetIndex = (targetIndex + windows.count) % windows.count
                }
                targetWindow = windows[targetIndex]
        }

        guard let targetWindow else {
            return .fail
        }

        swapWindows(mruDominant: currentWindow, targetWindow)

        if args.swapFocus {
            return .from(bool: targetWindow.focusWindow())
        }
        return .succ
    }
}

/// WorkspaceMenu: at the edge of the workspace, with a tile on the next display. Each takes the place and the size of the other.
@MainActor private func swapOverDisplays(
    _ window: Window,
    _ display: MonitorInfo,
    _ direction: CardinalDirection,
    _ surroundings: Surroundings,
    _ io: CmdIo,
    swapFocus: Bool,
) -> BinaryExitCode {
    guard window.parent is TilingContainer, !window.isFullscreen else {
        return .fail(io.err("Only a tiled window can change places with one on another display"))
    }
    guard let other = surroundings.tileToSwap(on: display, direction) else {
        return .fail(io.err("There is no tiled window on '\(display.name)' to change places with"))
    }
    let otherHadFocus = globalFocus.windowOrNil == other
    guard swapAcrossWorkspaces(window, other) else { return .fail(io.err(bugPrompt())) }
    if swapFocus || otherHadFocus { return .from(bool: other.focusWindow()) }
    guard surroundings.hasFocus else { return .succ }
    let isFocused = window.focusWindow()
    DisplayPath.shared.crossed(direction, surroundings, to: display, leaving: nil)
    return .from(bool: isFocused)
}
