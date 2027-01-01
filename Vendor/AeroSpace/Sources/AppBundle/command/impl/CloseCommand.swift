import AppKit
import Common

struct CloseCommand: Command {
    let args: CloseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    /// WorkspaceMenu: a press that has waited this long for a slow app closes nothing. The person has gone on.
    static let pressLimit: Duration = .seconds(5)

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        // WorkspaceMenu: the program may be on its way out by now
        if let turn = FocusTurn.current, EngineTime.current.now() > turn.time + Self.pressLimit || SwitchDriver.shared.state.hasQuit {
            return .fail(io.err("Too late to close a window"))
        }
        // WorkspaceMenu: the window that the person sees in front can be one that has no workspace
        let isNamed = args.windowId != nil || args.workspaceName != nil || env.windowId != nil || env.workspaceName != nil
        if !isNamed, let turn = FocusTurn.current, await turn.isInDoubtAboutWhatIsOnTop() { return .fail(io.err("Another app has come to the front")) }
        if !isNamed, let turn = FocusTurn.current, let other = turn.otherInFront {
            switch other {
                case .popup(let window): window.closeAxWindow()
                case .own(let close?): close()
                case .own(nil): return .fail(io.err("The window in front can't be closed"))
            }
            return .succ
        }
        let window: Window
        // WorkspaceMenu: not what has the focus by now, that can be another one
        if !isNamed, let turn = FocusTurn.current, turn.knowsWhatToClose {
            guard let inFront = await turn.windowToClose() else { return .fail(io.err("No window was in front")) }
            window = inFront
            if window.parent is MacosPopupWindowsContainer {
                window.closeAxWindow()
                return .succ
            }
        } else {
            guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
            guard let focused = target.windowOrNil else {
                return .fail(io.err("Empty workspace"))
            }
            window = focused
        }
        // WorkspaceMenu
        guard RefreshOwner.shared.mayClose(window) else { return .fail(io.err("The window closes already, or another tab is in front of it")) }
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
