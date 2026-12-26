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
        if let kept = redirected(displays)[key(here, direction)],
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
        let first = turned.indices.filter { turned[$0].x1 >= edge - 2 } // Rounded
        let facing = first.filter { start.faces(turned[$0], by: 0.25) }
        if !facing.isEmpty { return facing }
        func aside(_ index: Int) -> CGFloat { max(0, -start.shared(turned[index])) }
        let nearest = first.map(aside).min() ?? 0
        return first.filter { aside($0) < nearest + near }
    }

    /// The same for windows that lie where they like: those that face the start and lie nearest to the edge. One that others
    /// used later cover completely can't be seen.
    static func landing(floating windows: [Rect], usedAt: [Int], _ start: Turned, _ direction: CardinalDirection) -> [Int] {
        let turned = windows.map { Turned($0, direction) }
        let seen = turned.indices.filter { index in
            let it = turned[index]
            return !turned.indices.contains { other in
                let cover = turned[other]
                return usedAt[other] > usedAt[index] && cover.x0 <= it.x0 + 2 && cover.y0 <= it.y0 + 2 && cover.x1 >= it.x1 - 2 && cover.y1 >= it.y1 - 2
            }
        }
        func aside(_ index: Int) -> CGFloat { max(0, -start.shared(turned[index])) }
        var result = seen.filter { start.faces(turned[$0], by: 0.25) }
        if result.isEmpty {
            let nearest = seen.map(aside).min() ?? 0
            result = seen.filter { aside($0) < nearest + near }
        }
        let edge = result.map { turned[$0].x1 }.max() ?? 0
        return result.filter { turned[$0].x1 > edge - near }
    }
}

// MARK: Nobody is cut off

extension DisplayRule {
    @MainActor private static var known: (displays: [CGRect], redirected: [Int: Int])?

    /// In a few arrangements no keys lead to some display, because the opposite key only goes back. There a key goes to it that
    /// has it on its side. Worked out once for each arrangement, with windows that fill their displays. By `key`.
    @MainActor static func redirected(_ displays: [Rect]) -> [Int: Int] {
        guard displays.count > 2, displays.count <= 32 else { return [:] } // Two always reach each other, and macOS has no more than 32
        let frames = displays.map(\.cgRect)
        if let known, known.displays == frames { return known.redirected }
        let result = findRedirected(displays)
        known = (frames, result)
        return result
    }

    private static let directions: [CardinalDirection] = [.down, .left, .right, .up] // The opposite of i is 3 - i

    static func key(_ display: Int, _ direction: CardinalDirection) -> Int { display * 4 + directions.firstIndex(of: direction)! }

    private static func findRedirected(_ displays: [Rect]) -> [Int: Int] {
        let turned = directions.map { direction in displays.map { Turned($0, direction) } }
        let usual = displays.indices.flatMap { here in turned.map { targets($0, here, $0[here]) } }
        var table = usual.map { $0.reduce(into: UInt32(0)) { $0 |= 1 << UInt32($1) } }
        var result: [Int: Int] = [:]
        var missing = cutOff(displays.count, table)
        while missing.count > 0 {
            var best: (score: [CGFloat], key: Int, target: Int)?
            for target in displays.indices where missing.targets & (1 << UInt32(target)) != 0 {
                for here in displays.indices where here != target {
                    for (number, all) in turned.enumerated() {
                        let key = here * 4 + number, from = all[here], to = all[target]
                        guard result[key] == nil, to.x0 < from.x0,
                              to.x1 <= from.x0 || to.x1 - from.x0 <= near && from.shared(to) >= -near else { continue }
                        var changed = table
                        changed[key] = 1 << UInt32(target)
                        let left = cutOff(displays.count, changed).count
                        if let best, CGFloat(left) > best.score[0] { continue }
                        // What the key loses: nothing, or a display far away
                        let lost = usual[key].map { from.distance(all[$0]) }.min() ?? 1e9
                        let score = [CGFloat(left), from.distance(to), -lost, -max(0, from.shared(to)), from.x1 - from.x0, from.side,
                                     displays[here].minX, displays[here].minY, displays[target].minX, displays[target].minY, CGFloat(number)]
                        if best.map({ score.lexicographicallyPrecedes($0.score) }) ?? true { best = (score, key, target) }
                    }
                }
            }
            guard let best, best.score[0] < CGFloat(missing.count) else { break } // So it ends
            table[best.key] = 1 << UInt32(best.target)
            result[best.key] = best.target
            missing = cutOff(displays.count, table)
        }
        return result
    }

    /// In how many pairs no keys lead from the first display to the second for sure, and the second ones of those pairs. Of
    /// several equal ones it may be any, and the key opposite to the last one only goes back. `table` has a set of displays
    /// for every key.
    private static func cutOff(_ count: Int, _ table: [UInt32]) -> (count: Int, targets: UInt32) {
        var result: (count: Int, targets: UInt32) = (0, 0)
        for target in 0 ..< count {
            let goal = UInt32(1) << UInt32(target)
            // Displays from where some keys lead there, by the key that led to the display
            var good: (UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0)
            func leads(_ display: Int, _ number: Int) -> Bool {
                let next = table[display * 4 + number]
                let after = switch number { case 0: good.0; case 1: good.1; case 2: good.2; default: good.3 }
                return next == goal || next & ~goal & after != 0
            }
            var hasChanged = true
            while hasChanged {
                let before = good
                for display in 0 ..< count where display != target {
                    let bit = UInt32(1) << UInt32(display)
                    let down = leads(display, 0), left = leads(display, 1), right = leads(display, 2), up = leads(display, 3)
                    if down || left || right { good.0 |= bit }
                    if down || left || up { good.1 |= bit }
                    if down || right || up { good.2 |= bit }
                    if left || right || up { good.3 |= bit }
                }
                hasChanged = good != before
            }
            let reached = good.0 | good.1 | good.2 | good.3
            let missing = count - 1 - reached.nonzeroBitCount
            if missing > 0 { result = (result.count + missing, result.targets | goal) }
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
