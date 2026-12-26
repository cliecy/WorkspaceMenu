import AppKit
import Common

struct FullscreenCommand: Command {
    let args: FullscreenCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        // WorkspaceMenu: floating windows (including Arrange-by-layout and Manual workspaces) toggle a
        // clean maximize/restore frame without flipping `isFullscreen`, so auto-snap never pulls them
        // back and pressing fullscreen a second time restores their prior size and position.
        if window.isFloating {
            let outcome = await workspaceMenuToggleFloatingFullscreen(
                window: window,
                workspace: target.workspace,
                noOuterGaps: args.noOuterGaps,
                toggle: args.toggle,
            )
            switch outcome {
                case .maximized, .restored:
                    return .succ
                case .noop(let newState):
                    switch args.failIfNoop {
                        case true: return .fail
                        case false:
                            let msg = newState
                                ? "Already fullscreen. Tip: use --fail-if-noop to exit with non-zero code"
                                : "Already not fullscreen. Tip: use --fail-if-noop to exit with non-zero code"
                            return .succ(io.err(msg))
                    }
            }
        }
        let isFullscreen = isFullscreenInStrip(window) ?? window.isFullscreen // WorkspaceMenu
        let newState: Bool = switch args.toggle {
            case .on: true
            case .off: false
            case .toggle: !isFullscreen
        }
        if newState == isFullscreen {
            switch args.failIfNoop {
                case true: return .fail
                case false:
                    let msg = newState
                        ? "Already fullscreen. Tip: use --fail-if-noop to exit with non-zero code"
                        : "Already not fullscreen. Tip: use --fail-if-noop to exit with non-zero code"
                    return .succ(io.err(msg))
            }
        }
        // WorkspaceMenu: in a scrolling workspace the column gets the full width.
        if let workspace = window.scrollingWorkspace { return toggleFullscreenInStrip(window, workspace, io) }
        window.isFullscreen = newState
        window.noOuterGapsInFullscreen = args.noOuterGaps

        // Focus on its own workspace
        window.markAsMostRecentChild()
        noteMaximizedChange(window, newState) // WorkspaceMenu: the host says that a window is maximized
        return .succ
    }
}

let noWindowIsFocused = "No window is focused"
