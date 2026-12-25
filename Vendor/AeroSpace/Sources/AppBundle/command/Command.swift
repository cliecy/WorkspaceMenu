import AppKit
import Common

protocol Command: AeroAny, Equatable, Sendable {
    associatedtype T: CmdArgs

    var args: T { get }
    @MainActor
    func run(_ env: CmdEnv, _ io: CmdIo) async -> T.ExitCodeType

    /// We should reset closedWindowsCache when the command can potentially change the tree
    var shouldResetClosedWindowsCache: Bool { get }
}

extension Command {
    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.args.equals(rhs.args)
    }

    nonisolated func equals(_ other: any Command) -> Bool {
        (other as? Self).flatMap { self == $0 } ?? false
    }
}

extension Command {
    var info: CmdStaticInfo { T.info }
    /// WorkspaceMenu: it goes to a workspace, whatever window has the focus.
    var picksWorkspace: Bool { self is WorkspaceCommand || self is WorkspaceBackAndForthCommand }
    /// WorkspaceMenu: it changes nothing, so nothing has to follow it. Scripts and status bars send these all the time.
    var onlyReads: Bool {
        switch self {
            case is ListAppsCommand, is ListExecEnvVarsCommand, is ListModesCommand, is ListMonitorsCommand, is ListWindowsCommand,
                 is ListWorkspacesCommand, is ConfigCommand, is EchoCommand, is TestCommand, is TestNotCommand, is TrueCommand, is FalseCommand: true
            default: false
        }
    }
    /// WorkspaceMenu: it says where the focus goes.
    var picksFocus: Bool { self is FocusCommand || self is FocusMonitorCommand || self is FocusBackAndForthCommand }
}

extension Command {
    @MainActor
    @discardableResult
    func run(_ env: CmdEnv, _ stdin: consuming CmdStdin) async -> CmdResult {
        return await Shell.cmd(self).run(env, stdin)
    }
}

extension Shell where T == any Command {
    /// WorkspaceMenu: what follows the first command works with the workspace that one picked.
    var picksWorkspace: Bool { flatten().first?.picksWorkspace == true }
    var picksFocus: Bool { flatten().contains { $0.picksFocus } }
    /// WorkspaceMenu: a shortcut that starts something else. What comes to the front next can be that.
    var startsOthers: Bool { flatten().contains { $0 is ExecAndForgetCommand } }
}
