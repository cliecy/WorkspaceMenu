import AppKit
import Common

struct JoinWithCommand: Command {
    let args: JoinWithCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        if currentWindow.isTabBehind { return .fail(io.err(currentWindow.isTabBehindMessage)) } // WorkspaceMenu
        if let workspace = currentWindow.scrollingWorkspace { return joinInStrip(currentWindow, direction, workspace, io) } // WorkspaceMenu
        guard let (parent, neighborIndex) = Surroundings(currentWindow, in: target.workspace).look(direction).neighbour else {
            return .fail(io.err("No windows in the specified direction"))
        }
        // WorkspaceMenu: joining reshapes the tree by hand, so a workspace that kept a layout becomes a free tree.
        if target.workspace.keptRecipe != nil { target.workspace.chooseTilingLayout(.free) }
        let joinWithTarget = parent.children[neighborIndex]
        switch joinWithTarget.tilingTreeNodeCasesOrDie().resolvedThroughMustBeFlattenedRecursive() {
            case .tilingContainer(let container):
                return deepMoveIn(window: currentWindow, into: container, moveDirection: direction, io)
            case .window:
                let prevBinding = joinWithTarget.unbindFromParent()
                let newParent = TilingContainer(
                    parent: parent,
                    adaptiveWeight: prevBinding.adaptiveWeight,
                    parent.orientation.opposite,
                    .tiles,
                    index: prevBinding.index,
                )
                currentWindow.unbindFromParent()

                joinWithTarget.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: 0)
                currentWindow.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: direction.isPositive ? 0 : INDEX_BIND_LAST)
                return .succ
        }
    }
}
