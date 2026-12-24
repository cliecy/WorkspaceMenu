import AppKit
import Common

// WorkspaceMenu extension: `move --boundaries all-monitors-outer-frame <direction>` on a floating window.
//
// Upstream moves only tiled windows. With the option for crossing displays, a floating window goes to the display in
// that direction, onto the workspace visible there, at about the same relative place. It works for every floating
// window: in a workspace that doesn't keep a layout, and one floated in a workspace that does. Without the option
// nothing here runs. `MoveCommand` calls `moveFloatingWindowAcrossDisplays`; the window changes workspace through the
// same `moveWindowToWorkspace` as `move-node-to-monitor`.

/// Where a floating window goes. Pure geometry, top-left origin, global coordinates.
enum FloatingMove {
    /// The display next to `current` in `direction`: one that lies wholly on that side and shares some of the edge.
    /// The nearest wins, then the one sharing most of the edge, so displays of different sizes and offsets behave as
    /// they look. Nil when there is none.
    ///
    /// Not `findRelativeMonitor`, which sorts by the left edge: with a display above that starts a little to the
    /// right of the current one, it finds nothing for `up` and that upper display for `down`.
    static func display(from current: Rect, _ direction: CardinalDirection, among displays: [Rect]) -> Int? {
        func distance(_ other: Rect) -> CGFloat {
            switch direction {
                case .left: current.minX - other.maxX
                case .right: other.minX - current.maxX
                case .up: current.minY - other.maxY
                case .down: other.minY - current.maxY
            }
        }
        func sharedEdge(_ other: Rect) -> CGFloat {
            switch direction.orientation {
                case .h: min(current.maxY, other.maxY) - max(current.minY, other.minY)
                case .v: min(current.maxX, other.maxX) - max(current.minX, other.minX)
            }
        }
        return displays.indices
            .filter { distance(displays[$0]) >= -1 && sharedEdge(displays[$0]) > 0 }
            .min { a, b in
                let (first, second) = (displays[a], displays[b])
                if abs(distance(first) - distance(second)) > 1 { return distance(first) < distance(second) }
                return sharedEdge(first) > sharedEdge(second)
            }
    }

    /// The same relative place in another usable area. The share of free space on each side stays, so a window at an
    /// edge stays at that edge and a centred one stays centred. It shrinks only when it doesn't fit, and always lies
    /// fully inside.
    static func place(_ frame: Rect, from source: Rect, to target: Rect) -> Rect {
        func along(_ start: CGFloat, _ length: CGFloat, _ sourceStart: CGFloat, _ sourceLength: CGFloat,
                   _ targetStart: CGFloat, _ targetLength: CGFloat) -> (start: CGFloat, length: CGFloat)
        {
            let free = sourceLength - length
            let share = free > 0 ? min(max((start - sourceStart) / free, 0), 1) : 0.5
            let fitted = min(length, targetLength)
            let room = targetLength - fitted
            return (targetStart + min((share * room).rounded(), room), fitted)
        }
        let x = along(frame.minX, frame.width, source.minX, source.width, target.minX, target.width)
        let y = along(frame.minY, frame.height, source.minY, source.height, target.minY, target.height)
        return Rect(topLeftX: x.start, topLeftY: y.start, width: x.length, height: y.length)
    }

    /// Where a window was before it started crossing displays. While it stays where it landed, every further move
    /// starts from there, so a window made smaller by a narrow display gets its size and place back afterwards.
    struct Trip {
        var frame: Rect
        var area: Rect
        var landed: Rect

        /// The window is still where it was put. Apps with size steps (terminals) land slightly smaller.
        func continues(at current: Rect) -> Bool {
            abs(current.minX - landed.minX) <= 4 && abs(current.minY - landed.minY) <= 4
                && abs(current.width - landed.width) <= 32 && abs(current.height - landed.height) <= 32
        }

        static func next(after previous: Trip?, current: Rect, area: Rect, target: Rect) -> Trip {
            var trip = previous.flatMap { $0.continues(at: current) ? $0 : nil } ?? Trip(frame: current, area: area, landed: current)
            trip.landed = place(trip.frame, from: trip.area, to: target)
            return trip
        }
    }
}

@MainActor private var floatingTrips: [OpaqueWindowId: FloatingMove.Trip] = [:]

@MainActor func resetFloatingTripsForTests() {
    check(isUnitTest)
    floatingTrips = [:]
}

/// Runs `move` for a floating window when the binding allows crossing displays. Returns nil when it doesn't, so the
/// command goes on as before.
@MainActor func moveFloatingWindowAcrossDisplays(_ window: Window, _ args: MoveCmdArgs, _ io: CmdIo) async -> BinaryExitCode? {
    guard args.boundaries == .allMonitorsOuterFrame else { return nil }
    guard let workspace = window.nodeWorkspace, let source = workspace.nodeMonitorInfo else {
        return .fail(io.err(windowIsntPartOfTree(window)))
    }
    let displays = globalSortedMonitorInfos
    guard let index = FloatingMove.display(from: source.rect, args.direction.val, among: displays.map(\.rect)) else {
        return args.boundariesAction == .fail ? .fail : .succ // Nothing that way
    }
    guard let current = await currentFloatingFrame(window, on: source) else {
        return .fail(io.err("Can't read the frame of window \(window.windowId)"))
    }
    // Reading the frame suspends: the window may have closed, tiled or moved meanwhile.
    guard window.isFloating, window.nodeWorkspace === workspace else { return .fail }

    let target = displays[index]
    let trip = FloatingMove.Trip.next(after: floatingTrips[window.windowId], current: current,
                                      area: source.visibleRect, target: target.visibleRect)
    let result = moveWindowToWorkspace(window, target.visibleWorkspace, io,
                                       focusFollowsWindow: globalFocus.windowOrNil == window, failIfNoop: false)
    window.unhideFromCorner() // Only with --window-id: a window of a hidden workspace lands on a visible one
    window.clearCornerRestore()
    window.setAxFrame(trip.landed.topLeftCorner, trip.landed.size)
    window.lastFloatingSize = trip.landed.size
    floatingTrips = floatingTrips.filter { Window.get(byId: $0.key) != nil }
    floatingTrips[window.windowId] = trip
    return result
}

/// The window's frame, or where it will reappear when it is parked in a corner.
@MainActor private func currentFloatingFrame(_ window: Window, on monitor: MonitorInfo) async -> Rect? {
    guard let live = try? await window.getAxRect(.nonCancellable) else { return nil }
    guard let hidden = window.hiddenProportionalPosition else { return window.cornerSafeRect(live) }
    return monitor.rect.restoredFrame(position: hidden, size: window.lastFloatingSize ?? live.size)
}
