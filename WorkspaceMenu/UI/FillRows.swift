import SwiftUI

// MARK: - Rows that fill the width

// The Panel's rule for everything it lays out in rows (layouts, More, window cards, workspace chips): every row
// fills the width, and items break into as few rows as fit, the rows as even as possible (five as 3 and 2, never
// 3, 1 and 1 or 4 and 1). What is left over goes to the items, not to a gap at the end.

enum FillRows {
    /// How many items a row holds when none may be narrower than `minimum`.
    static func perRow(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        let fits = (width + spacing) / max(1, minimum + spacing)
        return fits.isFinite ? max(1, Int(min(fits, 10_000).rounded(.down))) : 1
    }

    /// Items per row for `count` items, at most `perRow` in a row: as few rows as possible, their counts differing
    /// by at most one, longer rows first.
    static func split(_ count: Int, perRow: Int) -> [Int] {
        guard count > 0 else { return [] }
        let rows = (count + max(1, perRow) - 1) / max(1, perRow)
        let base = count / rows, extra = count % rows
        return (0..<rows).map { $0 < extra ? base + 1 : base }
    }

    /// Widths of `count` items with `spacing` between them that add up to `width` exactly, whole points but the last.
    static func widths(_ count: Int, width: CGFloat, spacing: CGFloat) -> [CGFloat] {
        guard count > 0 else { return [] }
        let room = width - spacing * CGFloat(count - 1), share = room / CGFloat(count)
        var last: CGFloat = 0
        return (1...count).map { index in
            // Whole points, except that the last item ends exactly at the edge.
            let edge = index == count ? room : (share * CGFloat(index)).rounded()
            defer { last = edge }
            return edge - last
        }
    }

    /// The frames of `count` items in rows of `width`, each row `height(rowIndex, itemWidth)` tall.
    static func frames(_ count: Int, perRow: Int, width: CGFloat, spacing: CGFloat, rowSpacing: CGFloat,
                       height: (Int, CGFloat) -> CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for (row, items) in split(count, perRow: perRow).enumerated() {
            let widths = widths(items, width: width, spacing: spacing)
            let rowHeight = widths.map { height(row, $0) }.max() ?? 0
            var x: CGFloat = 0
            for itemWidth in widths {
                frames.append(CGRect(x: x, y: y, width: itemWidth, height: rowHeight))
                x += itemWidth + spacing
            }
            y += rowHeight + rowSpacing
        }
        return frames
    }
}

/// Lays its subviews out with `FillRows`: at most `perRow` in a row (fewer when `minimum` doesn't leave room),
/// every row as wide as the space. Each subview is offered its share of the width and any height. With
/// `sameSize`, a row with fewer items keeps the size of a full row's items and spreads them evenly over the width,
/// centred in their shares, so a short row of layouts matches the row above it.
struct FillRowsLayout: Layout {
    var perRow: Int
    var minimum: CGFloat = 0
    var spacing: CGFloat = DS.Space.xs
    var rowSpacing: CGFloat = DS.Space.s
    var sameSize = false

    private func columns(_ width: CGFloat) -> Int {
        min(perRow, FillRows.perRow(width: width, minimum: minimum, spacing: spacing))
    }

    /// The width of an item in a full row.
    private func fullRowItem(_ width: CGFloat) -> CGFloat {
        let columns = columns(width)
        return (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let sizes = subviews
        let rows = FillRows.split(subviews.count, perRow: columns(width))
        var starts: [Int] = [], first = 0
        for items in rows { starts.append(first); first += items }
        let cap = sameSize ? fullRowItem(width) : .infinity
        let shares = FillRows.frames(subviews.count, perRow: columns(width), width: width, spacing: spacing,
                                     rowSpacing: rowSpacing) { row, itemWidth in
            let range = starts[row]..<(starts[row] + rows[row])
            let offered = min(itemWidth, cap)
            return range.map { sizes[$0].sizeThatFits(ProposedViewSize(width: offered, height: nil)).height }.max() ?? 0
        }
        guard sameSize else { return shares }
        return shares.map { share in
            let item = min(share.width, cap)
            return CGRect(x: share.midX - item / 2, y: share.minY, width: item, height: share.height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // An unbounded or missing proposal (a probe for the ideal size) gets a full row of minimum-width items.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(perRow) * max(minimum, 64)
        let frames = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}
