import AppKit
import Common

// WorkspaceMenu extension. The host owns the persisted settings and the layout presets.
struct WindowModeCommand: Command {
    let args: WindowModeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let actions = WindowModeCmdArgs.unifiedActions + WindowModeCmdArgs.actions
        guard actions.contains(args.action.val) else {
            return .fail(io.err("Unknown action '\(args.action.val)'. Possible values: \(actions.joined(separator: "|"))"))
        }
        return await forwardToWorkspaceMenu("window-mode", args.action.val, args.resolveTargetOrReportError(env, io), io)
    }
}

struct ArrangeCommand: Command {
    let args: ArrangeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        await forwardToWorkspaceMenu("arrange", args.action.val, args.resolveTargetOrReportError(env, io), io)
    }
}

@MainActor private func forwardToWorkspaceMenu(_ command: String, _ action: String, _ target: LiveFocus?, _ io: CmdIo) async -> BinaryExitCode {
    guard let target else { return .fail }
    guard let handler = workspaceMenuActionHandler else {
        return .fail(io.err("\(command) is only available while WorkspaceMenu manages windows"))
    }
    let (ok, message) = await handler(command, action, target.workspace.name)
    if ok {
        if !message.isEmpty { io.out(message) }
        return .succ
    }
    return .fail(io.err(message))
}
