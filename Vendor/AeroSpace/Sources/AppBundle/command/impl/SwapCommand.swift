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
                // WorkspaceMenu: at the edge of the workspace, with the window on the next display
                if seen.window == nil, !args.wrapAround, let display = seen.display {
                    let landing = surroundings.landing(on: display, direction) ?? display.visibleWorkspace.desktopMRU
                    guard let landing, swapAcrossWorkspaces(currentWindow, landing) else { return .fail }
                    if args.swapFocus { return .from(bool: landing.focusWindow()) }
                    guard surroundings.hasFocus else { return .succ }
                    let isFocused = currentWindow.focusWindow()
                    DisplayPath.shared.crossed(direction, surroundings, to: display, leaving: nil)
                    return .from(bool: isFocused)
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
