import AppKit
import Common

// WorkspaceMenu: which display a direction key goes to, where it lands there, and the way back. Only rectangles, no apps.
//
// The key goes to the nearest display that the focused window faces. If it faces none, to one beside its display or at the
// corner. The opposite key soon after goes back to where one came from.

enum DisplayRule {
    /// Points. Distances that differ by less are equal, and a corner may be off by as much.
    static let near: CGFloat = 100
    /// Shared sides shorter than this part of the shorter one don't count.
    static let least: CGFloat = 0.05

    /// Turned or mirrored so that the key reads "left": the target lies at smaller x.
    struct Turned {
        var x0, y0, x1, y1: CGFloat

        init(_ rect: Rect, _ direction: CardinalDirection) {
            (x0, y0, x1, y1) = switch direction {
                case .left: (rect.minX, rect.minY, rect.maxX, rect.maxY)
                case .right: (-rect.maxX, rect.minY, -rect.minX, rect.maxY)
                case .up: (rect.minY, rect.minX, rect.maxY, rect.maxX)
                case .down: (-rect.maxY, rect.minX, -rect.minY, rect.maxX)
            }
        }

        var side: CGFloat { y1 - y0 }
        /// Negative: how far they are apart across the direction
        func shared(_ other: Turned) -> CGFloat { min(y1, other.y1) - max(y0, other.y0) }
        func distance(_ other: Turned) -> CGFloat { hypot(max(0, x0 - other.x1), max(0, -shared(other))) }
        func faces(_ other: Turned, by part: CGFloat = least) -> Bool {
            shared(other) > 0 && shared(other) >= part * min(side, other.side)
        }
    }

    /// The part of the window on its display, its side pushed out to the display's edge.
    static func start(_ window: Rect, on display: Rect, _ direction: CardinalDirection) -> Turned {
        let whole = Turned(display, direction)
        var part = Turned(window, direction)
        part = part.cut(to: whole)
        guard part.x1 > part.x0, part.y1 > part.y0 else { return whole }
        part.x0 = whole.x0
        return part
    }

    /// Equally good displays; the one used last wins. Empty if none lies there.
    @MainActor static func targets(_ displays: [Rect], from here: Int, _ start: Turned, _ direction: CardinalDirection) -> [Int] {
        let turned = displays.map { Turned($0, direction) }
        if let kept = redirected(displays)[Key(display: here, direction: direction)],
           start.shared(turned[kept]) > 0 || turned[here].shared(turned[kept]) <= 0 { return [kept] }
        return targets(turned, here, start)
    }

    private static func targets(_ turned: [Turned], _ here: Int, _ start: Turned) -> [Int] {
        let ahead = straightAhead(turned, here, start)
        return ahead.isEmpty ? beside(turned, here, start) : ahead
    }

    private static func straightAhead(_ displays: [Turned], _ here: Int, _ start: Turned) -> [Int] {
        var result = displays.indices.filter { $0 != here && displays[$0].x1 <= start.x0 && start.faces(displays[$0]) }
        func gap(_ index: Int) -> CGFloat { start.x0 - displays[index].x1 }
        func shared(_ index: Int) -> CGFloat { start.shared(displays[index]) }
        guard let most = result.max(by: { (shared($0), -gap($0)) < (shared($1), -gap($1)) }), result.count > 1 else { return result }

        // One that fills little of the view is out, unless it stands in front of the one that fills the most
        let best = displays[most]
        var view = best
        (view.y0, view.y1) = (max(best.y0, start.y0), min(best.y1, start.y1))
        result = result.filter { index in
            let other = displays[index]
            return 3 * shared(index) >= shared(most)
                || other.x0 >= best.x1 && view.shared(other) >= least * min(start.side, other.side)
        }
        let nearest = result.map(gap).min() ?? 0
        result = result.filter { gap($0) < nearest + near }
        let largest = result.map(shared).max() ?? 0
        return result.filter { shared($0) >= largest - least * start.side }
    }

    /// Those that share a row with the display, and those at its corner.
    private static func beside(_ displays: [Turned], _ here: Int, _ start: Turned) -> [Int] {
        let candidates = displays.indices.filter { $0 != here && isBeside(displays[$0], displays[here]) }
        func distance(_ index: Int) -> CGFloat { start.distance(displays[index]) + max(0, displays[index].x1 - start.x0) }
        let nearest = candidates.map(distance).min() ?? 0
        return candidates.filter { distance($0) < nearest + near }
    }

    private static func isBeside(_ other: Turned, _ display: Turned) -> Bool {
        guard other.x0 < display.x0 else { return false }
        return other.x1 <= display.x0 && display.shared(other) > 0
            || abs(other.x1 - display.x0) <= near && display.shared(other) >= -near
    }

    /// The windows at the edge where one comes in that face the start, or else the nearest ones in height.
    static func landing(_ windows: [Rect], _ start: Turned, _ direction: CardinalDirection) -> [Int] {
        let turned = windows.map { Turned($0, direction) }
        guard let edge = turned.map(\.x1).max() else { return [] }
        let first = turned.indices.filter { turned[$0].x1 >= edge - 40 } // The windows of an accordion are a little smaller
        let facing = first.filter { start.faces(turned[$0], by: 0.25) }
        if !facing.isEmpty { return facing }
        func aside(_ index: Int) -> CGFloat { max(0, -start.shared(turned[index])) }
        let nearest = first.map(aside).min() ?? 0
        return first.filter { aside($0) < nearest + near }
    }
}

// MARK: Nobody is cut off

extension DisplayRule {
    fileprivate struct Key: Hashable {
        let display: Int
        let direction: CardinalDirection
    }

    @MainActor private static var known: (displays: [CGRect], redirected: [Key: Int])?

    /// In a few arrangements no keys lead to some display, because the opposite key only goes back. There a key goes to it that
    /// has it on its side. Worked out once for each arrangement, with windows that fill their displays.
    @MainActor fileprivate static func redirected(_ displays: [Rect]) -> [Key: Int] {
        guard displays.count > 2, displays.count <= 6 else { return [:] } // More would take too long
        let frames = displays.map(\.cgRect)
        if let known, known.displays == frames { return known.redirected }
        let result = findRedirected(displays)
        known = (frames, result)
        return result
    }

    private static func findRedirected(_ displays: [Rect]) -> [Key: Int] {
        var turned: [CardinalDirection: [Turned]] = [:]
        var table: [Key: [Int]] = [:]
        for direction in CardinalDirection.allCases {
            let all = displays.map { Turned($0, direction) }
            turned[direction] = all
            for here in all.indices { table[Key(display: here, direction: direction)] = targets(all, here, all[here]) }
        }
        let usual = table
        var result: [Key: Int] = [:]
        var missing = cutOff(displays.count, table)
        while !missing.isEmpty {
            var best: (score: [CGFloat], key: Key, target: Int)?
            for target in Set(missing.map(\.target)).sorted() {
                for here in displays.indices where here != target {
                    for (number, direction) in CardinalDirection.allCases.enumerated() {
                        let key = Key(display: here, direction: direction)
                        guard result[key] == nil, let all = turned[direction] else { continue }
                        let from = all[here], to = all[target]
                        guard to.x0 < from.x0, to.x1 <= from.x0 || to.x1 - from.x0 <= near && from.shared(to) >= -near else { continue }
                        var changed = table
                        changed[key] = [target]
                        // What the key loses: nothing, or a display far away
                        let lost = (usual[key] ?? []).map { from.distance(all[$0]) }.min() ?? 1e9
                        let score = [CGFloat(cutOff(displays.count, changed).count), from.distance(to), -lost, -max(0, from.shared(to)),
                                     from.x1 - from.x0, from.side, displays[here].minX, displays[here].minY, displays[target].minX, displays[target].minY,
                                     CGFloat(number)]
                        if best.map({ score.lexicographicallyPrecedes($0.score) }) ?? true { best = (score, key, target) }
                    }
                }
            }
            guard let best else { break }
            table[best.key] = [best.target]
            let left = cutOff(displays.count, table)
            guard left.count < missing.count else { break } // So it ends
            result[best.key] = best.target
            missing = left
        }
        return result
    }

    /// The pairs where no keys lead from the first display to the second for sure. Of several equal ones it may be any, and the
    /// key opposite to the last one only goes back.
    private static func cutOff(_ count: Int, _ table: [Key: [Int]]) -> [(start: Int, target: Int)] {
        var result: [(start: Int, target: Int)] = []
        for target in 0 ..< count {
            for start in 0 ..< count where start != target {
                var seen: Set<Key> = []
                var open: [(display: Int, by: CardinalDirection?)] = [(start, nil)]
                var isReached = false
                while !isReached, let (display, by) = open.popLast() {
                    for direction in CardinalDirection.allCases where by == nil || direction != by?.opposite {
                        let next = table[Key(display: display, direction: direction)] ?? []
                        if next == [target] { isReached = true }
                        for other in next where other != target {
                            if seen.insert(Key(display: other, direction: direction)).inserted { open.append((other, direction)) }
                        }
                    }
                }
                if !isReached { result.append((start, target)) }
            }
        }
        return result
    }
}

extension DisplayRule.Turned {
    fileprivate func cut(to other: Self) -> Self {
        var result = self
        (result.x0, result.y0, result.x1, result.y1) = (max(x0, other.x0), max(y0, other.y0), min(x1, other.x1), min(y1, other.y1))
        return result
    }
}

/// The way over the displays that the last direction keys took, and the order in which displays were used. Nobody has to tell
/// it about other changes of the focus: an entry counts only if the focus is still where it led.
@MainActor final class DisplayPath {
    static let shared = DisplayPath()

    struct Entry {
        let direction: CardinalDirection
        let left: CGPoint
        /// Nil after a move, or if the display was empty
        let leftWindow: OpaqueWindowId?
        let reached: CGPoint
        let reachedWindow: OpaqueWindowId?
    }

    private var entries: [Entry] = []
    private var arrangement: [CGRect] = []
    private var lastKey: ContinuousClock.Instant?
    /// The one used last comes last
    private var used: [CGPoint] = []

    func reset() { (entries, arrangement, lastKey, used) = ([], [], nil, []) }

    /// A direction key. After ten seconds without one, or with other displays, the way back is forgotten.
    func keyPressed() {
        let now = ContinuousClock.now, displays = globalSortedMonitorInfos.map(\.rect.cgRect)
        if displays != arrangement || lastKey.map({ now - $0 >= .seconds(10) }) ?? true { entries = [] }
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
        guard from.hasFocus, from.displays.count > 1, display.corner != from.display.corner,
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

    func use(_ display: MonitorInfo) {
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
