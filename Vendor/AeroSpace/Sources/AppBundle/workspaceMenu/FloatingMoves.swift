import AppKit
import Common

// WorkspaceMenu: windows that float, and direction keys that take them to another display. Upstream moves only tiled ones.
//
// The window comes in at the edge that it crosses, as a tile does. The key back takes it to where it was, with its old size.

/// Moves the focused window of a workspace that doesn't keep its layout to the next slot, as `arrange move-<direction>` does. False if
/// there is none further that way. The host sets it, because it has the layouts.
@MainActor public var workspaceMenuMoveSlotHandler: (@MainActor (_ direction: String, _ workspace: String) async -> Bool)? = nil

/// The displays that windows went over, and where they lay there.
@MainActor final class FloatingMoves {
    static let shared = FloatingMoves()

    struct Leg {
        let direction: CardinalDirection
        /// The display it left
        let display: Rect
        /// Nil if it was a tile there
        let frame: Rect?
        /// Where it goes back to when it is no longer maximized
        let restoreFrame: CGRect?
    }

    private struct Trip {
        var legs: [Leg] = []
        /// Its size at the start. A small display on the way makes it smaller only there
        let size: CGSize
        /// Where it was put, and what its app made of that. Empty if it is a tile there
        var landed: [Rect] = []
        /// With others the way is forgotten
        var displays: [CGRect] = []
        var number = 0

        /// Nobody has moved it since.
        func isUntouched(at frame: Rect) -> Bool {
            landed.contains {
                abs(frame.minX - $0.minX) <= 4 && abs(frame.minY - $0.minY) <= 4 && abs(frame.width - $0.width) <= 4 && abs(frame.height - $0.height) <= 4
            }
        }
    }

    private var trips: [OpaqueWindowId: Trip] = [:]
    private var last = 0

    func reset() { trips = [:] }

    /// Another native tab has come to the front.
    func replace(_ old: OpaqueWindowId, by new: OpaqueWindowId) {
        if let trip = trips.removeValue(forKey: old) { trips[new] = trip }
    }

    /// The way back, if this key leads there and the window still lies where it landed.
    func wayBack(_ direction: CardinalDirection, _ from: Surroundings) -> Leg? {
        trip(from)?.legs.last.flatMap { $0.direction == direction.opposite ? $0 : nil }
    }

    /// Only while it lies where it landed. As a tile it has no place of its own, so there the way back of the focus counts.
    private func trip(_ from: Surroundings) -> Trip? {
        guard let window = from.window, let trip = trips[window.windowId], let leg = trip.legs.last,
              trip.displays == from.displays.map(\.rect.cgRect) else { return nil }
        let isThere = trip.landed.isEmpty
            ? DisplayPath.shared.wayBack(leg.direction.opposite, from)?.left == leg.display.topLeftCorner.asCGPoint
            : trip.isUntouched(at: from.from)
        return isThere ? trip : nil
    }

    /// It has come to the workspace that this display shows. `back`: with the key back.
    func moved(_ window: Window, _ direction: CardinalDirection, _ from: Surroundings, wasFloating: Bool, to display: MonitorInfo, back: Leg?) {
        let id = window.windowId, workspace = display.visibleWorkspace
        trips = trips.filter { Window.get(byId: $0.key) != nil }
        var trip = trip(from) ?? Trip(size: from.from.size)
        let isBack = back != nil && back?.display.cgRect == display.rect.cgRect
        let full = [from.display.visibleRectPaddedByOuterGaps, from.display.visibleRect].firstIndex { approximatelyMatches(from.from, $0.cgRect) }
        let before = full == nil ? nil : frameBeforeMaximizing(id)
        if isBack { trip.legs.removeLast() } else { trip.legs.append(Leg(direction: direction, display: from.display.rect, frame: wasFloating ? from.from : nil, restoreFrame: before)) }
        (trip.landed, trip.displays) = ([], from.displays.map(\.rect.cgRect))
        if workspace.floatsByMode, !window.isFloating { floatKeepingGeometry(window, in: workspace, byMode: true) }
        if window.isFloating, workspace.floatsByMode || !isFloatedByMode(id) {
            let source = from.display, target = display
            var frame = isBack ? back?.frame : nil
            if frame == nil, let full { frame = full == 0 ? target.visibleRectPaddedByOuterGaps : target.visibleRect } // It fills this one too
            let place = frame ?? Self.place(from.from, trip.size, from: source, to: target, direction)
            if let before {
                noteBeforeMaximizing(id, isBack && back?.restoreFrame != nil ? back!.restoreFrame! : Self.place(Rect(before), before.size, from: source, to: target, direction).cgRect)
            }
            window.setAxFrame(place.topLeftCorner, place.size)
            window.lastFloatingSize = place.size
            trip.landed = [place]
        }
        last += 1
        trip.number = last
        trips[id] = trip.legs.isEmpty ? nil : trip
        if trip.legs.isEmpty || trip.landed.isEmpty { return }
        // An app may have its own idea of the size, and that is known when the window is at rest
        Task.startUnstructured { @MainActor [last] in
            await SwitchDriver.shared.atRest()
            guard let trip = self.trips[id], trip.number == last, let now = SwitchDriver.shared.frame(of: window), let place = trip.landed.first,
                  abs(now.minX - place.minX) <= 4 || abs(now.minY - place.minY) <= 4 else { return }
            self.trips[id]?.landed.append(now)
        }
    }

    /// At the edge that it crosses, and across that at the same share of the free room. Smaller only if it doesn't fit.
    static func place(_ frame: Rect, _ size: CGSize, from source: MonitorInfo, to target: MonitorInfo, _ direction: CardinalDirection) -> Rect {
        func area(_ display: MonitorInfo, _ size: CGSize) -> Rect {
            let padded = display.visibleRectPaddedByOuterGaps
            return size.width <= padded.width && size.height <= padded.height ? padded : display.visibleRect
        }
        let old = area(source, frame.size), new = area(target, size)
        func along(_ start: CGFloat, _ length: CGFloat, _ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), _ wanted: CGFloat, _ edge: Bool?) -> (CGFloat, CGFloat) {
            let fitted = min(wanted, to.1), room = to.1 - fitted, free = from.1 - length
            let share = edge.map { $0 ? 0 : 1 } ?? (free > 0 ? min(max((start - from.0) / free, 0), 1) : 0.5)
            return (to.0 + min((share * room).rounded(), room), fitted)
        }
        let isAcross = direction.orientation == .h
        let x = along(frame.minX, frame.width, (old.minX, old.width), (new.minX, new.width), size.width, isAcross ? direction == .right : nil)
        let y = along(frame.minY, frame.height, (old.minY, old.height), (new.minY, new.height), size.height, isAcross ? nil : direction == .down)
        return Rect(topLeftX: x.0, topLeftY: y.0, width: x.1, height: y.1)
    }
}

/// `move` for a window that floats, when the key may go over the edge.
@MainActor func moveFloating(_ window: Window, in workspace: Workspace, _ args: MoveCmdArgs, _ io: CmdIo) async -> BinaryExitCode {
    let direction = args.direction.val
    var surroundings = Surroundings(window, in: workspace)
    let back = FloatingMoves.shared.wayBack(direction, surroundings)
    var target = back.flatMap { back in surroundings.displays.first { $0.rect.cgRect == back.display.cgRect } }
    if target == nil {
        if workspace.windowMode == .onDemand, surroundings.hasFocus, let handler = workspaceMenuMoveSlotHandler {
            if await handler(direction.rawValue, workspace.name) { return .succ }
            // Somebody else may have been faster
            guard window.isFloating, window.nodeWorkspace === workspace else { return .fail }
            surroundings = Surroundings(window, in: workspace)
        }
        target = surroundings.look(direction).display
    }
    guard let target else { return args.boundariesAction == .fail ? .fail : .succ }
    return moveNode(window, to: target, direction, surroundings, io, focusFollowsWindow: surroundings.hasFocus, failIfNoop: false)
}
