import CoreGraphics
import Foundation
import Testing
@testable import Strip

// Windows are numbers. `strip(1, 2, 3)` has them side by side at half the screen each, the first one focused.
private func strip(_ windows: UInt64..., focused: UInt64? = nil, portrait: Bool = false) -> ColumnStrip {
    ColumnStrip(order: windows, focused: focused, portrait: portrait)
}

extension ColumnStrip {
    var stacks: [[UInt64]] { columns.map(\.windows) }
    var shares: [Double] { columns.map(\.width) }
}

/// `#expect` for conditions that edit the strip, which the macro cannot take apart.
private func check(_ condition: Bool, at location: SourceLocation = #_sourceLocation) {
    #expect(condition, sourceLocation: location)
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-5 }
private func close(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { close($0, $1) } }

private let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)

/// A screen with a menu bar of 25 points, outer gaps of 8 and inner gaps of 10.
func screen(_ frame: CGRect = laptop, others: [CGRect] = [], dock: CGFloat = 0, clips: Bool = false) -> StripScreen {
    let visible = CGRect(x: frame.minX + dock, y: frame.minY + 25, width: frame.width - dock, height: frame.height - 25)
    return StripScreen(frame: frame, visible: visible, area: visible.insetBy(dx: 8, dy: 8), others: others, clipsWindows: clips, columnGap: 10, stackGap: 10)
}

/// Chrome, QQ, which gets no narrower than 820, and WeChat, on a screen 1506 points wide inside its gaps.
@Suite struct ColumnsCutOffAtTheEdgeToAnotherDisplay {
    private static let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private static let left = CGRect(x: -1920, y: 0, width: 1920, height: 900), right = CGRect(x: 1512, y: 0, width: 1920, height: 900)
    private static let limits: [UInt64: CGSize] = [2: CGSize(width: 820, height: 0)]

    private func screen(_ others: [CGRect], clips: Bool = true) -> StripScreen {
        let visible = CGRect(x: 0, y: 33, width: 1512, height: 949)
        return StripScreen(frame: Self.frame, visible: visible, area: visible.insetBy(dx: 3, dy: 3), others: others, clipsWindows: clips, columnGap: 2, stackGap: 2)
    }

    /// How much of each window shows, zero for a parked one.
    private func shown(_ s: ColumnStrip, _ screen: StripScreen) -> [Int] {
        s.placements(on: screen).map { $0.isParked ? 0 : Int($0.frame.intersection(screen.frame).width.rounded()) }
    }

    private func parked(_ s: ColumnStrip, _ screen: StripScreen) -> [Bool] { s.placements(on: screen).map(\.isParked) }

    private func fine(_ s: ColumnStrip, windows: Set<UInt64>, limits: [UInt64: CGSize] = [:], on screen: StripScreen, at location: SourceLocation = #_sourceLocation) {
        let problem = problem(s, windows: windows, limits: limits, on: screen)
        #expect(problem == nil, "\(problem ?? "")", sourceLocation: location)
    }

    @Test(arguments: [[], [right], [left], [left, right]]) func thereAndBack(_ others: [CGRect]) {
        let on = screen(others)
        var s = strip(1, 2, 3)
        s.fit(on: on, minimumSizes: Self.limits)
        var seen = [shown(s, on)]
        for direction in [StripDirection.right, .right, .left, .left] {
            s.focus(direction)
            fine(s, windows: [1, 2, 3], limits: Self.limits, on: on)
            seen.append(shown(s, on))
        }
        // The one with the focus is whole, and the next one shows all that fits, also over the edge to the other display
        #expect(seen == [[752, 755, 0], [687, 820, 0], [0, 755, 752], [0, 820, 687], [752, 755, 0]])
    }

    @Test func whereWindowsShowOnBothDisplaysNoneHangsOver() {
        let on = screen([Self.left, Self.right], clips: false)
        var s = strip(1, 2, 3)
        s.fit(on: on, minimumSizes: Self.limits)
        #expect(shown(s, on) == [752, 0, 0])
        s.focus(.right)
        #expect(shown(s, on) == [0, 820, 0])
    }

    @Test func withLessThanAPartToSpareItIsParked() {
        let on = screen([Self.right])
        func isParked(_ share: Double) -> Bool {
            // The second is 1000 wide and begins so that this share of it is left of the display's edge
            var s = strip(1, 2)
            let first = 1512 - 3 - 1000 * share - 2
            s.fit(on: on, minimumSizes: [1: CGSize(width: first, height: 0), 2: CGSize(width: 1000, height: 0)])
            s.resize(by: -0.3)
            return parked(s, on)[1]
        }
        check(!isParked(0.56) && !isParked(0.52) && isParked(0.505) && isParked(0.5) && isParked(0.3))
    }

    @Test func aColumnAloneInViewGoesToTheMiddle() {
        // 1 has 800 points. Beside it are 704 of the 1400 that 2 has: half, so 2 is parked
        let on = screen([Self.right])
        var s = strip(1, 2)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 800, height: 0), 2: CGSize(width: 1400, height: 0)])
        check(parked(s, on) == [false, true])
        check(abs(s.placements(on: on)[0].frame.midX - 756) < 0.01)
        // And back from there
        s.focus(.right)
        fine(s, windows: [1, 2], on: on)
        s.focus(.left)
        check(abs(s.placements(on: on)[0].frame.midX - 756) < 0.01)
        // At a free edge it stays, and the next one hangs over
        s.fit(on: screen([]), minimumSizes: [1: CGSize(width: 800, height: 0), 2: CGSize(width: 1400, height: 0)])
        check(!parked(s, screen([]))[1])
    }

    @Test func theColumnAtTheOtherSideFillsTheScreenFirst() {
        // Coming from the right, 2 stands at the left with 3 parked beside it. 1 can fill what is empty
        let on = screen([Self.left, Self.right])
        let limits: [UInt64: CGSize] = [2: CGSize(width: 800, height: 0), 3: CGSize(width: 1400, height: 0)]
        var s = strip(1, 2, 3, focused: 3)
        s.fit(on: on, minimumSizes: limits)
        s.focus(.left)
        fine(s, windows: [1, 2, 3], limits: limits, on: on)
        #expect(shown(s, on) == [707, 800, 0])
    }

    /// Too tall for the screen, a stack shows as several columns, and the last one is centred. When its window goes, nothing of that
    /// is left, though the others show as one column then.
    @Test func aCenteredPieceOfAStackThatGoesIsNotCenteredAnyMore() {
        let on = StripTests.screen(Self.frame), limits = Dictionary(uniqueKeysWithValues: ([5, 2, 4, 3] as [UInt64]).map { ($0, CGSize(width: 0, height: 300)) })
        for leaving in [[4, 3], [3]] as [Set<UInt64>] {
            var s = ColumnStrip(order: [5, 2, 4, 3, 10], focused: 2, portrait: false)
            for window in [2, 4, 3] as [UInt64] { s.focus(window); s.join(.left) }
            #expect(s.stacks == [[5, 2, 4, 3], [10]])
            s.fit(on: on, minimumSizes: limits)
            #expect(s.columns.map(\.windows) == [[5, 2, 4], [3], [10]], "\(s.stacks)")
            s.focus(3); s.center()
            s.sync(windows: ([5, 2, 4, 3, 10] as [UInt64]).filter { !leaving.contains($0) }, away: leaving, focused: 2, portrait: false)
            s.fit(on: on, minimumSizes: limits)
            #expect(abs(s.offset) < 1e-6, "\(leaving): \(s.offset) \(s.stacks)")
        }
    }

    @Test func aViewTheUserCenteredStays() {
        let on = screen([Self.left, Self.right])
        var s = strip(1, 2, 3)
        s.fit(on: on, minimumSizes: Self.limits)
        s.focus(.right); s.center()
        check(abs(s.placements(on: on)[1].frame.midX - 756) < 0.01)
        check(parked(s, on) == [true, false, true]) // 344 of their 752 points would be here
        s.focus(.right)
        #expect(shown(s, on) == [0, 755, 752])
    }

    /// The mouse makes the second one wider until too little of the third would be here. Nothing jumps until it lets go.
    @Test func theViewStaysWhileTheMouseHasAnEdge() {
        let on = screen([Self.right])
        var s = strip(1, 2, 3, focused: 1)
        s.fit(on: on, minimumSizes: [2: CGSize(width: 1400, height: 0)])
        s.moveEdge(.right, of: 1, by: -0.1) // 1 has 0.4, and 2 is parked beside it only once 1 is wide enough
        s.fit(on: on, minimumSizes: [2: CGSize(width: 1400, height: 0)], holdsView: true)
        let left = s.placements(on: on)[0].frame.minX
        for _ in 0 ..< 10 {
            s.moveEdge(.right, of: 1, by: 0.02)
            s.fit(on: on, minimumSizes: [2: CGSize(width: 1400, height: 0)], holdsView: true)
            #expect(abs(s.placements(on: on)[0].frame.minX - left) < 0.01)
        }
        #expect(parked(s, on) == [false, true, true])
        s.fit(on: on, minimumSizes: [2: CGSize(width: 1400, height: 0)])
        #expect(abs(s.placements(on: on)[0].frame.midX - 756) < 0.01)
        // From the middle it doesn't jump back when the mouse takes the edge again
        s.fit(on: on, minimumSizes: [2: CGSize(width: 1400, height: 0)], holdsView: true)
        #expect(abs(s.placements(on: on)[0].frame.midX - 756) < 0.01)
    }

    @Test func aSmallestSizeLearntLateKeepsTheFocusedOneInPlace() {
        let on = screen([Self.right])
        var s = strip(1, 2, 3)
        s.fit(on: on, minimumSizes: [:])
        #expect(shown(s, on) == [752, 752, 0])
        let before = s.placements(on: on)[0].frame
        s.fit(on: on, minimumSizes: Self.limits)
        check(s.placements(on: on)[0].frame == before && shown(s, on) == [752, 755, 0])
        let settled = s
        s.fit(on: on, minimumSizes: Self.limits)
        check(s == settled)
    }

    @Test func aWideOneLeavesAndComesBack() {
        let on = screen([Self.left, Self.right])
        var s = strip(1, 2, 3, focused: 2)
        s.fit(on: on, minimumSizes: Self.limits)
        s.sync(windows: [1, 3], away: [2], focused: 1, portrait: false)
        #expect(shown(s, on) == [752, 752])
        s.sync(windows: [1, 2, 3], focused: 2, portrait: false)
        s.fit(on: on, minimumSizes: Self.limits)
        #expect(shown(s, on)[1] == 820 && s.stacks == [[1], [2], [3]])
        fine(s, windows: [1, 2, 3], limits: Self.limits, on: on)
        s.remove(2)
        #expect(shown(s, on) == [752, 752])
    }

    @Test func wideOnesBesideEachOtherAndAlone() {
        let on = screen([Self.left, Self.right]), limits: [UInt64: CGSize] = [1: CGSize(width: 820, height: 0), 2: CGSize(width: 900, height: 0)]
        var s = strip(1, 2)
        s.fit(on: on, minimumSizes: limits)
        #expect(shown(s, on) == [820, 687])
        s.focus(.right)
        #expect(shown(s, on) == [607, 900])
        s.remove(1)
        #expect(shown(s, on) == [1506])
    }

    @Test func uprightDisplay() {
        // New columns take all of its width, so the neighbours are parked. Narrow ones hang over
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let on = StripScreen(frame: frame, visible: frame, area: frame, others: [CGRect(x: 1080, y: 0, width: 1512, height: 982)], clipsWindows: true, columnGap: 0, stackGap: 0)
        var s = strip(1, 2, portrait: true)
        s.fit(on: on, minimumSizes: [:])
        check(parked(s, on) == [false, true])
        s.resize(by: -0.55); s.focus(.right); s.resize(by: -0.4); s.focus(.left)
        #expect(shown(s, on) == [486, 594])
        fine(s, windows: [1, 2], on: on)
    }
}

@Suite struct WindowsComingAndGoing {
    @Test func aNewWindowIsAColumnRightOfTheFocusedOneAndNoOtherChangesSize() {
        var s = strip(1, 2, 3, focused: 2)
        s.resize(by: 0.1)
        check(s.add(4, portrait: false))
        check(s.stacks == [[1], [2], [4], [3]])
        check(close(s.shares, [0.5, 0.6, 0.5, 0.5]))
        check(s.focusedWindow == 4)
    }

    @Test func aNewWindowBesideAStackDoesNotJoinIt() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        s.add(4, portrait: false)
        check(s.stacks == [[1, 2], [4], [3]])
    }

    @Test func aWindowCanComeWithoutTakingFocusOrMovingTheView() {
        var s = strip(1, 2, 3, focused: 2)
        let offset = s.offset
        s.add(4, portrait: false, focus: false)
        check(s.stacks == [[1], [2], [4], [3]])
        check(s.focusedWindow == 2 && s.offset == offset)
    }

    @Test func onAnUprightDisplayANewWindowGoesBelowOneThatIsAlone() {
        for passes in [false, true] {
            var s = strip(1, 2, focused: 1, portrait: true)
            func open(_ window: UInt64) {
                if passes { s.sync(windows: s.order + [window], focused: window, portrait: true) } else { s.add(window, portrait: true) }
            }
            open(3)
            check(s.stacks == [[1, 3], [2]] && s.focusedWindow == 3)
            open(4) // No third one
            check(s.stacks == [[1, 3], [4], [2]] && s.focusedWindow == 4)
            open(5)
            check(s.stacks == [[1, 3], [4, 5], [2]] && s.focusedWindow == 5)
            check(s.shares == [1, 1, 1])
        }
    }

    @Test func onAnUprightDisplaySeveralNewWindowsStandInPairs() {
        var s = strip(1, portrait: true)
        s.sync(windows: [1, 2, 3, 4, 5], focused: 1, portrait: true)
        check(s.stacks == [[1, 2], [3, 4], [5]] && s.focusedWindow == 1 && s.offset == 0)
        var empty = ColumnStrip()
        empty.sync(windows: [1, 2, 3], focused: 3, portrait: true)
        check(empty.stacks == [[1, 2], [3]] && empty.focusedWindow == 3)
    }

    @Test func onAnUprightDisplayANewWindowKeepsItsOwnColumnWhereItHasTo() {
        // It brings a width, somebody says where it goes, or the one that was focused has left with its column
        var s = strip(1, 2, focused: 1, portrait: true)
        s.add(3, width: 0.5, portrait: true)
        check(s.stacks == [[1], [3], [2]])
        s.focus(1)
        s.add(4, portrait: true, alone: true)
        check(s.stacks == [[1], [4], [3], [2]])
        s.sync(windows: [1, 3, 2, 5], focused: 5, portrait: true)
        check(s.stacks == [[1], [5], [3], [2]])
        // Of a stack one stays, and that is where the person was
        s = strip(1, 2, portrait: true)
        s.sync(windows: [1, 2, 3], focused: 3, portrait: true)
        s.sync(windows: [1, 2, 4], focused: 4, portrait: true)
        check(s.stacks == [[1, 4], [2]])
        // The other one of a pair only floats, and its place is kept
        s = strip(1, portrait: true)
        s.add(2, portrait: true)
        s.sync(windows: [1, 3], away: [2], focused: 3, portrait: true)
        s.sync(windows: [1, 2, 3], focused: 3, portrait: true)
        check(s.stacks == [[1, 2], [3]])
        // Too tall for one column
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let on = StripScreen(frame: frame, visible: frame, area: frame, others: [], clipsWindows: true, columnGap: 0, stackGap: 0)
        s = strip(1, 2, portrait: true)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 300, height: 1900)])
        s.add(3, portrait: true)
        check(s.stacks == [[1], [3], [2]])
    }

    @Test func aWindowIsNeverAddedTwice() {
        var s = strip(1, 2)
        let before = s
        check(!s.add(2, portrait: false))
        check(s == before)
    }

    @Test func newColumnsAreHalfWideOnLandscapeAndFullOnPortrait() {
        var landscape = ColumnStrip(), portrait = ColumnStrip(), brought = ColumnStrip()
        landscape.add(1, portrait: false)
        portrait.add(1, portrait: true)
        brought.add(1, width: 0.7, portrait: false)
        check(landscape.shares == [0.5] && portrait.shares == [1] && brought.shares == [0.7])
        check(strip(1, 2, portrait: true).shares == [1, 1])
    }

    @Test func removingTheFocusedColumnFocusesTheOneThatTakesItsPlace() {
        var s = strip(1, 2, 3, focused: 2)
        check(s.remove(2))
        check(s.focusedWindow == 3)
        s.remove(3)
        check(s.focusedWindow == 1)
        s.remove(1)
        check(s == ColumnStrip() && s.focusedWindow == nil && s.focusedColumn == nil && s.order.isEmpty)
        check(!s.remove(1))
    }

    @Test func removingCanNameTheNextFocus() {
        var s = strip(1, 2, 3, 4, focused: 4)
        s.remove(4, focusing: 1)
        check(s.focusedWindow == 1 && s.offset == 0)
    }

    @Test func removingAColumnLeftOfTheFocusedOneLeavesThePictureAlone() {
        var s = strip(1, 2, 3, 4, 5, focused: 4)
        check(close(s.offset, 1))
        s.remove(1)
        check(close(s.offset, 0.5)) // Everything moved left by half a screen, and so did the view
        check(s.focusedWindow == 4)
    }

    @Test func removingFromAStackKeepsTheColumn() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        s.remove(2)
        check(s.stacks == [[1], [3]] && s.focusedWindow == 1)
    }

    @Test func syncDropsWhatIsGoneAndAddsWhatIsNewInOrder() {
        var s = strip(1, 2, 3, focused: 2)
        s.useNextWidth()
        check(s.sync(windows: [1, 2, 7, 8, 7], focused: 8, portrait: false))
        check(s.stacks == [[1], [2], [7], [8]])
        check(close(s.shares, [0.5, 2.0 / 3, 0.5, 0.5]))
        check(s.focusedWindow == 8)
        let settled = s
        check(!s.sync(windows: [8, 7, 2, 1], focused: 8, portrait: false)) // The strip's order wins
        check(s == settled)
        s.sync(windows: [], focused: nil, portrait: false)
        check(s.isEmpty)
    }

    /// The focus is mostly still on its way to a window that opens.
    @Test func syncShowsANewWindowBesideTheFocusedOneIfItFits() {
        var strip = ColumnStrip(order: [1, 2, 3], focused: 3, portrait: false)
        #expect(strip.offset == 0.5)
        strip.sync(windows: [1, 2, 3, 4, 5], focused: 3, portrait: false)
        #expect(strip.offset == 1 && strip.focusedWindow == 3)
        let shown = strip
        strip.sync(windows: [1, 2, 3, 4, 5], focused: 3, portrait: false)
        #expect(strip == shown)
        strip.sync(windows: [1, 2, 3, 4, 5], focused: 4, portrait: false)
        #expect(strip.offset == 1)
        // No room beside it, or in the middle because the user wants it there
        for prepare in [{ $0.toggleFullWidth(portrait: false) }, { $0.center() }] as [(inout ColumnStrip) -> Bool] {
            _ = prepare(&strip)
            let offset = strip.offset
            strip.sync(windows: [1, 2, 3, 4, 5, 6], focused: 4, portrait: false)
            #expect(strip.offset == offset)
            strip.sync(windows: [1, 2, 3, 4, 5], focused: 4, portrait: false)
            if strip.isFullWidth(4) { strip.toggleFullWidth(portrait: false) }
        }
    }

    @Test func syncWithAWindowThatIsNotInTheStripKeepsTheFocus() {
        var s = strip(1, 2, focused: 2)
        check(!s.sync(windows: [1, 2], focused: 99, portrait: false)) // A floating window has focus
        check(s.focusedWindow == 2)
    }

    @Test func renumberKeepsEverythingButTheIds() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        s.resizeHeight(by: 0.2)
        s.center()
        var renamed = s
        renamed.renumber { $0 == 1 ? 2 : $0 == 2 ? 1 : $0 } // Swapped ids do not get mixed up
        check(renamed.stacks == [[2, 1], [3]] && renamed.focusedWindow == 1 && renamed.offset == s.offset)
        renamed.renumber { $0 == 1 ? 2 : $0 == 2 ? 1 : $0 }
        check(renamed == s)
        renamed.renumber { $0 == 3 ? nil : 5 } // One gone, two that claim the same id
        check(renamed.order == [5])
    }

    @Test func renumberDoesNotConfuseAWindowThatLeftWithItsIdsNewOwner() {
        var s = strip(1, 2, 3, focused: 1)
        s.center()
        s.renumber { $0 == 1 ? nil : $0 == 3 ? 1 : $0 }
        check(s.order == [2, 1])
        s.focus(1)
        check(close(s.offset, 0)) // Shown, but not centred like the 1 that left
    }
}

@Suite struct FocusAndView {
    @Test func focusStopsAtTheEnds() {
        var s = strip(1, 2, 3)
        check(!s.focus(.left))
        check(s.focus(.right) && s.focus(.right) && !s.focus(.right))
        check(s.focusedWindow == 3)
        check(s.focusFirstColumn() && s.focusedWindow == 1 && !s.focusFirstColumn())
        check(s.focusLastColumn() && s.focusedWindow == 3 && !s.focusLastColumn())
        check(!s.focus(99) && s.focus(2) && !s.focus(2))
    }

    @Test func aStackRemembersItsWindow() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        check(s.focus(.up) && !s.focus(.up) && s.focusedWindow == 1)
        s.focus(.right)
        check(!s.focus(.up) && !s.focus(.down))
        s.focus(.left)
        check(s.focusedWindow == 1)
        check(s.focus(.down) && !s.focus(.down) && s.focusedWindow == 2)
    }

    @Test func theViewMovesOnlyAsFarAsNeeded() {
        var s = strip(1, 2, 3, 4)
        check(s.offset == 0)
        s.focus(.right)
        check(s.offset == 0) // Two halves fit
        s.focus(.right)
        check(close(s.offset, 0.5)) // Just until the third is in
        s.focus(.left)
        check(close(s.offset, 0.5)) // The second is still in view
        s.focus(.left)
        check(close(s.offset, 0))
    }

    @Test func aWindowAloneFillsTheScreenAndKeepsItsOwnWidthForLater() {
        var s = strip(1)
        check(s.fillsScreen && s.offset == 0 && s.shares == [0.5])
        check(s.placements(on: screen())[0].frame == screen().area)
        s.add(2, portrait: false)
        check(!s.fillsScreen && s.offset == 0 && s.shares == [0.5, 0.5]) // Side by side, nothing left empty
        s.focus(1); s.resize(by: 0.2)
        s.remove(2)
        check(s.fillsScreen && close(s.shares, [0.7]) && s.placements(on: screen())[0].frame == screen().area)
        s.add(3, portrait: false)
        check(close(s.shares, [0.7, 0.5]))
        // Also when the view was held by a centred column before
        s = strip(1, 2, 3, focused: 2)
        s.center()
        s.focus(.left)
        s.sync(windows: [1], focused: 1, portrait: false)
        check(s.offset == 0)
    }

    @Test func aStackAloneFillsToo() {
        var s = strip(1, 2, focused: 2)
        s.join(.left)
        check(s.stacks == [[1, 2]] && s.fillsScreen && s.shares == [0.5])
        check(s.placements(on: screen()).allSatisfy { $0.frame.minX == 8 && $0.frame.width == 1424 })
        s.takeOut(.right)
        check(s.shares == [0.5, 0.5])
    }

    @Test func aWidthAskedForWhileAloneCounts() {
        var s = strip(1)
        check(!s.resize(by: 0.1) && s.fillsScreen && s.shares == [0.5]) // It cannot get wider than it looks
        check(s.resize(by: -0.2) && !s.fillsScreen && close(s.shares, [0.8])) // From what one sees, not from a half
        check(close(s.offset, -0.1)) // In the middle
        check(s.useNextWidth() && s.shares == [1] && s.useNextWidth() && s.shares == [1.0 / 3])
        s.add(2, portrait: false)
        check(s.shares == [1.0 / 3, 0.5])
        s.remove(2)
        check(s.fillsScreen && s.shares == [1.0 / 3]) // Alone again: it fills until asked again
        check(s.useNextWidth() && s.shares == [1.0 / 3] && !s.fillsScreen) // The next after full is a third
        // Another window in its place starts afresh
        s.sync(windows: [5], focused: 5, portrait: false)
        check(s.fillsScreen)
    }

    @Test func fullWidthAloneGoesBetweenFillingAndItsOwnWidth() {
        var s = strip(1)
        check(s.toggleFullWidth(portrait: false) && !s.fillsScreen && s.shares == [0.5] && close(s.offset, -0.25))
        check(s.toggleFullWidth(portrait: false) && s.fillsScreen && s.shares == [0.5])
        s.add(2, portrait: false)
        check(s.shares == [0.5, 0.5])
        s.toggleFullWidth(portrait: false)
        s.remove(1)
        check(s.columns[0].isExpanded && s.toggleFullWidth(portrait: false) && s.shares == [0.5] && !s.columns[0].isExpanded)
    }

    @Test func centredColumnStaysInTheMiddleAndTheViewHoldsAfterwards() {
        var s = ColumnStrip(order: [1, 2, 3, 4], focused: 2, portrait: false)
        for window in 1 ... 4 { s.focus(UInt64(window)); s.useNextWidth(); s.useNextWidth(); s.useNextWidth() } // A third each
        s.focus(3)
        check(s.center())
        check(close(s.offset, 2.0 / 3 + 1.0 / 6 - 0.5))
        check(!s.center())
        s.resize(by: 0.1)
        check(close(s.offset, 2.0 / 3 + (1.0 / 3 + 0.1) / 2 - 0.5)) // Still centred
        s.resize(by: -0.1)
        let held = s.offset
        s.focus(.left)
        check(close(s.offset, held)) // The neighbour is in view, so nothing moves
        s.focus(.left)
        check(close(s.offset, 0))
    }

    @Test func theFirstColumnCanBeCentred() {
        var s = strip(1, 2, 3)
        s.center()
        check(close(s.offset, -0.25))
    }
}

@Suite struct Moving {
    @Test func columnsSwapWithTheirNeighbour() {
        var s = strip(1, 2, 3)
        check(!s.moveColumn(.left))
        check(s.moveColumn(.right) && s.order == [2, 1, 3] && s.focusedWindow == 1)
        check(!s.moveColumn(.up) && !s.moveColumn(.down))
        s.focus(3)
        check(!s.moveColumn(.right))
    }

    @Test func aStackMovesWhole() {
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        s.moveColumn(.right)
        check(s.stacks == [[3], [1, 2]] && s.focusedWindow == 2)
    }

    @Test func windowsMoveWithinAStack() {
        var s = strip(1, 2, 3, focused: 2)
        check(!s.moveInStack(.up)) // Alone
        s.join(.left)
        check(s.moveInStack(.up) && s.stacks == [[2, 1], [3]] && s.focusedWindow == 2)
        check(!s.moveInStack(.up) && !s.moveInStack(.left))
        check(s.moveInStack(.down) && !s.moveInStack(.down))
    }

    @Test func joiningPutsTheWindowAtTheBottomOfTheNeighbour() {
        var s = strip(1, 2, 3, focused: 2)
        s.focus(1); s.useNextWidth()
        s.focus(2)
        check(!s.join(.up))
        check(s.join(.left) && s.stacks == [[1, 2], [3]] && s.focusedWindow == 2)
        check(close(s.shares, [2.0 / 3, 0.5])) // The neighbour keeps its width
        check(!s.join(.left))
        check(s.join(.right) && s.stacks == [[1], [3, 2]]) // Only the window goes, not the stack
        check(!s.join(.right))
    }

    @Test func takingOutMakesAColumnAsWideAsTheStack() {
        var s = strip(1, 2, 3, focused: 2)
        check(!s.takeOut(.left)) // Not in a stack
        s.join(.left)
        s.useNextWidth()
        var left = s
        check(left.takeOut(.left) && left.stacks == [[2], [1], [3]] && left.focusedWindow == 2)
        check(close(left.shares, [2.0 / 3, 2.0 / 3, 0.5]))
        check(s.takeOut(.right) && s.stacks == [[1], [2], [3]])
    }

    @Test func moveDoesWhatTheShortcutsPromise() {
        var s = strip(1, 2, 3, focused: 2)
        check(s.move(.right) && s.order == [1, 3, 2]) // Alone: swaps places
        check(!s.move(.right) && !s.move(.up))
        s.join(.left)
        check(s.move(.up) && s.stacks == [[1], [2, 3]])
        check(s.move(.right) && s.stacks == [[1], [3], [2]]) // Stacked: leaves into its own column
    }

    @Test func flattenGivesEveryWindowAColumnAndKeepsTheFocusedOneInPlace() {
        var s = strip(1, 2, 3, 4, 5, focused: 2)
        s.join(.left)
        s.focus(4)
        s.join(.left)
        s.focus(5)
        check(s.stacks == [[1, 2], [3, 4], [5]] && close(s.offset, 0.5))
        check(s.flatten())
        check(s.stacks == [[1], [2], [3], [4], [5]] && s.focusedWindow == 5)
        check(close(s.offset, 1.5)) // It was at the right edge and still is
        check(s.shares == [0.5, 0.5, 0.5, 0.5, 0.5])
        check(!s.flatten())
    }

    @Test func everyCommandLeavesAnEmptyStripAlone() {
        var s = ColumnStrip()
        check(!s.center() && !s.flatten() && !s.useNextWidth() && !s.resize(by: 0.1) && !s.resizeHeight(by: 0.1))
        check(!s.toggleFullWidth(portrait: false) && !s.focusFirstColumn() && !s.focusLastColumn())
        for direction in StripDirection.allCases {
            check(!s.focus(direction) && !s.move(direction) && !s.join(direction) && !s.takeOut(direction))
        }
        check(s == ColumnStrip() && s.placements(on: screen()).isEmpty)
    }
}

@Suite struct Sizes {
    @Test func nextWidthGoesRound() {
        var s = strip(1, 2)
        var seen: [Double] = []
        for _ in 0 ..< 5 { s.useNextWidth(); seen.append(s.shares[0]) }
        check(seen == [2.0 / 3, 1, 1.0 / 3, 0.5, 2.0 / 3])
        check(s.shares[1] == 0.5)
    }

    @Test func nextWidthFromAWidthOfOnesOwnIsTheNextWiderOne() {
        var s = strip(1, 2)
        s.resize(by: 0.05)
        s.useNextWidth()
        check(s.shares[0] == 2.0 / 3)
        s = strip(1, 2)
        s.resize(by: 0.1); s.resize(by: -0.1); s.useNextWidth() // Rounding is no width of one's own
        check(s.shares[0] == 2.0 / 3)
    }

    @Test func resizingChangesOnlyThisColumnAndStopsAtTheLimits() {
        var s = strip(1, 2, 3, focused: 2)
        check(s.resize(by: 0.2) && close(s.shares, [0.5, 0.7, 0.5]))
        check(s.resize(by: 5) && s.shares == [0.5, 1, 0.5] && !s.resize(by: 0.1))
        check(s.resize(by: -5) && s.shares == [0.5, ColumnStrip.minimumWidth, 0.5] && !s.resize(by: -0.1))
        check(!s.resize(by: .nan) && !s.resize(by: .infinity))
    }

    @Test func fullWidthAndBack() {
        var s = strip(1, 2)
        s.resize(by: 0.13)
        let before = s
        check(s.toggleFullWidth(portrait: false) && s.shares == [1, 0.5] && s.columns[0].isExpanded)
        check(s.toggleFullWidth(portrait: false) && s == before)
        // The next width after full is the narrowest, and there is nothing to go back to
        s.toggleFullWidth(portrait: false)
        s.useNextWidth()
        check(s.shares[0] == 1.0 / 3 && !s.columns[0].isExpanded)
    }

    @Test func aColumnThatWasAlwaysFullGoesToTheWidthOfANewOne() {
        var s = strip(1, portrait: true)
        check(!s.toggleFullWidth(portrait: true) && s.shares == [1])
        check(s.toggleFullWidth(portrait: false) && s.shares == [0.5])
    }

    @Test func heightsStayWithinTheStack() {
        var s = strip(1, 2, 3, focused: 2)
        check(!s.resizeHeight(by: 0.1)) // Alone
        s.join(.left)
        check(s.resizeHeight(by: 0.25))
        let heights = s.placements(on: screen()).map(\.frame.height)
        check(close(heights[0], 859 * 0.25 - 5) && close(heights[1], 859 * 0.75 - 5) && heights[2] == 859)
        s.resizeHeight(by: 9)
        check(s.placements(on: screen()).allSatisfy { $0.frame.height > 0 })
        s.takeOut(.right)
        check(s.placements(on: screen()).allSatisfy { $0.frame.height == 859 })
    }
}

@Suite struct OrderAndSaving {
    private var used: ColumnStrip {
        var s = strip(1, 2, 3, 4, 5, focused: 2)
        s.join(.left)
        s.resizeHeight(by: 0.1)
        s.toggleFullWidth(portrait: false)
        s.focus(4)
        s.join(.right)
        s.resize(by: 0.07)
        s.center()
        return s
    }

    @Test func aPlainOrderBecomesColumnsAndComesBack() {
        let s = ColumnStrip(order: [3, 1, 2, 1], focused: 1, portrait: false)
        check(s.stacks == [[3], [1], [2]] && s.order == [3, 1, 2] && s.focusedWindow == 1)
        check(ColumnStrip(order: [], portrait: false) == ColumnStrip())
        check(ColumnStrip(order: [4, 5], focused: 9, portrait: false).focusedWindow == 4)
    }

    @Test func turningScrollingOffAndOnLosesNothing() {
        check(used.stacks == [[1, 2], [3], [5, 4]])
        check(ColumnStrip(order: used.order, portrait: false, resuming: used) == used)
        let turned = ColumnStrip(order: used.order, focused: used.focusedWindow, portrait: true, resuming: used)
        check(turned.arrangement == used.arrangement && turned.focusedWindow == used.focusedWindow)
    }

    @Test func whatChangedMeanwhileOnlyChangesItself() {
        // 6 is new, 3 is gone, 5 and 4 swapped, and 6 now stands between 1 and 2.
        let s = ColumnStrip(order: [1, 6, 2, 4, 5], focused: 5, portrait: false, resuming: used)
        check(s.stacks == [[1], [6], [2], [4, 5]] && s.focusedWindow == 5)
        check(close(s.shares, [1, 0.5, 1, 0.57]))
    }

    @Test func savedStripsReadBackTheSame() throws {
        var held = used
        held.focus(3)
        var alone = strip(1)
        alone.toggleFullWidth(portrait: false)
        for s in [used, held, ColumnStrip(), strip(1), alone, strip(1, 2, 3, focused: 3)] {
            #expect(try JSONDecoder().decode(ColumnStrip.self, from: JSONEncoder().encode(s)) == s)
        }
    }

    @Test func theFileFormat() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var s = strip(1, 2, 3, focused: 2)
        s.join(.left)
        s.toggleFullWidth(portrait: false)
        #expect(String(decoding: try encoder.encode(s), as: UTF8.self) == """
        {"columns":[{"focused":1,"width":1,"widthBefore":0,"windows":[1,2]},{"focused":0,"windows":[3]}],\
        "focusedColumn":0,"offset":0}
        """)
    }

    private static let odd: [(String, [[UInt64]], [Double], UInt64)] = [
        // An older file with less, a later one with more
        (#"{"columns":[{"windows":[1]},{"windows":[2,3]}]}"#, [[1], [2, 3]], [0.5, 0.5], 1),
        (#"{"columns":[{"windows":[1],"width":0.4,"tint":"red"}],"offset":0,"pins":{"left":1}}"#, [[1]], [0.4], 1),
        // Broken values, each on its own
        (#"{"columns":[{"windows":[1],"width":"wide"},7,{"width":1},{"windows":[]},{"windows":[2,"x",1]}],"focusedColumn":4}"#, [[1], [2]], [0.5, 0.5], 2),
        (#"{"columns":[{"windows":[1],"width":-3},{"windows":[2],"width":90,"widthBefore":-1}],"focusedColumn":-7,"offset":1e300,"view":"sideways"}"#, [[1], [2]], [0.5, 1], 1),
        (#"{"columns":[{"windows":[1,2],"focused":9,"heights":[-1,0]}],"offset":"left"}"#, [[1, 2]], [0.5], 1),
    ]

    @Test(arguments: odd)
    func brokenOrOtherVersionsKeepWhatCanBeRead(json: String, stacks: [[UInt64]], widths: [Double], focused: UInt64) throws {
        let s = try JSONDecoder().decode(ColumnStrip.self, from: Data(json.utf8))
        check(s.stacks == stacks && s.shares == widths && s.focusedWindow == focused)
        check(problem(s, windows: Set(stacks.joined()), on: screen()) == nil)
    }

    @Test(arguments: ["{}", "[]", "7", "null", #""strip""#, #"{"columns":null}"#, #"{"columns":{"windows":[1]}}"#])
    func garbageIsAnEmptyStrip(json: String) throws {
        // As a field of the settings it must not take them down with it.
        struct Settings: Decodable { let scrolling: ColumnStrip }
        #expect(try JSONDecoder().decode(ColumnStrip.self, from: Data(json.utf8)) == ColumnStrip())
        #expect(try JSONDecoder().decode(Settings.self, from: Data(#"{"scrolling":\#(json)}"#.utf8)).scrolling == ColumnStrip())
    }
}

@Suite struct Frames {
    @Test func gapsAreThoseOfTheOtherLayouts() {
        // As the engine's layoutTiles: each window gets its share of the area and gives up half a gap to a neighbour.
        var s = strip(1, 2, 3, focused: 2)
        s.focus(3)
        s.join(.left)
        let frames = s.placements(on: screen())
        check(frames.map(\.window) == [1, 2, 3])
        check(frames.map(\.frame) == [
            CGRect(x: 8, y: 33, width: 707, height: 859),
            CGRect(x: 725, y: 33, width: 707, height: 424.5),
            CGRect(x: 725, y: 467.5, width: 707, height: 424.5),
        ])
        check(frames.allSatisfy { !$0.isParked && $0.frame == $0.stripFrame })
    }

    @Test func aFullColumnFillsTheAreaAndALoneOneToo() {
        check(strip(1, portrait: true).placements(on: screen())[0].frame == screen().area)
        let frame = strip(1).placements(on: screen())[0].frame
        check(frame == screen().area)
        var own = strip(1)
        own.toggleFullWidth(portrait: false)
        let middle = own.placements(on: screen())[0].frame
        check(middle.midX == 720 && middle.width == 707)
    }

    @Test func aColumnHangsOverAFreeEdgeAndIsParkedAtASharedOne() {
        var s = strip(1, 2, 3)
        s.focus(1); s.useNextWidth() // Two thirds, then two halves
        let free = s.placements(on: screen())
        check(!free[1].isParked && free[1].frame.minX < 1440 && free[1].frame.maxX > 1440)
        check(free[2].isParked)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let shared = s.placements(on: screen(others: [right]))
        check(!shared[0].isParked && shared[1].isParked && shared[2].isParked)
        check(shared[1].frame.size == free[1].frame.size && abs(shared[0].frame.midX - 720) < 0.01) // Nothing else can be seen
        check(shared.allSatisfy { !$0.frame.intersects(right) })
        // The other edge is still free
        s.focus(2)
        let left = s.placements(on: screen(others: [right]))
        check(!left[0].isParked && left[0].frame.minX < 0 && !left[1].isParked)
        check(s.placements(on: screen(others: [CGRect(x: -900, y: 0, width: 900, height: 900)]))[0].isParked)
    }

    @Test func whichEdgesAreShared() {
        func shared(_ others: CGRect...) -> [Bool] {
            let s = screen(others: others)
            return [s.sharesLeftEdge, s.sharesRightEdge]
        }
        check(shared() == [false, false])
        check(shared(CGRect(x: 1440, y: 0, width: 800, height: 900)) == [false, true])
        check(shared(CGRect(x: 1440, y: 850, width: 800, height: 900)) == [false, true]) // The last 50 rows
        check(shared(CGRect(x: 1440, y: -1500, width: 800, height: 1501)) == [false, true]) // One row
        check(shared(CGRect(x: -800, y: 300, width: 800, height: 200)) == [true, false]) // In the middle
        check(shared(CGRect(x: 1600, y: 0, width: 800, height: 900)) == [false, true]) // Within reach
        check(shared(CGRect(x: 1440, y: 900, width: 800, height: 900)) == [false, false]) // Corner
        check(shared(CGRect(x: -500, y: -1000, width: 3000, height: 1000)) == [false, false]) // Above and wider
        check(shared(CGRect(x: -500, y: 900, width: 3000, height: 1000)) == [false, false]) // Below and wider
    }

    @Test func aColumnUnderASideDockCountsAsHidden() {
        var s = strip(1, 2, 3, focused: 3)
        s.useNextWidth()
        // 2 starts left of the visible part and still shows; 1 is only behind the Dock or further out.
        let placements = s.placements(on: screen(dock: 80))
        check(placements.map(\.isParked) == [true, false, false])
        check(placements[0].frame.minX == 1439) // Not on the Dock's side, where macOS would pull it out
    }

    @Test func pointsBecomeShares() {
        let on = screen()
        var s = strip(1, 2)
        s.resize(by: on.share(ofPoints: 50))
        check(close(s.placements(on: on)[0].frame.width, 757))
        check(on.heightShare(ofPoints: 859) == 1)
    }

    @Test func placingDoesNotDependOnTheDisplayTheStripWasEditedFor() {
        // The same strip on another display is complete at once: nothing to settle after a display change.
        var s = strip(1, 2, 3, 4, focused: 3)
        s.useNextWidth()
        for frame in [laptop, CGRect(x: 0, y: 0, width: 1080, height: 1920), CGRect(x: -3440, y: 200, width: 3440, height: 1440)] {
            check(problem(s, windows: [1, 2, 3, 4], on: screen(frame)) == nil)
        }
    }
}

@Suite struct SmallestSizes {
    private let on = screen(CGRect(x: 0, y: 0, width: 1512, height: 982)) // Two halves are 743 wide each

    @Test func aColumnGrowsToWhatItsWindowNeedsAndNobodyElseChanges() {
        var s = strip(1, 2, 3, focused: 1)
        let before = s.placements(on: on)
        check(before[0].frame.width == 743)
        check(s.fit(on: on, minimumSizes: [1: CGSize(width: 820, height: 0)]))
        let frames = s.placements(on: on)
        check(close(frames[0].frame.width, 820) && frames[1].frame.width == 743 && frames[2].frame.width == 743)
        check(close(frames[1].stripFrame.minX - frames[0].stripFrame.maxX, 10)) // The gap, no overlap
        check(s.shares == [0.5, 0.5, 0.5]) // Its own width is still there
        check(s.fit(on: on, minimumSizes: [:]) && s.placements(on: on) == before)
    }

    @Test func evenAPointTooWideCounts() { // Defi forgives 16
        var s = strip(1, 2)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 750, height: 0)])
        check(close(s.placements(on: on)[0].frame.width, 750))
    }

    @Test func atASharedEdgeTheNeighbourIsParkedInsteadOfHangingOver() {
        let shared = screen(on.frame, others: [CGRect(x: 1512, y: 0, width: 1920, height: 1080)])
        var s = strip(1, 2)
        check(s.placements(on: shared).allSatisfy { !$0.isParked })
        s.fit(on: shared, minimumSizes: [1: CGSize(width: 820, height: 0)])
        check(s.placements(on: shared).map(\.isParked) == [false, true])
        s.focus(2)
        let frames = s.placements(on: shared)
        check(!frames[0].isParked && close(frames[1].frame.maxX, 1504)) // 1 hangs over the free left edge
    }

    @Test func theFocusedColumnStaysPutWhenOneBeforeItGrows() {
        var s = strip(1, 2, 3, 4, focused: 3)
        let before = s.placements(on: on)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 900, height: 0), 4: CGSize(width: 900, height: 0)])
        let after = s.placements(on: on)
        check(close(after[2].frame.minX, before[2].frame.minX) && close(after[1].frame.minX, before[1].frame.minX))
        s.remove(1) // And when the grown one goes
        check(close(s.placements(on: on)[1].frame.minX, before[2].frame.minX))
    }

    @Test func widthCommandsStartFromWhatShows() {
        var s = strip(1, 2)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 820, height: 0)]) // 0.552 of the screen
        check(!s.resize(by: -0.1) && s.shares == [0.5, 0.5])
        check(s.resize(by: 0.1) && close(s.shares[0], 830 / 1506 + 0.1))
        s.useNextWidth(); s.useNextWidth()
        check(s.shares[0] == 1)
        s.useNextWidth() // A third and a half look the same here
        check(s.useNextWidth() && s.shares[0] == 2.0 / 3)
        // As wide as the screen: there is nothing to choose
        s.fit(on: on, minimumSizes: [1: CGSize(width: 5000, height: 0)])
        check(!s.useNextWidth() && !s.toggleFullWidth(portrait: false) && close(s.placements(on: on)[0].frame.width, 1496))
        s.remove(2)
        check(!s.useNextWidth() && !s.toggleFullWidth(portrait: false) && !s.resize(by: -0.3) && s.fillsScreen)
    }

    @Test func stacksKeepSmallestHeightsAndSplitWhenTheyCannot() {
        var s = strip(1, 2, 3, focused: 2)
        s.fit(on: on, minimumSizes: [2: CGSize(width: 0, height: 600), 3: CGSize(width: 0, height: 500)])
        check(s.join(.left))
        let heights = s.placements(on: on).map(\.frame.height)
        check(close(heights[1], 600) && close(heights[0], 941 - 610))
        check(!s.resizeHeight(by: -0.1) && s.resizeHeight(by: 0.1))
        s.focus(3)
        check(!s.join(.left)) // 600 and 500 do not fit in 941
        s.fit(on: on, minimumSizes: [1: CGSize(width: 0, height: 400), 2: CGSize(width: 0, height: 600)])
        check(s.stacks == [[1], [2], [3]] && s.focusedWindow == 3)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 0, height: 9999)]) // Taller than the screen
        check(s.placements(on: on)[0].frame.height == 941)
    }

    @Test func limitsFollowTheirWindowsAndTheScreen() {
        var s = strip(1, 2)
        s.fit(on: on, minimumSizes: [1: CGSize(width: 820, height: 0), 9: CGSize(width: 900, height: 0)])
        // On another screen the same points are another share, without telling the strip first.
        let small = screen(CGRect(x: 0, y: 0, width: 1000, height: 800))
        check(close(s.placements(on: small)[0].frame.width, 820))
        // And one that does not fit here has the room there.
        var tall = s
        tall.fit(on: small, minimumSizes: [1: CGSize(width: 1300, height: 900)])
        check(close(tall.placements(on: small)[0].frame.width, 984) && close(tall.placements(on: on)[0].frame.width, 1300))
        var renamed = s
        renamed.renumber { $0 + 10 }
        check(close(renamed.placements(on: on)[0].frame.width, 820))
        s.add(9, portrait: false) // It was not here when the limits came
        check(s.placements(on: on)[2].frame.width == 743)
        s.remove(1)
        check(s.limits?.minimumSizes == [:])
        s.fit(on: on, minimumSizes: [2: CGSize(width: -5, height: CGFloat.nan)])
        check(s.limits?.minimumSizes == [:])
    }
}
