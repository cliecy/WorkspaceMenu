import CoreGraphics

// WorkspaceMenu: one description of each layout, shared by the host and the engine. The host turns a shape into
// unit rectangles and arranges floating windows once; the engine will build a tiling tree of the same shape.
// Both sides then put the same window in the same place. This file depends on nothing but CoreGraphics, because
// the host's unit tests compile it on its own, without the rest of the engine.

/// The shape of a layout for a fixed number of windows: tiles and accordions nested like a tiling tree.
/// Leaves name slot indices. Slot 0 is the main slot of layouts that have one.
public indirect enum LayoutShape: Equatable, Sendable {
    /// One window, the slot with this index.
    case slot(Int)
    /// Children side by side (`vertical == false`) or top to bottom, each taking its weight's share.
    case tiles(vertical: Bool, [LayoutShapePart])
    /// Children on top of each other, each filling the whole area.
    case accordion(vertical: Bool, [LayoutShape])

    /// Tiles with equal weights. A single child stands alone, as a tiling tree never keeps a one-child container.
    public static func tiles(vertical: Bool, equal children: [LayoutShape]) -> LayoutShape {
        tiles(vertical: vertical, weighted: children.map { LayoutShapePart(weight: 1, shape: $0) })
    }

    /// Tiles with the given weights. A single child stands alone.
    public static func tiles(vertical: Bool, weighted parts: [LayoutShapePart]) -> LayoutShape {
        parts.count == 1 ? parts[0].shape : .tiles(vertical: vertical, parts)
    }

    /// Consecutive slots from `first`, tiled with equal weights.
    public static func run(vertical: Bool, from first: Int, count: Int) -> LayoutShape {
        tiles(vertical: vertical, equal: (first ..< first + count).map(LayoutShape.slot))
    }

    /// The number of slots.
    public var slotCount: Int {
        switch self {
            case .slot: 1
            case .tiles(_, let parts): parts.reduce(0) { $0 + $1.shape.slotCount }
            case .accordion(_, let children): children.reduce(0) { $0 + $1.slotCount }
        }
    }

    /// The same shape mirrored across the diagonal: side by side becomes top to bottom, slot order unchanged.
    public var transposed: LayoutShape {
        switch self {
            case .slot: self
            case .tiles(let vertical, let parts):
                .tiles(vertical: !vertical, parts.map { LayoutShapePart(weight: $0.weight, shape: $0.shape.transposed) })
            case .accordion(let vertical, let children): .accordion(vertical: !vertical, children.map(\.transposed))
        }
    }

    /// Slot rectangles in unit coordinates (top-left origin, inside 0...1), indexed by slot. Accordion children
    /// all get the whole area: the padding that shows the hidden windows' edges is the engine's to add.
    public var unitRects: [CGRect] {
        var result = [CGRect](repeating: .zero, count: slotCount)
        place(in: CGRect(x: 0, y: 0, width: 1, height: 1), into: &result)
        return result
    }

    private func place(in rect: CGRect, into result: inout [CGRect]) {
        switch self {
            case .slot(let index):
                if result.indices.contains(index) { result[index] = rect }
            case .tiles(let vertical, let parts):
                let rects = LayoutShape.split(rect, weights: parts.map { CGFloat($0.weight) }, vertical: vertical)
                for (part, child) in zip(parts, rects) { part.shape.place(in: child, into: &result) }
            case .accordion(_, let children):
                for child in children { child.place(in: rect, into: &result) }
        }
    }

    /// Splits a rectangle by weights along one axis.
    public static func split(_ rect: CGRect, weights: [CGFloat], vertical: Bool) -> [CGRect] {
        let total = weights.reduce(0, +)
        guard total > 0 else { return [] }
        var offset: CGFloat = 0
        return weights.map { weight in
            let share = weight / total
            defer { offset += share }
            return vertical
                ? CGRect(x: rect.minX, y: rect.minY + offset * rect.height, width: rect.width, height: share * rect.height)
                : CGRect(x: rect.minX + offset * rect.width, y: rect.minY, width: share * rect.width, height: rect.height)
        }
    }
}

public struct LayoutShapePart: Equatable, Sendable {
    public var weight: Double
    public var shape: LayoutShape

    public init(weight: Double, shape: LayoutShape) {
        self.weight = weight
        self.shape = shape
    }
}

// MARK: - Layouts

/// The shapes of WorkspaceMenu's layouts. Each returns nil for no windows.
public enum LayoutShapes {
    /// The main slot's share in Main and stack and Main on top.
    public static let mainShare = 0.6

    /// Equal columns.
    public static func columns(_ n: Int) -> LayoutShape? {
        n > 0 ? .run(vertical: false, from: 0, count: n) : nil
    }

    /// Equal rows.
    public static func rows(_ n: Int) -> LayoutShape? {
        n > 0 ? .run(vertical: true, from: 0, count: n) : nil
    }

    /// ⌈√n⌉ columns and as many rows as needed, filled row by row; a short last row stretches. Stacked mirrors it:
    /// taller than wide, filled column by column.
    public static func grid(_ n: Int, stacked: Bool = false) -> LayoutShape? {
        guard n > 0 else { return nil }
        let columns = Int(Double(n).squareRoot().rounded(.up))
        let rows = Int((Double(n) / Double(columns)).rounded(.up))
        let shape = LayoutShape.tiles(vertical: true, equal: (0 ..< rows).map { row in
            LayoutShape.run(vertical: false, from: row * columns, count: min(columns, n - row * columns))
        })
        return stacked ? shape.transposed : shape
    }

    /// The main slot on the left, the others stacked on the right.
    public static func main(_ n: Int) -> LayoutShape? {
        guard n > 0 else { return nil }
        if n == 1 { return .slot(0) }
        return .tiles(vertical: false, weighted: [
            LayoutShapePart(weight: mainShare, shape: .slot(0)),
            LayoutShapePart(weight: 1 - mainShare, shape: .run(vertical: true, from: 1, count: n - 1)),
        ])
    }

    /// The main slot on top, the others side by side below.
    public static func mainTop(_ n: Int) -> LayoutShape? {
        guard n > 0 else { return nil }
        if n == 1 { return .slot(0) }
        return .tiles(vertical: true, weighted: [
            LayoutShapePart(weight: mainShare, shape: .slot(0)),
            LayoutShapePart(weight: 1 - mainShare, shape: .run(vertical: false, from: 1, count: n - 1)),
        ])
    }

    /// The main slot in the middle half; the others alternate right then left, in columns of a quarter each.
    /// Up to two windows it is Main and stack. Stacked mirrors it: the others above and below.
    public static func centered(_ n: Int, stacked: Bool = false) -> LayoutShape? {
        guard n > 0 else { return nil }
        if n <= 2 { return main(n).map { stacked ? $0.transposed : $0 } }
        let right = n / 2
        let left = n - 1 - right
        let shape = LayoutShape.tiles(vertical: false, weighted: [
            LayoutShapePart(weight: 1, shape: .run(vertical: true, from: 1 + right, count: left)),
            LayoutShapePart(weight: 2, shape: .slot(0)),
            LayoutShapePart(weight: 1, shape: .run(vertical: true, from: 1, count: right)),
        ])
        return stacked ? shape.transposed : shape
    }

    /// Every window fills the workspace.
    public static func maximize(_ n: Int) -> LayoutShape? {
        n > 0 ? (n == 1 ? .slot(0) : .accordion(vertical: false, (0 ..< n).map(LayoutShape.slot))) : nil
    }

    /// Columns with the given weights. With fewer windows the leading columns share the width; extra windows
    /// share the last column, top to bottom.
    public static func columns(_ n: Int, weights: [Double]) -> LayoutShape? {
        guard n > 0, !weights.isEmpty else { return nil }
        let used = Array(weights.prefix(n))
        var parts = used.indices.map { LayoutShapePart(weight: used[$0], shape: .slot($0)) }
        if n > used.count {
            parts[parts.count - 1].shape = .run(vertical: true, from: used.count - 1, count: n - used.count + 1)
        }
        return .tiles(vertical: false, weighted: parts)
    }

    /// The shape of explicit unit slots, when straight cuts across the whole area separate them all and they
    /// cover it without overlapping, like a tiling tree. Nil otherwise (gaps, overlaps, pinwheels): such layouts
    /// can only be arranged once. Extra windows share the last slot, top to bottom.
    public static func slots(_ n: Int, rects: [CGRect]) -> LayoutShape? {
        guard n > 0, !rects.isEmpty else { return nil }
        let used = Array(rects.prefix(n))
        let area = used.reduce(0.0) { $0 + Double($1.width * $1.height) }
        guard abs(area - 1) < tolerance,
              var shape = cut(Array(used.indices), used, CGRect(x: 0, y: 0, width: 1, height: 1))
        else { return nil }
        if n > used.count { shape = shape.expanding(slot: used.count - 1, into: n - used.count + 1) }
        return shape
    }

    static let tolerance = 1e-4

    /// Finds a straight cut through `bounds` that no slot crosses, and recurses on both sides.
    private static func cut(_ indices: [Int], _ rects: [CGRect], _ bounds: CGRect) -> LayoutShape? {
        if indices.count == 1 {
            let rect = rects[indices[0]]
            return near(rect.minX, bounds.minX) && near(rect.minY, bounds.minY)
                && near(rect.maxX, bounds.maxX) && near(rect.maxY, bounds.maxY) ? .slot(indices[0]) : nil
        }
        for vertical in [false, true] {
            // Group slots into bands along the axis: a cut fits at every edge that no slot straddles.
            let start = { (r: CGRect) in vertical ? r.minY : r.minX }
            let end = { (r: CGRect) in vertical ? r.maxY : r.maxX }
            let sorted = indices.sorted { (start(rects[$0]), $0) < (start(rects[$1]), $1) }
            var bands: [[Int]] = []
            var reach = -CGFloat.infinity
            for index in sorted {
                if bands.isEmpty || start(rects[index]) >= reach - CGFloat(tolerance) {
                    bands.append([index])
                } else {
                    bands[bands.count - 1].append(index)
                }
                reach = max(reach, end(rects[index]))
            }
            guard bands.count > 1 else { continue }
            var parts: [LayoutShapePart] = []
            for band in bands {
                let low = band.map { start(rects[$0]) }.min()!
                let high = band.map { end(rects[$0]) }.max()!
                let sub = vertical
                    ? CGRect(x: bounds.minX, y: low, width: bounds.width, height: high - low)
                    : CGRect(x: low, y: bounds.minY, width: high - low, height: bounds.height)
                guard let shape = cut(band, rects, sub) else { return nil }
                parts.append(LayoutShapePart(weight: Double(high - low), shape: shape))
            }
            return .tiles(vertical: vertical, weighted: parts)
        }
        return nil
    }

    private static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(Double(a - b)) < tolerance }
}

extension LayoutShape {
    /// Replaces one slot with `count` slots stacked top to bottom, numbered from that slot on. Inside tiles that
    /// already run top to bottom the new slots join them, so tiles never nest in the same direction (the engine's
    /// normalization would turn such a container around).
    func expanding(slot target: Int, into count: Int) -> LayoutShape {
        switch self {
            case .slot(let index):
                return index == target ? .run(vertical: true, from: index, count: count) : self
            case .tiles(let vertical, let parts):
                var result: [LayoutShapePart] = []
                for part in parts {
                    let shape = part.shape.expanding(slot: target, into: count)
                    if case .tiles(let inner, let innerParts) = shape, inner == vertical, shape != part.shape {
                        let total = innerParts.reduce(0) { $0 + $1.weight }
                        result += innerParts.map { LayoutShapePart(weight: part.weight * $0.weight / total, shape: $0.shape) }
                    } else {
                        result.append(LayoutShapePart(weight: part.weight, shape: shape))
                    }
                }
                return .tiles(vertical: vertical, result)
            case .accordion(let vertical, let children):
                return .accordion(vertical: vertical, children.map { $0.expanding(slot: target, into: count) })
        }
    }
}

// MARK: - Recipes

/// A layout as the engine keeps it: what to build for any number of windows. The host turns its layout choice
/// into a recipe; the engine asks the recipe for a shape whenever the number of windows changes.
public enum LayoutRecipe: Equatable, Sendable {
    case columns
    case rows
    /// nil follows the display: side by side on landscape, stacked on portrait.
    case grid(stacked: Bool?)
    case main
    case mainTop
    /// nil follows the display, like `grid`.
    case centered(stacked: Bool?)
    case maximize
    /// Main and stack on a landscape display, Main on top on a portrait one.
    case followScreen
    /// Columns on a landscape display, Rows on a portrait one: Even split following the display.
    case evenSplit
    case customColumns([Double])
    /// Unit rectangles, top-left origin. Kept only when straight cuts separate them (`LayoutShapes.slots`).
    case customSlots([CGRect])

    /// The shape for `n` windows on a display of the given shape. Nil for no windows and for custom slots that no
    /// tiling tree can hold.
    public func shape(_ n: Int, portrait: Bool = false) -> LayoutShape? {
        switch self {
            case .columns: LayoutShapes.columns(n)
            case .rows: LayoutShapes.rows(n)
            case .grid(let stacked): LayoutShapes.grid(n, stacked: stacked ?? portrait)
            case .main: LayoutShapes.main(n)
            case .mainTop: LayoutShapes.mainTop(n)
            case .centered(let stacked): LayoutShapes.centered(n, stacked: stacked ?? portrait)
            case .maximize: LayoutShapes.maximize(n)
            case .followScreen: portrait ? LayoutShapes.mainTop(n) : LayoutShapes.main(n)
            case .evenSplit: portrait ? LayoutShapes.rows(n) : LayoutShapes.columns(n)
            case .customColumns(let weights): LayoutShapes.columns(n, weights: weights)
            case .customSlots(let rects): LayoutShapes.slots(n, rects: rects)
        }
    }
}

extension LayoutShapes {
    /// Minimum-cost assignment for a square cost matrix (Hungarian method). Returns the column for each row.
    public static func assignment(_ cost: [[Double]]) -> [Int] {
        let n = cost.count
        guard n > 0 else { return [] }
        var u = [Double](repeating: 0, count: n + 1), v = u
        var match = [Int](repeating: 0, count: n + 1) // match[column] = row, 1-based; 0 is free
        var way = [Int](repeating: 0, count: n + 1)
        for row in 1 ... n {
            match[0] = row
            var column = 0
            var minimum = [Double](repeating: .infinity, count: n + 1)
            var used = [Bool](repeating: false, count: n + 1)
            repeat {
                used[column] = true
                let current = match[column]
                var delta = Double.infinity
                var next = 0
                for j in 1 ... n where !used[j] {
                    let reduced = cost[current - 1][j - 1] - u[current] - v[j]
                    if reduced < minimum[j] { minimum[j] = reduced; way[j] = column }
                    if minimum[j] < delta { delta = minimum[j]; next = j }
                }
                for j in 0 ... n {
                    if used[j] { u[match[j]] += delta; v[j] -= delta } else { minimum[j] -= delta }
                }
                column = next
            } while match[column] != 0
            repeat {
                let previous = way[column]
                match[column] = match[previous]
                column = previous
            } while column != 0
        }
        var result = [Int](repeating: 0, count: n)
        for j in 1 ... n where match[j] > 0 { result[match[j] - 1] = j - 1 }
        return result
    }
}

extension LayoutRecipe {
    /// Whether the layout runs top to bottom on a display of the given shape: Rows, Main on top, and the stacked
    /// Grid and Centered main. Nil when it has no direction (Maximize all, custom layouts).
    public func isStacked(portrait: Bool) -> Bool? {
        switch self {
            case .columns, .main: false
            case .rows, .mainTop: true
            case .grid(let stacked), .centered(let stacked): stacked ?? portrait
            case .followScreen, .evenSplit: portrait
            case .maximize, .customColumns, .customSlots: nil
        }
    }

    /// The same layout in the other direction, like ⌥\: Columns ⇄ Rows, Main and stack ⇄ Main on top, Grid and
    /// Centered main turned. Follow screen becomes the explicit opposite of what the display shows. Nil when the
    /// layout has no direction.
    public func flipped(portrait: Bool) -> LayoutRecipe? {
        switch self {
            case .columns: .rows
            case .rows: .columns
            case .main: .mainTop
            case .mainTop: .main
            case .grid(let stacked): .grid(stacked: !(stacked ?? portrait))
            case .centered(let stacked): .centered(stacked: !(stacked ?? portrait))
            case .followScreen: portrait ? .main : .mainTop
            case .evenSplit: portrait ? .columns : .rows
            case .maximize, .customColumns, .customSlots: nil
        }
    }

    /// The same layout following the display: Follow screen, Even split, and Grid and Centered main without a
    /// stored direction. Nil when the layout has no direction.
    public var following: LayoutRecipe? {
        switch self {
            case .main, .mainTop, .followScreen: .followScreen
            case .columns, .rows, .evenSplit: .evenSplit
            case .grid: .grid(stacked: nil)
            case .centered: .centered(stacked: nil)
            case .maximize, .customColumns, .customSlots: nil
        }
    }

    /// Whether the direction follows the display. Nil when the layout has no direction.
    public var followsDisplay: Bool? { following.map { $0 == self } }

    /// What turning the direction (⇆, ⌥\) keeps: the other direction, fixed, or the display's own direction
    /// again, which follows the display from then on. Nothing moves differently at that moment; only a later move
    /// to a display of the other shape tells them apart. Nil when the layout has no direction.
    public func turned(portrait: Bool) -> LayoutRecipe? {
        guard let flipped = flipped(portrait: portrait) else { return nil }
        return flipped.isStacked(portrait: portrait) == portrait ? (flipped.following ?? flipped) : flipped
    }
}
