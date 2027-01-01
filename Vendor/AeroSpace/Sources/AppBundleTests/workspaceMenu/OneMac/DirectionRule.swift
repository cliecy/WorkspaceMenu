import AppKit
import Common
@testable import AppBundle

/// Which display a direction key goes to, and where it lands there: the rule that the owner has settled, written a second time
/// from its text and not from the engine's code, so that the judge doesn't believe the one that it judges. The steps are those of
/// the text. Only rectangles: no windows, no focus, no time.
@MainActor enum DirectionRule {
    /// Points. Distances that differ by less are equal, and a corner may be off by as much.
    nonisolated static let near: CGFloat = 100
    /// Shared sides shorter than this part of the shorter one don't count, and parts that differ by less are equal.
    nonisolated static let twentieth: CGFloat = 0.05
    /// One that shows less than this part of what the best one shows is out, unless it stands in front of it.
    nonisolated static let third: CGFloat = 3
    /// A window has to face the start by this part of the shorter side to count when one lands.
    nonisolated static let quarter: CGFloat = 0.25

    /// Turned or mirrored so that the key reads "left". What lies there has smaller numbers.
    struct Box: Equatable {
        var left, top, right, bottom: CGFloat

        /// Of a frame as it lies on the desk.
        init(_ frame: CGRect, _ key: CardinalDirection) {
            switch key {
                case .left: (left, top, right, bottom) = (frame.minX, frame.minY, frame.maxX, frame.maxY)
                case .right: (left, top, right, bottom) = (-frame.maxX, frame.minY, -frame.minX, frame.maxY)
                case .up: (left, top, right, bottom) = (frame.minY, frame.minX, frame.maxY, frame.maxX)
                case .down: (left, top, right, bottom) = (-frame.maxY, frame.minX, -frame.minY, frame.maxX)
            }
        }

        var side: CGFloat { bottom - top }
        /// Below zero it is how far they are apart across the key's direction.
        func shares(_ other: Box) -> CGFloat { min(bottom, other.bottom) - max(top, other.top) }
        /// The shortest way to one that lies on the left.
        func way(to other: Box) -> CGFloat { hypot(max(0, left - other.right), max(0, -shares(other))) }
        func faces(_ other: Box) -> Bool { shares(other) > 0 && shares(other) >= twentieth * min(side, other.side) }
    }

    struct Key: Hashable { let display: Int; let key: CardinalDirection }

    /// Step 3. The window as far as it is on its display, its side pushed out to the display's edge. Without one it is the display.
    static func start(_ window: CGRect?, on display: CGRect, _ key: CardinalDirection) -> Box {
        let whole = Box(display, key)
        guard let part = window?.intersection(display), !part.isNull, part.width > 0, part.height > 0 else { return whole }
        var start = Box(part, key)
        start.left = whole.left
        return start
    }

    /// Steps 4 to 6: equally good displays, of which the one used last wins. Empty: none lies there.
    static func displays(_ frames: [CGRect], from here: Int, _ start: Box, _ key: CardinalDirection) -> [Int] {
        let boxes = frames.map { Box($0, key) }
        if let kept = keysForLonelyOnes(frames)[Key(display: here, key: key)], start.shares(boxes[kept]) > 0 || boxes[here].shares(boxes[kept]) <= 0 { return [kept] }
        return usual(boxes, here, start)
    }

    private static func usual(_ boxes: [Box], _ here: Int, _ start: Box) -> [Int] {
        let ahead = ahead(boxes, here, start)
        return ahead.isEmpty ? beside(boxes, here, start) : ahead
    }

    /// Step 4: straight ahead of the window.
    private static func ahead(_ boxes: [Box], _ here: Int, _ start: Box) -> [Int] {
        var left = boxes.indices.filter { $0 != here && boxes[$0].right <= start.left && start.faces(boxes[$0]) }
        if left.count < 2 { return left }
        func gap(_ index: Int) -> CGFloat { start.left - boxes[index].right }
        func part(_ index: Int) -> CGFloat { start.shares(boxes[index]) }
        let most = left.max { part($0) != part($1) ? part($0) < part($1) : gap($0) > gap($1) }!
        var seen = boxes[most] // What the window sees of it
        (seen.top, seen.bottom) = (max(seen.top, start.top), min(seen.bottom, start.bottom))
        func isInFront(_ index: Int) -> Bool { boxes[index].left >= boxes[most].right && seen.shares(boxes[index]) >= twentieth * min(start.side, boxes[index].side) }
        left = left.filter { third * part($0) >= part(most) || isInFront($0) }
        let nearest = left.map(gap).min()!
        left = left.filter { gap($0) < nearest + near }
        let largest = left.map(part).max()!
        return left.filter { part($0) >= largest - twentieth * start.side }
    }

    /// Step 5: beside the display that the window is on, or at its corner.
    private static func beside(_ boxes: [Box], _ here: Int, _ start: Box) -> [Int] {
        let display = boxes[here], edge = start.left
        let ways = boxes.indices.compactMap { index -> (index: Int, way: CGFloat)? in
            let other = boxes[index], shares = display.shares(other)
            guard index != here, other.left < edge, other.right <= edge && shares > 0 || abs(other.right - edge) <= near && shares >= -near else { return nil }
            return (index, start.way(to: other) + max(0, other.right - edge))
        }
        let shortest = ways.map(\.way).min() ?? 0
        return ways.filter { $0.way < shortest + near }.map(\.index)
    }

    // MARK: Step 6

    private static var known: [[CGRect]: [Key: Int]] = [:]

    /// Displays that no keys would lead to get one, once for each arrangement and as if every window filled its display.
    private static func keysForLonelyOnes(_ frames: [CGRect]) -> [Key: Int] {
        if frames.count < 3 { return [:] }
        if let result = known[frames] { return result }
        let result = findKeysForLonelyOnes(frames)
        known[frames] = result
        return result
    }

    private static func findKeysForLonelyOnes(_ frames: [CGRect]) -> [Key: Int] {
        let boxes = Dictionary(uniqueKeysWithValues: CardinalDirection.allCases.map { key in (key, frames.map { Box($0, key) }) })
        var leads: [Key: [Int]] = [:], given: [Key: Int] = [:]
        for key in CardinalDirection.allCases { for here in frames.indices { leads[Key(display: here, key: key)] = usual(boxes[key]!, here, boxes[key]![here]) } }
        var lonely = lonely(frames.count, leads)
        while !lonely.isEmpty {
            var best: (order: [CGFloat], at: Key, to: Int)?
            for target in Set(lonely.map(\.1)).sorted() {
                for here in frames.indices where here != target {
                    for (number, key) in [CardinalDirection.left, .right, .up, .down].enumerated() {
                        let from = boxes[key]![here], to = boxes[key]![target], at = Key(display: here, key: key)
                        guard given[at] == nil, to.left < from.left, to.right <= from.left || to.right - from.left <= near && from.shares(to) >= -near else { continue }
                        var changed = leads
                        changed[at] = [target]
                        // What this key loses: nothing, or a display far away
                        let lost = leads[at]!.map { from.way(to: boxes[key]![$0]) }.min() ?? 1e9
                        let order = [CGFloat(self.lonely(frames.count, changed).count), from.way(to: to), -lost, -max(0, from.shares(to)), from.right - from.left, from.side,
                                     frames[here].minX, frames[here].minY, frames[target].minX, frames[target].minY, CGFloat(number)]
                        if best == nil || order.lexicographicallyPrecedes(best!.order) { best = (order, at, target) }
                    }
                }
            }
            guard let best, Int(best.order[0]) < lonely.count else { break }
            leads[best.at] = [best.to]
            given[best.at] = best.to
            lonely = self.lonely(frames.count, leads)
        }
        return given
    }

    /// From the first one no keys lead to the second one for sure: of equal ones it can be any, and the key opposite to the last one only goes
    /// back.
    private static func lonely(_ count: Int, _ leads: [Key: [Int]]) -> [(Int, Int)] {
        struct Place: Hashable { let display: Int; let by: CardinalDirection? }
        func isReached(_ target: Int, from start: Int) -> Bool {
            var seen: Set<Place> = [Place(display: start, by: nil)], open = Array(seen)
            while let place = open.popLast() {
                for key in CardinalDirection.allCases where key != place.by?.opposite {
                    let next = leads[Key(display: place.display, key: key)]!
                    if next == [target] { return true }
                    for display in next where display != target && seen.insert(Place(display: display, by: key)).inserted { open.append(Place(display: display, by: key)) }
                }
            }
            return false
        }
        return (0 ..< count).flatMap { target in (0 ..< count).filter { $0 != target && !isReached(target, from: $0) }.map { ($0, target) } }
    }

    // MARK: Step 7

    /// Of the windows that are not covered on the display where one arrives: those that face the start at the side where one comes in, or
    /// the nearest in height. The one used last wins.
    static func landing(_ windows: [(id: UInt32, frame: CGRect)], from start: Box, _ key: CardinalDirection) -> Set<UInt32> {
        let boxes = windows.map { (id: $0.id, box: Box($0.frame, key)) }
        guard let edge = boxes.map(\.box.right).max() else { return [] }
        let first = boxes.filter { $0.box.right >= edge - 2 }
        let facing = first.filter { start.shares($0.box) > 0 && start.shares($0.box) >= quarter * min(start.side, $0.box.side) }
        if !facing.isEmpty { return Set(facing.map(\.id)) }
        func aside(_ box: Box) -> CGFloat { max(0, -start.shares(box)) }
        let nearest = first.map { aside($0.box) }.min()!
        return Set(first.filter { aside($0.box) < nearest + near }.map(\.id))
    }

    /// The same where windows lie as they like, one over another. `windows`: the one used last comes first. Of those that can be seen, first
    /// the ones that face the start, or else the nearest in height, and of these the ones at the side where one comes in.
    static func landing(loose windows: [(id: UInt32, frame: CGRect)], from start: Box, _ key: CardinalDirection) -> Set<UInt32> {
        let seen = windows.indices.filter { index in !windows[..<index].contains { $0.frame.insetBy(dx: -2, dy: -2).contains(windows[index].frame) } }
        let boxes = seen.map { (id: windows[$0].id, box: Box(windows[$0].frame, key)) }
        func aside(_ box: Box) -> CGFloat { max(0, -start.shares(box)) }
        var left = boxes.filter { start.shares($0.box) > 0 && start.shares($0.box) >= quarter * min(start.side, $0.box.side) }
        if left.isEmpty, let nearest = boxes.map({ aside($0.box) }).min() { left = boxes.filter { aside($0.box) < nearest + near } }
        guard let edge = left.map(\.box.right).max() else { return [] }
        return Set(left.filter { $0.box.right > edge - near }.map(\.id))
    }
}
