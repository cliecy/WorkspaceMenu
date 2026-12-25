import DefiCore
import DefiModel

/// The strip follows the fingers on a trackpad. Meanwhile the view is where they have it, also with the focused column out of
/// view, and none of the usual rules moves it. Offsets are shares of the screen, as `ColumnStrip.offset`.
struct StripPan: Equatable, Sendable {
    /// Where the view goes back to if nothing comes of it.
    var home: Double
    var offset: Double
}

extension ColumnStrip {
    public var isPanned: Bool { pan != nil }

    /// Takes the view into the hand. `home` is where it goes back to if that is not where it is now.
    public mutating func beginPan(home: Double? = nil) {
        pan = isEmpty ? nil : StripPan(home: home ?? offset, offset: offset)
    }

    /// False if the view is not in the hand.
    @discardableResult
    public mutating func movePan(to offset: Double) -> Bool {
        guard pan != nil, offset.isFinite else { return false }
        pan!.offset = offset
        settle()
        return true
    }

    /// The usual rules count again: the focused column comes into view, moved as little as possible. `goesHome`: the view goes
    /// back to where it was.
    public mutating func endPan(goesHome: Bool = false) {
        guard let pan else { return }
        self.pan = nil
        if goesHome { workspace.scrollOffset = pan.home } else { workspace.scrollFocus = nil }
        settle()
    }

    /// Where the view comes to rest if the pan ends now with the focus on this window.
    public func offsetAfterPan(focusing window: UInt64) -> Double {
        var next = self
        next.select(window)
        next.endPan()
        return next.offset
    }

    /// How far the view shows for the fingers: beyond the first and the last column it gives way at a third of the speed.
    public func gives(_ offset: Double) -> Double {
        let (first, last) = panRange
        return offset < first ? first - (first - offset) / 3 : offset > last ? last + (offset - last) / 3 : offset
    }

    /// The opposite of `gives`, to take hold of a view that is beyond the end.
    public func pulled(_ offset: Double) -> Double {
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

    /// The window that gets the focus when the view is let go and would come to `offset`: of the column nearest to the middle.
    /// `from` had the focus until now. A swipe `towards` higher or lower columns goes at least one further. Nil without windows.
    public func windowAfterPan(at offset: Double, from window: UInt64?, towards: Int) -> UInt64? {
        let edges = panEdges, columns = columns
        guard !edges.isEmpty, edges.count == columns.count, offset.isFinite else { return nil }
        let old = columns.firstIndex { column in window.map(column.windows.contains) ?? false }
        func distance(_ index: Int) -> Double { abs((edges[index].left + edges[index].right) / 2 - offset - 0.5) }
        var best = old ?? 0
        for index in edges.indices where distance(index) < distance(best) - 1e-6 { best = index }
        if towards != 0, let old, (best - old) * towards <= 0 { best = min(max(old + towards, 0), columns.count - 1) }
        if best == old, let window { return window }
        return columns[best].focusedWindow
    }
}
