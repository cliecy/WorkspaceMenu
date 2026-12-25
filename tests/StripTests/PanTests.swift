import CoreGraphics
import Foundation
import Testing
@testable import Strip

/// What the fingers do to a strip, with the arrow keys as the measure: after a pan the view is where they can leave it.
@Suite struct PanTests {
    private static let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private static let left = CGRect(x: -1920, y: 0, width: 1920, height: 900), right = CGRect(x: 1512, y: 0, width: 1920, height: 900)

    private func screen(_ others: [CGRect] = [], clips: Bool = true) -> StripScreen { StripTests.screen(Self.frame, others: others, clips: clips) }

    private func strip(_ count: Int, on screen: StripScreen, widths: [Double] = [], limits: [UInt64: CGSize] = [:], focused: UInt64 = 1) -> ColumnStrip {
        var strip = ColumnStrip(order: (1 ... UInt64(count)).map { $0 }, focused: 1, portrait: false)
        for (index, width) in widths.enumerated() {
            strip.focus(UInt64(index + 1))
            strip.resize(by: width - 0.5)
        }
        strip.focus(1)
        strip.fit(on: screen, minimumSizes: limits)
        strip.focus(focused)
        return strip
    }

    private struct Rest: Hashable {
        let window: UInt64?
        let offset: Int
        init(_ strip: ColumnStrip) { (window, offset) = (strip.focusedWindow, Int((strip.offset * 100_000).rounded())) }
    }

    /// Every place that left and right lead to from here.
    private func reachable(_ strip: ColumnStrip) -> Set<Rest> {
        var seen: Set<Rest> = [Rest(strip)], open = [strip]
        while let next = open.popLast() {
            for direction in [StripDirection.left, .right] {
                var other = next
                other.focus(direction)
                if seen.insert(Rest(other)).inserted { open.append(other) }
            }
        }
        return seen
    }

    private func isReachable(_ strip: ColumnStrip, from before: ColumnStrip) -> Bool {
        reachable(before).contains { $0.window == strip.focusedWindow && abs($0.offset - Rest(strip).offset) <= 1 }
    }

    /// As the engine does it: a hold, some steps, letting go, the focus, and the end.
    private func panned(_ strip: ColumnStrip, _ share: Double, thrown: Double = 0, towards: Int = 0) -> ColumnStrip {
        var strip = strip
        strip.beginPan()
        if let offset = strip.offset(pannedBy: share) { strip.movePan(to: offset) }
        if let window = strip.releasePan(at: share + thrown, towards: towards) { strip.focus(window) }
        strip.endPan()
        return strip
    }

    @Test func theViewFollowsAndNothingElseChanges() throws {
        let on = screen(), before = strip(4, on: on)
        var s = before
        s.beginPan()
        for share in [0.1, 0.4, 0.8, 0.3] {
            s.movePan(to: (s.offset(pannedBy: share) ?? .nan))
            #expect(abs(s.offset - share) < 1e-9 && s.focusedWindow == 1 && s.columns == before.columns)
            s.fit(on: on, minimumSizes: [:]) // Every pass of the engine does this
            #expect(abs(s.offset - share) < 1e-9)
        }
        s.returnPan(); s.endPan()
        #expect(s == before)
    }

    @Test func beyondTheEndsItGivesWayAtAThird() throws {
        var s = strip(4, on: screen())
        s.beginPan()
        #expect(abs((s.offset(pannedBy: -0.3) ?? .nan) + 0.1) < 1e-9)
        #expect(abs((s.offset(pannedBy: 1.3) ?? .nan) - 1.1) < 1e-9)
        // Taken again while it is beyond the end, it doesn't jump
        s.movePan(to: -0.1)
        s.beginPan()
        #expect(abs((s.offset(pannedBy: 0) ?? .nan) + 0.1) < 1e-9)
        #expect(abs((s.offset(pannedBy: 0.3) ?? .nan)) < 1e-9)
    }

    @Test func aShortSwipeGoesOneColumnOnAndTheRowToo() {
        let on = screen(), before = strip(4, on: on)
        var s = panned(before, 0.03, thrown: 0.02, towards: 1)
        #expect(s.focusedWindow == 2 && abs(s.offset - 0.5) < 1e-6)
        s = panned(s, -0.03, thrown: -0.02, towards: -1)
        #expect(s.focusedWindow == 1 && abs(s.offset) < 1e-6)
        s = panned(s, -0.03, towards: -1)
        #expect(s.focusedWindow == 1 && abs(s.offset) < 1e-6) // There is nothing further
    }

    @Test func aSmallPanGoesBack() {
        let before = strip(4, on: screen())
        #expect(panned(before, 0.05) == before)
    }

    @Test func aSecondSwipeCountsFromTheGoalOfTheFirst() {
        var s = strip(6, on: screen())
        s.beginPan()
        s.movePan(to: 0.03)
        #expect(s.releasePan(at: 0.03, towards: 1) == 2)
        s.movePan(to: 0.2) // On its way, and nobody has moved the focus yet
        s.beginPan()
        #expect(s.releasePan(at: 0.03, towards: 1) == 3)
        s.focus(3); s.endPan()
        #expect(abs(s.offset - 1) < 1e-6)
    }

    @Test func oneColumnGivesWayAndComesBack() throws {
        for widths in [[], [0.4]] {
            let before = strip(1, on: screen(), widths: widths)
            var s = before
            s.beginPan()
            #expect(abs((s.offset(pannedBy: 0.3) ?? .nan) - before.offset - 0.1) < 1e-9)
            #expect(panned(before, 0.4, thrown: 0.3, towards: 1) == before)
        }
    }

    /// Smallest sizes can ask for more than there is. The column takes all of it.
    @Test func aColumnWiderThanTheDisplay() {
        let on = screen([Self.right]), before = strip(3, on: on, limits: [2: CGSize(width: 2500, height: 0)])
        let s = panned(before, 0.1, towards: 1)
        #expect(s.focusedWindow == 2 && abs(s.offset - 0.5) < 1e-6 && isReachable(s, from: before))
    }

    @Test func aCenteredColumnStaysCenteredUnlessTheRowMoves() {
        var before = strip(5, on: screen(), focused: 3)
        before.center()
        #expect(panned(before, 0.05) == before)
        #expect(isReachable(panned(before, 0.05, towards: 1), from: before))
    }

    /// Not the focused one, or the pan is over. The row moves up by its width, and so does the place under the fingers.
    @Test func aWindowThatClosesOnTheWay() throws {
        let on = screen()
        var s = strip(6, on: on, focused: 4)
        #expect(abs(s.offset - 1) < 1e-6)
        s.beginPan()
        s.movePan(to: (s.offset(pannedBy: 0.2) ?? .nan))
        s.sync(windows: [2, 3, 4, 5, 6], focused: 4, portrait: false)
        s.fit(on: on, minimumSizes: [:])
        #expect(abs(s.offset - 0.7) < 1e-6 && abs((s.offset(pannedBy: 0.3) ?? .nan) - 0.8) < 1e-6)
        var back = s
        back.returnPan(); back.endPan()
        #expect(abs(back.offset - 0.5) < 1e-6 && back.focusedWindow == 4)
        #expect(s.releasePan(at: 0.2, towards: 1) == 5)
        let goal = (s.panGoal ?? .nan)
        s.sync(windows: [3, 4, 5, 6], focused: 4, portrait: false) // While it glides
        #expect(abs((s.panGoal ?? .nan) - goal + 0.5) < 1e-6)
        s.focus(5); s.endPan()
        #expect(abs(s.offset - 0.5) < 1e-6)
    }

    /// It doesn't scroll to a new one that has no focus, nor does its place in the end depend on it.
    @Test(arguments: [0, 2, 4]) func aWindowThatOpensOnTheWay(_ index: Int) throws {
        let on = screen()
        var s = strip(4, on: on, focused: 3), windows: [UInt64] = [1, 2, 3, 4]
        s.beginPan(); s.movePan(to: s.offset(pannedBy: -0.23) ?? .nan)
        let place = s.placements(on: on).first { $0.window == 3 }
        windows.insert(9, at: index)
        s.sync(windows: windows, focused: 3, portrait: false)
        s.fit(on: on, minimumSizes: [:])
        #expect(s.placements(on: on).first { $0.window == 3 } == place)
        s.sync(windows: windows, focused: 9, portrait: false)
        s.endPan()
        s.fit(on: on, minimumSizes: [:])
        #expect(s.focusedWindow == 9 && abs(s.offset * 2 - (s.offset * 2).rounded()) < 1e-6, "\(s.offset)")
    }

    @Test func aSavedPanIsWhereItBegan() throws {
        var s = strip(4, on: screen(), focused: 3)
        let before = s.offset
        s.beginPan(); s.movePan(to: 0.7)
        let again = try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(s))
        #expect(again.offset == before && !again.isPanned)
    }

    /// Any row, any pan: it ends where the arrow keys can bring it, and nothing shows on the display beside.
    @Test(arguments: [true, false], [[], [right], [left], [left, right]]) func itEndsWhereTheKeysLeaveIt(_ clips: Bool, _ others: [CGRect]) {
        var random = SeededGenerator(state: 113)
        for number in 0 ..< 250 {
            let on = screen(others, clips: clips), count = Int.random(in: 1 ... 6, using: &random)
            let widths = (0 ..< count).map { _ in [0.3, 0.5, 0.5, 0.6, 2.0 / 3, 0.9, 1].randomElement(using: &random)! }
            let limits: [UInt64: CGSize] = Bool.random(using: &random) ? [UInt64.random(in: 1 ... 6, using: &random): CGSize(width: 820, height: 0)] : [:]
            var s = strip(count, on: on, widths: widths, limits: limits, focused: .random(in: 1 ... UInt64(count), using: &random))
            for _ in 0 ..< 3 {
                let share = Double.random(in: -1.5 ... 1.5, using: &random), thrown = Double.random(in: 0 ... 0.4, using: &random) * (share < 0 ? -1 : 1)
                let towards = Bool.random(using: &random) ? 0 : share < 0 ? -1 : 1
                var held = s
                held.beginPan()
                held.movePan(to: held.offset(pannedBy: share)!)
                for place in held.placements(on: on) where !place.isParked {
                    for other in others where other.insetBy(dx: 0.1, dy: 0.1).intersects(place.frame) {
                        #expect(clips && place.frame.intersection(on.frame).width >= place.frame.width * 0.55 - 0.1, "\(number): \(place) on \(other)")
                    }
                }
                let after = panned(s, share, thrown: thrown, towards: towards)
                #expect(isReachable(after, from: s), "\(number): \(widths) \(limits), from \(s.focusedWindow!) at \(s.offset) by \(share) + \(thrown) towards \(towards) to \(after.focusedWindow!) at \(after.offset)")
                if towards != 0, count > 1 {
                    let was = s.focusedColumn!, now = after.focusedColumn!
                    #expect((now - was) * towards > 0 || was == (towards > 0 ? count - 1 : 0), "\(number): a swipe from \(was) to \(now)")
                }
                s = after
            }
        }
    }
}
