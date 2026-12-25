@testable import AppBundle
import CoreGraphics
import Foundation
import Testing

/// `SwitchOwner` on a made-up Mac. "Cause" and its number: the map of faults of 2.x that 3.0 must make impossible.
struct SwitchOwnerTest {
    /// Two workspaces with one window each, the first one in view.
    private func two(_ displays: [SwitchOwner.Display] = [SwitchWorld.main]) -> (world: SwitchWorld, old: UInt32, new: UInt32) {
        let world = SwitchWorld(displays: displays)
        let old = world.window(on: "1"), new = world.window(on: "2")
        world.start("2")
        world.start("1")
        return (world, old, new)
    }

    private func end(_ world: SwitchWorld, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(world.settle(), comment, sourceLocation: sourceLocation)
        let faults = world.check()
        #expect(faults.isEmpty, "\(comment.map { "\($0): " } ?? "")\(faults.joined(separator: "\n"))\n\(world.text)", sourceLocation: sourceLocation)
    }

    // MARK: - Order without pictures

    @Test func showThenFocusThenHide() {
        let (world, old, new) = two()
        world.switchTo("2")
        end(world)
        #expect(world.happened(.asked(new), .moved(new), .askedFocus(new), .front(new)))
        #expect(world.happened(.askedFocus(new), .seen(new), .parked(old)))
    }

    /// Checks 1 and 4, cause 1: the desktop is never bare while the apps answer within the limit. The world checks the
    /// real places whenever a window is parked.
    @Test func aHundredSwitchesWithoutBareDesktop() {
        let world = SwitchWorld()
        for index in 0 ..< 9 {
            let app = world.newApp()
            app.delay = [2, 10, 30, 60, 100][index % 5]
            app.slide = index == 7 ? 240 : 0
            world.window(on: "\(index % 3 + 1)", app: app)
        }
        world.start("1")
        var random = BenchRandom(seed: 1)
        for _ in 0 ..< 100 {
            world.switchTo("\(random.number(1 ... 3))")
            world.pass(random.pick([700, 1200]))
        }
        end(world)
    }

    /// Cause 1: the limit is per display and counts from the newest command.
    @Test func anAppThatHangsCostsItsLimitsAndNothingElse() {
        let world = SwitchWorld(displays: [SwitchWorld.main, SwitchWorld.second])
        let old = world.window(on: "1"), hung = world.window(on: "2"), neighbour = world.window(on: "2")
        let other = world.window(on: "3"), otherNew = world.window(on: "4")
        world.start("1")
        world.app(of: hung).hangs = true
        world.switchTo("2")
        let start = world.now
        world.pass(50)
        world.switchTo("4")
        world.pass(50)
        // The other display is through
        #expect(world.happened(.seen(otherNew), .parked(other)) && !world.happened(.parked(old)))
        world.pass(2000)
        #expect(world.count(.parked(old)) == 1 && world.time(.parked(old)) == start + SwitchOwner.Limit.hide)
        #expect(world.count(.seen(neighbour)) == 1 && world.state.timer == nil, "Nothing waits for an app that hangs")
        world.app(of: hung).hangs = false
        end(world)
    }

    /// It refuses all three times a window would be asked otherwise. That must not cost the window.
    @Test(arguments: [3, 6]) func anAppThatRefusesForAWhileIsAskedAgain(times: Int) {
        let (world, old, new) = two()
        world.app(of: new).failures = times
        world.app(of: old).failures = times
        world.switchTo("2")
        world.pass(5000)
        #expect(world.count(.failed(new)) == times && world.count(.failed(old)) == times)
        #expect(world.happened(.failed(new), .seen(new)) && world.happened(.failed(old), .parked(old)))
        end(world)
    }

    @Test func theFocusWaitsAtMostItsLimit() {
        let (world, _, new) = two()
        world.app(of: new).delay = 150
        world.switchTo("2")
        let start = world.now
        end(world)
        #expect(world.time(.askedFocus(new)) == start + SwitchOwner.Limit.focus)
        #expect(world.happened(.askedFocus(new), .seen(new)))
    }

    @Test func aSlowNeighbourHoldsUpTheOldWindowsButNotTheKeys() {
        let world = SwitchWorld()
        let old = world.window(on: "1"), new = world.window(on: "2"), slow = world.window(on: "2")
        world.start("1")
        world.app(of: slow).delay = 200
        world.switchTo("2")
        end(world)
        #expect(world.happened(.askedFocus(new), .seen(slow), .parked(old)))
    }

    /// Cause 2: windows that only grow are waited for like those from the corner.
    @Test func windowsThatGrowIntoFreeSpaceAreWaitedFor() {
        let world = SwitchWorld()
        let first = world.window(on: "1"), second = world.window(on: "1")
        world.start("1")
        world.app(of: second).delay = 80
        world.moveWindow(to: "2", follow: false)
        end(world)
        #expect(world.happened(.took(second), .parked(first)))
    }

    /// Cause 27 and the case of an empty workspace. Cause 16: the keys leave the hidden window.
    @Test func anEmptyWorkspaceHidesAtOnceAndGivesTheKeysToTheDesktop() {
        let world = SwitchWorld()
        let old = world.window(on: "1")
        world.start("1")
        world.app(of: old).delay = 300 // Not even asked where it is
        world.switchTo("2")
        let start = world.now
        #expect(world.time(.parked(old)) == start && world.count(.askedFocus(nil)) == 1)
        end(world)
        #expect(world.front == nil)
    }

    /// Decided for 3.0: on an empty workspace the keys belong to no window, however it became empty.
    @Test func theEmptyDesktopIsATargetLikeAnyOther() {
        for how in ["switch", "close", "move", "minimise"] {
            let (world, old, _) = two()
            switch how {
                case "switch": world.switchTo("3")
                case "close": world.close(old)
                case "move": world.moveWindow(to: "2", follow: false)
                default: world.leave(old)
            }
            end(world, "\(how)")
            #expect(world.isDesktopHeld && world.count(.askedFocus(nil)) <= 2, "\(how)") // Twice if macOS picked a window meanwhile
        }
    }

    /// With the keys on the desktop, the Dock and Cmd-Tab bring the app that was just left back.
    @Test func theAppJustLeftComesBackFromTheEmptyDesktop() {
        for wait in [100, 3000] {
            let (world, old, _) = two()
            world.switchTo("3")
            world.pass(wait)
            world.bringsToFront(old, isKnown: wait == 100)
            end(world, "after \(wait) ms")
            #expect(world.workspace == "1" && world.front == old)
        }
    }

    /// One try, and an app that comes late doesn't take the keys from the new window either.
    @Test func aWindowOpenedOnTheEmptyDesktopKeepsTheKeys() throws {
        for late in [0, 600] {
            for isClosed in [false, true] {
                let world = SwitchWorld()
                let old = world.window(on: "1"), passed = world.window(on: "2")
                let last = world.window(on: "3")
                world.start("3")
                if isClosed { world.close(last) } else { world.app(of: passed).comesToFrontAfter = late; world.switchTo("2"); world.pass(20); world.switchTo("4") }
                world.pass(300)
                let new = try #require(world.open(on: isClosed ? "3" : "4", app: world.app(of: old), isFrontFirst: true))
                end(world, "\(late) ms, closed \(isClosed)")
                #expect(world.front == new)
            }
        }
    }

    /// A rule sends the window of a slow app to another workspace. That doesn't take the user there right after a command.
    @Test func aNewWindowForAnotherWorkspaceDoesNotTakeTheKeys() throws {
        for name in ["1", "3"] {
            let (world, old, _) = two()
            world.switchTo(name)
            world.pass(200)
            let new = try #require(world.open(on: "4", app: world.newApp(), isFrontFirst: true))
            end(world, "\(name)")
            #expect(world.workspace == name && world.isHidden(new) && world.front == (name == "1" ? old : nil))
        }
    }

    @Test func aLauncherOnTheEmptyDesktopIsLeftAlone() {
        let (world, _, _) = two()
        world.switchTo("3")
        world.settle()
        world.clearLog()
        world.feed(.front(nil))
        world.pass(3000)
        #expect(world.count(.askedFocus(nil)) == 0 && world.state.timer == nil)
    }

    /// A workspace that scrolls has windows the plan parks. Showing one is an ordinary wish.
    @Test func aParkedColumnOfAVisibleWorkspaceIsShownThenFocused() {
        let world = SwitchWorld()
        let columns = (0 ..< 4).map { _ in world.window(on: "1") }
        world.strips = ["1"]
        world.start("1")
        #expect(!world.isHidden(columns[1]) && world.isHidden(columns[2]) && world.isHidden(columns[3]))
        world.focusNext()
        end(world)
        world.clearLog()
        world.focusNext()
        end(world)
        #expect(world.happened(.asked(columns[2]), .moved(columns[2]), .askedFocus(columns[2]), .parked(columns[0])))
        #expect(world.happened(.seen(columns[2]), .parked(columns[0])))
    }

    /// The window that goes makes room for others: they are waited for, not only those of the old wish.
    @Test func whenAWindowClosesNothingGoesBeforeTheNextWish() {
        let world = SwitchWorld()
        let old = world.window(on: "1"), closes = world.window(on: "2"), grows = world.window(on: "2")
        world.start("1")
        world.app(of: closes).delay = 150
        world.app(of: grows).delay = 20
        world.switchTo("2")
        world.pass(60)
        world.close(closes)
        #expect(world.count(.parked(old)) == 0)
        end(world)
        #expect(world.happened(.took(grows), .parked(old)))
    }

    // MARK: - Sight, slides and sizes

    /// Causes 3, 4 and 5 can't be prevented from here: whether an app slides is up to it. What it does to the switch can.
    @Test func aSlideIsLeftAloneAndHidesNothingTooEarly() {
        let (world, old, new) = two()
        world.app(of: new).slide = 240
        world.switchTo("2")
        end(world)
        #expect(world.count(.asked(new)) == 1)
        #expect(world.happened(.took(new), .askedFocus(new), .seen(new), .parked(old)) || world.happened(.moved(new), .askedFocus(new), .seen(new), .parked(old)))
        #expect(world.time(.parked(old))! - world.time(.moved(new))! >= 200)
    }

    /// Causes 7, 8, 9 and 10: a size the app chose is asked for once, and its window counts as there.
    @Test func aSizeTheAppChoseIsAcceptedForTheWish() {
        let world = SwitchWorld()
        let old = world.window(on: "1"), wide = world.window(on: "2"), other = world.window(on: "2")
        world.app(of: wide).smallestWidth = 900
        world.start("1")
        world.switchTo("2")
        end(world) // The first time costs a wait: nobody knows yet that it won't get narrower
        for _ in 0 ..< 3 {
            world.switchTo("1")
            world.settle()
            world.clearLog()
            world.switchTo("2")
            let start = world.now
            end(world)
            #expect(world.time(.parked(old))! < start + 100, "It doesn't wait for the limit")
            // One write each, and only the position: a window with its size is not resized in view
            #expect(world.count(.asked(wide)) == 1 && world.count(.asked(other)) == 1)
            #expect(world.time(.moved(wide)) == world.time(.took(wide)))
        }
    }

    /// Cause 32, and a window that stays away for good.
    @Test func aFailedWriteIsRepeatedButNotForEver() {
        let (world, old, new) = two()
        world.app(of: new).failures = 1
        world.switchTo("2")
        end(world)
        #expect(world.happened(.failed(new), .asked(new), .seen(new), .parked(old)))

        world.switchTo("1")
        world.settle()
        world.clearLog()
        world.app(of: new).failures = 100
        world.switchTo("2")
        let start = world.now
        world.settle()
        #expect(world.count(.asked(new)) == SwitchOwner.Limit.refusals && world.state.timer == nil)
        #expect(world.time(.parked(old)) == start + SwitchOwner.Limit.hide, "No answer counts as there")
        world.app(of: new).failures = 0
        world.switchTo("2")
        end(world)
    }

    /// That is no refusal, however long it takes.
    @Test func anAppThatHangsIsAskedUntilItWakesUp() {
        let (world, old, new) = two()
        world.app(of: new).isSilent = true
        world.switchTo("2")
        let start = world.now
        world.pass(600_000)
        #expect(world.count(.parked(old)) == 1 && world.time(.parked(old)) == start + SwitchOwner.Limit.hide)
        #expect((90 ... 110).contains(world.count(.asked(new))))
        world.app(of: new).isSilent = false
        end(world)
        #expect(world.count(.seen(new)) == 1 && world.time(.seen(new))! < start + 607_000)
    }

    /// An app that never sits where it is asked to costs one wait, not one for each visit.
    @Test func thePlaceAnAppInsistsOnIsRemembered() {
        let (world, old, new) = two()
        world.app(of: new).shift = 30
        world.switchTo("2")
        world.settle()
        for _ in 0 ..< 4 {
            world.switchTo("1")
            world.settle()
            world.clearLog()
            world.switchTo("2")
            let start = world.now
            world.settle()
            #expect(world.count(.asked(new)) == 1 && world.time(.parked(old))! < start + 100)
        }
    }

    @Test func aSizeThatIsDrawnLateIsWaitedFor() {
        let world = SwitchWorld()
        let old = world.window(on: "1"), new = world.window(on: "2")
        world.start("1")
        world.app(of: new).sizeLag = 60
        world.switchTo("2")
        let start = world.now
        end(world)
        #expect(world.time(.parked(old))! >= world.time(.took(new))! + 60 && world.time(.parked(old))! < start + 150)
    }

    /// Recorded once in 17 slides: exactly at its place for one look, then 160 ms more on the way.
    @Test func aWindowThatOnlyPassesItsPlaceIsNotThere() {
        typealias Owner = SwitchOwner
        let goal = CGRect(x: 0, y: 25, width: 1600, height: 1000), corner = goal.offsetBy(dx: 1599, dy: 969)
        var state = Owner.State(displays: [SwitchWorld.main], now: 0), actions: [Owner.Action] = []
        func step(_ event: Owner.Event, _ now: Int) { (state, actions) = Owner.step(state, event, now: now) }
        func wish(_ number: Int, _ shown: UInt32, _ hidden: UInt32) -> Owner.Event {
            .wish(.init(number: number, scenes: [1: .init(workspace: "\(shown)", windows: [.init(window: shown, app: Int32(shown), place: .frame(goal))])], hidden: [hidden: Int32(hidden)], focus: .window(shown)))
        }
        func parks() -> Bool { actions.contains { if case .park = $0 { true } else { false } } }
        step(wish(1, 1, 2), 0)
        step(.looked([1: goal, 2: corner]), 0)
        step(wish(2, 2, 1), 5000)
        guard case .ask(2, goal, _, let number)? = actions.first(where: { if case .ask = $0 { true } else { false } }) else { Issue.record("\(actions)"); return }
        step(.looked([1: goal, 2: corner]), 5000)
        step(.answered(number, .done), 5010)
        for (now, x) in [(5020, 300.0), (5030, 0), (5040, -40), (5060, -20), (5080, 0)] {
            step(.looked([1: goal, 2: goal.offsetBy(dx: x, dy: 0)]), now)
            #expect(!parks(), "\(now) ms")
        }
        step(.looked([1: goal, 2: goal]), 5100)
        #expect(parks())
    }

    @Test func anAppThatInsistsOnItsPlaceIsLeftInPeace() {
        let (world, _, new) = two()
        world.switchTo("2")
        world.settle()
        world.clearLog()
        for index in 0 ..< 10 {
            world.movesItself(new, to: CGRect(x: 300, y: 300, width: 600 + CGFloat(index), height: 400))
            world.pass(400)
        }
        world.settle()
        #expect(world.count(.asked(new)) <= SwitchOwner.Limit.tries)
        world.switchTo("2") // The user's next command counts again
        end(world)
    }

    // MARK: - Parking and home

    /// Cause 23 and a late write.
    @Test func aHiddenWindowThatComesBackIsParkedAgainButNotInALoop() {
        let (world, old, _) = two()
        let home = world.frame(old)
        world.switchTo("2")
        world.settle()
        world.clearLog()
        world.movesItself(old, to: CGRect(x: 500, y: 300, width: 700, height: 500))
        end(world)
        #expect(world.count(.parked(old)) == 1)
        world.clearLog()
        for _ in 0 ..< 20 { world.movesItself(old, to: CGRect(x: 500, y: 300, width: 700, height: 500)); world.pass(350) }
        world.settle()
        #expect(world.count(.parked(old)) <= SwitchOwner.Limit.tries)
        world.switchTo("1")
        end(world)
        #expect(world.frame(old).origin == home.origin)
    }

    @Test func anAppThatRefusesTheCornerIsNotAskedForEver() {
        let (world, old, _) = two()
        world.app(of: old).refusesParking = true
        world.switchTo("2")
        end(world)
        #expect(world.count(.parked(old)) == SwitchOwner.Limit.tries)
    }

    /// Causes 23, 24 and 25: whatever happens on the way out or in, the place of a free window is kept.
    @Test func theHomeOfAFreeWindowSurvivesEverything() {
        let world = SwitchWorld()
        let free = world.window(on: "1", free: true)
        world.window(on: "2")
        world.start("1")
        let home = world.frame(free)
        for slide in [0, 240] {
            world.app(of: free).slide = slide
            for time in stride(from: 0, through: 400, by: 20) { // Turned round at every moment of the way
                world.switchTo("2")
                world.pass(time)
                world.switchTo("1")
                world.pass(time)
            }
            end(world, "slide \(slide)")
            #expect(world.frame(free) == home)
        }
        // Slow and silent
        world.app(of: free).hangs = true
        world.switchTo("2"); world.pass(700)
        world.switchTo("1"); world.pass(700)
        world.switchTo("2"); world.pass(30)
        world.app(of: free).hangs = false
        world.switchTo("1")
        end(world)
        #expect(world.frame(free) == home)
        // And the user's own choice counts
        world.drag(free, by: 150)
        world.settle()
        world.switchTo("2"); world.settle(); world.switchTo("1")
        end(world)
        #expect(world.frame(free).minX == home.minX + 150)
    }

    /// Put somewhere, and gone before its app has done it.
    @Test func aPlaceGivenRightBeforeASwitchIsKept() {
        for time in stride(from: 0, through: 420, by: 20) {
            let world = SwitchWorld()
            let free = world.window(on: "1", free: true)
            world.window(on: "2")
            world.start("1")
            world.app(of: free).delay = 200
            world.arrange(free, x: 640)
            world.pass(time)
            world.switchTo("2")
            world.pass(time)
            world.switchTo("1")
            end(world, "after \(time) ms")
            #expect(world.frame(free) == CGRect(x: 640, y: 155, width: 640, height: 480))
        }
    }

    /// What a crash leaves behind: in the corner, and nobody knows its place.
    @Test func aFreeWindowFoundInTheCornerIsBroughtOut() {
        for how in ["shown at the start", "shown later", "pause", "quit"] {
            let world = SwitchWorld()
            let free = world.window(on: "1", free: true)
            world.window(on: "2")
            world.isFoundInTheCorner(free)
            world.start(how == "shown at the start" ? "1" : "2")
            if how == "pause" { world.pause() }
            if how == "quit" { world.quit() }
            if how == "shown later" { world.switchTo("1") }
            end(world, "\(how)")
            #expect(!world.isHidden(free), "\(how)")
        }
    }

    /// Cause 25: a window that was minimised in the corner has kept its place.
    @Test func aWindowMinimisedInTheCornerComesBackToItsPlace() {
        let world = SwitchWorld()
        let free = world.window(on: "1", free: true)
        world.window(on: "2")
        world.start("1")
        let home = world.frame(free)
        world.switchTo("2")
        world.settle()
        world.leave(free)
        world.settle()
        world.comesBack(free)
        world.switchTo("1")
        end(world)
        #expect(world.frame(free) == home)
    }

    @Test func aTabTakesOverEverything() {
        let world = SwitchWorld()
        let free = world.window(on: "1", free: true)
        world.window(on: "2")
        world.start("1")
        let home = world.frame(free)
        world.switchTo("2")
        world.settle()
        world.switchTo("1")
        let tab = world.changesTab(free)! // In the middle of the switch
        end(world)
        #expect(world.frame(tab) == home && world.count(.asked(tab)) == 0)
    }

    @Test func missionControlChangesNothing() {
        let (world, old, new) = two()
        world.switchTo("2")
        world.settle()
        world.clearLog()
        world.isScaled = true
        world.pass(1000)
        world.isScaled = false
        end(world)
        #expect(world.count(.parked(old)) == 0 && world.count(.asked(new)) == 0)
    }

    /// A list that can't be read says neither that the new windows are there nor that they aren't.
    @Test func withoutTheWindowListTheLimitDecides() {
        let (world, old, new) = two()
        world.isBlind = true
        world.switchTo("2")
        let start = world.now
        world.pass(400)
        #expect(world.count(.took(new)) == 1 && world.count(.parked(old)) == 0)
        end(world)
        #expect(world.time(.parked(old)) == start + SwitchOwner.Limit.hide && world.count(.asked(new)) == 1)
    }

    /// The end of a parking write names the place, so a list that is late doesn't matter.
    @Test func aPlaceNobodyHasSeenYetIsKept() {
        let world = SwitchWorld()
        let free = world.window(on: "1", free: true)
        world.window(on: "2")
        world.start("1")
        let home = world.frame(free)
        world.isBlind = true
        world.movesItself(free, to: home.offsetBy(dx: 300, dy: 0))
        world.switchTo("2")
        world.settle()
        world.isBlind = false
        world.switchTo("1")
        #expect(world.settle())
        #expect(world.frame(free) == home.offsetBy(dx: 300, dy: 0))
    }

    @Test func aSizeThatGetsLostIsAskedForOnceMore() {
        let world = SwitchWorld()
        world.window(on: "1")
        let new = world.window(on: "2")
        world.start("1")
        world.app(of: new).lostSizes = 1
        world.switchTo("2")
        end(world)
        #expect(world.count(.asked(new)) == 2)
    }

    // MARK: - Sizes cut at the edge of the old display

    private static let large = SwitchOwner.Display(id: 1, area: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    private static let builtIn = SwitchOwner.Display(id: 2, area: CGRect(x: 190, y: 1080, width: 1512, height: 982))
    private static let tall = SwitchOwner.Display(id: 1, area: CGRect(x: 0, y: -1920, width: 1080, height: 1920))
    private static let wide = SwitchOwner.Display(id: 2, area: CGRect(x: 0, y: 0, width: 1920, height: 1080))

    /// Displays, and the workspaces a window goes from and to. As recorded on the owner's Mac the first way.
    private static let ways: [(displays: [SwitchOwner.Display], from: String, to: String)] = [
        ([large, builtIn], "3", "1"), ([large, builtIn], "1", "3"), ([tall, wide], "1", "3"), ([tall, wide], "3", "1"),
    ]

    /// One window stays on the target workspace, so that the new one gets the right part of it.
    private func crossing(_ way: Int, cutFor time: Int, claims: Bool) -> (world: SwitchWorld, moves: UInt32) {
        let (displays, from, to) = Self.ways[way]
        let world = SwitchWorld(displays: displays)
        world.window(on: to)
        let moves = world.window(on: from)
        world.window(on: from)
        world.start(to)
        world.start(from)
        world.focusNext()
        while world.focusedWindow != moves { world.focusNext() }
        end(world)
        (world.app(of: moves).cutsFor, world.app(of: moves).claimsItsSize) = (time, claims)
        world.clearLog()
        return (world, moves)
    }

    /// The app says that it has its size, or says which one it has. Either way the list decides, and nobody waits for the rest.
    @Test(arguments: 0 ..< 4, [false, true]) func aCutSizeIsAskedForAgainAtTheFirstLook(way: Int, claims: Bool) {
        let (world, moves) = crossing(way, cutFor: 12, claims: claims)
        let start = world.now
        world.moveWindow(to: Self.ways[way].to, follow: true)
        end(world)
        #expect(world.count(.asked(moves)) <= 2)
        if way == 0 || way == 2 { #expect(world.count(.asked(moves)) == 2, "Else nothing was cut: \(world.text)") }
        #expect(world.lastTime(.asked(moves))! < start + (claims ? SwitchOwner.Limit.late : 0) + 40, "\(world.text)")
    }

    /// As recorded in the gate: both sizes cut, the app says 741, and the list has the window at its new place that long
    /// after the position. A look before that says nothing, and the size would still be cut.
    @Test(arguments: [0, 2], [23, 31, 42, 78]) func aCutSizeIsMendedWhenTheWindowIsThere(way: Int, showsAfter: Int) {
        let (world, moves) = crossing(way, cutFor: showsAfter, claims: false)
        world.app(of: moves).showsAfter = showsAfter
        let before = world.looks
        world.moveWindow(to: Self.ways[way].to, follow: true)
        while world.count(.moved(moves)) == 0 { world.pass(1) }
        let moved = world.now
        end(world)
        #expect(world.count(.asked(moves)) == 2 && world.lastTime(.asked(moves))! <= moved + 2 * showsAfter, "\(world.text)")
        #expect(world.looks - before <= 7, "\(world.looks - before) looks")
    }

    /// Cut that time too. After the rest it is asked for again as ever, and is right.
    @Test(arguments: [false, true]) func aSizeThatIsCutTwiceIsMendedAtRest(claims: Bool) {
        let (world, moves) = crossing(0, cutFor: 100, claims: claims)
        world.moveWindow(to: "1", follow: true)
        end(world)
        #expect(world.count(.asked(moves)) == 3)
    }

    /// There and back at once. It was seen away meanwhile, so the other one goes without waiting. For a window that macOS shows later
    /// see `o4` in `NamedCasesTest`.
    @Test(arguments: [40, 70, 150]) func aQuickWayBackCostsNoWaiting(pause: Int) {
        let world = SwitchWorld()
        let first = world.window(on: "1"), second = world.window(on: "2")
        world.start("1")
        world.switchTo("2")
        world.pass(pause)
        #expect(world.count(.parked(first)) == 1)
        let start = world.now
        world.switchTo("1")
        end(world)
        #expect(world.lastTime(.parked(second))! < start + 50, "\(world.text)")
    }

    /// The app keeps its size: one ask more, and then it is remembered. The old window and the keys don't wait for that. If it says
    /// that it has the size, it may only be slow to draw, and the first of the two repeats isn't made.
    @Test(arguments: [false, true]) func aRefusedSizeIsAskedForOnlyOnceMore(claims: Bool) {
        let world = SwitchWorld()
        let old = world.window(on: "1"), wide = world.window(on: "2"), other = world.window(on: "2")
        (world.app(of: wide).smallestWidth, world.app(of: wide).claimsItsSize) = (900, claims)
        world.start("1")
        world.switchTo("2")
        let start = world.now
        end(world)
        #expect(world.count(.asked(wide)) == (claims ? 2 : 3) && world.count(.asked(other)) == 1)
        #expect(world.lastTime(.asked(wide))! < start + 500)
        if !claims { #expect(world.time(.parked(old))! < start + 50, "\(world.text)") }
        #expect(world.count(.askedFocus(wide)) == 1 && world.time(.askedFocus(wide)) == world.time(.moved(wide)))
        world.switchTo("1")
        world.settle()
        world.clearLog()
        world.switchTo("2")
        end(world)
        #expect(world.count(.asked(wide)) == 1)
    }

    /// The list still has the old size for a moment, as it does with every other window. That is no reason to ask again.
    /// On its own display nothing can cut the size, so an app that draws late is believed for longer.
    @Test(arguments: [30, 75, 200], [false, true]) func aListThatIsLateCostsNothing(lag: Int, claims: Bool) {
        let world = SwitchWorld()
        world.window(on: "1")
        let new = world.window(on: "2")
        (world.app(of: new).sizeLag, world.app(of: new).claimsItsSize) = (lag, claims)
        world.start("1")
        world.switchTo("2")
        end(world)
        #expect(world.count(.asked(new)) == 1)
    }

    /// As many as without any repeat. Nobody waits for this window, and the one look its late size gets is the one it had at rest.
    @Test(arguments: [0, 30]) func aWindowThatIsRightCostsNoMoreLooks(lag: Int) {
        let (world, moves) = crossing(0, cutFor: 0, claims: true)
        world.app(of: moves).sizeLag = lag
        let before = world.looks
        world.moveWindow(to: "1", follow: true)
        end(world)
        #expect(world.count(.asked(moves)) == 1 && world.looks - before == (lag == 0 ? 2 : 1), "\(world.looks - before) looks")
    }

    /// Every repeat is refused, and every other ask answered.
    @Test func anAppThatRefusesOnlyTheRepeatIsNotAskedForEver() {
        let world = SwitchWorld()
        world.window(on: "1")
        let wide = world.window(on: "2"), app = world.app(of: wide)
        (app.smallestWidth, app.claimsItsSize) = (1700, false)
        world.start("1")
        world.switchTo("2")
        for _ in 0 ..< 5000 {
            world.pass(1)
            app.failures = world.state.windows[wide]?.ask?.hasRepeated == true ? 1 : 0
        }
        #expect(world.count(.failed(wide)) == 1 && world.count(.asked(wide)) == 3 && world.state.timer == nil, "\(world.text)")
    }

    /// The app hangs, or the next command comes, while the size is asked for again.
    @Test(arguments: ["hangs", "back", "pause", "lock", "closes"]) func whatComesDuringTheRepeatCounts(_ event: String) {
        let (world, moves) = crossing(0, cutFor: 12, claims: false)
        world.moveWindow(to: "1", follow: true)
        while world.count(.asked(moves)) < 2, world.now < 100_000 { world.pass(1) }
        switch event {
            case "hangs": world.app(of: moves).hangs = true; world.pass(2000); world.app(of: moves).hangs = false
            case "back": world.moveWindow(to: "3", follow: true)
            case "pause": world.pause(); world.pass(2000); world.resume()
            case "lock": world.lock(); world.pass(2000); world.wake()
            default: world.close(moves)
        }
        end(world)
    }

    // MARK: -

    // MARK: - What the judge found on the real writer (its seeds)

    /// Point 4, seeds 111 and 277: the place is taken each time, and the rest ends in an error. It must come to an end, and
    /// the next visits must not start all over again.
    @Test func anAppThatTakesThePlaceAndRefusesTheRestIsNotAskedForEver() {
        for sliver in [0, 30] as [CGFloat] {
            let (world, old, new) = two()
            for id in [old, new] { (world.app(of: id).sizeErrors, world.app(of: id).sliver) = (.max, sliver) }
            world.movesItself(new, to: CGRect(x: 500, y: 300, width: 640, height: 480))
            world.movesItself(old, to: CGRect(x: 40, y: 60, width: 640, height: 480))
            world.switchTo("2")
            #expect(world.settle(), "sliver \(sliver)")
            #expect(world.count(.parked(old)) <= 5 && world.count(.asked(new)) <= 5, "sliver \(sliver): \(world.text)")
            #expect(world.state.windows.values.allSatisfy { $0.ask == nil } && world.state.timer == nil)
            for _ in 0 ..< 2 { world.switchTo("1"); world.settle(); world.switchTo("2"); world.settle() }
            world.clearLog()
            world.switchTo("1")
            #expect(world.settle())
            #expect(world.count(.parked(new)) == 1 && world.count(.asked(old)) == 1, "sliver \(sliver): \(world.text)")
        }
    }

    /// Paused, too (seed 77).
    @Test func aRefusalEndsWhilePaused() {
        let (world, _, new) = two()
        world.app(of: new).sizeErrors = .max
        world.pause()
        #expect(world.settle() && world.state.timer == nil)
        #expect(world.count(.asked(new)) <= 5)
    }

    /// Point 5, seeds 8 and 456 (6 pt), 105, 134 and 395 (30 pt): it lands beside its place, each time.
    @Test func aFreeWindowDoesNotCreep() {
        for (shift, drop) in [(0, 6), (3, 12), (30, 0), (0, 30)] as [(CGFloat, CGFloat)] {
            for pause in [100, 350, 2500] {
                let world = SwitchWorld()
                let free = world.window(on: "1", free: true)
                world.window(on: "2")
                (world.app(of: free).shift, world.app(of: free).drop, world.app(of: free).cell) = (shift, drop, 9)
                world.start("1")
                let home = world.frame(free)
                for _ in 0 ..< 8 { world.switchTo("2"); world.pass(pause); world.switchTo("1"); world.pass(pause); world.switchTo("1"); world.pass(50) } // The plan is told where it is seen
                #expect(world.settle())
                let frame = world.frame(free)
                #expect(frame.minX - home.minX == shift && frame.minY - home.minY == drop, "\(shift), \(drop), after \(pause) ms: \(frame) for \(home)")
                #expect(home.width - frame.width < 9)
                // And the user can still move it
                world.app(of: free).slide = 0
                world.movesItself(free, to: frame.offsetBy(dx: 0, dy: -8))
                world.pass(100)
                world.switchTo("2"); world.settle(); world.switchTo("1")
                #expect(world.settle())
                #expect(world.frame(free).minY == frame.minY - 8 + drop)
            }
        }
    }

    /// Waking forgets what is on its way, but not that it landed beside its place (seed 163).
    @Test func aFreeWindowDoesNotCreepAtEachWake() {
        let world = SwitchWorld()
        let free = world.window(on: "1", free: true)
        world.window(on: "2")
        world.app(of: free).drop = 30
        world.start("1")
        let home = world.frame(free)
        for _ in 0 ..< 3 {
            world.switchTo("2"); world.settle(); world.switchTo("1"); world.settle()
            world.wake(); world.settle()
        }
        #expect(world.frame(free).minY == home.minY + 30, "\(world.text)")
    }

    /// Point 7, seeds 8, 189, 388 and 454: commands came before three tries in a row, so it never learned.
    @Test func whatAnAppInsistsOnIsLearnedAlthoughCommandsCome() {
        for (shift, cell) in [(30, 0), (0, 45), (30, 45)] as [(CGFloat, CGFloat)] {
            let (world, old, new) = two()
            (world.app(of: new).shift, world.app(of: new).cell, world.app(of: new).claimsItsSize) = (shift, cell, false)
            for _ in 0 ..< 3 { world.switchTo("2"); world.pass(450); world.switchTo("1"); world.pass(450) }
            for _ in 0 ..< 3 {
                world.clearLog()
                world.switchTo("2")
                let start = world.now
                world.pass(700)
                #expect(world.count(.asked(new)) == 1 && world.time(.parked(old))! < start + 100, "\(shift), \(cell): \(world.text)")
                world.switchTo("1")
                world.pass(700)
            }
        }
    }

    /// The same on the first visit: the app says where it is, and there it is seen. Nobody needs to wait for more.
    @Test func anAppThatNamesItsOwnPlaceIsThere() {
        let (world, old, new) = two()
        (world.app(of: new).shift, world.app(of: new).cell, world.app(of: new).claimsItsSize) = (30, 45, false)
        world.window(on: "2") // So the other one gets a new size
        world.settle()
        world.clearLog()
        world.switchTo("2")
        let start = world.now
        world.settle()
        #expect(world.time(.parked(old))! < start + 100, "\(world.text)")
    }

    /// Only asked for a place, it doesn't name another. Where it comes to rest is enough for the old windows (seed 388).
    @Test func theOldWindowsDoNotWaitForTheSecondAsk() {
        let (world, old, new) = two()
        world.app(of: new).shift = 30
        world.switchTo("2")
        let start = world.now
        world.settle()
        #expect(world.count(.asked(new)) == 2 && world.time(.parked(old))! < start + 400, "\(world.text)")
    }

    /// Point 8, seeds 170 and 342: "shown" wrote over what was learned for "hidden".
    @Test func whatStaysInViewOfAHiddenWindowIsLearnedOnce() {
        let (world, old, _) = two()
        world.app(of: old).sliver = 40
        for _ in 0 ..< 2 { world.switchTo("2"); world.settle(); world.switchTo("1"); world.settle() }
        for _ in 0 ..< 3 {
            world.clearLog()
            world.switchTo("2")
            #expect(world.settle())
            #expect(world.count(.parked(old)) == 1 && world.count(.asked(old)) == 0)
            world.switchTo("1")
            #expect(world.settle())
            #expect(world.count(.asked(old)) == 1 && !world.isHidden(old))
        }
    }

    /// Much of it in view is no sliver: it is asked again at each switch.
    @Test func aHiddenWindowInFullViewIsNeverAccepted() {
        let (world, old, _) = two()
        world.app(of: old).refusesParking = true
        for _ in 0 ..< 3 {
            world.clearLog()
            world.switchTo("2")
            #expect(world.settle())
            #expect(world.count(.parked(old)) == SwitchOwner.Limit.tries)
            world.switchTo("1")
            #expect(world.settle())
        }
    }

    /// Point 12: a parked window that comes into view at a smaller size is only that, and not Mission Control.
    @Test func aSmallerWindowInViewDoesNotStopTheList() {
        let (world, old, new) = two()
        world.switchTo("2")
        world.settle()
        world.clearLog()
        let size = world.frame(old).size
        world.movesItself(old, to: CGRect(x: 400, y: 300, width: size.width / 2, height: size.height / 2))
        world.pass(500)
        #expect(world.count(.parked(old)) == 1 && world.isHidden(old))
        world.switchTo("1")
        let start = world.now
        end(world)
        #expect(world.time(.parked(new))! < start + 100)
    }

    // MARK: -

    /// A close or fullscreen command took the write back, and then the app refused it.
    @Test func aWriteThatWasWithdrawnIsMadeAgain() {
        let (world, _, new) = two()
        world.switchTo("2")
        world.pass(2)
        world.withdraw(new)
        end(world)
        #expect(world.count(.asked(new)) == 2)
    }

    // MARK: - Focus

    /// Check 6: 4-3-2-1-9, 1-2-3 and 1-2-1, with apps that answer and come to the front at their own speed. Cause 6 too.
    @Test func theLastKeyOfABurstWins() {
        for seed in 1 ... 50 as ClosedRange<UInt64> {
            for burst in [["4", "3", "2", "1", "9"], ["1", "2", "3"], ["1", "2", "1"]] {
                var random = BenchRandom(seed: seed)
                let world = SwitchWorld()
                for name in ["1", "2", "3", "4", "9"] {
                    let app = world.newApp()
                    app.delay = random.number(1 ... 120)
                    app.comesToFrontAfter = random.number(0 ... 300)
                    app.queuesFocus = random.number(0 ... 1) == 1
                    world.window(on: name, app: app)
                }
                world.start("4")
                for name in burst { world.switchTo(name); world.pass(40) }
                end(world, "seed \(seed), \(burst)")
                #expect(world.workspace == burst.last)
            }
        }
    }

    /// Check 7, cause 14. The old rule followed such a report.
    @Test func aLateAppChangesNothing() {
        for late in stride(from: 0, through: 1000, by: 20) {
            let world = SwitchWorld()
            let windows = ["1", "2", "3"].map { world.window(on: $0) }
            world.start("1")
            world.app(of: windows[1]).comesToFrontAfter = late
            world.switchTo("2")
            world.pass(20)
            world.switchTo("3")
            end(world, "\(late) ms late")
            #expect(world.workspace == "3" && world.front == windows[2])
        }
    }

    /// Check 7, causes 15 and 18.
    @Test func aClickOrCmdTabIsFollowed() {
        for time in stride(from: 0, through: 980, by: 20) {
            for isClick in [true, false] {
                let world = SwitchWorld()
                let first = world.window(on: "1"), second = world.window(on: "2")
                let third = world.window(on: "1")
                world.start("1")
                world.app(of: second).comesToFrontAfter = 60
                world.app(of: second).delay = 200
                world.switchTo("2")
                world.pass(time)
                let target = world.front == first ? third : first
                if isClick, !world.isHidden(target) { world.click(target) } else { world.bringsToFront(target, isKnown: true) }
                end(world, "\(isClick ? "click" : "Cmd-Tab") after \(time) ms")
                #expect(world.workspace == "1" && world.front == target)
            }
        }
    }

    /// Without a hint Cmd-Tab right after a command looks like an app being late. After a second it doesn't.
    @Test func anUnknownWayToAnotherWorkspaceWorksAfterASecond() {
        typealias Owner = SwitchOwner
        var state = Owner.State(displays: [SwitchWorld.main], now: 0), actions: [Owner.Action] = []
        func step(_ event: Owner.Event, _ now: Int) { (state, actions) = Owner.step(state, event, now: now) }
        func wish(_ number: Int, _ shown: UInt32, _ hidden: UInt32) -> Owner.Event {
            .wish(.init(number: number, scenes: [1: .init(workspace: "\(shown)", windows: [.init(window: shown, app: Int32(shown), place: .ownPlace)])], hidden: [hidden: Int32(hidden)], focus: .window(shown)))
        }
        func places(_ shown: UInt32, _ hidden: UInt32) -> Owner.Event {
            .looked([shown: CGRect(x: 100, y: 100, width: 500, height: 500), hidden: CGRect(x: 1599, y: 994, width: 500, height: 500)])
        }
        step(wish(1, 1, 2), 0)
        step(places(1, 2), 0)
        #expect(actions.contains { if case .focus(.window(1), _) = $0 { true } else { false } })
        step(wish(2, 2, 1), 150) // 1 has not come to the front yet
        step(.front(1), 300)
        #expect(!actions.contains(.refresh(follow: 1)))
        step(.front(2), 320)
        step(.front(1), 1140)
        #expect(!actions.contains(.refresh(follow: 1)))
        step(.front(2), 1145)
        step(.front(1), 1160)
        #expect(actions.contains(.refresh(follow: 1)))
    }

    /// The app doesn't tell the owner who came to the front, so nothing else ever clears them.
    @Test func echoesOfTheFocusDoNotPileUp() {
        typealias Owner = SwitchOwner
        var state = Owner.State(displays: [SwitchWorld.main], now: 0)
        for number in 1 ... 50 {
            let shown = UInt32(number % 2 + 1), hidden = 3 - shown, now = number * 5000
            let wish = Owner.Wish(number: number, scenes: [1: .init(workspace: "\(shown)", windows: [.init(window: shown, app: Int32(shown), place: .ownPlace)])], hidden: [hidden: Int32(hidden)], focus: .window(shown))
            state = Owner.step(state, .wish(wish), now: now).0
            state = Owner.step(state, .looked([shown: CGRect(x: 100, y: 100, width: 500, height: 500), hidden: CGRect(x: 1599, y: 994, width: 500, height: 500)]), now: now).0
            state = Owner.step(state, .timer, now: now + 1000).0
        }
        #expect((1 ... 2).contains(state.echoes.count))
    }

    /// A link opened right before the command: its app comes up on another workspace. Later it is followed.
    @Test func whatComesToTheFrontByItselfAfterACommandIsNotFollowed() {
        for (wait, last) in [(900, "2"), (1500, "3")] {
            let world = SwitchWorld()
            let windows = ["1", "2", "3"].map { world.window(on: $0) }
            world.start("1")
            world.switchTo("2")
            world.pass(wait)
            world.activatesItself(windows[2], always: true)
            #expect(world.settle())
            #expect(world.workspace == last, "after \(wait) ms")
        }
    }

    @Test func anAppThatAlwaysWantsToBeInFrontDoesNotGoInCircles() {
        let world = SwitchWorld()
        let windows = ["1", "2"].map { world.window(on: $0) }
        world.start("2")
        world.switchTo("1")
        for _ in 0 ..< 200 { world.activatesItself(windows[1], always: true); world.pass(10) }
        #expect(world.settle())
        #expect(world.count(.askedFocus(windows[0])) <= SwitchOwner.Limit.echo / 10 + 2)
        #expect(world.workspace == "2", "Whoever keeps at it for a second gets it")
    }

    @Test func aLostRequestForTheKeysIsMadeOnceMore() {
        for lost in [1, 5] {
            let (world, _, new) = two()
            world.app(of: new).lostFocus = lost
            world.switchTo("2")
            #expect(world.settle())
            #expect(world.count(.askedFocus(new)) == 2 && world.state.timer == nil && world.workspace == "2")
            #expect((world.front == new) == (lost == 1))
        }
    }

    /// Its own dialog, or ours: the keys are there on purpose.
    @Test func aWindowThatIsNotManagedKeepsTheKeys() {
        let (world, _, new) = two()
        world.app(of: new).lostFocus = 1
        world.switchTo("2")
        world.pass(100)
        world.feed(.front(nil))
        world.settle()
        #expect(world.count(.askedFocus(new)) == 1)
    }

    /// Cause 12: every focus has a number, so an app that gets to an old one can drop it.
    @Test func anAppThatWasBusyDoesNotComeToTheFrontForAnOldCommand() {
        let world = SwitchWorld()
        let windows = ["1", "2", "3"].map { world.window(on: $0) }
        world.start("1")
        let slow = world.app(of: windows[1])
        slow.queuesFocus = true
        slow.hangs = true
        world.switchTo("2")
        world.pass(150)
        world.switchTo("3")
        world.pass(3000)
        slow.hangs = false
        end(world)
        #expect(world.count(.front(windows[1])) == 0)
    }

    /// The same, but the newest target is in front already, so no newer request replaces the old one.
    @Test func anOpenRequestIsDroppedWhenTheTargetIsAlreadyInFront() {
        let world = SwitchWorld()
        let first = world.window(on: "1"), second = world.window(on: "2")
        world.start("1")
        let slow = world.app(of: second)
        slow.queuesFocus = true
        slow.hangs = true
        world.switchTo("2")
        world.pass(150)
        world.switchTo("1")
        world.pass(3000)
        slow.hangs = false
        end(world)
        #expect(world.count(.front(second)) == 0 && world.front == first)
    }

    /// The new request waits for the pictures. The app that was asked before wakes up just then.
    @Test func anOldRequestIsNotCarriedOutWhileTheNewOneWaits() {
        let world = SwitchWorld(displays: [SwitchWorld.main, SwitchWorld.second])
        let slow = world.window(on: "1"), other = world.window(on: "3"), new = world.window(on: "4")
        world.start("3")
        world.app(of: slow).queuesFocus = true
        world.app(of: slow).hangs = true
        world.click(other)
        world.switchTo("1")
        world.pass(2500)
        world.pictures = .covers(after: 60)
        world.switchTo("4")
        world.app(of: slow).hangs = false
        end(world)
        #expect(world.front == new && world.count(.front(slow)) == 0)
    }

    /// Cause 13: the app came with another of its windows.
    @Test func theAppComesWithItsOtherWindow() {
        let world = SwitchWorld()
        let app = world.newApp()
        app.comesToFrontAfter = 100
        let old = world.window(on: "1"), wanted = world.window(on: "2", app: app), other = world.window(on: "2", app: app)
        world.start("1")
        world.switchTo("2")
        world.pass(50)
        world.feed(.front(other))
        end(world)
        #expect(world.count(.askedFocus(wanted)) == 2 && world.workspace == "2" && world.isHidden(old))
    }

    /// A status bar asks the engine something all the time. That is no new command.
    @Test func theSameWishAgainStartsNoLimit() {
        let (world, old, new) = two()
        world.app(of: new).hangs = true
        world.switchTo("2")
        let start = world.now
        for _ in 0 ..< 10 { world.pass(120); world.feed(.opened) }
        #expect(world.time(.parked(old)) == start + SwitchOwner.Limit.hide)
        world.app(of: new).hangs = false
        end(world)
    }

    /// Causes 16 and 17: macOS picks an app when a window goes. That is nobody's wish.
    @Test func closingAWindowDoesNotSwitch() {
        for wait in [0, 20, 500, 3000] {
            let world = SwitchWorld()
            let windows = ["1", "2", "2", "3"].map { world.window(on: $0) }
            world.start("1")
            world.switchTo("2")
            world.pass(wait)
            world.close(windows[1])
            world.pass(wait)
            world.close(windows[2])
            end(world, "after \(wait) ms")
            #expect(world.workspace == "2" && world.front == nil)
        }
    }

    /// Cause 29: nothing that only changes the focus stops what is on its way.
    @Test func aClickInTheMiddleOfASwitchLosesNothing() {
        let world = SwitchWorld()
        world.window(on: "1")
        let new = world.window(on: "2"), slow = world.window(on: "2")
        world.start("1")
        world.app(of: slow).delay = 200
        world.switchTo("2")
        world.pass(30)
        world.click(new)
        end(world)
        #expect(world.workspace == "2")
    }

    // MARK: - Requests

    /// Check 10: one write per window and switch, and then silence.
    @Test func oneWriteForEachWindow() {
        let world = SwitchWorld()
        for name in ["1", "1", "2", "2", "2"] { world.window(on: name) }
        world.start("2")
        world.start("1")
        for name in ["2", "1", "2", "1"] {
            world.clearLog()
            world.switchTo(name)
            end(world)
            for (id, window) in world.windows { #expect(world.count(window.workspace == name ? .asked(id) : .parked(id)) == 1) }
            #expect(world.log.count { if case .asked = $0.what { true } else if case .parked = $0.what { true } else { false } } == 5)
            #expect(world.log.count { if case .refresh = $0.what { true } else { false } } == 0, "Our own moves start no refresh")
        }
    }

    @Test func aRefreshChangesNothing() {
        let (world, _, _) = two()
        world.switchTo("2")
        world.settle()
        world.clearLog()
        world.feed(.opened)
        end(world)
        #expect(world.log.allSatisfy { if case .wish = $0.what { true } else { $0.what == .refresh } }, "\(world.text)")
    }

    @Test func anOlderWishIsIgnored() {
        let (world, old, new) = two()
        let before = world.wishes
        world.switchTo("2")
        world.settle()
        world.clearLog()
        world.feed(.wish(.init(number: before, scenes: [1: .init(workspace: "1", windows: [.init(window: old, app: 1, place: .ownPlace)])], hidden: [new: 2], focus: .window(old))))
        end(world)
        #expect(world.log.isEmpty)
    }

    // MARK: - Pause, quit, lock, displays

    /// Cause 24: quitting at every moment of a switch. `check` finds windows that stay in the corner.
    @Test func quittingLeavesNothingInTheCorner() {
        for isPause in [false, true] {
            for time in 0 ... 60 {
                let (world, _, new) = two()
                world.app(of: new).delay = 15
                world.switchTo("2")
                world.pass(time)
                if isPause { world.pause() } else { world.quit() }
                end(world, "\(isPause ? "pause" : "quit") after \(time) ms")
            }
        }
    }

    /// Nobody has seen yet where it is.
    @Test func quittingRightAfterAWindowOpened() throws {
        for name in ["1", "2"] {
            let (world, old, _) = two()
            let id = try #require(world.open(on: name, app: world.app(of: old)))
            world.quit()
            end(world, "on \(name)")
            #expect(!world.isHidden(id))
        }
    }

    @Test func afterPauseTheLastWishIsMadeAgain() {
        let (world, old, _) = two()
        world.pause()
        world.settle()
        world.resume()
        end(world)
        #expect(!world.isHidden(old))
    }

    /// Cause 28, check 11.
    @Test func wakingAndDisplayChangesStartOver() {
        let world = SwitchWorld(displays: [SwitchWorld.main, SwitchWorld.second])
        let windows = ["1", "2", "3", "4"].map { world.window(on: $0) }
        world.start("3")
        world.lock()
        world.movesItself(windows[0], to: CGRect(x: 1700, y: 50, width: 500, height: 400))
        world.pass(5000)
        #expect(world.count(.asked(windows[0])) == 0, "Nothing is written while locked")
        world.wake()
        let start = world.now
        end(world)
        #expect(world.lastTime(.seen(windows[0]))! <= start + 2000)
        world.setDisplays([SwitchWorld.main])
        end(world, "unplugged") // Cause 30: the workspace with the focus is in view
        world.setDisplays([SwitchWorld.main, SwitchWorld.second])
        end(world, "plugged in")
    }

    @Test func aFreeWindowKeepsItsPlaceInRelationToTheDisplay() {
        let home = SwitchOwner.Home(frame: CGRect(x: 800, y: 525, width: 400, height: 300), display: SwitchWorld.main)
        #expect(home.frame(on: SwitchWorld.main) == home.frame)
        #expect(home.frame(on: SwitchWorld.second) == CGRect(x: 2300, y: 450, width: 400, height: 300))
        // The Dock came: it still fits, so it stays
        #expect(home.frame(on: .init(id: 1, area: CGRect(x: 0, y: 25, width: 1600, height: 900))) == home.frame)
        // A smaller display: all of it is reachable
        let small = SwitchOwner.Display(id: 1, area: CGRect(x: 0, y: 25, width: 900, height: 600))
        #expect(small.area.contains(home.frame(on: small)))
    }

    // MARK: - Pictures

    /// Check 12.
    @Test func coverFirstThenEverythingAtOnce() {
        for time in [1, 11, 50] {
            let (world, old, new) = two()
            world.app(of: new).delay = 40
            world.pictures = .covers(after: time)
            world.switchTo("2")
            let start = world.now
            end(world)
            #expect(world.happened(.covers(1), .covered(1), .asked(new), .askedFocus(new), .parked(old), .seen(new), .lands(1), .lifted(1)))
            #expect(Set([.asked(new), .askedFocus(new), .parked(old)].map { world.time($0) }) == [start + time])
            #expect(world.count(.covers(1)) == 1)
        }
    }

    @Test func aCoverThatRefusesOrHangsLeadsToThePlainWay() {
        for (pictures, wait) in [(SwitchWorld.Pictures.plain, 1), (.hang, SwitchOwner.Limit.coverAnswer)] {
            let (world, old, new) = two()
            world.pictures = pictures
            world.switchTo("2")
            let start = world.now
            end(world)
            #expect(world.time(.asked(new)) == start + wait)
            #expect(world.happened(.asked(new), .askedFocus(new), .seen(new), .parked(old)))
            if wait > 1 {
                world.switchTo("1")
                end(world)
                #expect(world.count(.covers(1)) == 1, "None for a while")
            }
        }
    }

    @Test func aCoverThatComesTooLateIsTakenAway() {
        let (world, _, _) = two()
        world.pictures = .covers(after: 300)
        world.switchTo("2")
        end(world)
        #expect(world.happened(.covers(1), .cancels(1), .covered(1), .cancels(1)) && !world.isCovered(1))
    }

    /// Who types under still pictures sees nothing of it, so they go at the limit of the old windows.
    @Test func aCoverNeverStaysLongerThanTheLimit() {
        let (world, _, new) = two()
        world.pictures = .covers(after: 5)
        world.app(of: new).hangs = true
        world.switchTo("2")
        let start = world.now
        world.pass(10000)
        #expect(!world.isCovered(1) && world.time(.lands(1)) == start + SwitchOwner.Limit.hide)
        world.app(of: new).hangs = false
        end(world)
    }

    /// A new switch under a cover: the pictures go on from where they are, and nobody sees the windows.
    @Test func anotherSwitchUnderTheCover() {
        let world = SwitchWorld()
        let windows = ["1", "2", "3"].map { world.window(on: $0) }
        world.start("1")
        world.pictures = .covers(after: 10)
        for window in windows { world.app(of: window).delay = 60 }
        world.switchTo("2")
        world.pass(30)
        world.switchTo("3")
        end(world)
        #expect(world.count(.lifted(1)) == 1 && world.count(.covers(1)) == 2 && world.front == windows[2])
    }

    @Test func missionControlEndsACover() {
        let (world, _, new) = two()
        world.pictures = .covers(after: 5)
        world.app(of: new).delay = 200
        world.switchTo("2")
        world.pass(100)
        #expect(world.isCovered(1))
        world.isScaled = true
        world.pass(5)
        #expect(!world.isCovered(1))
        world.isScaled = false
        end(world)
    }

    /// Behind a native fullscreen Space nobody sees the order, and the list has none of the windows.
    @Test(arguments: [false, true]) func outOfSightEverythingGoesOutAtOnce(isAtRest: Bool) {
        typealias Owner = SwitchOwner
        var state = Owner.State(displays: [SwitchWorld.main], now: 0), actions: [Owner.Action] = []
        func step(_ event: Owner.Event, _ now: Int) { (state, actions) = Owner.step(state, event, now: now) }
        func wish(_ number: Int, _ shown: UInt32, _ hidden: UInt32, isOutOfSight: Bool) -> Owner.Event {
            .wish(.init(number: number, scenes: [1: .init(workspace: "\(shown)", windows: [.init(window: shown, app: Int32(shown), place: .frame(SwitchWorld.main.area))], isOutOfSight: isOutOfSight)], hidden: [hidden: Int32(hidden)], focus: .window(shown), slides: true))
        }
        step(wish(1, 1, 2, isOutOfSight: false), 0)
        step(.looked([1: SwitchWorld.main.area, 2: SwitchWorld.main.area.offsetBy(dx: 1599, dy: 969)]), 0)
        if isAtRest { // The old one took its place long ago, so nothing is on its way to it any more
            if let ask = state.windows[1]?.ask { step(.answered(ask.number, .done), 50) }
            for time in [400, 800, 1200] { step(.looked([1: SwitchWorld.main.area, 2: SwitchWorld.main.area.offsetBy(dx: 1599, dy: 969)]), time) }
            #expect(state.windows[1]?.ask == nil)
        }
        step(.looked([1: nil, 2: nil]), 3000)
        if isAtRest {
            if let ask = state.windows[1]?.ask { step(.answered(ask.number, .done), 3010) }
            for time in [3400, 3800, 4200] { step(.looked([1: nil, 2: nil]), time) }
            #expect(state.windows[1]?.ask == nil)
        }
        step(wish(2, 2, 1, isOutOfSight: true), 5000)
        let kinds = actions.compactMap { action -> String? in
            switch action { case .ask: "ask"; case .focus: "focus"; case .park: "park"; case .cover: "cover"; default: nil }
        }
        #expect(kinds == ["ask", "focus", "park"])
    }

    /// The pictures give up: what is still open goes on as without them.
    @Test func losingTheCoverLosesNothing() {
        for time in 0 ... 40 {
            let (world, _, new) = two()
            world.pictures = .covers(after: 5)
            world.app(of: new).delay = 20
            world.switchTo("2")
            world.pass(time)
            world.losesCover(1)
            end(world, "after \(time) ms")
        }
    }

    // MARK: - Held by the fingers

    /// Workspace 1 with two windows, and fingers that have the pictures of it.
    private func held(_ pictures: SwitchWorld.Pictures = .covers(after: 5)) -> (world: SwitchWorld, old: UInt32, other: UInt32, new: UInt32) {
        let world = SwitchWorld()
        let old = world.window(on: "1"), other = world.window(on: "1"), new = world.window(on: "2")
        world.start("1")
        world.pictures = pictures
        world.hold()
        world.pass(10)
        return (world, old, other, new)
    }

    @Test func nothingMovesUntilTheFingersLetGo() {
        let (world, old, other, new) = held()
        world.pass(3000)
        #expect(world.held == [1] && world.isCovered(1))
        #expect(world.count(.asked(new)) == 0 && world.count(.parked(old)) == 0 && world.count(.lands(1)) == 0)
        world.letGo(at: "2")
        let start = world.now
        end(world)
        #expect(world.happened(.holds(1), .covers(1), .askedFocus(new)) && world.happened(.asked(new), .seen(new), .lands(1), .lifted(1)))
        #expect(world.time(.asked(new)) == start && world.happened(.covers(1), .parked(old)) && world.happened(.covers(1), .parked(other)))
    }

    /// The scene is the one from before, and still the pictures have to come home and go.
    @Test func goingHomeEndsItToo() {
        let (world, old, other, new) = held()
        world.letGo()
        end(world)
        #expect(world.happened(.holds(1), .covers(1), .lands(1), .lifted(1)))
        #expect([old, other, new].allSatisfy { world.count(.asked($0)) == 0 && world.count(.parked($0)) == 0 })
    }

    @Test func theFingersAreBackWhileThePicturesAreStillOnTheirWay() {
        for time in 0 ... 400 {
            let (world, _, _, new) = held()
            world.app(of: new).delay = 40
            world.letGo(at: "2")
            world.pass(time)
            world.hold()
            world.pass(500)
            world.letGo(at: "1")
            end(world, "after \(time) ms")
        }
    }

    @Test func letGoBeforeThePicturesAreUp() {
        for name in ["2", nil] {
            for time in [1, 20, 49] {
                for passed in [0, 10] {
                    let world = SwitchWorld()
                    let old = world.window(on: "1"), new = world.window(on: "2")
                    world.start("1")
                    world.pictures = .covers(after: time)
                    world.hold()
                    world.pass(min(passed, time - 1))
                    world.letGo(at: name)
                    #expect(world.count(.parked(old)) == 0 && world.count(.asked(new)) == 0)
                    end(world, "\(name ?? "home"), \(time) ms")
                    #expect(!world.isCovered(1) && world.happened(.holds(1), .covers(1), .lifted(1)))
                }
            }
        }
    }

    /// The fingers move the windows themselves then.
    @Test func aHoldThatIsRefusedOrNotAnswered() {
        for pictures in [SwitchWorld.Pictures.plain, .hang, .covers(after: 300)] {
            let (world, _, _, _) = held(pictures)
            world.pass(SwitchOwner.Limit.holdAnswer)
            #expect(world.held.isEmpty && !world.state.stages[0].isHeld)
            world.pass(400)
            #expect(!world.isCovered(1) && world.count(.lands(1)) == 0)
            world.pictures = .covers(after: 5)
            world.switchTo("2")
            end(world)
            #expect(world.count(.covers(1)) == 1, "A key still gets pictures")
        }
    }

    /// Nobody answers at the release. The pictures stand anywhere, so they stay until the windows are there.
    @Test func noAnswerWhenTheyLetGo() {
        let (world, old, _, new) = held()
        world.pictures = .hang
        world.app(of: new).delay = 200
        world.letGo(at: "2")
        end(world)
        #expect(world.count(.cancels(1)) == 0 && world.happened(.seen(new), .lands(1), .lifted(1)) && world.count(.parked(old)) == 1)
    }

    /// Whatever ends it, it ends, and everything is right after that. `goesHome`: by the pictures, not at once.
    @Test func everyWayOutOfAHold() {
        let ways: [(name: String, goesHome: Bool, run: (SwitchWorld, UInt32) -> Void)] = [
            ("click", true, { $0.click($1) }),
            ("switch", true, { world, _ in world.switchTo("2") }),
            ("focus next", true, { world, _ in world.focusNext() }),
            ("swap", true, { world, _ in world.swap() }),
            ("move", true, { world, _ in world.moveWindow(to: "2", follow: false) }),
            ("Cmd-Tab", true, { $0.bringsToFront($1, isKnown: true) }),
            ("another app", true, { $0.bringsToFront($1, isKnown: false) }),
            ("open", true, { world, _ in _ = world.open(on: "1", app: world.newApp()) }),
            ("close", true, { $0.close($1) }),
            ("minimise", true, { $0.leave($1) }),
            ("lost", true, { world, _ in world.feed(.release(nil)) }),
            ("silence", true, { world, _ in world.pass(SwitchOwner.Limit.hold) }),
            ("the pictures give up", false, { world, _ in world.losesCover(1) }),
            ("another Space", false, { world, _ in world.feed(.spaceChanged) }),
            ("Mission Control", false, { world, _ in world.isScaled = true; world.pass(20); world.isScaled = false }),
            ("lock", false, { world, _ in world.lock(); world.pass(50); world.wake() }),
            ("sleep", false, { world, _ in world.wake() }),
            ("pause", false, { world, _ in world.pause() }),
            ("quit", false, { world, _ in world.quit() }),
            ("displays", false, { world, _ in world.setDisplays([SwitchWorld.second]) }),
        ]
        for way in ways {
            for isUp in [true, false] {
                let world = SwitchWorld()
                _ = world.window(on: "1")
                let other = world.window(on: "1")
                _ = world.window(on: "2")
                world.start("1")
                world.pictures = .covers(after: 40)
                world.hold()
                world.pass(isUp ? 100 : 10)
                way.run(world, other)
                world.pass(20)
                #expect(world.held.isEmpty || !isUp, "\(way.name)")
                #expect(!world.state.stages.contains { $0.isHeld } || !isUp && ["lost", "the pictures give up"].contains(way.name), "\(way.name), up: \(isUp)")
                if isUp { #expect((world.count(.covers(1)) > 0) == way.goesHome, "\(way.name)") }
                if world.state.stages.contains(where: \.isHeld) { world.letGo() }
                end(world, "\(way.name), up: \(isUp)")
            }
        }
    }

    /// macOS tells nobody that Mission Control comes up.
    @Test func missionControlIsNoticedWhileNothingMoves() {
        let (world, _, _, _) = held()
        world.pass(1000)
        let looks = world.looks
        world.pass(1000)
        #expect((3 ... 5).contains(world.looks - looks))
    }

    /// What happens by itself on the other display is none of the fingers' business. A key ends the hold, wherever it goes.
    @Test func theOtherDisplayGoesOnMeanwhile() {
        let world = SwitchWorld(displays: [SwitchWorld.main, SwitchWorld.second])
        _ = world.window(on: "1")
        let third = world.window(on: "3"), beside = world.window(on: "3"), fourth = world.window(on: "4")
        world.start("3")
        world.pictures = .covers(after: 5)
        world.hold(1)
        world.pass(10)
        world.close(beside)
        world.pass(1000)
        #expect(world.held == [1] && world.happened(.asked(third), .seen(third)))
        world.switchTo("4")
        world.pass(1000)
        #expect(world.held.isEmpty && !world.isCovered(1) && world.front == fourth && world.count(.parked(third)) == 1)
        end(world)
    }

    /// The fingers begin, stay, let go and are lost anywhere between the commands of `randomSequences`.
    @Test func randomSequencesWithSwipes() {
        if let seed = ProcessInfo.processInfo.environment["WM_SWIPE_SEED"].flatMap(UInt64.init) {
            let short = SwitchSequence(seed: seed, swipes: true).shortened { !$0.isEmpty }, world = short.run()
            return print("Shortest: \(short.steps)\n\(world.text)\n\(world.check().joined(separator: "\n"))")
        }
        let failures = SwitchSequence.failures(1 ... 10000, swipes: true)
        print("Random sequences with swipes: \(failures.count) went wrong")
        for (seed, faults) in failures.sorted(by: { $0.key < $1.key }).prefix(20) { Issue.record("Seed \(seed): \(faults.joined(separator: "; "))") }
    }

    // MARK: - Everything at once

    /// Check 8. To look at one: `WM_SWITCH_SEED=17 swift test --scratch-path build/swiftpm-test --filter randomSequences`
    /// prints the shortest sequence that still goes wrong, and its log.
    @Test func randomSequences() {
        if let seed = ProcessInfo.processInfo.environment["WM_SWITCH_SEED"].flatMap(UInt64.init) {
            let sequence = SwitchSequence(seed: seed), world = sequence.run(), faults = world.check()
            print("Seed \(seed): \(sequence.steps)\n\(world.text)\n\(faults.joined(separator: "\n"))")
            if !faults.isEmpty {
                let short = sequence.shortened { !$0.isEmpty }, world = short.run()
                print("\nShortest: \(short.steps)\n\(world.text)\n\(world.check().joined(separator: "\n"))")
            }
            return
        }
        let count = ProcessInfo.processInfo.environment["WM_SWITCH_SEQUENCES"].flatMap(UInt64.init) ?? 10000
        let failures = SwitchSequence.failures(1 ... count)
        print("Random switch sequences, seeds 1 to \(count): \(failures.count) went wrong")
        for (seed, faults) in failures.sorted(by: { $0.key < $1.key }).prefix(20) { Issue.record("Seed \(seed): \(faults.joined(separator: "; "))") }
    }
}
