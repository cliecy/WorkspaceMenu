import CoreGraphics
import Foundation
import Testing
@testable import Strip

/// What is wrong with a strip on a screen, nil if every rule holds. `limits` are the smallest sizes the windows have;
/// they come from the test, or a strip that lost them would pass.
func problem(_ strip: ColumnStrip, windows: Set<UInt64>, away: Set<UInt64> = [], limits: [UInt64: CGSize] = [:], on screen: StripScreen) -> String? {
    let order = strip.order, columns = strip.columns
    if Set(strip.away) != away || strip.away.count != away.count { return "\(strip.away) are away, not \(away.sorted())" }
    if let places = strip.places {
        // The places are the strip with the others in between
        if places.filter({ key in order.contains(key) }).map(\.slots.count) != strip.workspace.columns.map(\.windows.count)
            || places.keys.filter({ order.contains($0) }) != order {
            return "places \(places.keys) do not fit the strip \(order)"
        }
        if Set(places.keys).count != places.keys.count || places.keys.count == order.count { return "places \(places.keys)" }
    }
    for column in strip.workspace.columns {
        if let heights = column.windowHeights, column.windows.count < 2 || !Set(heights.keys).isSubset(of: column.windows) {
            return "\(column.windows) has heights for \(heights.keys)"
        }
    }
    if order.count != windows.count || Set(order) != windows { return "windows \(order), not \(windows.sorted())" }
    let placements = strip.placements(on: screen)
    if placements.map(\.window) != order { return "placed \(placements.map(\.window)), not \(order)" }
    guard !order.isEmpty else {
        return strip.focusedWindow == nil && strip.offset == 0 ? nil : "an empty strip with a focus or an offset"
    }

    let limits = limits.mapValues { CGSize(width: min($0.width, screen.area.width), height: min($0.height, screen.area.height)) }
    guard let index = strip.focusedColumn, columns.indices.contains(index), let focused = strip.focusedWindow,
          columns[index].focusedWindow == focused, columns.allSatisfy({ $0.windows.contains($0.focusedWindow) })
    else { return "no focus" }
    if let column = columns.first(where: { !(ColumnStrip.minimumWidth ... 1 ~= $0.width) }) { return "width \(column.width)" }

    let tolerance = 0.01
    let visible = screen.visible.insetBy(dx: -tolerance, dy: -tolerance)
    for (placement, column) in zip(placements, columns.flatMap { column in column.windows.map { _ in column } }) {
        let frame = placement.frame, window = placement.window
        guard frame.width > 0, frame.height > 0, frame.minX.isFinite, frame.minY.isFinite else { return "\(window) at \(frame)" }
        if let limit = limits[window],
           frame.width < limit.width - tolerance || frame.height < limit.height - tolerance { return "\(window) at \(frame) is under \(limit)" }
        if placement.isParked {
            if frame.size != placement.stripFrame.size { return "\(window) changed size to park" }
            let shown = frame.intersection(screen.frame)
            // Between two displays there is no corner. The engine has its own place for such a window
            let isBetween = screen.sharesLeftEdge && screen.sharesRightEdge && shown.height <= 32 + tolerance
            if !shown.isNull, shown.width > 1 + tolerance, !isBetween { return "\(window) is parked but shows \(shown)" }
            if column.windows.contains(focused) { return "the focused column is parked" }
        } else {
            if frame != placement.stripFrame { return "\(window) is not at its place in the strip" }
            if column.windows.contains(focused), !visible.contains(frame) { return "focused \(window) out of view at \(frame)" }
        }
        // Neither resting nor parked does a window reach another display, unless macOS cuts it off there. Then it has to
        // belong to this one, with something to spare.
        let isOurs = screen.clipsWindows && !placement.isParked && frame.intersection(screen.frame).width >= 0.51 * frame.width - tolerance
        if !isOurs, let other = screen.others.first(where: { $0.insetBy(dx: tolerance, dy: tolerance).intersects(frame) }) {
            return "\(window) at \(frame) reaches the display at \(other)"
        }
    }
    for (index, one) in placements.enumerated() {
        let inner = one.stripFrame.insetBy(dx: tolerance, dy: tolerance)
        if let other = placements[(index + 1)...].first(where: { $0.stripFrame.intersects(inner) }) { return "\(one) lies on \(other)" }
    }
    if strip.fillsScreen != (columns.count == 1 && !strip.ownWidthAlone) { return "fills the screen with others" }
    if strip.fillsScreen, let one = placements.first(where: { abs($0.frame.width - screen.area.width) > tolerance }) {
        return "\(one.window) alone does not fill the screen: \(one.frame)"
    }
    if columns.count == 1, abs(placements[0].frame.midX - screen.area.midX) > tolerance { return "a single column off the middle" }

    if let problem = emptyProblem(strip, placements, on: screen) { return problem }

    var settled = strip
    settled.settle()
    return settled == strip ? nil : "not settled: \(strip.offset), then \(settled.offset)"
}

private func describe(_ strip: ColumnStrip) -> String {
    strip.arrangement.map { column in
        let slots = column.slots.map { slot in "\(slot.key)" + (slot.key == column.focused ? "*" : "") + (slot.height.map { " \($0)" } ?? "") }
        return "[\(slots.joined(separator: ", "))] \(column.width)" + (column.ownWidthAlone ? " own" : "")
    }.joined(separator: " ")
}

/// Saves a strip, reads it in a new run where only some of its windows are there yet, and lets the others come one by
/// one, before or after a pass has seen them. In the end everything is as it was.
func restartProblem(_ strip: ColumnStrip, using random: inout SeededGenerator) -> String? {
    var saved = strip
    saved.renumber { $0 + 500 }
    guard let data = try? JSONEncoder().encode(saved), var next = try? JSONDecoder().decode(ColumnStrip.self, from: data) else { return "unreadable" }
    let away = Set(strip.away.map { $0 + 100 })
    var there = Set((strip.order + strip.away).filter { _ in Bool.random(using: &random) })
    for window in there { next.replace(window + 500, by: window + 100) }
    var missing = Set(strip.order + strip.away).subtracting(there)
    func pass(_ more: Set<UInt64> = []) {
        let windows = Set(there.map { $0 + 100 }).union(more)
        next.sync(windows: windows.subtracting(away).sorted(), away: away.intersection(windows).union(missing.map { $0 + 500 }), focused: strip.focusedWindow.map { $0 + 100 }, portrait: strip.portrait)
    }
    pass()
    // Whether a window had focus meanwhile that does not have it in the end. Its stack then prefers that one.
    var seenBesideItsStack = false
    var lookedElsewhere = !there.contains(strip.focusedWindow ?? 0)
    if !Set(next.away).isSuperset(of: missing.map { $0 + 500 }) { return "waits for \(next.away), not \(missing.map { $0 + 500 })" }
    let late = missing.sorted().shuffled(using: &random)
    for window in late {
        let isSeen = Bool.random(using: &random)
        if isSeen { pass([window + 100]) }
        // It was a second column for a moment, which ends the width its stack had alone.
        if isSeen, strip.workspace.columns.contains(where: { $0.windows.count > 1 && $0.windows.contains { $0.rawValue == window } }) { seenBesideItsStack = true }
        if !next.replace(window + 500, by: window + 100) { return "\(window) had no place" }
        missing.remove(window)
        there.insert(window)
        pass()
        if Bool.random(using: &random) { next.focus(.left); lookedElsewhere = true }
    }
    pass()
    next.renumber { $0 - 100 }
    func places(_ strip: ColumnStrip) -> [PlaceColumn] {
        strip.arrangement.map { lookedElsewhere ? PlaceColumn(slots: $0.slots, width: $0.width, widthBefore: $0.widthBefore, ownWidthAlone: $0.ownWidthAlone) : $0 }.map {
            var place = $0
            if seenBesideItsStack { place.ownWidthAlone = false }
            return place
        }
    }
    if places(next) != places(strip) { return "\(describe(next)), not \(describe(strip)); \(late) came late" }
    return next.focusedWindow == strip.focusedWindow ? nil : "another focus"
}

struct SeededGenerator: RandomNumberGenerator { // SplitMix64
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let landscape = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let portrait = CGRect(x: 0, y: 0, width: 1080, height: 1920)

/// The second display, for a first one at the origin.
private let arrangements: [(name: String, others: @Sendable (CGRect) -> [CGRect])] = [
    ("alone", { _ in [] }),
    ("left", { [CGRect(x: -1920, y: 0, width: 1920, height: $0.height)] }),
    ("right", { [CGRect(x: $0.maxX, y: 0, width: 1920, height: $0.height)] }),
    ("between two", { [CGRect(x: -1920, y: 0, width: 1920, height: $0.height), CGRect(x: $0.maxX, y: 0, width: 1512, height: $0.height)] }),
    ("left, part of the edge", { _ in [CGRect(x: -1080, y: -1200, width: 1080, height: 1920)] }),
    ("right, part of the edge", { [CGRect(x: $0.maxX, y: $0.maxY - 300, width: 1080, height: 1920)] }),
    ("above", { _ in [CGRect(x: -300, y: -1440, width: 3440, height: 1440)] }),
    ("below", { [CGRect(x: -300, y: $0.maxY, width: 3440, height: 1440)] }),
    ("corner, top left", { _ in [CGRect(x: -1920, y: -1080, width: 1920, height: 1080)] }),
    ("corner, bottom right", { [CGRect(x: $0.maxX, y: $0.maxY, width: 1920, height: 1080)] }),
]

private let seed: UInt64 = {
    let seed = ProcessInfo.processInfo.environment["STRIP_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 0 ... 999_999_999)
    print("StripTests: STRIP_SEED=\(seed)")
    return seed
}()

/// Compares a strip with what it should be and fills in what the model leaves open: which window of a stack is
/// remembered, and the focus after several windows went at once.
private func difference(_ strip: ColumnStrip, _ model: inout StripModel) -> String? {
    let stored = strip.workspace.columns, columns = model.columns
    let windows = stored.map { $0.windows.map(\.rawValue) }
    if windows != columns.map(\.windows) { return "\(describe(strip)), not \(columns.map(\.windows))" }
    if let window = model.focused, strip.focusedWindow != window { return "focus on \(strip.focusedWindow as Any), not \(window)" }
    if model.focused == nil { model.focus(strip.focusedWindow) }
    let here = Set(strip.order)
    for (column, expected) in zip(strip.arrangement.filter { $0.slots.contains { here.contains($0.key) } }, columns) {
        let width: Double? = if case .fraction(let share) = column.width { share } else { nil }
        let before: Double?? = column.widthBefore.map { if case .fraction(let share) = $0 { share } else { nil } }
        func same(_ a: Double?, _ b: Double?) -> Bool { a == b || abs((a ?? -9) - (b ?? -9)) < 1e-9 }
        if !same(width, expected.width) || (before == nil) != (expected.before == nil) || !same(before ?? nil, expected.before ?? nil)
            || column.ownWidthAlone != expected.ownAlone { return "\(describe(strip)), not \(columns)" }
    }
    for (column, expected) in zip(stored, columns) {
        let remembered = column.windows[column.focusedWindow].rawValue
        if let window = expected.focused, model.here.contains(window) {
            if remembered != window { return "\(column.windows) prefers \(remembered), not \(window)" }
        } else {
            model.all[model.index(of: remembered, in: model.all)!].focused = remembered
        }
    }
    if strip.columns.map(\.windows) != model.shown.map(\.windows) { return "shows \(strip.stacks), not \(model.shown.map(\.windows))" }

    // Every frame, left to right, from the test's own sums
    let unit = model.screen.area.width + model.screen.columnGap, gap = model.screen.columnGap
    var left = model.screen.area.minX - strip.offset * unit
    let placements = strip.placements(on: model.screen)
    for (column, width) in zip(model.shown, model.widths) {
        let frames = placements.filter { column.windows.contains($0.window) }.map(\.stripFrame)
        if let frame = frames.first(where: { abs($0.minX - left) > 0.01 || abs($0.width - (width * unit - gap)) > 0.01 }) {
            return "\(column.windows) at \(frame), not at \(left) and \(width * unit - gap) wide"
        }
        let height = frames.map(\.height).reduce(0, +) + model.screen.stackGap * CGFloat(frames.count - 1)
        if abs(height - model.screen.area.height) > 0.01 { return "\(column.windows) are \(height) high" }
        left += width * unit
    }
    return nil
}

/// The slots of a column from top to bottom, gaps included.
private func slots(_ windows: [UInt64], _ strip: ColumnStrip, on screen: StripScreen) -> [Double] {
    let frames = strip.placements(on: screen).filter { windows.contains($0.window) }
    return frames.indices.map { row in
        frames[row].frame.height + ((row > 0 ? 0.5 : 0) + (row < frames.count - 1 ? 0.5 : 0)) * screen.stackGap
    }
}

private func close(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 } }

private let displays = [landscape, portrait, CGRect(x: 0, y: 0, width: 1280, height: 600), CGRect(x: 0, y: 0, width: 3440, height: 1440)]

/// 3,000 sequences of 16 random commands, in four batches that run side by side. After each command the strip is what
/// StripModel makes of the commands, and every rule holds. In between the display changes, windows leave and come back,
/// and smallest sizes change.
/// STRIP_SEED=<number> repeats a run; sequence n of a run uses the seed plus n.
@Test(arguments: 0 ..< 4)
func randomCommandSequencesKeepEveryRule(batch: Int) throws {
    var most = 0, parked = 0, hanging = 0, cut = 0, fuller = 0, split = 0, open = 0, returned = 0
    for sequence in batch * 750 ..< (batch + 1) * 750 {
        var random = SeededGenerator(state: seed &+ UInt64(sequence))
        let arrangement = arrangements[sequence % arrangements.count]
        let clips = sequence / arrangements.count % 4 != 3
        func display(_ frame: CGRect) -> StripScreen { StripTests.screen(frame, others: arrangement.others(frame), clips: clips) }
        var screen = display(displays[(sequence / arrangements.count) % 3])
        var strip = ColumnStrip()
        // In half of the sequences some windows have a smallest size.
        var limits: [UInt64: CGSize] = [:]
        func limit() -> CGSize {
            CGSize(width: Double.random(in: 0 ... 1700, using: &random), height: Double.random(in: 0 ... (Bool.random(using: &random) ? 1100 : 500), using: &random))
        }
        if sequence % 2 == 1 {
            for window in UInt64(0) ..< 12 where Int.random(in: 0 ..< 3, using: &random) == 0 { limits[window] = limit() }
        }
        strip.fit(on: screen, minimumSizes: limits)
        var model = StripModel(screen: screen)
        // Most start with some windows and stacks, or the commands would seldom meet any
        for window in (UInt64(0) ..< 12).shuffled(using: &random).prefix(Int.random(in: 0 ... 7, using: &random)) {
            strip.add(window, portrait: strip.portrait)
            if Bool.random(using: &random) { strip.join(.left) }
        }
        strip.fit(on: screen, minimumSizes: limits)
        model.here = Set(strip.order)
        model.limits = limits.filter { model.here.contains($0.key) }
        model.adopt(strip)
        /// The strip when the first of the windows left that are away now, as long as nothing else happened.
        var whole: ColumnStrip?
        var log = ["\(strip.stacks) focused \(strip.focusedWindow as Any)"]
        func fail(_ problem: String) {
            Issue.record("seed \(seed), sequence \(sequence), display \(arrangement.name): \(problem)\nafter \(log.joined(separator: ", "))")
        }
        for _ in 0 ..< 16 {
            let before = strip, old = model
            let isPortrait = screen.frame.height > screen.frame.width
            let direction = StripDirection.allCases.randomElement(using: &random)!
            let any = (0 ..< 12).randomElement(using: &random)! as UInt64
            var heightsStay = false, disturbs = true
            /// Where the view would be without the rules, nil if that is open. As a default the focused column stays put,
            /// or the view does when another one gets the focus.
            var start: Double?? = .none
            /// The columns after an edit of what shows while a stack is too tall for the screen.
            var expectShown: StripModel?

            func edit(of window: UInt64?, _ change: (inout StripModel) -> Void) {
                guard model.isSplit else { change(&model); return }
                var flat = model
                flat.all = model.shown
                change(&flat)
                expectShown = flat
                // Stacks nobody touched are kept, though they show as several columns
                for stack in model.columns where stack.windows.contains(where: { $0 == window }) == false {
                    let pieces = model.shown.map(\.windows).filter { stack.windows.contains($0[0]) }
                    guard pieces.count > 1, let first = flat.columns.firstIndex(where: { $0.windows == pieces[0] }) else { continue }
                    let now = flat.columns[first...].prefix(pieces.count)
                    if now.map(\.windows) == pieces, now.allSatisfy({ $0.width == stack.width && $0.before == stack.before }) { intact.append(stack.windows) }
                }
            }
            var intact: [[UInt64]] = []
            func look(at columns: [StripModel.Column]?, _ index: Int?) {
                heightsStay = true; disturbs = false
                guard let index, let columns, columns.indices.contains(index) else { return }
                let now = strip.focusedWindow
                if let window = columns[index].focused, model.here.contains(window) { model.focus(window) }
                else if columns[index].windows.contains(where: { $0 == now }) { model.focus(now) }
            }
            let shownIndex = model.index(of: model.focused, in: model.shown)

            // Windows that left come back soon, or something else would happen first
            switch !model.away.isEmpty && Int.random(in: 0 ..< 3, using: &random) == 0 ? 24 : Int.random(in: 0 ..< 38, using: &random) {
                case 0 ... 3, 23:
                    let focus = Bool.random(using: &random), width = Bool.random(using: &random) ? nil : Double.random(in: 0.2 ... 1, using: &random)
                    log.append("add \(any) focus \(focus) width \(width as Any)")
                    strip.add(any, width: width, portrait: isPortrait, focus: focus)
                    heightsStay = true
                    if model.here.contains(any) { break }
                    if model.away.contains(any) { model.close([any]) }
                    let isFirst = model.here.isEmpty
                    let isCertain = model.open(any, width: width)
                    if focus || isFirst { model.focus(any) }
                    if !isCertain {
                        open += 1
                        model.adopt(strip)
                    }
                case 4:
                    let next = Bool.random(using: &random) ? model.here.sorted().randomElement(using: &random) : nil
                    log.append("remove \(any) for \(next as Any)")
                    strip.remove(any, focusing: next)
                    model.close([any])
                    model.focus(next)
                    if next != nil { start = .some(nil) }
                case 5, 34:
                    var next = (UInt64(0) ..< 12).filter { _ in Bool.random(using: &random) }
                    if Bool.random(using: &random) { // One closes, another opens
                        next = model.here.sorted().filter { $0 != any }
                        if let new = (UInt64(0) ..< 12).first(where: { !model.here.contains($0) }) { next.append(new) }
                    }
                    next.shuffle(using: &random)
                    let floating = Set((UInt64(0) ..< 12).filter { !next.contains($0) && model.here.contains($0) != (Int.random(in: 0 ..< 3, using: &random) > 0) })
                    let focus = Bool.random(using: &random) ? any : next.randomElement(using: &random)
                    log.append("sync \(next) away \(floating.sorted()) focused \(focus as Any)")
                    strip.sync(windows: next, away: floating, focused: focus, portrait: isPortrait)
                    if !model.sync(next, away: floating, focused: focus) {
                        open += 1
                        model.adopt(strip)
                    }
                    start = .some(nil)
                case 21, 22: // Windows float, are minimised or go to native fullscreen
                    let leaving = Set(model.here.sorted().filter { _ in Int.random(in: 0 ..< 4, using: &random) == 0 })
                    log.append("\(leaving.sorted()) leave")
                    if model.away.isEmpty { whole = strip }
                    disturbs = false
                    strip.sync(windows: model.here.subtracting(leaving).sorted(), away: model.away.union(leaving), focused: nil, portrait: isPortrait)
                    _ = model.sync(model.here.subtracting(leaving).sorted(), away: model.away.union(leaving), focused: nil)
                    if !leaving.isDisjoint(with: old.here), model.focused != old.focused { start = .some(nil) }
                case 24, 25, 35: // Some of them come back
                    let back = Bool.random(using: &random) ? model.away : Set(model.away.sorted().filter { _ in Bool.random(using: &random) })
                    let focus = Bool.random(using: &random) ? back.min() : nil
                    log.append("\(back.sorted()) come back, focused \(focus as Any)")
                    let now = model.here.union(back)
                    strip.sync(windows: now.sorted().shuffled(using: &random), away: model.away.subtracting(back), focused: focus, portrait: isPortrait)
                    if model.sync(now.sorted(), away: model.away.subtracting(back), focused: focus) {
                        disturbs = false
                    } else {
                        // Where they are is open, but the others stand as before
                        open += 1
                        let others = strip.workspace.columns.map { $0.windows.map(\.rawValue).filter(old.here.contains) }.filter { !$0.isEmpty }
                        if others != old.columns.map(\.windows) { fail("made the others \(others), not \(old.columns.map(\.windows))"); return }
                        model.adopt(strip)
                    }
                    if focus != nil || old.here.isEmpty { start = .some(nil) }
                case 26:
                    let other = UInt64.random(in: 0 ..< 12, using: &random)
                    log.append("swap \(any) \(other)")
                    strip.swap(any, other)
                    model.swap(any, other)
                    start = before.offset
                case 27: log.append("balance"); strip.balance(portrait: isPortrait); model.balance()
                case 28, 29:
                    let share = Double.random(in: -0.4 ... 0.4, using: &random)
                    log.append("edge \(direction) of \(any) by \(share)")
                    strip.moveEdge(direction, of: any, by: share)
                    let held = strip.offset
                    strip.fit(on: screen, minimumSizes: limits) // The mouse lets go
                    if direction.isHorizontal {
                        heightsStay = true
                        edit(of: any) { $0.resize(any) { min(max($0 + share, $1, ColumnStrip.minimumWidth), 1) } }
                        let grown = zip((expectShown ?? model).widths, old.widths).map { $0 - $1 }.reduce(0, +)
                        if !screen.sharesLeftEdge, !screen.sharesRightEdge { start = before.offset + (direction == .left ? grown : 0) } else { start = held }
                    } else if let column = old.shown.first(where: { $0.windows.contains(any) }), let row = column.windows.firstIndex(of: any) {
                        let neighbour = direction == .up ? row - 1 : row + 1
                        var expected = slots(column.windows, before, on: old.screen)
                        if column.windows.indices.contains(neighbour) {
                            let both = expected[row] + expected[neighbour]
                            // One that is lower than 5 % already has nothing to give, but it doesn't grow by itself either
                            let least = zip(old.lowest(column.windows), expected).map { min(max($0, 0.05 * screen.area.height), $1) }
                            expected[row] = min(max(expected[row] + share * screen.area.height, least[row]), both - least[neighbour])
                            expected[neighbour] = both - expected[row]
                        }
                        let now = slots(column.windows, strip, on: old.screen)
                        if now.count != expected.count || zip(now, expected).contains(where: { abs($0 - $1) > 0.01 }) { fail("the slots are \(now), not \(expected)"); return }
                        if strip != before { edit(of: any) { _ in } }
                    }
                case 30:
                    log.append("on \(any): move \(direction)")
                    strip.act(on: any) { $0.move(direction) }
                    guard model.here.contains(any) else { break }
                    let focused = model.focused
                    if focused == any { start = before.offset }
                    edit(of: any) { model in
                        model.focus(any)
                        if !model.move(direction) { model.all = old.isSplit ? old.shown : old.all }
                        else { for index in model.all.indices { model.all[index].focused = nil } }
                        model.focused = nil
                        model.focus(focused)
                    }
                case 31: // A tab, new or one of the others, takes over a place
                    let tab = UInt64.random(in: 0 ..< 12, using: &random)
                    log.append("tab \(tab) for \(any)")
                    strip.replace(any, by: tab)
                    guard tab != any, model.here.contains(any) || model.away.contains(any) else { break }
                    let tabWasHere = model.here.contains(tab), size = model.limits[tab], focused = model.focused, isOpen = !model.unplaced.isDisjoint(with: [any])
                    model.close([tab])
                    model.rename(any, to: tab)
                    if tabWasHere, model.away.contains(tab), !model.comeBack([tab]) {
                        model.all.append(.init(windows: [tab])); model.tidy()
                    }
                    model.limits[tab] = model.here.contains(tab) ? size : nil
                    model.focused = nil
                    model.focus(focused == any ? tab : focused)
                    if isOpen, tabWasHere { open += 1; model.adopt(strip) }
                    start = .some(nil)
                case 36: // The selected tab closes, and the next one takes over a pass or two later
                    guard let tab = (UInt64(0) ..< 12).first(where: { !model.here.contains($0) && !model.away.contains($0) }), model.here.contains(any) else { break }
                    let isSeen = Bool.random(using: &random)
                    log.append("tab \(tab) for closed \(any), seen before \(isSeen)")
                    var rest = model.here.subtracting([any]).sorted()
                    strip.sync(windows: rest, away: model.away, focused: nil, portrait: isPortrait)
                    if isSeen { strip.sync(windows: rest + [tab], away: model.away, focused: tab, portrait: isPortrait) }
                    strip.replace(any, by: tab, before: before)
                    rest.append(tab)
                    strip.sync(windows: rest, away: model.away, focused: tab, portrait: isPortrait)
                    model.rename(any, to: tab)
                    model.unplaced = model.away
                    for index in model.all.indices { model.all[index].focused = nil }
                    model.focus(tab)
                    // Unless the others of its stack kept it there, it is not centred any more
                    // On an upright display it opened right below the mate the closed one has left alone, so it never stood elsewhere
                    let mates = old.all.first { $0.windows.contains(any) }?.windows.filter { $0 != any } ?? []
                    let isBack = isPortrait && mates.count == 1 && old.here.contains(mates[0]) && old.shown.contains { $0.windows.contains(mates[0]) && $0.windows.contains(any) }
                        && old.fits([mates[0], tab])
                    if isSeen, isBack, case .centered = old.view, old.index(of: old.focused, in: old.shown) == old.index(of: any, in: old.shown) { model.view = .centered(tab) }
                    else if model.view != .free, isSeen || model.view == .centered(tab) && old.shown.contains(where: { $0.windows == [any] }) { model.view = .held }
                    start = .some(nil)
                case 6:
                    log.append("focus \(any)"); strip.focus(any); model.focus(any); heightsStay = true; disturbs = false
                case 7, 8:
                    log.append("focus \(direction)"); strip.focus(direction)
                    guard let shownIndex else { break }
                    if direction.isHorizontal {
                        look(at: model.shown, direction == .left ? shownIndex - 1 : shownIndex + 1)
                    } else {
                        let stack = model.shown[shownIndex].windows, row = stack.firstIndex(of: model.focused!)! + (direction == .up ? -1 : 1)
                        model.focus(stack.indices.contains(row) ? stack[row] : nil)
                        heightsStay = true; disturbs = false
                    }
                case 9: log.append("first"); strip.focusFirstColumn(); look(at: model.shown, 0)
                case 10: log.append("last"); strip.focusLastColumn(); look(at: model.shown, model.shown.count - 1)
                case 11, 32:
                    log.append("move \(direction)"); strip.move(direction)
                    edit(of: model.focused) { $0.move(direction) }
                    start = before.offset
                case 12:
                    log.append("move column \(direction)"); strip.moveColumn(direction); heightsStay = true
                    edit(of: model.focused) { $0.moveColumn(direction) }
                    start = before.offset
                case 13, 14, 33:
                    log.append("join \(direction)"); strip.join(direction)
                    edit(of: model.focused) { $0.join(direction) }
                    start = before.offset
                case 15:
                    log.append("take out \(direction)"); strip.takeOut(direction)
                    edit(of: model.focused) { $0.takeOut(direction) }
                    start = before.offset
                case 16:
                    log.append("next width"); strip.useNextWidth(); heightsStay = true
                    edit(of: model.focused) { edited in
                        let model = edited
                        guard let window = model.focused else { return }
                        edited.resize(window) { shown, narrowest in
                            let widths = [1.0 / 3, 0.5, 2.0 / 3, 1].map { max($0, narrowest) }
                            // Defi overlooks a difference of a thousandth, but not from one of these widths
                            let own = model.columns[model.index(of: window, in: model.columns)!].width ?? model.newWidth
                            let step = [1.0 / 3, 0.5, 2.0 / 3, 1].contains { abs($0 - own) < 1e-9 } ? 1e-9 : 1e-3
                            return widths.first { $0 > shown + step } ?? widths[0]
                        }
                    }
                    // What it keeps below a smallest size is open
                    if !old.isSplit, let index = model.index(of: model.focused, in: model.columns), let limit = Optional(model.narrowest(model.columns[index])),
                       limit > 0, case .fraction(let width) = strip.workspace.columns[index].width, max(width, limit) == model.columns[index].width {
                        model.all[model.index(of: model.focused, in: model.all)!].width = width
                    }
                case 17:
                    let share = Double.random(in: -0.4 ... 0.4, using: &random)
                    log.append("resize \(share)")
                    strip.resize(by: share)
                    strip.resizeHeight(by: share)
                    edit(of: model.focused) { model in
                        if let window = model.focused { model.resize(window) { min(max($0 + share, $1, ColumnStrip.minimumWidth), 1) } }
                    }
                case 18, 37:
                    log.append("full width"); strip.toggleFullWidth(portrait: isPortrait); heightsStay = true
                    edit(of: model.focused) { $0.toggleFullWidth() }
                case 19:
                    log.append("center"); strip.center(); heightsStay = true; disturbs = false
                    if let window = model.focused { model.view = .centered(window) }
                default: log.append("flatten"); strip.flatten(); model.flatten()
            }
            if disturbs { whole = nil }

            /// Compares strip and model after one step.
            func check(from last: ColumnStrip, _ lastModel: StripModel, start: Double??) -> Bool {
                if let flat = expectShown { // Commands work on what shows
                    expectShown = nil
                    open += 1
                    if strip.stacks != flat.columns.map(\.windows) { fail("shows \(strip.stacks), not \(flat.columns.map(\.windows))"); return false }
                    if let stack = intact.first(where: { stack in !strip.workspace.columns.contains { $0.windows.map(\.rawValue) == stack } }) {
                        fail("the stack \(stack) is gone for good"); return false
                    }
                    model.adopt(strip)
                    let widths = model.widths
                    if !close(widths, flat.widths) { fail("the widths are \(widths), not \(flat.widths)"); return false }
                }
                if let difference = difference(strip, &model) { fail(difference); return false }
                let from: Double = switch start {
                    case .some(.some(let offset)): offset
                    case .some(.none): strip.offset
                    case .none: last.offset + (model.focused == lastModel.focused ? model.edges.left - lastModel.edges.left : 0)
                }
                let expected = model.settleView(from: from, columnsBefore: lastModel.shown.count,
                                                mayHold: start != .some(nil) || strip.workspace.scrollFocus?.heldOffset != nil)
                if abs(expected - strip.offset) > 1e-6 { fail("the view starts at \(strip.offset), not \(expected), from \(from), \(describe(strip))"); return false }
                return true
            }
            if !check(from: before, old, start: start) { return }
            if heightsStay {
                for column in old.shown where column.windows.count > 1 && model.shown.contains(where: { $0.windows == column.windows }) {
                    if !close(slots(column.windows, before, on: screen), slots(column.windows, strip, on: screen)) { fail("\(column.windows) changed heights"); return }
                }
            }

            // The end of the pass. Now and then the display or a smallest size is another one.
            let told = strip, toldModel = model
            switch Int.random(in: 0 ..< 12, using: &random) {
                case 0:
                    screen = display(displays.randomElement(using: &random)!)
                    log.append("display \(screen.frame.size)")
                    whole = nil
                case 1 where !limits.isEmpty:
                    limits[any] = Bool.random(using: &random) ? limit() : nil
                    log.append("\(any) gets no smaller than \(limits[any] as Any)")
                    whole = nil
                default: break
            }
            strip.fit(on: screen, minimumSizes: limits)
            model.screen = screen
            model.limits = limits.filter { model.here.contains($0.key) }
            if !check(from: told, toldModel, start: .none) { return }
            if let problem = problem(strip, windows: model.here, away: model.away, limits: limits, on: screen) { fail(problem); return }
            most = max(most, model.here.count)
            if model.isSplit { split += 1 }
            if model.away.isEmpty, let last = whole { // All that left are back
                if !old.away.isEmpty { returned += 1 }
                let one = last.placements(on: screen), two = strip.placements(on: screen)
                if one.map(\.window) != two.map(\.window) || !zip(one, two).allSatisfy({ close([$0.frame.width, $0.frame.height], [$1.frame.width, $1.frame.height]) }) {
                    fail("came back as \(describe(strip)), not \(describe(last)); \(two.map(\.frame)), not \(one.map(\.frame))"); return
                }
            }
        }
        // A display the strip was not told about gets the same frames as one it was fitted to, and leaves no trace.
        for frame in displays {
            let other = display(frame)
            var fitted = strip
            fitted.fit(on: other, minimumSizes: limits)
            if fitted.placements(on: other) != strip.placements(on: other) { fail("other frames on \(frame) than after fit"); return }
            if let problem = problem(fitted, windows: model.here, away: model.away, limits: limits, on: other) { fail("on \(frame): \(problem)"); return }
            fitted.fit(on: screen, minimumSizes: limits)
            if fitted.arrangement != strip.arrangement || fitted.columns != strip.columns { fail("a stay on \(frame) changed it to \(describe(fitted))"); return }
        }
        let placements = strip.placements(on: screen)
        if strip.placements(on: screen) != placements { fail("placements differ for the same input"); return }
        parked += placements.count { $0.isParked }
        hanging += placements.count { !$0.isParked && !screen.frame.contains($0.frame) }
        fuller += model.fuller
        cut += placements.count { place in !place.isParked && screen.others.contains { $0.insetBy(dx: 1, dy: 1).intersects(place.frame) } }
        let isPortrait = screen.frame.height > screen.frame.width
        var saved = strip
        saved.limits = nil // Not saved; the view may then settle differently until the next pass
        saved.settle()
        let reread = try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(saved))
        if reread != saved { fail("not the same after saving: \(describe(reread)), not \(describe(saved)), \(reread.offset) \(saved.offset)"); return }
        if ColumnStrip(order: strip.order, portrait: isPortrait, resuming: strip) != strip {
            let again = ColumnStrip(order: strip.order, portrait: isPortrait, resuming: strip)
            fail("not the same after off and on: \(describe(again)) at \(again.offset), not \(describe(strip)) at \(strip.offset)"); return
        }
        if let problem = restartProblem(saved, using: &random) { fail("after a restart: \(problem)"); return }
    }
    // The sequences did reach the interesting cases.
    print("StripTests: \(parked) parked, \(hanging) hanging, \(cut) cut, \(fuller) fuller, \(split) split, \(open) open, \(returned) returned")
    #expect(most >= 10 && parked > 1000 && hanging > 100 && cut > 5 && fuller > 50 && split > 100 && returned > 50, "\(most) \(parked) \(hanging) \(cut) \(fuller) \(split) \(returned)")
}

/// 60 windows on one strip: every rule holds, and what it costs. The times are printed, not judged.
@Test func sixtyWindowsOnOneStrip() {
    let screen = screen(landscape, others: [CGRect(x: landscape.maxX, y: 0, width: 1920, height: 1080)])
    let windows = Array(UInt64(1) ... 60)
    let limits = Dictionary(uniqueKeysWithValues: windows.filter { $0 % 5 == 0 }.map { ($0, CGSize(width: 820, height: 200)) })
    var start = ColumnStrip(order: windows, focused: 30, portrait: false)
    for window in stride(from: UInt64(3), through: 60, by: 3) { start.focus(window); start.join(.left) } // 40 columns
    start.focus(30)
    start.fit(on: screen, minimumSizes: limits)
    #expect(start.columns.count == 40)

    func measure(_ name: String, _ work: () -> Void) {
        let clock = ContinuousClock()
        var times = (0 ..< 50).map { _ in clock.measure(work) }
        times.sort()
        func micro(_ time: Duration) -> Int { Int(time / .microseconds(1)) }
        print("StripTests: 60 windows, \(name): median \(micro(times[25])) µs, slowest \(micro(times[49])) µs")
    }
    func command(_ name: String, _ edit: (inout ColumnStrip) -> Void) {
        var after = start
        edit(&after)
        #expect(problem(after, windows: Set(after.order), limits: limits, on: screen) == nil)
        measure(name) { var strip = start; edit(&strip) }
    }
    command("focus") { $0.focus(.right) }
    command("focus last column") { $0.focusLastColumn() }
    command("move") { $0.move(.left) }
    command("join") { $0.join(.right) }
    command("next width") { $0.useNextWidth() }
    command("add") { $0.add(99, portrait: false) }
    command("remove") { $0.remove(1) }
    command("flatten") { $0.flatten() }
    command("sync, nothing new") { $0.sync(windows: windows, focused: 30, portrait: false) }
    command("sync, all new") { $0.sync(windows: windows.map { $0 + 100 }, focused: 130, portrait: false) }
    command("fit, nothing new") { $0.fit(on: screen, minimumSizes: limits) }
    measure("placements") { _ = start.placements(on: screen) }

    // The same after a restart, with 20 of the windows not back yet
    var waiting = start
    let missing = Set(windows.filter { $0 % 3 == 1 })
    waiting.sync(windows: windows.filter { !missing.contains($0) }, away: missing, focused: 30, portrait: false)
    #expect(problem(waiting, windows: Set(waiting.order), away: missing, on: screen) == nil)
    let there = waiting.order
    measure("focus, 20 away") { var strip = waiting; strip.focus(.right) }
    measure("sync, 20 away") { var strip = waiting; strip.sync(windows: there, away: missing, focused: 30, portrait: false) }
    measure("one arrives") { var strip = waiting; strip.sync(windows: there + [1], away: missing.subtracting([1]), focused: 30, portrait: false) }
    let file = try! JSONEncoder().encode(waiting)
    print("StripTests: 60 windows, file: \(file.count) bytes")
    measure("save") { _ = try! JSONEncoder().encode(waiting) }
    measure("read") { _ = try! JSONDecoder().decode(ColumnStrip.self, from: file) }
}
