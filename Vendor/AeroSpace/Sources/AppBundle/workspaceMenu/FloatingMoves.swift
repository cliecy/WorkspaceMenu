import AppKit
import Common

// WorkspaceMenu extension: `move --boundaries all-monitors-outer-frame <direction>` on a floating window.
//
// Upstream moves only tiled windows. With the option for crossing displays, a floating window follows the rule of the
// tiled ones: it moves inside its display while it can, and at the edge it goes to the display in that direction, onto
// the workspace visible there, at about the same relative place. "While it can" is up to the host, which moves windows
// between the slots of the layout where Keep layout is off. A window floated in a workspace that keeps its layout has
// no slots and crosses directly. The opposite key takes a window straight back. Without the option nothing here runs.
// `MoveCommand` calls `moveFloatingWindowAcrossDisplays`; the window changes workspace through the same
// `moveWindowToWorkspace` as `move-node-to-monitor`.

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

    /// The displays a window crossed, so the opposite key takes it back the same way, to where it was and at its old
    /// size. It counts only while the window stays where it landed; once it moved, the normal rule applies.
    struct Trip {
        struct Leg {
            var direction: CardinalDirection
            var display: Rect
            var frame: Rect
        }

        /// The crossings so far, first to last: the way each went, and the display and frame it left. Never empty.
        var legs: [Leg]
        /// The usable area of the first display. Every further crossing places the window from its frame there, so
        /// one made smaller by a narrow display is not kept small on the next.
        var area: Rect
        /// Where it was put, and where it was right after that: apps with a minimum size don't take every frame.
        var landed: [Rect]

        func continues(at current: Rect) -> Bool {
            landed.contains {
                abs(current.minX - $0.minX) <= 4 && abs(current.minY - $0.minY) <= 4
                    && abs(current.width - $0.width) <= 32 && abs(current.height - $0.height) <= 32
            }
        }

        /// The leg that a move in `direction` takes back.
        func wayBack(_ direction: CardinalDirection) -> Leg? {
            legs.last.flatMap { $0.direction.orientation == direction.orientation && $0.direction != direction ? $0 : nil }
        }
    }
}

/// Moves the focused window of a workspace that doesn't keep its layout one layout slot in a direction, as
/// `arrange move-<direction>` does. False when it stayed where it was, because there is no slot further that way.
/// Installed by the host, which owns the layouts.
@MainActor public var workspaceMenuMoveSlotHandler: (@MainActor (_ direction: String, _ workspace: String) async -> Bool)? = nil

@MainActor private var floatingTrips: [OpaqueWindowId: FloatingMove.Trip] = [:]

@MainActor func resetFloatingTripsForTests() {
    check(isUnitTest)
    floatingTrips = [:]
    workspaceMenuMoveSlotHandler = nil
}

/// Runs `move` for a floating window when the binding allows crossing displays. Returns nil when it doesn't, so the
/// command goes on as before.
@MainActor func moveFloatingWindowAcrossDisplays(_ window: Window, _ args: MoveCmdArgs, _ io: CmdIo) async -> BinaryExitCode? {
    guard args.boundaries == .allMonitorsOuterFrame else { return nil }
    guard let workspace = window.nodeWorkspace, let source = workspace.nodeMonitorInfo else {
        return .fail(io.err(windowIsntPartOfTree(window)))
    }
    let direction = args.direction.val
    guard let current = await currentFloatingFrame(window, on: source) else {
        return .fail(io.err("Can't read the frame of window \(window.windowId)"))
    }
    let trip = floatingTrips[window.windowId].flatMap { $0.continues(at: current) ? $0 : nil }
    // Straight back where it came from, if that display is still there.
    let displays = globalSortedMonitorInfos
    let back = trip?.wayBack(direction)
    var index = back.flatMap { leg in
        displays.firstIndex { $0.rect.topLeftCorner == leg.display.topLeftCorner && $0.rect.size == leg.display.size }
    }
    let returns = index != nil

    if !returns {
        // Keep layout off: between the layout's slots first. The host moves the focused window, so not for another one.
        if workspace.windowMode == .onDemand, globalFocus.windowOrNil == window, let handler = workspaceMenuMoveSlotHandler,
           await handler(direction.rawValue, workspace.name)
        {
            floatingTrips[window.windowId] = nil
            return .succ
        }
        index = FloatingMove.display(from: source.rect, direction, among: displays.map(\.rect))
    }
    guard let index else { return args.boundariesAction == .fail ? .fail : .succ } // Nothing that way
    // Reading the frame and the host's move suspend: the window may have closed, tiled or moved meanwhile.
    guard window.isFloating, window.nodeWorkspace === workspace else { return .fail }

    let target = displays[index]
    var next = trip ?? FloatingMove.Trip(legs: [], area: source.visibleRect, landed: [])
    let frame: Rect
    if returns, let back {
        next.legs.removeLast()
        frame = back.frame
    } else {
        next.legs.append(.init(direction: direction, display: source.rect, frame: current))
        frame = FloatingMove.place(next.legs[0].frame, from: next.area, to: target.visibleRect)
    }
    next.landed = [frame]
    let result = moveWindowToWorkspace(window, target.visibleWorkspace, io,
                                       focusFollowsWindow: globalFocus.windowOrNil == window, failIfNoop: false)
    window.unhideFromCorner() // Only with --window-id: a window of a hidden workspace lands on a visible one
    window.clearCornerRestore()
    window.setAxFrame(frame.topLeftCorner, frame.size)
    window.lastFloatingSize = frame.size
    floatingTrips = floatingTrips.filter { Window.get(byId: $0.key) != nil }
    floatingTrips[window.windowId] = next.legs.isEmpty ? nil : next
    if !next.legs.isEmpty, let actual = try? await window.getAxRect(.nonCancellable) {
        floatingTrips[window.windowId]?.landed.append(actual)
    }
    return result
}

/// The window's frame, or where it will reappear when it is parked in a corner.
@MainActor private func currentFloatingFrame(_ window: Window, on monitor: MonitorInfo) async -> Rect? {
    guard let live = try? await window.getAxRect(.nonCancellable) else { return nil }
    guard let hidden = window.hiddenProportionalPosition else { return window.cornerSafeRect(live) }
    return monitor.rect.restoredFrame(position: hidden, size: window.lastFloatingSize ?? live.size)
}
