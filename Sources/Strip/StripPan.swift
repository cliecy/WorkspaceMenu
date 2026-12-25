import DefiCore
import DefiModel

/// The strip follows the fingers on a trackpad. Meanwhile the view is where they have it, also with the focused column out of
/// view, and none of the usual rules moves it. Offsets are shares of the screen, as `ColumnStrip.offset`.
///
/// When columns come, go or change their width meanwhile, everything here keeps its distance to the window it belongs to: the home
/// to the one that has the focus there, and the view to that one too or, once let go, to the one it is going to.
struct StripPan: Equatable, Sendable {
    /// Where the fingers took hold of it, as if the row had no end.
    var from: Double
    /// Where the view goes back to if nothing comes of it, and the window that has the focus there.
    var home: Double
    let homeWindow: UInt64?
    var offset: Double
    var goal: Goal?
    /// Where the columns of the two windows began.
    var homeEdge, edge: Double?

    /// Let go: where the view is going.
    struct Goal: Equatable, Sendable {
        let window: UInt64
        var offset: Double
    }

    mutating func follow(home newHome: Double?, _ new: Double?) {
        let shift = new.flatMap { new in edge.map { new - $0 } } ?? 0
        home += newHome.flatMap { new in homeEdge.map { new - $0 } } ?? shift
        from += shift
        offset += shift
        goal?.offset += shift
        (homeEdge, edge) = (newHome, new)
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
        let offset = seen.flatMap { $0.isFinite ? $0 : nil } ?? offset
        let home = pan?.goal?.offset ?? pan?.home ?? offset, window = pan == nil ? focusedWindow : panWindow
        pan = StripPan(from: offset, home: home, homeWindow: window, offset: offset)
        pan!.from = pulled(offset)
        workspace.scrollOffset = offset
        settle()
    }

    /// The fingers have moved it by so much since the beginning. Beyond the first and the last column it gives way at a third of
    /// the speed.
    public func offset(pannedBy share: Double) -> Double? {
        guard let pan, share.isFinite else { return nil }
        let (first, last) = panRange, offset = pan.from + share
        return offset < first ? first - (first - offset) / 3 : offset > last ? last + (offset - last) / 3 : offset
    }

    /// False if the view is not in the hand.
    @discardableResult
    public mutating func movePan(to offset: Double) -> Bool {
        guard pan != nil, offset.isFinite else { return false }
        pan!.offset = offset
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
        pan!.edge = leftEdge(of: window)
    }

    /// Whatever has just changed about the columns: the view stays in the hand.
    mutating func followPan() {
        guard var pan else { return }
        pan.follow(home: pan.homeWindow.flatMap(leftEdge), (pan.goal?.window ?? pan.homeWindow).flatMap(leftEdge))
        (self.pan, workspace.scrollOffset, workspace.targetScrollOffset) = (pan, pan.offset, pan.offset)
    }

    private func leftEdge(of window: UInt64) -> Double? {
        let index = shownWorkspace.columns.firstIndex { $0.windows.contains(WindowID(rawValue: window)) }, edges = panEdges
        return index.flatMap { edges.indices.contains($0) ? edges[$0].left : nil }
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
    private func pulled(_ offset: Double) -> Double {
        let (first, last) = panRange
        return offset < first ? first - (first - offset) * 3 : offset > last ? last + (offset - last) * 3 : offset
    }

    private var panRange: (first: Double, last: Double) {
        let home = pan?.home ?? offset, end = panEdges.last?.right ?? 0
        return end <= 1 + 1e-9 ? (home, home) : (min(0, home), max(end - 1, home))
    }

    private var panEdges: [(left: Double, right: Double)] {
        var end = 0.0
        return shownWorkspace.columns.map { column in
            let left = end
            end += column.width.share(portrait: portrait)
            return (left, end)
        }
    }
}
