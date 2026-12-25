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

/// WorkspaceMenu: how a command says which workspace it goes to.
enum WorkspacePick {
    /// It is the same one whatever happened before, so the command doesn't wait for older ones.
    case named
    /// The next one or the last one. Older commands have to be done.
    case fromHere
}

extension Command {
    var info: CmdStaticInfo { T.info }
    /// WorkspaceMenu: it goes to a workspace, whatever window has the focus.
    var picksWorkspace: WorkspacePick? {
        if self is WorkspaceBackAndForthCommand { return .fromHere }
        guard let args = (self as? WorkspaceCommand)?.args else { return nil }
        return args.target.val.isRelatve || args.autoBackAndForth ? .fromHere : .named
    }
    /// WorkspaceMenu: it changes nothing, so nothing has to follow it. Scripts and status bars send these all the time.
    var onlyReads: Bool {
        switch self {
            case is ListAppsCommand, is ListExecEnvVarsCommand, is ListModesCommand, is ListMonitorsCommand, is ListWindowsCommand,
                 is ListWorkspacesCommand, is ConfigCommand, is EchoCommand, is TestCommand, is TestNotCommand, is TrueCommand, is FalseCommand: true
            default: false
        }
    }
    /// WorkspaceMenu: a direction key, also if there turns out to be nothing it could do.
    var goesInDirection: Bool {
        switch self {
            case is MoveCommand, is JoinWithCommand: true
            case let it as FocusCommand: if case .direction = it.args.target { true } else { false }
            case let it as SwapCommand: if case .direction = it.args.target.val { true } else { false }
            case let it as FocusMonitorCommand: it.args.target.val.directionOrNil != nil
            case let it as MoveNodeToMonitorCommand: it.args.target.val.directionOrNil != nil
            case let it as MoveWorkspaceToMonitorCommand: it.args.target.val.directionOrNil != nil
            default: false
        }
    }
    /// WorkspaceMenu: it says where the focus goes.
    var picksFocus: Bool { self is FocusCommand || self is FocusMonitorCommand || self is FocusBackAndForthCommand }
    /// WorkspaceMenu: a wrong guess about the window in front would cost the user a window.
    var closes: Bool { self is CloseCommand }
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
    var picksWorkspace: WorkspacePick? { flatten().first?.picksWorkspace }
    var picksFocus: Bool { flatten().contains { $0.picksFocus } }
    var closes: Bool { flatten().contains { $0.closes } }
    /// WorkspaceMenu: a shortcut that starts something else. What comes to the front next can be that.
    var startsOthers: Bool { flatten().contains { $0 is ExecAndForgetCommand } }
}
