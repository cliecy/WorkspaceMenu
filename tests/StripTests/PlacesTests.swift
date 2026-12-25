import CoreGraphics
import Foundation
import Testing
@testable import Strip

private func strip(_ windows: UInt64..., focused: UInt64? = nil) -> ColumnStrip {
    ColumnStrip(order: windows, focused: focused, portrait: false)
}

/// `#expect` for conditions that edit the strip, which the macro cannot take apart.
private func check(_ condition: Bool, at location: SourceLocation = #_sourceLocation) {
    #expect(condition, sourceLocation: location)
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-5 }
private func close(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { close($0, $1) } }

extension ColumnStrip {
    /// A pass while these windows float or are in native fullscreen.
    @discardableResult
    fileprivate mutating func pass(away: Set<UInt64> = [], new: [UInt64] = [], focused: UInt64? = nil) -> Bool {
        let all = arrangement.keys + new
        return sync(windows: all.filter { !away.contains($0) }, away: away, focused: focused, portrait: false)
    }

    /// Columns with their heights, which is all of a place.
    fileprivate var shape: [[Double]] {
        let places = placements(on: screen())
        return places.map { place in
            let frame = place.stripFrame
            return [Double(place.window), frame.minX - places[0].stripFrame.minX, frame.minY, frame.width, frame.height]
        }
    }
}

@Suite struct ComingBack {
    /// [1] [2 3 4] [5], every size its own.
    private var varied: ColumnStrip {
        var s = strip(1, 2, 3, 4, 5, focused: 3)
        s.join(.left); s.focus(4); s.join(.left)
        s.resizeHeight(by: 0.2)
        s.resize(by: -0.1); s.focus(1); s.resize(by: 0.2); s.focus(3)
        return s
    }

    @Test func aWindowThatFloatedAndCameBackIsWhereItWas() {
        for window in UInt64(1) ... 5 {
            var s = varied
            s.focus(window)
            let before = s
            check(s.pass(away: [window]))
            check(!s.contains(window) && s.away == [window])
            check(s.pass(focused: window))
            check(s.columns == before.columns && s.shape == before.shape && s.focusedWindow == window)
            check(s.away.isEmpty && s.places == nil)
        }
    }

    @Test func aWholeStackComesBackInAnyOrder() {
        for order in [[2, 3, 4], [4, 3, 2], [3, 2, 4], [3, 4, 2]] as [[UInt64]] {
            var s = varied
            let before = s
            s.pass(away: [2, 3, 4])
            check(s.stacks == [[1], [5]])
            for count in 1 ... 3 { s.pass(away: Set(order[count...]), focused: 1) }
            check(s.stacks == before.stacks && close(s.shares, before.shares) && s.shape == before.shape)
        }
    }

    @Test func aPlaceFollowsTheWindowsBesideIt() {
        var s = varied
        s.pass(away: [3])
        s.focus(2); s.takeOut(.left); s.moveColumn(.left) // [2] [1] [4] [5]
        check(s.stacks == [[2], [1], [4], [5]])
        s.pass(focused: 3)
        check(s.stacks == [[2, 3], [1], [4], [5]]) // Below the window it was below

        s = varied
        s.pass(away: [5])
        s.focus(1); s.moveColumn(.right) // Its left neighbour is now the left one
        s.pass(focused: 5)
        check(s.stacks == [[2, 3, 4], [5], [1]])
    }

    @Test func aPlaceOutlivesEveryWindowAroundIt() {
        var s = strip(1, 2, 3, focused: 2)
        s.resize(by: 0.1)
        s.sync(windows: [], away: [2], focused: nil, portrait: false)
        check(s.isEmpty && s.away == [2])
        s.sync(windows: [7, 2], focused: 7, portrait: false)
        check(s.stacks == [[2], [7]] && close(s.shares, [0.6, 0.5]))
    }

    @Test func twoThatLeaveOneAfterTheOtherKeepTheirOrder() {
        var s = strip(1, 2, 3, 4)
        s.pass(away: [2]); s.pass(away: [2, 3])
        s.pass(away: [2], focused: 3)
        check(s.order == [1, 3, 4])
        s.pass(focused: 2)
        check(s.order == [1, 2, 3, 4])
    }

    @Test func aWindowThatIsReallyGoneHasNoPlace() {
        var s = strip(1, 2, 3, focused: 1)
        s.pass(away: [2])
        s.sync(windows: [1, 3], focused: 1, portrait: false) // Closed while it floated
        check(s.places == nil)
        s.sync(windows: [1, 2, 3], focused: 1, portrait: false)
        check(s.order == [1, 2, 3]) // As a new one beside the focused column
        s = strip(1, 2, 3, focused: 3)
        s.pass(away: [2])
        s.remove(2)
        s.pass(new: [2])
        check(s.order == [1, 3, 2])
    }

    @Test func aWindowThatNeverTiledHasNoPlace() {
        var s = strip(1, 2)
        check(!s.sync(windows: [1, 2], away: [8, 9], focused: 1, portrait: false))
        check(s.away.isEmpty)
    }

    @Test func theFocusedColumnStaysPutWhenAnotherComesBack() {
        var s = strip(1, 2, 3, 4, 5, focused: 4)
        s.pass(away: [1])
        let before = s.placements(on: screen()).first { $0.window == 4 }!.frame
        s.pass(focused: 4)
        check(s.order == [1, 2, 3, 4, 5] && s.placements(on: screen()).first { $0.window == 4 }!.frame == before)
        // Unless it filled the screen, which it no longer can
        s = strip(1, 2, focused: 2)
        s.pass(away: [1])
        check(s.fillsScreen)
        s.pass(focused: 2)
        check(s.offset == 0 && s.shares == [0.5, 0.5])
    }

    @Test func aWindowThatComesBackIntoAStackDoesNotTakeTheFocus() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.focus(3) // The stack prefers 2
        s.pass(away: [2, 3])
        check(s.focusedWindow == 1)
        s.pass(away: [3]) // Nobody says who has focus, as when a floating window has it
        check(s.stacks == [[1, 2]] && s.focusedWindow == 1)
        s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.focus(3)
        s.pass(away: [2]); s.pass()
        s.focus(.left)
        check(s.focusedWindow == 2) // Still preferred where the focus was elsewhere all the time
    }

    @Test func placesSurviveOtherCommands() {
        var s = varied
        s.pass(away: [3])
        s.flatten()
        s.pass(focused: 3)
        check(s.stacks == [[1], [2], [3], [4], [5]] && close(s.shares, [0.7, 0.4, 0.4, 0.4, 0.5]))
        s = varied
        s.pass(away: [3])
        s.balance(portrait: false)
        s.pass(focused: 3)
        check(s.stacks == varied.stacks && s.shares == [0.5, 0.5, 0.5])
        let heights = s.placements(on: screen()).filter { [2, 3, 4].contains($0.window) }.map(\.frame.height)
        check(abs(heights[0] - heights[1]) <= 5 && close(heights[0], heights[2])) // The middle one has two gaps, as in the other layouts
        s = strip(1, 2, 3)
        s.pass(away: [2])
        s.swap(1, 3)
        s.pass()
        check(s.order == [3, 2, 1])
    }

    @Test func anotherLayoutAndBackKeepsThePlacesToo() {
        var s = varied
        s.pass(away: [3])
        let back = ColumnStrip(order: s.order, focused: s.focusedWindow, portrait: false, resuming: s)
        check(back == s)
        var returned = ColumnStrip(order: [1, 2, 3, 4, 5], focused: 3, portrait: false, resuming: s) // It came back meanwhile
        returned.pass(focused: 3)
        check(returned.columns == varied.columns && returned.shape == varied.shape)
    }
}

@Suite struct Tabs {
    @Test func aTabTakesThePlaceOfAnotherThatStaysInTheBackground() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.resizeHeight(by: 0.1); s.center()
        var expected = s
        expected.renumber { $0 == 2 ? 9 : $0 }
        check(s.replace(2, by: 9) && s == expected && s.focusedWindow == 9)
        // The old one is in no pass while it is in the background, and a new column when it is dragged out
        s.pass()
        s.pass(new: [2], focused: 2)
        check(s.stacks == [[1, 9], [2], [3]])
    }

    @Test func aTabThatWasAlreadyAColumnLeavesIt() {
        var s = strip(1, 2, 9, 3, focused: 9)
        check(s.replace(2, by: 9))
        check(s.order == [1, 9, 3] && s.focusedWindow == 9)
    }

    @Test func aTabTakesThePlaceOfOneThatClosed() {
        for passesBetween in [false, true] {
            var s = strip(1, 2, 3, 4, focused: 3)
            s.join(.left); s.resizeHeight(by: 0.1); s.resize(by: 0.1)
            let before = s
            s.sync(windows: [1, 2, 4], focused: 1, portrait: false) // 3 closed
            if passesBetween { s.sync(windows: [1, 2, 4, 9], focused: 9, portrait: false) } // and 9 became a column
            check(s.replace(3, by: 9, before: before))
            s.sync(windows: [1, 2, 4, 9], focused: 9, portrait: false)
            check(s.stacks == [[1], [2, 9], [4]] && close(s.shares, before.shares) && s.focusedWindow == 9)
            check(s.placements(on: screen()).map(\.frame.height) == before.placements(on: screen()).map(\.frame.height))
        }
    }

    @Test func aTabTakesThePlaceOfAnotherThatFloats() {
        var s = strip(1, 2, 3)
        s.pass(away: [2])
        check(s.replace(2, by: 9) && s.away == [9])
        s.pass()
        check(s.order == [1, 9, 3])
        check(!s.replace(77, by: 1) && !s.replace(1, by: 1) && s.order == [1, 9, 3])
    }
}

@Suite struct AfterARestart {
    /// Saved with 1 to 5 under the numbers 101 to 105.
    private var saved: ColumnStrip {
        var s = strip(1, 2, 3, 4, 5, focused: 4)
        s.focus(3); s.join(.left); s.resizeHeight(by: 0.15); s.focus(5); s.resize(by: 0.2); s.focus(4)
        s.renumber { $0 + 100 }
        return reread(s)
    }
    private func reread(_ s: ColumnStrip) -> ColumnStrip { try! JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(s)) }

    /// The engine counts those that are not back as away, and says `replace` when one is.
    @Test func windowsThatComeBackLateGetTheirColumns() {
        for order in [[2, 3, 5], [5, 3, 2], [3, 5, 2]] as [[UInt64]] {
            for passFirst in [false, true] {
                var s = saved, missing: Set<UInt64> = [102, 103, 105]
                s.replace(101, by: 1); s.replace(104, by: 4)
                s.pass(away: missing, focused: 4)
                check(s.order == [1, 4] && s.away == [102, 103, 105])
                for window in order {
                    if passFirst { s.pass(away: missing, new: [window], focused: 4) }
                    check(s.replace(window + 100, by: window))
                    missing.remove(window + 100)
                    s.pass(away: missing, focused: 4)
                }
                var expected = saved
                expected.renumber { $0 - 100 }
                check(s.columns == expected.columns && s.shape == expected.shape && s.focusedWindow == 4)
                check(s.places == nil)
            }
        }
    }

    /// The user goes on before all apps are back. The late ones still get their columns, beside those they stood beside.
    @Test func editsMeanwhileCostNobodyItsPlace() {
        let missing: Set<UInt64> = [102, 103, 105]
        var s = saved
        s.replace(101, by: 1); s.replace(104, by: 4)
        s.pass(away: missing, focused: 4)
        s.move(.left); s.resize(by: 0.1)
        s.pass(away: missing, new: [8], focused: 8)
        for window in missing.sorted() { s.replace(window, by: window - 100) }
        s.pass(focused: 8)
        check(s.stacks.contains([2, 3]) && s.columns.contains { $0.windows == [5] && close($0.width, 0.7) })
        check(s.columns.contains { $0.windows == [4] && close($0.width, 0.6) } && Set(s.order) == [1, 2, 3, 4, 5, 8])
    }

    @Test func aStripSavedWhileWaitingStillKnowsTheOthers() {
        var s = saved
        s.pass(away: [102, 103, 105])
        s = reread(s)
        check(s.order == [101, 104] && s.away == [102, 103, 105])
        s.pass()
        check(s.columns == saved.columns)
        s.pass(away: [102]); s.sync(windows: [101, 103, 104, 105], focused: 104, portrait: false) // The waiting is over
        check(s.away.isEmpty && s.places == nil)
    }

    @Test func aBrokenListOfPlacesCostsOnlyItself() throws {
        for (away, order) in [("3", [1, 2]), ("[2, \"x\", 7]", [1]), ("[1, 2]", [])] as [(String, [UInt64])] {
            let json = "{\"columns\":[{\"windows\":[1],\"width\":0.5},{\"windows\":[2],\"width\":0.5}],\"focusedColumn\":1,\"away\":\(away)}"
            let s = try JSONDecoder().decode(ColumnStrip.self, from: Data(json.utf8))
            check(s.order == order && s.focusedWindow == order.last)
        }
    }
}

@Suite struct SwapBalanceAndEdges {
    @Test func swappedWindowsTradePlacesAndSizes() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.resizeHeight(by: 0.2); s.focus(3); s.resize(by: 0.1)
        let frames = s.placements(on: screen()).map(\.stripFrame)
        check(s.swap(3, 1))
        check(s.stacks == [[3, 2], [1]] && s.focusedWindow == 3)
        check(s.placements(on: screen()).map(\.stripFrame.size) == frames.map(\.size))
        check(s.swap(3, 2) && s.stacks == [[2, 3], [1]] && s.focusedWindow == 3) // Within a stack
        check(!s.swap(3, 3) && !s.swap(3, 99))
    }

    @Test func aSmallestSizeGoesWithItsWindowNotWithThePlace() {
        var s = strip(1, 2, 3)
        let limit: [UInt64: CGSize] = [1: CGSize(width: 1000, height: 0)]
        s.fit(on: screen(), minimumSizes: limit)
        s.swap(1, 3)
        let widths = s.placements(on: screen()).map(\.stripFrame.width)
        check(s.order == [3, 2, 1] && close(widths[2], 1000) && widths[0] < 720)
        check(!s.fit(on: screen(), minimumSizes: limit))
    }

    @Test func balanceEvensSizesAndKeepsStacks() {
        var s = strip(1, 2, 3, focused: 2)
        check(!s.balance(portrait: false))
        s.join(.left); s.resizeHeight(by: 0.2); s.useNextWidth(); s.focus(3); s.toggleFullWidth(portrait: false)
        check(s.balance(portrait: false) && s.stacks == [[1, 2], [3]] && s.shares == [0.5, 0.5] && !s.columns[1].isExpanded)
        let heights = s.placements(on: screen()).map(\.frame.height)
        check(close(heights[0], heights[1]))
        s = strip(1)
        s.resize(by: -0.3)
        check(s.balance(portrait: false) && s.fillsScreen)
    }

    @Test func anEdgeMovesAndTheOppositeOneStays() {
        func edges(_ s: ColumnStrip, _ window: UInt64) -> (CGFloat, CGFloat) {
            let frame = s.placements(on: screen()).first { $0.window == window }!.stripFrame
            return (frame.minX, frame.maxX)
        }
        var s = strip(1, 2, 3, 4, 5, 6, focused: 3)
        for window in UInt64(1) ... 6 { s.focus(window); s.useNextWidth(); s.useNextWidth(); s.useNextWidth() } // A third each
        s.focus(2); s.focus(3) // In the middle of the screen
        let share = screen().share(ofPoints: 100), before = edges(s, 3)
        var left = s, right = s
        check(left.moveEdge(.left, of: 3, by: share) && right.moveEdge(.right, of: 3, by: -share))
        check(close(edges(left, 3).0, before.0 - 100) && close(edges(left, 3).1, before.1))
        check(close(edges(right, 3).0, before.0) && close(edges(right, 3).1, before.1 - 100))
        check(left.moveEdge(.left, of: 3, by: -share) && close(left.offset, s.offset) && close(left.shares, s.shares))
        // Another than the focused one
        check(s.moveEdge(.right, of: 2, by: -share) && s.focusedWindow == 3 && close(edges(s, 3).0, before.0 - 100))
        // The first column's left edge is the end of the strip
        s.focus(1)
        check(s.moveEdge(.left, of: 1, by: -share) && s.offset >= 0)
        check(!s.moveEdge(.left, of: 9, by: 0.1) && !s.moveEdge(.left, of: 1, by: .nan))
    }

    @Test func anEdgeInAStackTakesFromItsNeighbourOnly() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.focus(3); s.join(.left)
        func heights() -> [Double] { s.placements(on: screen()).map { Double($0.frame.height) } }
        let before = heights()
        check(s.moveEdge(.up, of: 2, by: 0.1))
        let after = heights()
        check(after[0] < before[0] && after[1] > before[1] && close(after[2], before[2]))
        check(!s.moveEdge(.up, of: 1, by: 0.1) && !s.moveEdge(.down, of: 3, by: 0.1)) // The screen's edge
        check(s.moveEdge(.down, of: 1, by: 0.1) && close(heights(), before))
    }

    /// Seed 764459014, sequence 1017: 2 was made a bit higher, and 3 paid for it.
    @Test func anEdgeThatCannotMoveLeavesTheWholeStackAlone() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.focus(3); s.join(.left)
        let high = screen(CGRect(x: 0, y: 0, width: 1080, height: 1920)) // Where 5 % are more than the 60 points that a window needs
        func heights() -> [Double] { s.placements(on: high).map { Double($0.frame.height) } }
        check(s.stacks == [[1, 2, 3]])
        s.moveEdge(.down, of: 2, by: -1) // As low as it gets
        let height = heights()[0]
        s.fit(on: high, minimumSizes: [1: CGSize(width: 100, height: height + 200)]) // What 1 needs comes from the others
        let before = heights(), strip = s
        check(before[1] < 0.05 * high.area.height && before[2] > before[1])
        check(!s.moveEdge(.up, of: 2, by: 0.3) && s == strip && close(heights(), before))
    }

    @Test func aCommandForAnotherWindowLeavesTheFocusWhereItIs() {
        var s = strip(1, 2, 3, 4, 5, focused: 4)
        let frame = s.placements(on: screen()).first { $0.window == 4 }!.frame
        check(s.act(on: 1) { $0.join(.right) })
        check(s.stacks == [[2, 1], [3], [4], [5]] && s.focusedWindow == 4)
        check(s.placements(on: screen()).first { $0.window == 4 }!.frame == frame)
        check(s.columns[0].focusedWindow == 2) // Coming back to that column, too
        check(!s.act(on: 2) { $0.move(.up) } && !s.act(on: 99) { $0.move(.left) })
        check(s.act(on: 4) { $0.move(.left) } && s.stacks == [[2, 1], [4], [3], [5]])
    }

    @Test func movingAnotherWindowKeepsTheFocus() {
        for (window, direction, expected) in [(3, .left, [[1], [3], [2]]), (2, .right, [[1], [3], [2]]), (2, .left, [[2], [1], [3]])] as [(UInt64, StripDirection, [[UInt64]])] {
            var s = strip(1, 2, 3, focused: 1)
            check(s.act(on: window) { $0.move(direction) })
            check(s.stacks == expected && s.focusedWindow == 1)
        }
    }
}

/// Orders of events that once went wrong.
@Suite struct ReviewedOrders {
    private let tall = screen(CGRect(x: 0, y: 0, width: 2560, height: 1440)), low = screen()

    private func frames(_ s: ColumnStrip) -> [CGRect] { s.placements(on: screen()).map(\.stripFrame) }

    @Test func aStayOnALowDisplayLeavesNoTraceAndATabChangeAfterItDoesNotCrash() {
        let sizes = Dictionary(uniqueKeysWithValues: [1, 2, 3].map { (UInt64($0), CGSize(width: 0, height: 400)) })
        var s = strip(1, 2, 3, 4, focused: 2)
        s.join(.left); s.focus(3); s.join(.left)
        s.fit(on: tall, minimumSizes: sizes)
        s.resizeHeight(by: 0.02)
        let before = s
        s.fit(on: low, minimumSizes: sizes)
        check(s.stacks == [[1, 2], [3], [4]] && s.order == [1, 2, 3, 4])
        s.focus(.left)
        check(s.focusedWindow == 2) // Focus goes by what shows
        s.focus(3)
        s.fit(on: tall, minimumSizes: sizes)
        check(s == before)
        s.fit(on: low, minimumSizes: sizes)
        s.sync(windows: [1, 2, 4], away: [3], focused: 1, portrait: false) // 3 becomes a background tab of 1
        s.replace(1, by: 3)
        check(s.order == [3, 2, 4])
    }

    @Test func anEditOnTheLowDisplayMakesOnlyThatSplitLast() {
        let sizes = Dictionary(uniqueKeysWithValues: (1 ... 4).map { (UInt64($0), CGSize(width: 0, height: 500)) })
        var s = strip(1, 2, 3, 4, focused: 2)
        s.join(.left); s.focus(4); s.join(.left)
        s.fit(on: low, minimumSizes: sizes)
        check(s.stacks == [[1], [2], [3], [4]])
        s.resize(by: 0.1) // Window 4
        s.fit(on: tall, minimumSizes: sizes)
        check(s.stacks == [[1, 2], [3], [4]])
    }

    @Test func anEdgeStopsAtTheSmallestSizeOfTheNeighbour() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left); s.focus(3); s.join(.left)
        s.fit(on: low, minimumSizes: [2: CGSize(width: 0, height: 250)])
        let before = frames(s)
        check(s.moveEdge(.down, of: 1, by: 0.3))
        let after = frames(s)
        check(close(after[1].height, 250) && close(after[2].minY, before[2].minY) && close(after[2].height, before[2].height))
    }

    @Test func nothingStaysEmptyWhenACentredColumnCloses() {
        var s = strip(1, 2, 3)
        for window in UInt64(1) ... 3 { s.focus(window); s.resize(by: -0.5 + 1.0 / 3) }
        s.center()
        s.remove(3)
        check(s.focusedWindow == 2 && s.offset == 0)
    }

    @Test func aLoneWindowKeepsItsOwnWidthWhileItIsAway() throws {
        var s = strip(1)
        s.resize(by: -1.0 / 3)
        let before = s
        s.pass(away: [1]); s.pass(focused: 1)
        check(s == before)
        s.pass(away: [1])
        s.sync(windows: [2], away: [1], focused: 2, portrait: false)
        check(s.fillsScreen) // Another one alone meanwhile has none of it
        s.sync(windows: [1], focused: 1, portrait: false)
        check(s == before)
        s = before // Its tab closes, and the next one takes over
        s.sync(windows: [], focused: nil, portrait: false)
        s.replace(1, by: 9, before: before)
        s.sync(windows: [9], focused: 9, portrait: false)
        check(!s.fillsScreen && close(s.shares, before.shares))
        s = before
        s.renumber { $0 + 100 }
        s = try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(s))
        s.sync(windows: [], away: [101], focused: nil, portrait: false)
        s.replace(101, by: 1)
        s.sync(windows: [1], focused: 1, portrait: false)
        check(s == before)
    }

    @Test func fullWidthAloneWorksAtTheFirstPress() {
        var s = strip(1)
        s.resize(by: -0.2); s.resize(by: 0.2)
        check(frames(s)[0].width == 1424)
        check(s.toggleFullWidth(portrait: false) && frames(s)[0].width < 1424)
        check(s.toggleFullWidth(portrait: false) && frames(s)[0].width == 1424)
    }

    /// A stack that is too tall shows as two columns, and one of them is edited: each keeps the heights of its own windows.
    @Test func aPieceOfAStackLeavesTheHeightsOfTheOthersBehind() {
        var s = strip(1, 2, 3, 4, focused: 3)
        s.join(.left); s.focus(4); s.join(.left)
        s.resizeHeight(by: 0.1)
        s.fit(on: screen(), minimumSizes: [2, 3, 4].reduce(into: [:]) { $0[$1] = CGSize(width: 0, height: 380) })
        check(s.columns.count == 3 && s.workspace.columns.count == 2)
        for edited in [s.columns[1].windows[0], s.columns[2].windows[0]] {
            var after = s
            check(after.act(on: edited) { $0.resize(by: 0.1) })
            check(after.workspace.columns.count == 3)
            for column in after.workspace.columns { check(Set((column.windowHeights ?? [:]).keys).isSubset(of: column.windows)) }
        }
    }

    /// Windows close and as many open at once. The view was held for a column that is gone.
    @Test func aHeldViewEndsAlsoWhenAnotherColumnComes() {
        var s = strip(1, 2, 3, focused: 1)
        s.center()
        check(close(s.offset, -0.25))
        s.sync(windows: [2, 3, 9], focused: 2, portrait: false)
        check(s.order == [9, 2, 3] || s.order == [2, 9, 3])
        check(s.offset >= 0 && s.focusedWindow == 2)
    }

    @Test func widthsNobodyChoseFollowTheDisplay() {
        var s = ColumnStrip(order: [1, 2, 3], portrait: true)
        check(s.shares == [1, 1, 1])
        s.focus(2); s.resize(by: -0.4)
        s.sync(windows: [1, 2, 3], focused: 2, portrait: false)
        check(close(s.shares, [0.5, 0.6, 0.5]) && s.columns.map(\.hasOwnWidth) == [false, true, false])
        s.sync(windows: [1, 2, 3], focused: 2, portrait: true)
        check(close(s.shares, [1, 0.6, 1]))
    }

    @Test func aWindowThatReplacesTheFocusedOneTakesItsPlace() {
        for next in [1, 9] as [UInt64] {
            var both = strip(1, 2, 3, focused: 2), closeFirst = both, openFirst = both
            both.sync(windows: [1, 3, 9], focused: next, portrait: false)
            closeFirst.sync(windows: [1, 3], focused: 1, portrait: false)
            closeFirst.sync(windows: [1, 3, 9], focused: next, portrait: false)
            openFirst.sync(windows: [1, 2, 3, 9], focused: 2, portrait: false)
            openFirst.sync(windows: [1, 3, 9], focused: next, portrait: false)
            check(both.order == [1, 9, 3] && closeFirst.order == [1, 9, 3] && openFirst.order == [1, 9, 3])
        }
        var s = strip(1, 2, 3, focused: 1)
        s.sync(windows: [1, 2, 3, 9], focused: 3, portrait: false) // The focus moved on before 9 opened
        check(s.order == [1, 2, 3, 9])
    }
}
