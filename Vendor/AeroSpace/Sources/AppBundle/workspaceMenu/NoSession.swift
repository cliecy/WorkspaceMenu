import Common

/// WorkspaceMenu: a command that comes while macOS lets us move no window. No session begins then, because the tree would no
/// longer match the screen. What needs no window runs all the same. Otherwise nobody could leave a binding mode, whose keys
/// may be bare ones that every app misses, and a changed config would never be loaded.
@MainActor
final class NoSession {
    @TaskLocal static var current: NoSession?

    private var hasRefused = false

    static func run<T>(_ event: RefreshSessionEvent, _ body: @MainActor () async throws -> T) async rethrows -> T {
        let it = NoSession(), wasEnabled = TrayMenuModel.shared.isEnabled
        let result = try await $refreshSessionEvent.withValue(event) { try await $current.withValue(it) { try await body() } }
        updateTrayText()
        SecureInputPanel.shared.refresh()
        // The switch has to know of a pause and of its end, also if it can't bring the windows out before the permission is back
        if TrayMenuModel.shared.isEnabled != wasEnabled { SwitchDriver.shared.wish(isCommand: false) }
        if case .hotkeyBinding = event, it.hasRefused { workspaceMenuShortcutRefused?() }
        return result
    }

    /// As `Shell.run`, for one command.
    func run(_ command: any Command, _ env: CmdEnv, _ io: CmdIo) async -> Int32ExitCode {
        if !command.needsWindows { return Int32ExitCode(rawValue: await command.run(env, io).rawValue) }
        hasRefused = true
        io.err(WindowPermissionMissing().localizedDescription)
        return Int32ExitCode(rawValue: command.args.failExitCode)
    }
}

/// WorkspaceMenu: `runLightSession` for what somebody has asked for, with a key, from the command line or in the config file.
@MainActor
func runCommandSession<T>(
    _ event: RefreshSessionEvent,
    _ token: RunSessionGuard,
    picksWorkspace: WorkspacePick? = nil,
    picksFocus: Bool = false,
    closes: Bool = false,
    body: @MainActor () async throws -> T,
) async throws -> T {
    do {
        return try await runLightSession(event, token, picksWorkspace: picksWorkspace, picksFocus: picksFocus, closes: closes, body: body)
    } catch is WindowPermissionMissing { // Before anything has begun
        return try await NoSession.run(event, body)
    }
}

extension Command {
    /// It moves a window, gives it the focus or asks its app.
    var needsWindows: Bool {
        switch self {
            // Leaving a mode always works. The keys of another one are for windows
            case let mode as ModeCommand: mode.args.targetMode.val != mainModeId
            case is EnableCommand, is ReloadConfigCommand, is ExecAndForgetCommand, is VolumeCommand: false
            case is EvalCommand, is TriggerBindingCommand: false // They run others, which come here themselves
            default: !onlyReads
        }
    }
}
