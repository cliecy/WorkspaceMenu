import DefiCore
import DefiModel

/// The strip follows the fingers on a trackpad. Meanwhile the view is where they have it, also with the focused column out of
/// view, and none of the usual rules moves it. Offsets are shares of the screen, as `ColumnStrip.offset`.
///
/// When columns come, go or change their width meanwhile, everything here keeps its distance to the window it belongs to: the home
/// to the one that has the focus there, and the view to that one too. If it is out of view, it is the one in the middle, and once
/// let go the one that the view is going to.
struct StripPan: Equatable, Sendable {
    /// Where the fingers took hold of it, as if the row had no end.
    var from: Double
    /// Where the view goes back to if nothing comes of it, and the window that has the focus there.
    var home: Double
    var homeWindow: UInt64?
    /// Was that before it left.
    var lostHome: UInt64?
    /// Where the fingers have the view, and where it is shown: the same unless that would leave the screen empty (`filledOffset`).
    var held: Double
    var offset: Double
    /// Between which views it doesn't give way, when that was last looked at.
    var range: ClosedRange<Double>?
    var goal: Goal?
    /// Where the column of each window began.
    var ends: [UInt64: Double]

    /// Let go: where the view is going.
    struct Goal: Equatable, Sendable {
        var window: UInt64
        var offset: Double
    }

    mutating func follow(_ new: [UInt64: Double]) {
        func shift(_ window: UInt64?) -> Double? {
            guard let window, let old = ends[window], let new = new[window] else { return nil }
            return new - old
        }
        // Held, it is the window with the focus as long as that is in view, else what the middle of the screen shows
        let seen = ends.keys.filter { new[$0] != nil }.min { a, b in
            func way(_ window: UInt64) -> Double { abs(ends[window]! - held - 0.25) }
            return (way(a), a) < (way(b), b)
        }
        let isHomeSeen = homeWindow.flatMap { ends[$0] }.map { -0.45 ... 0.95 ~= $0 - held } ?? false
        let way = shift(goal?.window) ?? (isHomeSeen ? shift(homeWindow) : nil) ?? shift(seen) ?? 0
        home += shift(homeWindow) ?? way
        from += way
        held += way
        goal?.offset += way
        ends = new
    }
}

extension ColumnStrip {
    public var isPanned: Bool { pan != nil }

    /// Where the view is going after the fingers have let go.
    public var panGoal: Double? { pan?.goal?.offset }

    /// The window that has the focus where the view would go back to, or is about to get it.
    public var panWindow: UInt64? { pan.flatMap { $0.goal?.window ?? $0.homeWindow } }

    /// Takes the view into the hand, also while it is still on its way from the last time.
    /// `at`: where the view is seen, if that isn't its offset.
    public mutating func beginPan(at seen: Double? = nil) {
        if isEmpty { return pan = nil }
        // Home is where a key has sent it, and not a place on the way there
        let home = pan?.goal?.offset ?? pan?.home ?? self.offset, offset = seen.flatMap { $0.isFinite ? $0 : nil } ?? self.offset, window = pan == nil ? focusedWindow : panWindow
        pan = StripPan(from: offset, home: home, homeWindow: window, held: offset, offset: offset, ends: leftEnds)
        pan!.from = pulled(offset, panRange)
        workspace.scrollOffset = offset
        settle()
    }

    /// The fingers have moved it by so much since the beginning. Beyond the first and the last column it gives way at a third of
    /// the speed.
    public func offset(pannedBy share: Double) -> Double? {
        guard let pan, share.isFinite else { return nil }
        let range = panRange, (first, last) = (range.lowerBound, range.upperBound), offset = pan.from + share
        return offset < first ? first - (first - offset) / 3 : offset > last ? last + (offset - last) / 3 : offset
    }

    /// False if the view is not in the hand. It may be shown a little beside `offset` (`filledOffset`).
    @discardableResult
    public mutating func movePan(to offset: Double) -> Bool {
        guard pan != nil, offset.isFinite else { return false }
        pan!.held = offset
        settle()
        return true
    }

    /// The fingers let go `share` after the beginning, or would come that far with their speed. Returns the window that gets the
    /// focus. Of all places where the arrow keys can leave the view, the nearest one counts, and there the focused window if the
    /// keys can leave the focus on it, else the one nearest to the middle. A swipe `towards` higher or lower columns goes at least
    /// one further, and the row as well if it can. The view keeps standing until it is moved to `panGoal` or `endPan`.
    public mutating func releasePan(at share: Double, towards: Int = 0) -> UInt64? {
        guard let pan, share.isFinite, let window = pan.homeWindow ?? focusedWindow else { return nil }
        let edges = panEdges, landing = pan.from + share, all = rests(from: window)
        guard let old = all.first?.workspace.focusedColumn, all.allSatisfy({ edges.indices.contains($0.workspace.focusedColumn) }) else { return nil }
        var rests = all
        if towards != 0 {
            let further = all.filter { ($0.workspace.focusedColumn - old) * towards > 0 }
            let moved = further.filter { ($0.offset - all[0].offset) * Double(towards) > 1e-6 }
            rests = !moved.isEmpty ? moved : !further.isEmpty ? further : [all[0]]
        }
        let way = rests.map { abs($0.offset - landing) }.min() ?? 0
        rests.removeAll { abs($0.offset - landing) > way + 1e-6 }
        func distance(_ rest: ColumnStrip) -> Double {
            let index = rest.workspace.focusedColumn
            return index == old ? -1 : abs((edges[index].left + edges[index].right) / 2 - rest.offset - 0.5) + Double(abs(index - old)) * 1e-6
        }
        guard let rest = rests.min(by: { distance($0) < distance($1) }), let next = rest.focusedWindow else { return nil }
        aim(at: next, rest.offset)
        return next
    }

    /// Nothing came of it.
    public mutating func returnPan() {
        guard let pan, let window = pan.homeWindow ?? focusedWindow else { return }
        aim(at: window, pan.home)
    }

    private mutating func aim(at window: UInt64, _ offset: Double) {
        pan!.goal = .init(window: window, offset: offset)
    }

    /// The window that had the focus is gone, and the one that has it now takes its part. What is seen stays.
    public mutating func rehomePan() {
        guard pan != nil, let window = focusedWindow else { return }
        if pan!.lostHome == nil { pan!.lostHome = pan!.homeWindow }
        pan!.homeWindow = window
        settle()
    }

    mutating func renamePan(_ ids: [UInt64: UInt64]) {
        for (old, new) in ids { if let end = pan?.ends.removeValue(forKey: old) { pan!.ends[new] = end } }
        if let window = pan?.homeWindow, let new = ids[window] { pan!.homeWindow = new }
        if let window = pan?.lostHome, let new = ids[window] { (pan!.homeWindow, pan!.lostHome) = (new, nil) } // It was only another tab
        if let window = pan?.goal?.window, let new = ids[window] { pan!.goal!.window = new }
    }

    /// Whatever has just changed about the columns: the view stays in the hand.
    mutating func followPan() {
        guard var pan else { return }
        let share = pan.range.map { pulled(pan.held, $0) - pan.from }
        pan.follow(leftEnds)
        self.pan = pan // For the range
        if let old = pan.range, old != panRange, let share { pan.from = pulled(pan.held, panRange) - share } // Its ends are elsewhere, but what is seen stays
        (pan.range, pan.offset) = (panRange, filledOffset(pan.held, home: pan.home))
        (self.pan, workspace.scrollOffset, workspace.targetScrollOffset) = (pan, pan.offset, pan.offset)
    }

    /// The usual rules count again. The view goes to its goal, or if somebody else has the focus now, to where the keys would show
    /// that one, as near as possible.
    public mutating func endPan() {
        guard let pan, let window = focusedWindow else { return self.pan = nil }
        let near = pan.goal?.window == window ? pan.goal!.offset : pan.offset
        let rests = rests(from: pan.homeWindow ?? window).filter { $0.focusedWindow == window }
        self.pan = nil
        // A column that the user has centred stays so only where it was
        let rest = rests.min { abs($0.offset - near) < abs($1.offset - near) - 1e-9 }
        workspace.scrollOffset = rest?.offset ?? pan.home
        workspace.scrollFocus = rest?.workspace.scrollFocus
        settle()
    }

    /// As it will stand once the fingers and the glide after them are done, with the focus on this window. The same if it isn't panned.
    public func rested(on window: UInt64? = nil) -> ColumnStrip {
        guard isPanned else { return self }
        var next = self
        next.select(window)
        next.endPan()
        return next
    }

    /// Every way in which left and right can leave the row, beginning with how it was before the pan.
    private func rests(from window: UInt64) -> [ColumnStrip] {
        struct Rest: Hashable {
            let column: Int
            let offset: Double
        }
        var first = self
        first.pan = nil
        first.workspace.scrollOffset = pan?.home ?? offset
        guard first.select(window) else { return [] }
        first.settle()
        var rests = [first], seen: Set<Rest> = [], next = 0
        func isNew(_ strip: ColumnStrip) -> Bool {
            seen.insert(.init(column: strip.workspace.focusedColumn, offset: (strip.offset * 1e6).rounded())).inserted
        }
        _ = isNew(first)
        while next < rests.count {
            for direction in [StripDirection.left, .right] {
                var other = rests[next]
                other.focus(direction)
                if isNew(other) { rests.append(other) }
            }
            next += 1
        }
        return rests
    }

    /// The opposite of `offset(pannedBy:)`, to take hold of a view that is beyond the end.
    private func pulled(_ offset: Double, _ range: ClosedRange<Double>) -> Double {
        let (first, last) = (range.lowerBound, range.upperBound)
        return offset < first ? first - (first - offset) * 3 : offset > last ? last + (offset - last) * 3 : offset
    }

    private var panRange: ClosedRange<Double> {
        let home = pan?.home ?? offset, end = panEdges.last?.right ?? 0
        return end <= 1 + 1e-9 ? home ... home : min(0, home) ... max(end - 1, home)
    }

    /// Beside another display a column goes all at once where too little of it would be here, or all that is over the edge. For a
    /// wide one that leaves the screen empty until the next one has come all the way. So the view stands still where half of the
    /// screen shows something, and halfway between two such places it goes from one to the other.
    /// `home`: a row that fills less than that anyway doesn't have to fill more.
    func filledOffset(_ offset: Double, home: Double) -> Double {
        guard let limits, limits.sharesEdge, !limits.showsPictures else { return offset }
        let edges = panEdges, least = min(shares(edges, at: home, limits).reduce(0, +), 0.5) - 1e-6
        func isFilled(_ offset: Double) -> Bool { shares(edges, at: offset, limits).reduce(0, +) >= least }
        if isFilled(offset) { return offset }
        let ends = ([home] + edges.map(\.left) + edges.map { $0.right - 1 }).filter(isFilled)
        /// The first such place on this side.
        func next(_ way: Double) -> Double? {
            let end = ends.filter { ($0 - offset) * way > 0 }.min { abs($0 - offset) < abs($1 - offset) }
            guard let end else { return nil }
            let step = 1.0 / 256
            var empty = offset, filled = end
            while (end - empty) * way > step {
                if isFilled(empty + step * way) { filled = empty + step * way; break }
                empty += step * way
            }
            for _ in 0 ..< 20 {
                let middle = (empty + filled) / 2
                if isFilled(middle) { filled = middle } else { empty = middle }
            }
            return filled
        }
        let (before, after) = (next(-1), next(1))
        guard let before, let after else { return before ?? after ?? offset }
        return offset - before < after - offset ? before : after
    }

    /// How much of the screen each column fills with the view there, zero for a parked one.
    func shares(_ edges: [Edges], at offset: Double, _ limits: StripLimits) -> [Double] {
        edges.map { edge -> Double in
            let left = edge.left - offset, right = edge.right - offset
            if limits.isParked(from: left, to: right) { return 0 }
            if !edge.narrow.isEmpty, edge.narrow.allSatisfy({ limits.isParked(from: left, width: $0) }) { return 0 }
            return max(min(right, 1) - max(left, 0), 0)
        }
    }

    private var panEdges: [Edges] { edges(of: shownWorkspace) }
}
