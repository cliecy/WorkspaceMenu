import AppKit
import Common

struct CloseCommand: Command {
    let args: CloseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        // WorkspaceMenu: the window that the person sees in front can be one that has no workspace
        let isNamed = args.windowId != nil || args.workspaceName != nil || env.windowId != nil || env.workspaceName != nil
        if !isNamed, let turn = FocusTurn.current, let other = turn.otherInFront {
            switch other {
                case .popup(let window): window.closeAxWindow()
                case .own(let close?): close()
                case .own(nil): return .fail(io.err("The window in front can't be closed"))
            }
            return .succ
        }
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err("Empty workspace"))
        }
        // WorkspaceMenu
        guard RefreshOwner.shared.mayClose(window, isNamed: isNamed) else { return .fail(io.err("The window closes already, or another tab is in front of it")) }
        // todo bug: getAxWindowsCount doesn't count for macos native fullscreen windows
        // Access ax directly. Not cool :(
        // WorkspaceMenu: Accessibility names neither the tabs behind another one nor what is on other desktops
        if await args.quitIfLastWindow.andAsync({ @MainActor @Sendable in await window.isListedAlone() && NativeTabs.shared.isOnlyWindow(window) }) {
            let app = window.app
            if window.quitApp() {
                for workspace in Workspace.all {
                    for window in workspace.allLeafWindowsRecursive where window.app.pid == app.pid {
                        RefreshOwner.shared.closing(window, isAppQuitting: true)
                    }
                }
                return .succ
            } else {
                return .fail(io.err("Failed to quit '\(window.app.name ?? "Unknown app")'"))
            }
        } else {
            // WorkspaceMenu: remember the app, in case it answers by hiding itself (workspaceMenu/CloseHides.swift).
            CloseHides.shared.noteClose(pid: window.app.pid)
            window.closeAxWindow()
            return .succ
        }
    }
}
