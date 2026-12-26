import AppKit
import Common

/// The way over the displays that the last direction keys took, and the order in which displays were used. Nobody has to tell
/// it about other changes of the focus: an entry counts only if the focus is still where it led.
@MainActor final class DisplayPath {
    static let shared = DisplayPath()

    struct Entry {
        let direction: CardinalDirection
        let left: CGPoint
        /// Nil after a move, or if the display was empty
        var leftWindow: OpaqueWindowId?
        let reached: CGPoint
        var reachedWindow: OpaqueWindowId?
    }

    private var entries: [Entry] = []
    /// The windows that changed places inside a workspace, for the key back
    private var swaps: [(direction: CardinalDirection, window: OpaqueWindowId, other: OpaqueWindowId)] = []
    private var arrangement: [CGRect] = []
    private var lastKey: ContinuousClock.Instant?
    /// The one used last comes last
    private var used: [CGPoint] = []

    func reset() { (entries, swaps, arrangement, lastKey, used) = ([], [], [], nil, []) }

    /// A direction key. After ten seconds without one, or with other displays, the way back is forgotten.
    func keyPressed() {
        let now = EngineTime.current.now(), displays = globalSortedMonitorInfos.map(\.rect.cgRect)
        if displays != arrangement || lastKey.map({ now - $0 >= .seconds(10) }) ?? true { (entries, swaps) = ([], []) }
        (arrangement, lastKey) = (displays, now)
    }

    func wayBack(_ direction: CardinalDirection, _ from: Surroundings) -> Entry? {
        guard from.hasFocus, let last = entries.last, last.direction == direction.opposite,
              last.reached == from.display.corner, last.reachedWindow == from.window?.windowId
        else { return nil }
        return last
    }

    /// A command went from there to this display. Does nothing if the focus didn't go along.
    func crossed(_ direction: CardinalDirection, _ from: Surroundings, to display: MonitorInfo, leaving window: Window?) {
        let focus = globalFocus
        guard FocusTurn.overruled == nil, from.hasFocus, from.displays.count > 1, display.corner != from.display.corner,
              focus.workspace.nodeMonitorInfo?.corner == display.corner else { return }
        if wayBack(direction, from) != nil {
            entries.removeLast()
        } else {
            entries.append(Entry(direction: direction, left: from.display.corner, leftWindow: window?.windowId,
                                 reached: display.corner, reachedWindow: focus.windowOrNil?.windowId))
            if entries.count > 100 { entries.removeFirst() }
        }
        use(display)
    }

    /// The window that this one changed places with last, if the key leads back.
    func swappedWith(_ window: Window, _ direction: CardinalDirection) -> OpaqueWindowId? {
        swaps.last.flatMap { $0.window == window.windowId && $0.direction == direction.opposite ? $0.other : nil }
    }

    func swapped(_ window: Window, _ other: Window, _ direction: CardinalDirection) {
        if swappedWith(window, direction) == other.windowId { swaps.removeLast(); return }
        swaps.append((direction, window.windowId, other.windowId))
        if swaps.count > 100 { swaps.removeFirst() }
    }

    /// Another native tab has come to the front.
    func replace(_ old: OpaqueWindowId, by new: OpaqueWindowId) {
        for index in swaps.indices {
            if swaps[index].window == old { swaps[index].window = new }
            if swaps[index].other == old { swaps[index].other = new }
        }
        for index in entries.indices {
            if entries[index].leftWindow == old { entries[index].leftWindow = new }
            if entries[index].reachedWindow == old { entries[index].reachedWindow = new }
        }
    }

    /// The focus has come to this window, or to its empty workspace.
    func use(_ focus: LiveFocus) {
        if let display = focus.workspace.nodeMonitorInfo { use(display) }
    }

    private func use(_ display: MonitorInfo) {
        if used.last == display.corner { return }
        used.removeAll { $0 == display.corner }
        used.append(display.corner)
        if used.count > 50 { used.removeFirst() }
    }

    /// Of those never used: the main one, then the upper, then the left one.
    func usedLast(_ displays: [MonitorInfo]) -> MonitorInfo? {
        if let last = used.last(where: { corner in displays.contains { $0.corner == corner } }) {
            return displays.first { $0.corner == last }
        }
        return displays.first { $0.corner == .zero } ?? displays.min { ($0.corner.y, $0.corner.x) < ($1.corner.y, $1.corner.x) }
    }
}

extension MonitorInfo {
    var corner: CGPoint { CGPoint(x: rect.minX, y: rect.minY) }
}
