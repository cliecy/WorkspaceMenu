import CoreGraphics
import Foundation
import Testing
@testable import Strip

/// What is wrong with a strip on a screen, nil if every rule holds.
func problem(_ strip: ColumnStrip, windows: Set<UInt64>, on screen: StripScreen) -> String? {
    let order = strip.order, columns = strip.columns
    if order.count != windows.count || Set(order) != windows { return "windows \(order), not \(windows.sorted())" }
    let placements = strip.placements(on: screen)
    if placements.map(\.window) != order { return "placed \(placements.map(\.window)), not \(order)" }
    guard !order.isEmpty else {
        return strip.focusedWindow == nil && strip.offset == 0 ? nil : "an empty strip with a focus or an offset"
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
    if columns.count == 1, abs(placements[0].frame.midX - screen.area.midX) > tolerance { return "a single column off the middle" }

    var settled = strip
    settled.settle()
    return settled == strip ? nil : "not settled: \(strip.offset), then \(settled.offset)"
}

private func widths(_ strip: ColumnStrip) -> [UInt64: Double] {
    Dictionary(uniqueKeysWithValues: strip.columns.flatMap { column in column.windows.map { ($0, column.width) } })
}

private struct SeededGenerator: RandomNumberGenerator { // SplitMix64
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
        var windows: Set<UInt64> = []
        var log: [String] = []
        func fail(_ problem: String) {
            Issue.record("seed \(seed), sequence \(sequence), display \(arrangement.name): \(problem)\nafter \(log.joined(separator: ", "))")
        }
        for _ in 0 ..< 16 {
            let before = strip
            let direction = StripDirection.allCases.randomElement(using: &random)!
            let any = (0 ..< 12).randomElement(using: &random)! as UInt64
            var untouched: Set<UInt64> = [] // Windows whose column must keep its width
            switch Int.random(in: 0 ..< 21, using: &random) {
                case 0 ... 3:
                    let focus = Bool.random(using: &random)
                    log.append("add \(any) focus \(focus)")
                    strip.add(any, portrait: isPortrait, focus: focus)
                    untouched = windows
                    windows.insert(any)
                case 4:
                    log.append("remove \(any)")
                    strip.remove(any, focusing: Bool.random(using: &random) ? windows.sorted().randomElement(using: &random) : nil)
                    windows.remove(any)
                    untouched = windows
                case 5:
                    let next = (UInt64(0) ..< 12).filter { _ in Bool.random(using: &random) }.shuffled(using: &random)
                    log.append("sync \(next) focused \(any)")
                    strip.sync(windows: next, focused: any, portrait: isPortrait)
                    untouched = windows.intersection(next)
                    windows = Set(next)
                case 6: log.append("focus \(any)"); strip.focus(any); untouched = windows
                case 7, 8: log.append("focus \(direction)"); strip.focus(direction); untouched = windows
                case 9: log.append("first"); strip.focusFirstColumn(); untouched = windows
                case 10: log.append("last"); strip.focusLastColumn(); untouched = windows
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
            // Nothing changed, so nothing new can be wrong; the window set must still be the expected one.
            if strip == before {
                if Set(strip.order) != windows { fail("ignored a command: \(strip.order), not \(windows.sorted())"); return }
                continue
            }
            if !untouched.isEmpty {
                let old = widths(before), new = widths(strip)
                if let window = untouched.first(where: { old[$0] != new[$0] }) { fail("\(window) changed its width"); return }
            }
            if let problem = problem(strip, windows: windows, on: screen) { fail(problem); return }
            most = max(most, windows.count)
        }
        let placements = strip.placements(on: screen)
        if strip.placements(on: screen) != placements { fail("placements differ for the same input"); return }
        parked += placements.count { $0.isParked }
        hanging += placements.count { !$0.isParked && !screen.frame.contains($0.frame) }
        let reread = try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(strip))
        if reread != strip { fail("not the same after saving"); return }
        if ColumnStrip(order: strip.order, portrait: isPortrait, resuming: strip) != strip { fail("not the same after off and on"); return }
    }
    // The sequences did reach the interesting cases.
    #expect(most >= 10 && parked > 1000 && hanging > 500)
}
