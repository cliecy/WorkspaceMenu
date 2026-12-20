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

private func moveMouse(_ io: CmdIo, _ point: Point) -> BinaryExitCode {
    let event = CGEvent(
        mouseEventSource: nil,
        mouseType: CGEventType.mouseMoved,
        mouseCursorPosition: point.asCGPoint,
        mouseButton: CGMouseButton.left,
    )
    switch event {
        case nil: return .fail(io.err("Failed to move mouse"))
        case let event?:
            event.post(tap: CGEventTapLocation.cghidEventTap)
            return .succ
    }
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

/// Both window centering commands can run from focus callbacks before layoutWorkspaces.
/// Never use a parked AX origin, even when an AX read suspends across a workspace switch.
@MainActor
func mouseTargetRect(_ window: Window) async -> Rect? {
    if !window.isFloating, let tile = window.lastAppliedLayoutPhysicalRect { return tile }
    if window.isHiddenInCorner {
        guard window.isFloating else { return nil }
        if window.lastFloatingSize == nil {
            let size = try? await window.getAxSize(.nonCancellable)
            if window.isHiddenInCorner, window.isFloating, window.lastFloatingSize == nil {
                window.lastFloatingSize = size
            }
        }
        if window.isHiddenInCorner {
            guard window.isFloating, let position = window.hiddenProportionalPosition,
                  let size = window.lastFloatingSize, let workspace = window.nodeWorkspace else { return nil }
            return workspace.workspaceMonitorInfo.rect.restoredFrame(position: position, size: size)
        }
    }
    guard let live = try? await window.getAxRect(.nonCancellable), !window.isHiddenInCorner else { return nil }
    return window.cornerSafeRect(live)
}
