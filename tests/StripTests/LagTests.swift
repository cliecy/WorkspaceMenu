import CoreGraphics
import Testing
@testable import Strip

/// How far behind its place each window of a row is drawn after the row has scrolled.
@Suite struct LagTests {
    /// Columns of half the screen.
    private func row(_ windows: [UInt64], focused: UInt64) -> ColumnStrip { ColumnStrip(order: windows, focused: focused, portrait: false) }

    @Test func allComeAfterWhenTheRowScrolls() {
        let before = row([1, 2, 3, 4], focused: 2)
        var after = before
        after.focus(.right)
        let lag = after.lag(behind: before, StripLag())
        #expect(lag.shifts == [1: 0.5, 2: 0.5, 3: 0.5, 4: 0.5] && lag.row == 0.5)
        // Another key on the way there
        var further = after
        further.focus(.right)
        let half = lag.scaled(0.5, points: 1000)
        #expect(half.row == 0.25 && further.lag(behind: after, half).row == 0.75)
        // And back: from where they are seen
        #expect(before.lag(behind: after, half).shifts == [1: -0.25, 2: -0.25, 3: -0.25, 4: -0.25])
    }

    @Test func nothingLagsWithoutScrolling() {
        let before = row([1, 2, 3], focused: 2)
        var after = before
        after.focus(.left)
        #expect(after.standsLike(before) && after.lag(behind: before, StripLag()).isEmpty)
        after.focus(.right); after.move(.left) // Two trade places, both in view
        #expect(!after.standsLike(before) && after.lag(behind: before, StripLag()).isEmpty)
    }

    @Test func aNewWindowIsAtItsPlaceAtOnce() {
        let before = row([1, 2, 3], focused: 2)
        var after = before
        after.add(9, portrait: false)
        #expect(after.lag(behind: before, StripLag()).shifts == [1: 0.5, 2: 0.5]) // 3 was pushed on and stays out of view
    }

    @Test func aClosedOneAtTheEndLetsTheOthersCome() {
        let before = row([1, 2, 3], focused: 3)
        var after = before
        after.sync(windows: [1, 2], focused: 2, portrait: false)
        #expect(after.lag(behind: before, StripLag()).shifts == [1: -0.5, 2: -0.5])
    }

    /// Where a window is drawn never jumps, whatever changes on the way: the lag makes up for all of it.
    @Test func windowsStandWhereTheyWereSeen() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let on = StripScreen(frame: area, visible: area, area: area, others: [], columnGap: 0, stackGap: 0)
        var random = SeededGenerator(state: 7), checked = 0, wrong: [String] = []
        for _ in 0 ..< 400 {
            var strip = row([1, 2, 3, 4, 5], focused: .random(in: 1 ... 5, using: &random)), lag = StripLag(), next: UInt64 = 6
            strip.fit(on: on, minimumSizes: [:])
            for _ in 0 ..< 12 {
                let last = strip, seen = Dictionary(uniqueKeysWithValues: strip.placements(on: on, lag).map { ($0.window, $0.stripFrame.minX) })
                switch Int.random(in: 0 ..< 7, using: &random) {
                    case 0: strip.add(next, portrait: false); next += 1
                    case 1: strip.sync(windows: Array(strip.order.dropLast()), focused: nil, portrait: false)
                    case 2: strip.move(.right)
                    case 3: strip.resize(by: 0.1)
                    case 4: strip.join(.left)
                    default: strip.focus(Bool.random(using: &random) ? .left : .right)
                }
                if strip.isEmpty { break }
                lag = strip.lag(behind: last, lag)
                for place in strip.placements(on: on, lag) where lag.shifts[place.window] != nil {
                    checked += 1
                    if abs(place.stripFrame.minX - seen[place.window]!) > 1e-3 { wrong.append("\(place)") }
                }
                lag = lag.scaled(.random(in: 0 ... 1, using: &random), points: 1000)
            }
        }
        #expect(checked > 1000 && wrong.isEmpty, "\(wrong.first ?? "")")
    }
}
