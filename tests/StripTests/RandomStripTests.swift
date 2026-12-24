import CoreGraphics
import Foundation
import Testing
@testable import Strip

/// What is wrong with a strip on a screen, nil if every rule holds.
func problem(_ strip: ColumnStrip, windows: Set<UInt64>, away: Set<UInt64> = [], on screen: StripScreen) -> String? {
    let order = strip.order, columns = strip.columns
    if Set(strip.away) != away || strip.away.count != away.count { return "\(strip.away) are away, not \(away.sorted())" }
    if let places = strip.places {
        // The places are the strip with the others in between
        if places.filter({ key in order.contains { key == .window($0) } }).map(\.slots.count) != columns.map(\.windows.count)
            || places.keys.compactMap({ if case .window(let id) = $0, order.contains(id) { id } else { nil } }) != order {
            return "places \(places.keys) do not fit the strip \(order)"
        }
        if Set(places.keys).count != places.keys.count || places.keys.count == order.count { return "places \(places.keys)" }
    }
    if order.count != windows.count || Set(order) != windows { return "windows \(order), not \(windows.sorted())" }
    let placements = strip.placements(on: screen)
    if placements.map(\.window) != order { return "placed \(placements.map(\.window)), not \(order)" }
    guard !order.isEmpty else {
        return strip.focusedWindow == nil && strip.offset == 0 ? nil : "an empty strip with a focus or an offset"
    }

    let limits = (strip.limits?.minimumSizes ?? [:]).mapValues {
        CGSize(width: min($0.width, screen.area.width), height: min($0.height, screen.area.height))
    }
    guard let index = strip.focusedColumn, columns.indices.contains(index), let focused = strip.focusedWindow,
          columns[index].focusedWindow == focused, columns.allSatisfy({ $0.windows.contains($0.focusedWindow) })
    else { return "no focus" }
    if let column = columns.first(where: { !(ColumnStrip.minimumWidth ... 1 ~= $0.width) }) { return "width \(column.width)" }

    let tolerance = 0.01
    let visible = screen.visible.insetBy(dx: -tolerance, dy: -tolerance)
    for (placement, column) in zip(placements, columns.flatMap { column in column.windows.map { _ in column } }) {
        let frame = placement.frame, window = placement.window
        guard frame.width > 0, frame.height > 0, frame.minX.isFinite, frame.minY.isFinite else { return "\(window) at \(frame)" }
        if let limit = limits[.init(rawValue: window)],
           frame.width < limit.width - tolerance || frame.height < limit.height - tolerance { return "\(window) at \(frame) is under \(limit)" }
        if placement.isParked {
            if frame.size != placement.stripFrame.size { return "\(window) changed size to park" }
            let shown = frame.intersection(screen.frame)
            if !shown.isNull, shown.width > 1 + tolerance { return "\(window) is parked but shows \(shown)" }
            if column.windows.contains(focused) { return "the focused column is parked" }
        } else {
            if frame != placement.stripFrame { return "\(window) is not at its place in the strip" }
            if column.windows.contains(focused), !visible.contains(frame) { return "focused \(window) out of view at \(frame)" }
        }
        // Neither resting nor parked does a window reach another display.
        if let other = screen.others.first(where: { $0.insetBy(dx: tolerance, dy: tolerance).intersects(frame) }) {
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

    var settled = strip
    settled.settle()
    return settled == strip ? nil : "not settled: \(strip.offset), then \(settled.offset)"
}

private func widths(_ strip: ColumnStrip) -> [UInt64: Double] {
    Dictionary(uniqueKeysWithValues: strip.columns.flatMap { column in column.windows.map { ($0, column.width) } })
}

private func describe(_ strip: ColumnStrip) -> String {
    strip.arrangement.map { column in
        let slots = column.slots.map { slot in "\(slot.key)" + (slot.key == column.focused ? "*" : "") + (slot.height.map { " \($0)" } ?? "") }
        return "[\(slots.joined(separator: ", "))] \(column.width)"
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
    // Numbers of the new run may be those of the saved file
    next.renumber(awaitingOthers: true) { there.contains($0 - 500) ? $0 - 400 : nil }
    func pass(_ more: Set<UInt64> = []) {
        let windows = Set(there.map { $0 + 100 }).union(more)
        next.sync(windows: windows.subtracting(away).sorted(), away: away.intersection(windows), focused: strip.focusedWindow.map { $0 + 100 }, portrait: false)
    }
    pass()
    // Whether a window had focus meanwhile that does not have it in the end. Its stack then prefers that one.
    var lookedElsewhere = !there.contains(strip.focusedWindow ?? 0)
    let missing = Set(strip.order + strip.away).subtracting(there).shuffled(using: &random)
    if Set(next.awaited) != Set(missing.map { $0 + 500 }) { return "awaits \(next.awaited), not \(missing.map { $0 + 500 })" }
    for window in missing {
        if Bool.random(using: &random) { pass([window + 100]) }
        if !next.arrived(window + 500, as: window + 100) { return "\(window) was not awaited" }
        there.insert(window)
        pass()
        if Bool.random(using: &random) { next.focus(.left); lookedElsewhere = true }
    }
    pass()
    next.renumber { $0 - 100 }
    func places(_ strip: ColumnStrip) -> [PlaceColumn] {
        strip.arrangement.map { lookedElsewhere ? PlaceColumn(slots: $0.slots, width: $0.width, widthBefore: $0.widthBefore) : $0 }
    }
    if places(next) != places(strip) { return "\(describe(next)), not \(describe(strip)); \(missing) came late" }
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

/// Whether the column of a window is completely on the screen.
private func inView(_ window: UInt64?, of strip: ColumnStrip, on screen: StripScreen) -> Bool {
    guard let window, let width = strip.placements(on: screen).first(where: { $0.window == window })?.stripFrame else { return false }
    return width.minX >= screen.area.minX - 0.01 && width.maxX <= screen.area.maxX + 0.01
}

/// The second display, for a first one at the origin.
private let arrangements: [(name: String, others: @Sendable (CGRect) -> [CGRect])] = [
    ("alone", { _ in [] }),
    ("left", { [CGRect(x: -1920, y: 0, width: 1920, height: $0.height)] }),
    ("right", { [CGRect(x: $0.maxX, y: 0, width: 1920, height: $0.height)] }),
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

/// 10,000 sequences of 16 random commands, in four batches that run side by side. After each command every rule holds.
/// STRIP_SEED=<number> repeats a run; sequence n of a run uses the seed plus n.
@Test(arguments: 0 ..< 4)
func randomCommandSequencesKeepEveryRule(batch: Int) throws {
    var most = 0, parked = 0, hanging = 0
    for sequence in batch * 2500 ..< (batch + 1) * 2500 {
        var random = SeededGenerator(state: seed &+ UInt64(sequence))
        let isPortrait = (sequence / arrangements.count) % 3 == 2
        let frame = isPortrait ? portrait : landscape
        let arrangement = arrangements[sequence % arrangements.count]
        let screen = screen(frame, others: arrangement.others(frame))
        var strip = ColumnStrip()
        // In half of the sequences some windows have a smallest size, which the strip hears after each command.
        var limits: [UInt64: CGSize] = [:]
        if sequence % 2 == 1 {
            for window in UInt64(0) ..< 12 where Int.random(in: 0 ..< 3, using: &random) == 0 {
                limits[window] = CGSize(width: Double.random(in: 0 ... 1700, using: &random), height: Double.random(in: 0 ... 1100, using: &random))
            }
        }
        var windows: Set<UInt64> = [], away: Set<UInt64> = []
        var log: [String] = []
        func fail(_ problem: String) {
            Issue.record("seed \(seed), sequence \(sequence), display \(arrangement.name): \(problem)\nafter \(log.joined(separator: ", "))")
        }
        for _ in 0 ..< 16 {
            let before = strip
            let direction = StripDirection.allCases.randomElement(using: &random)!
            let any = (0 ..< 12).randomElement(using: &random)! as UInt64
            var onlyFocus = false
            var untouched: Set<UInt64> = [] // Windows whose column must keep its width
            switch Int.random(in: 0 ..< 32, using: &random) {
                case 0 ... 3, 23:
                    let focus = Bool.random(using: &random)
                    log.append("add \(any) focus \(focus)")
                    strip.add(any, portrait: isPortrait, focus: focus)
                    untouched = windows
                    if windows.insert(any).inserted { away.remove(any) }
                case 4:
                    log.append("remove \(any)")
                    strip.remove(any, focusing: Bool.random(using: &random) ? windows.sorted().randomElement(using: &random) : nil)
                    windows.remove(any)
                    away.remove(any)
                    untouched = windows
                case 5:
                    let next = (UInt64(0) ..< 12).filter { _ in Bool.random(using: &random) }.shuffled(using: &random)
                    let floating = Set((UInt64(0) ..< 12).filter { !next.contains($0) && Bool.random(using: &random) })
                    log.append("sync \(next) away \(floating.sorted()) focused \(any)")
                    strip.sync(windows: next, away: floating, focused: any, portrait: isPortrait)
                    untouched = windows.intersection(next)
                    away = away.union(windows).intersection(floating)
                    windows = Set(next)
                case 21, 22: // A window floats or goes to native fullscreen
                    let leaving = windows.filter { _ in Int.random(in: 0 ..< 5, using: &random) == 0 }
                    log.append("\(leaving.sorted()) leave")
                    windows.subtract(leaving); away.formUnion(leaving)
                    strip.sync(windows: windows.sorted(), away: away, focused: nil, portrait: isPortrait)
                    untouched = windows
                case 24, 25: // Some of them come back
                    let back = away.filter { _ in Bool.random(using: &random) }
                    log.append("\(back.sorted()) come back")
                    away.subtract(back)
                    let expected = strip.arrangement.keys.filter { key in windows.union(back).contains { key == .window($0) } }
                    strip.sync(windows: windows.union(back).shuffled(using: &random), away: away, focused: back.min(), portrait: isPortrait)
                    if strip.order.map(StripKey.window) != expected { fail("they came back as \(strip.order), not \(expected)"); return }
                    untouched = windows
                    windows.formUnion(back)
                case 26:
                    let other = UInt64.random(in: 0 ..< 12, using: &random)
                    log.append("swap \(any) \(other)")
                    let expected = strip.order.map { $0 == any ? other : $0 == other ? any : $0 }
                    if strip.swap(any, other), strip.order != expected || strip.columns.map(\.width) != before.columns.map(\.width) {
                        fail("swapped to \(strip.order), not \(expected)"); return
                    }
                case 27: log.append("balance"); strip.balance(portrait: isPortrait)
                case 28, 29:
                    let share = Double.random(in: -0.4 ... 0.4, using: &random)
                    log.append("edge \(direction) of \(any) by \(share)")
                    strip.moveEdge(direction, of: any, by: share)
                    untouched = direction.isHorizontal
                        ? windows.subtracting(before.columns.first { $0.windows.contains(any) }?.windows ?? []) : windows
                case 30:
                    log.append("on \(any): move \(direction)")
                    strip.act(on: any) { $0.move(direction) }
                    if strip.focusedWindow != before.focusedWindow { fail("a command for another window took the focus"); return }
                    untouched = windows
                case 31: // A tab, new or one of the others, takes over a place
                    let tab = UInt64.random(in: 0 ..< 12, using: &random)
                    log.append("tab \(tab) for \(any)")
                    let wasHere = windows.contains(any), wasAway = away.contains(any), tabWasHere = windows.contains(tab)
                    strip.replace(any, by: tab)
                    if tab != any, wasHere || wasAway {
                        windows.remove(any); away.remove(any)
                        if wasHere || tabWasHere { windows.insert(tab); away.remove(tab) } else { away.insert(tab) }
                    }
                case 6: log.append("focus \(any)"); strip.focus(any); onlyFocus = true; untouched = windows
                case 7, 8: log.append("focus \(direction)"); strip.focus(direction); onlyFocus = true; untouched = windows
                case 9: log.append("first"); strip.focusFirstColumn(); onlyFocus = true; untouched = windows
                case 10: log.append("last"); strip.focusLastColumn(); onlyFocus = true; untouched = windows
                case 11: log.append("move \(direction)"); strip.move(direction); untouched = windows
                case 12: log.append("move column \(direction)"); strip.moveColumn(direction); untouched = windows
                case 13, 14: log.append("join \(direction)"); strip.join(direction)
                case 15: log.append("take out \(direction)"); strip.takeOut(direction); untouched = windows
                case 16: log.append("next width"); strip.useNextWidth()
                case 17:
                    let share = Double.random(in: -0.4 ... 0.4, using: &random)
                    log.append("resize \(share)")
                    strip.resize(by: share)
                    strip.resizeHeight(by: share)
                case 18: log.append("full width"); strip.toggleFullWidth(portrait: isPortrait)
                case 19: log.append("center"); strip.center(); untouched = windows
                default: log.append("flatten"); strip.flatten(); untouched = windows
            }
            if onlyFocus, inView(strip.focusedWindow, of: before, on: screen), abs(strip.offset - before.offset) > 1e-4 {
                fail("the view moved from \(before.offset) to \(strip.offset) for a column in view"); return
            }
            let told = strip
            if !limits.isEmpty { strip.fit(on: screen, minimumSizes: limits) }
            if strip.focusedWindow != told.focusedWindow || strip.order != told.order { fail("fit moved the focus or a window"); return }
            // The focused column stays where it is while others grow and it is in view.
            if told.columns.count > 1, told.columns.count == strip.columns.count, let focused = told.focusedWindow,
               inView(focused, of: told, on: screen), told.workspace.scrollFocus == nil {
                let old = told.placements(on: screen).map(\.stripFrame), new = strip.placements(on: screen).map(\.stripFrame)
                let index = told.order.firstIndex(of: focused)!
                let grew = zip(old, new).allSatisfy { $1.width >= $0.width - 0.01 }
                if grew, abs(old[index].width - new[index].width) < 0.01, abs(old[index].minX - new[index].minX) > 0.1 {
                    fail("others grew and moved the focused column from \(old[index].minX) to \(new[index].minX): \(told.columns.map(\.width)) \(told.offset) \(old.map(\.width)) \(new.map(\.width)) \(strip.offset)"); return
                }
            }
            // Nothing changed, so nothing new can be wrong; the window set must still be the expected one.
            if strip == before {
                if Set(strip.order) != windows { fail("ignored a command: \(strip.order), not \(windows.sorted())"); return }
                continue
            }
            if !untouched.isEmpty {
                let old = widths(before), new = widths(strip)
                if let window = untouched.first(where: { old[$0] != new[$0] }) { fail("\(window) changed its width"); return }
            }
            if let problem = problem(strip, windows: windows, away: away, on: screen) { fail(problem); return }
            most = max(most, windows.count)
        }
        // A display the strip was not told about gets the same frames as one it was fitted to.
        for frame in [CGRect(x: 0, y: 0, width: 800, height: 600), CGRect(x: 0, y: 0, width: 3440, height: 1440)] {
            let other = StripTests.screen(frame, others: arrangement.others(frame))
            var fitted = strip
            fitted.fit(on: other, minimumSizes: limits)
            if fitted.placements(on: other) != strip.placements(on: other) { fail("other frames on \(frame) than after fit"); return }
            if let problem = problem(fitted, windows: windows, away: away, on: other) { fail("on \(frame): \(problem)"); return }
        }
        let placements = strip.placements(on: screen)
        if strip.placements(on: screen) != placements { fail("placements differ for the same input"); return }
        parked += placements.count { $0.isParked }
        hanging += placements.count { !$0.isParked && !screen.frame.contains($0.frame) }
        let reread = try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(strip))
        var saved = strip
        saved.limits = nil // Not saved; the view may then settle differently until the next pass
        saved.settle()
        if limits.isEmpty ? reread != strip : reread.columns != saved.columns || reread.focusedWindow != saved.focusedWindow { fail("not the same after saving"); return }
        if ColumnStrip(order: strip.order, portrait: isPortrait, resuming: strip) != strip { fail("not the same after off and on"); return }
        if let problem = restartProblem(saved, using: &random) { fail("after a restart: \(problem)"); return }
    }
    // The sequences did reach the interesting cases.
    #expect(most >= 10 && parked > 1000 && hanging > 300, "\(most) \(parked) \(hanging)")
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
        #expect(problem(after, windows: Set(after.order), on: screen) == nil)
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
    waiting.renumber(awaitingOthers: true) { $0 % 3 == 1 ? nil : $0 }
    #expect(waiting.awaited.count == 20 && problem(waiting, windows: Set(waiting.order), on: screen) == nil)
    let there = waiting.order
    measure("focus, 20 awaited") { var strip = waiting; strip.focus(.right) }
    measure("sync, 20 awaited") { var strip = waiting; strip.sync(windows: there, focused: 30, portrait: false) }
    measure("one arrives") { var strip = waiting; strip.arrived(1, as: 1); strip.sync(windows: there + [1], focused: 30, portrait: false) }
    let file = try! JSONEncoder().encode(waiting)
    print("StripTests: 60 windows, file: \(file.count) bytes")
    measure("save") { _ = try! JSONEncoder().encode(waiting) }
    measure("read") { _ = try! JSONDecoder().decode(ColumnStrip.self, from: file) }
}
