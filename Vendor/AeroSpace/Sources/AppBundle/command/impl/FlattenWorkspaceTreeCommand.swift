import AppKit
import Common

struct FlattenWorkspaceTreeCommand: Command {
    let args: FlattenWorkspaceTreeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        if workspace.windowMode == .onDemand, let handler = workspaceMenuActionHandler {
            let result = await handler("arrange", "apply", workspace.name)
            return result.ok ? .succ : .fail(io.err(result.message))
        }
        if workspace.scrolls { // WorkspaceMenu
            flattenStrip(workspace)
            return .succ
        }
        let windows = workspace.rootTilingContainer.allLeafWindowsRecursive
        for window in windows {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }
        return .succ
    }
}
