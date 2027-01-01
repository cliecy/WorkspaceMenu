import AppKit
import Common
import Strip
@testable import AppBundle

/// The owner's rule of 26 December 2026: at rest no part of a display stays empty in a scrolling row as long as there is a column that isn't all in
/// view. The column with the focus is all in view, and no width changes for this. Where no place of the whole row helps, only a picture of the next
/// column can fill the rest.
struct EmptyRow {
    struct Column {
        var left, right: CGFloat
        /// As far as its windows really reach. Some apps keep theirs narrower than the column.
        var reach: CGFloat
        /// A person sees it, or a part of it.
        var isSeen = true

        func moved(by way: CGFloat) -> Column { Column(left: left + way, right: right + way, reach: reach + way, isSeen: isSeen) }
    }

    /// From left to right, in and out of view.
    var columns: [Column]
    /// The one with the focus.
    var focus: Int
    /// What the layouts fill, and the whole display.
    var view, display: ClosedRange<CGFloat>
    var gap: CGFloat = 0
    /// Another display lies beyond this edge.
    var isLeftShared = false, isRightShared = false
    /// macOS cuts a window off at such an edge ("Displays have separate Spaces"). Otherwise it would lie on the other display too, over what is there.
    var isCut = true

    /// Measured on macOS 27.2.1: with 49.5 % of its width beyond the edge a window shows here, with 50.5 % it doesn't. A bit more, so that a rounded
    /// point decides nothing.
    static let share: CGFloat = 0.52
    /// macOS moves a window back that shows less than this.
    static let least: CGFloat = 40
    private static let play: CGFloat = 3

    /// What stays empty now, although there is something to show.
    var empty: [ClosedRange<CGFloat>] {
        let isAllInView = columns.allSatisfy { $0.isSeen && $0.left >= view.lowerBound - Self.play && $0.right <= view.upperBound + Self.play }
        return isAllInView ? [] : holes(columns.filter(\.isSeen).map { ($0.left, $0.right) }, wider: gap + Self.play)
    }

    /// How far the row would have to go to the right (below zero: to the left) so that real windows fill the view. The shortest way, nil if there is none.
    var way: CGFloat? {
        let own = columns[focus], ends = [view.lowerBound - own.left, view.upperBound - own.right]
        // Wider than the view. It covers everything as it is
        if ends[0] > ends[1] + 1 { return nil }
        let ways = ends + stride(from: ends.min()!.rounded(.up), through: ends.max()!, by: 1)
        return ways.sorted { abs($0) < abs($1) }.first { way in
            holes(columns.map { $0.moved(by: way) }.filter(isDrawn).map { ($0.left, $0.reach) }, wider: gap + 0.5).isEmpty
        }
    }

    /// Whether macOS shows a part of it here, if it stands there.
    private func isDrawn(_ column: Column) -> Bool {
        let width = column.reach - column.left, here = min(column.reach, display.upperBound) - max(column.left, display.lowerBound)
        if here < min(Self.least, width) { return false }
        let isOver = isLeftShared && column.left < display.lowerBound - 0.5 || isRightShared && column.reach > display.upperBound + 0.5
        return !isOver || isCut && here >= width * Self.share
    }

    private func holes(_ parts: [(left: CGFloat, right: CGFloat)], wider least: CGFloat) -> [ClosedRange<CGFloat>] {
        var holes: [ClosedRange<CGFloat>] = [], end = view.lowerBound
        for part in parts.sorted(by: { $0.left < $1.left }) where part.right > view.lowerBound && part.left < view.upperBound {
            if part.left - end > least { holes.append(end ... part.left) }
            end = max(end, part.right)
        }
        if view.upperBound - end > least { holes.append(end ... view.upperBound) }
        return holes
    }
}

extension EmptyRow {
    /// The row of the workspace that this display shows. Nil: there is none, or a window lies over all of it.
    @MainActor init?(on display: FakeMac.Display, of mac: FakeMac, focus: UInt32) {
        guard let row = RestingRow(on: display.id), row.frames[focus] != nil, !row.workspace.allLeafWindowsRecursive.contains(where: \.isFullscreen),
              let monitor = globalUnsortedMonitorInfos.first(where: { $0.displayID == display.id }) else { return nil }
        let area = monitor.visibleRectPaddedByOuterGaps.cgRect
        // The windows of a stack stand one above the other
        var columns: [Int: Column] = [:]
        for (window, frame) in row.frames {
            guard let fake = mac.windows[window] else { return nil }
            let place = Int(frame.minX.rounded()), reach = fake.own.width < frame.width - 1 ? frame.minX + fake.own.width : frame.maxX
            let known = columns[place]
            columns[place] = Column(left: frame.minX, right: max(frame.maxX, known?.right ?? -.infinity), reach: max(reach, known?.reach ?? -.infinity),
                                    isSeen: known?.isSeen ?? false || !row.isAway.contains(window) || mac.rowViews[window] != nil)
        }
        let places = columns.keys.sorted()
        guard let place = places.firstIndex(of: Int(row.frames[focus]!.minX.rounded())) else { return nil }
        self.init(columns: places.map { columns[$0]! }, focus: place, view: area.minX ... area.maxX, display: display.frame.minX ... display.frame.maxX,
                  gap: CGFloat(ResolvedGaps(gaps: config.gaps, monitor: monitor).inner.horizontal))
        // One that begins further out counts too, a wide column reaches that far
        let beside = mac.displays.map(\.frame).filter { min($0.maxY, display.frame.maxY) > max($0.minY, display.frame.minY) }
        isLeftShared = beside.contains { $0.minX < display.frame.minX }
        isRightShared = beside.contains { $0.maxX > display.frame.maxX }
        isCut = mac.habits.hasSeparateSpaces != false
    }
}
