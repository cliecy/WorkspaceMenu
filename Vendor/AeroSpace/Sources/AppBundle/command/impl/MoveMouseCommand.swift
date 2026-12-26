import AppKit
import Common

struct MoveMouseCommand: Command {
    let args: MoveMouseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        if env.keepMenuPointer { return args.failIfNoop ? .fail : .succ }
        let mouse = mouseLocation
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        switch args.mouseTarget.val {
            case .windowLazyCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the window. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .windowForceCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                return moveMouse(io, rect.center)
            case .monitorLazyCenter:
                let rect = target.workspace.workspaceMonitorInfo.rect
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the monitor. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .monitorForceCenter:
                return moveMouse(io, target.workspace.workspaceMonitorInfo.rect.center)
        }
    }
}

@MainActor private func moveMouse(_ io: CmdIo, _ point: Point) -> BinaryExitCode {
    // WorkspaceMenu: the host is told, and tests replace what moves the pointer
    workspaceMenuPointerMoved?(point.asCGPoint)
    guard workspaceMenuMovePointer(point.asCGPoint) else { return .fail(io.err("Failed to move mouse")) }
    // The window there was put there, as when the pointer stays and the windows move: the next small movement doesn't give it the focus
    pointerIsOverSomethingNew(at: point)
    return .succ
}

@MainActor
private func windowSubjectRectOrReportError(_ target: LiveFocus, _ io: CmdIo) async -> Rect? {
    guard let window = target.windowOrNil else {
        io.err(noWindowIsFocused)
        return nil
    }
    guard let rect = await mouseTargetRect(window) else {
        io.err("Failed to get rect of window '\(window.windowId)'")
        return nil
    }
    return rect
}

/// WorkspaceMenu: where the window is going to be, and of that the part in view. `on-focus-changed` runs before the pass that works
/// out the places, so what the last pass noted can be the place of another window by now, or on another display.
@MainActor
func mouseTargetRect(_ window: Window) async -> Rect? {
    let driver = SwitchDriver.shared
    if let place = placeInStrip(window, size: { driver.sizeTaken(by: window, of: $0) }) { return place }
    if let place = driver.placeToBe(of: window) { return place }
    if !window.isFloating, let tile = window.lastAppliedLayoutPhysicalRect { return tile }
    return try? await window.getAxRect(.nonCancellable) // Never a parked place, see there
}
