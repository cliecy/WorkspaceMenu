import AppKit

// Layouts are described once, as a LayoutShape that both the host and (later) the engine's tiling tree use.
// These tests pin the shapes' structure and prove that the host's slots are unchanged by the move.

private func checkShape(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/LayoutShapeTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

private func same(_ a: [CGRect], _ b: [CGRect], tolerance: CGFloat = 1e-9) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy {
        abs($0.minX - $1.minX) <= tolerance && abs($0.minY - $1.minY) <= tolerance
            && abs($0.maxX - $1.maxX) <= tolerance && abs($0.maxY - $1.maxY) <= tolerance
    }
}

/// The slot math from before layout shapes (WorkspaceMenu 1.3.3), kept as the reference the shapes must match.
private enum LegacySlots {
    static func slots(_ spec: LayoutSpec, count n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        switch spec.kind {
        case .columns: return split(full, weights: Array(repeating: 1, count: n), vertical: false)
        case .rows: return split(full, weights: Array(repeating: 1, count: n), vertical: true)
        case .maximize: return Array(repeating: full, count: n)
        case .cascade: return Array(repeating: full, count: n)
        case .grid where spec.stacked, .centered where spec.stacked:
            var plain = spec
            plain.stacked = false
            return slots(plain, count: n).map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) }
        case .grid:
            let columns = Int(Double(n).squareRoot().rounded(.up))
            let rows = Int((Double(n) / Double(columns)).rounded(.up))
            var result: [CGRect] = []
            for row in 0..<rows {
                let inRow = min(columns, n - row * columns)
                let band = CGRect(x: 0, y: CGFloat(row) / CGFloat(rows), width: 1, height: 1 / CGFloat(rows))
                result += split(band, weights: Array(repeating: 1, count: inRow), vertical: false)
            }
            return result
        case .main:
            if n == 1 { return [full] }
            return [CGRect(x: 0, y: 0, width: 0.6, height: 1)]
                + split(CGRect(x: 0.6, y: 0, width: 0.4, height: 1), weights: Array(repeating: 1, count: n - 1), vertical: true)
        case .mainTop:
            if n == 1 { return [full] }
            return [CGRect(x: 0, y: 0, width: 1, height: 0.6)]
                + split(CGRect(x: 0, y: 0.6, width: 1, height: 0.4), weights: Array(repeating: 1, count: n - 1), vertical: false)
        case .centered:
            if n <= 2 { return slots(LayoutSpec(id: "", name: "", kind: .main), count: n) }
            let right = n / 2
            let left = n - 1 - right
            return [CGRect(x: 0.25, y: 0, width: 0.5, height: 1)]
                + split(CGRect(x: 0.75, y: 0, width: 0.25, height: 1), weights: Array(repeating: 1, count: right), vertical: true)
                + split(CGRect(x: 0, y: 0, width: 0.25, height: 1), weights: Array(repeating: 1, count: left), vertical: true)
        case .custom:
            var base: [CGRect]
            if let weights = spec.columns {
                base = split(full, weights: Array(weights.prefix(n)).map { CGFloat($0) }, vertical: false)
            } else {
                base = Array((spec.slots ?? [[0, 0, 1, 1]]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }.prefix(n))
            }
            if n > base.count, let last = base.popLast() {
                base += split(last, weights: Array(repeating: 1, count: n - base.count), vertical: true)
            }
            return base
        }
    }

    static func split(_ rect: CGRect, weights: [CGFloat], vertical: Bool) -> [CGRect] {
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

/// Checks what a tiling tree needs: every slot once, no container with one child, no tiles inside tiles of the
/// same direction (the engine's normalization would turn them around), positive weights.
private func treeProblem(_ shape: LayoutShape, count n: Int) -> String? {
    var seen: [Int] = []
    func walk(_ node: LayoutShape, parentVertical: Bool?) -> String? {
        switch node {
        case .slot(let index):
            seen.append(index)
            return nil
        case .tiles(let vertical, let parts):
            if parts.count < 2 { return "tiles with \(parts.count) child" }
            if parentVertical == vertical { return "tiles nested in the same direction" }
            if parts.contains(where: { !($0.weight > 0) }) { return "a weight is not positive" }
            for part in parts { if let problem = walk(part.shape, parentVertical: vertical) { return problem } }
            return nil
        case .accordion(let vertical, let children):
            if children.count < 2 { return "accordion with \(children.count) child" }
            for child in children { if let problem = walk(child, parentVertical: vertical) { return problem } }
            return nil
        }
    }
    if let problem = walk(shape, parentVertical: nil) { return problem }
    if seen.sorted() != Array(0..<n) { return "slots \(seen) are not 0..<\(n), each once" }
    return nil
}

@MainActor
func testLayoutShapes() {
    let reading = LayoutSpec(id: "reading", name: "Reading", kind: .custom,
                             slots: [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]])
    let threeColumns = LayoutSpec(id: "three", name: "Three", kind: .custom, columns: [1, 2, 1])
    let quarters = LayoutSpec(id: "quarters", name: "Quarters", kind: .custom,
                              slots: [[0.5, 0.5, 0.5, 0.5], [0, 0, 0.5, 0.5], [0.5, 0, 0.5, 0.5], [0, 0.5, 0.5, 0.5]])
    // Four rectangles around a centre square: no straight cut separates them.
    let pinwheel = LayoutSpec(id: "pinwheel", name: "Pinwheel", kind: .custom, slots: [
        [0, 0, 0.6, 0.4], [0.6, 0, 0.4, 0.6], [0.4, 0.6, 0.6, 0.4], [0, 0.4, 0.4, 0.6], [0.4, 0.4, 0.2, 0.2],
    ])
    let withGap = LayoutSpec(id: "gap", name: "Gap", kind: .custom, slots: [[0, 0, 0.4, 1], [0.6, 0, 0.4, 1]])
    let overlapping = LayoutSpec(id: "overlap", name: "Overlap", kind: .custom, slots: [[0, 0, 0.6, 1], [0.4, 0, 0.6, 1]])

    var specs = LayoutSpec.builtIn + [reading, threeColumns, quarters, pinwheel, withGap, overlapping]
    specs += LayoutSpec.builtIn.filter { LayoutSpec.mirroredKinds.contains($0.kind) }.map { $0.with(stacked: true) }

    // The host's slots are what they were before shapes, for every layout and window count.
    let bounds: [CGRect] = [r(0, 25, 1512, 957), r(1512, -200, 1080, 1895), r(-1920, 0, 1920, 1055), r(0, 0, 801, 599)]
    for spec in specs {
        for n in 1...12 {
            let now = LayoutMath.slots(spec, count: n)
            let before = LegacySlots.slots(spec, count: n)
            checkShape(same(now, before), "\(spec.arrangementId), \(n) windows: unit slots changed\n\(now)\n\(before)")
            for frame in bounds {
                for gap: CGFloat in [0, 10, 7] {
                    let placedNow = now.map { LayoutMath.place($0, in: frame, gapX: gap, gapY: gap) }
                    let placedBefore = before.map { LayoutMath.place($0, in: frame, gapX: gap, gapY: gap) }
                    // Unit slots agree to 1e-9, but an edge that lands exactly on half a point may round the
                    // other way, so frames may move by at most one point.
                    checkShape(same(placedNow, placedBefore, tolerance: 1),
                               "\(spec.arrangementId), \(n) windows in \(frame), gap \(gap): frames moved more than 1 pt")
                }
            }
        }
    }

    // Every layout but Cascade and the untileable custom slots has a shape a tiling tree can hold.
    for spec in specs {
        for n in 1...12 {
            let shape = spec.shape(count: n)
            let untileable = spec.kind == .cascade || [pinwheel.id, withGap.id, overlapping.id].contains(spec.id)
                // Fewer windows than slots leave part of the area empty.
                || (spec.slots.map { n < $0.count } ?? false)
            if untileable {
                checkShape(shape == nil, "\(spec.arrangementId), \(n) windows: expected no shape")
                continue
            }
            guard let shape else { checkShape(false, "\(spec.arrangementId), \(n) windows: no shape"); continue }
            checkShape(shape.slotCount == n, "\(spec.arrangementId), \(n) windows: \(shape.slotCount) slots")
            if let problem = treeProblem(shape, count: n) {
                checkShape(false, "\(spec.arrangementId), \(n) windows: \(problem)\n\(shape)")
            }
            checkShape(same(shape.unitRects, LayoutMath.slots(spec, count: n)), "\(spec.arrangementId), \(n) windows: rects differ from slots")
        }
    }
    checkShape(LayoutSpec.builtIn.allSatisfy { $0.shape(count: 0) == nil }, "No windows, no shape")

    // The expected trees, in the engine's terms.
    checkShape(LayoutShapes.main(3) == .tiles(vertical: false, [
        LayoutShapePart(weight: 0.6, shape: .slot(0)),
        LayoutShapePart(weight: 0.4, shape: .tiles(vertical: true, [LayoutShapePart(weight: 1, shape: .slot(1)), LayoutShapePart(weight: 1, shape: .slot(2))])),
    ]), "Main and stack: h_tiles[main, v_tiles[stack]]")
    checkShape(LayoutShapes.main(2) == .tiles(vertical: false, [
        LayoutShapePart(weight: 0.6, shape: .slot(0)), LayoutShapePart(weight: 0.4, shape: .slot(1)),
    ]), "Main and stack with one other window has no one-child stack")
    checkShape(LayoutShapes.main(1) == .slot(0) && LayoutShapes.columns(1) == .slot(0), "One window is a single slot")
    checkShape(LayoutShapes.centered(4) == .tiles(vertical: false, [
        LayoutShapePart(weight: 1, shape: .slot(3)),
        LayoutShapePart(weight: 2, shape: .slot(0)),
        LayoutShapePart(weight: 1, shape: .tiles(vertical: true, [LayoutShapePart(weight: 1, shape: .slot(1)), LayoutShapePart(weight: 1, shape: .slot(2))])),
    ]), "Centered main: left, main, right; the others fill right first")
    if case .tiles(true, let rows)? = LayoutShapes.grid(5) {
        checkShape(rows.count == 2 && rows.map(\.shape.slotCount) == [3, 2], "Grid of 5: a row of 3 over a row of 2")
    } else {
        checkShape(false, "Grid side by side is rows of columns")
    }
    checkShape(LayoutShapes.grid(5, stacked: true) == LayoutShapes.grid(5)?.transposed, "Stacked grid mirrors the side-by-side one")
    checkShape(LayoutShapes.maximize(3) == .accordion(vertical: false, [.slot(0), .slot(1), .slot(2)]), "Maximize all is an accordion")
    for n in 1...8 {
        for shape in [LayoutShapes.grid(n), LayoutShapes.centered(n), LayoutShapes.mainTop(n)] {
            checkShape(shape?.transposed.transposed == shape, "Transposing twice changes nothing")
        }
    }

    // Custom column weights: fewer windows keep the leading columns; extra windows share the last one, top to
    // bottom, inside the same container (no nested tiles of one direction).
    checkShape(LayoutShapes.columns(2, weights: [1, 2, 1]) == .tiles(vertical: false, [
        LayoutShapePart(weight: 1, shape: .slot(0)), LayoutShapePart(weight: 2, shape: .slot(1)),
    ]), "Two windows in 1:2:1 use the first two columns")
    if case .tiles(false, let parts)? = LayoutShapes.columns(5, weights: [1, 2, 1]),
       case .tiles(true, let stack) = parts[2].shape {
        checkShape(stack.map(\.shape) == [.slot(2), .slot(3), .slot(4)], "Extra windows share the last column")
    } else {
        checkShape(false, "Five windows in 1:2:1: three columns, the last one a stack")
    }

    // Custom slots: straight cuts are found in either direction, and the slot numbers are kept.
    checkShape(reading.shape(count: 3) == .tiles(vertical: false, [
        LayoutShapePart(weight: 0.62, shape: .slot(0)),
        LayoutShapePart(weight: 0.38, shape: .tiles(vertical: true, [LayoutShapePart(weight: 0.5, shape: .slot(1)), LayoutShapePart(weight: 0.5, shape: .slot(2))])),
    ]), "Reading: h_tiles[0, v_tiles[1, 2]]")
    if let shape = quarters.shape(count: 4) {
        checkShape(same(shape.unitRects, LegacySlots.slots(quarters, count: 4)), "Unordered quarters keep their slot numbers")
    } else {
        checkShape(false, "Four quarters form a tree")
    }
    // An extra window in the reading layout joins the right-hand stack instead of nesting a new one.
    if case .tiles(false, let parts)? = reading.shape(count: 4), case .tiles(true, let stack) = parts[1].shape {
        checkShape(stack.map(\.shape) == [.slot(1), .slot(2), .slot(3)], "The extra window joins the stack")
        checkShape(stack.map(\.weight) == [0.5, 0.25, 0.25], "Slot 1 keeps its half; the last slot's half is shared")
    } else {
        checkShape(false, "Reading with 4 windows: h_tiles[0, v_tiles[1, 2, 3]]")
    }
}
