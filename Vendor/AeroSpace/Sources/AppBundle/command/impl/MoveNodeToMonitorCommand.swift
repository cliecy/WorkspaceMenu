import AppKit
import Common

struct MoveNodeToMonitorCommand: Command {
    let args: MoveNodeToMonitorCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        guard let currentMonitor = window.nodeMonitorInfo else {
            return .fail(io.err(windowIsntPartOfTree(window)))
        }
        let surroundings = Surroundings(window, in: target.workspace, on: currentMonitor)
        switch args.target.val.resolve(surroundings, wrapAround: args.wrapAround) {
            case .success(let targetMonitor):
                return moveNode(
                    window,
                    to: targetMonitor,
                    args.target.val.directionOrNil,
                    surroundings,
                    io,
                    focusFollowsWindow: args.focusFollowsWindow,
                    failIfNoop: args.failIfNoop,
                )
            case .failure(let msg):
                return .fail(io.err(msg))
        }
    }
}

/// WorkspaceMenu: also for `move` at the edge of the workspace, which has chosen the display by the window's frame.
@MainActor func moveNode(
    _ window: Window,
    to targetMonitor: MonitorInfo,
    _ direction: CardinalDirection?,
    _ surroundings: Surroundings,
    _ io: CmdIo,
    focusFollowsWindow: Bool,
    failIfNoop: Bool,
) -> BinaryExitCode {
    let targetWs = targetMonitor.visibleWorkspace
    let index = true == direction.map { dir in dir.isPositive && targetWs.rootTilingContainer.orientation == dir.orientation }
        ? 0
        : INDEX_BIND_LAST
    let back = direction.flatMap { FloatingMoves.shared.wayBack($0, surroundings) }, wasFloating = window.isFloating
    let result = moveWindowToWorkspace(
        window,
        targetWs,
        io,
        focusFollowsWindow: focusFollowsWindow,
        failIfNoop: failIfNoop,
        index: index,
        moving: direction,
    )
    if let direction, surroundings.workspace !== targetWs {
        FloatingMoves.shared.moved(window, direction, surroundings, wasFloating: wasFloating, to: targetMonitor, back: back)
    }
    if let direction { DisplayPath.shared.crossed(direction, surroundings, to: targetMonitor, leaving: nil) }
    return result
}

func windowIsntPartOfTree(_ window: Window) -> String {
    "Window \(window.windowId) is not part of tree (minimized or hidden)"
}
