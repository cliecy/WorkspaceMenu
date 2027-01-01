@testable import AppBundle
import AppKit
import Common
import Testing

/// The cases that addendum3.md of decision 3 names, as far as a person can see them: each test begins with the letter and number of
/// its point. The judge watches all of them, so most only have to say what happens. The others have tests with their part.
///
/// Every world has the workspaces 1 to 4, begins on 1, and window 1 has the keys. With two displays 3 and 4 are on the second.
@Suite(.serializedGlobally) @MainActor struct NamedCasesTest {
    // MARK: Focus

    @Test(arguments: ["move-node-to-workspace 3", "close"]) func f1AnOvertakenCommandWorksOnItsOwnWindow(_ command: String) {
        on(world([takes(300.ms), usual], [w(0, 1), w(1, 4)])) { run in
            run.does("\(command); wait 40; workspace 4; wait 5000")
            // Its window is no longer in front when a slow app has let `close` begin. Then it closes nothing
            #expect(run.home(of: 1) == (command == "close" ? "1" : "3"))
            #expect(run.home(of: 2) == "4")
            run.expect(4, 2)
        }
    }

    @Test func f1CloseAfterAClickClosesTheClickedWindow() {
        on(world([takes(300.ms), usual], [w(0, 1), w(0, 1), w(1, 2)])) { run in
            run.does("click -2; wait 100; close; wait 6000")
            #expect(run.window(1).place == .desktop)
            #expect(run.window(2).place == .closed)
        }
    }

    /// Also F12.
    @Test func f1ThreeKeysMakeThreeSteps() {
        var world = usualWorld
        world.breath = 10.ms
        on(world) { run in
            run.does("workspace next; workspace next; workspace next; wait 1500")
            run.expect(4, 4)
        }
    }

    @Test func f2CmdTabBackToAWorkspaceIsFollowed() {
        on(usualWorld) { run in
            run.does("workspace 2; wait 300; workspace 3; wait 300; tab 1; wait 1500")
            run.expect(2, 2)
        }
    }

    @Test func f2AClickInTheRightWindowOpensNoGateForALateApp() {
        on(world([comes(350.ms), usual, usual, usual], one)) { run in
            run.does("workspace 2; wait 40; workspace 1; wait 40; workspace 4; wait 250; click -4; wait 2000")
            run.expect(4, 4)
        }
    }

    @Test func f2AClickOnAWindowOnItsWayOutChangesNothing() {
        on(world([usual, shows(150.ms), usual, usual], one)) { run in
            run.does("workspace 2; wait 50; clickLate -1; wait 2000")
            run.expect(2, 2)
            #expect(run.window(1).positions == run.before[1]!.positions + 1)
        }
    }

    @Test func f2AClickInTheDockIsFollowed() {
        on(usualWorld) { run in
            run.does("workspace 3; wait 600; dock 0; wait 1500")
            run.expect(1, 1)
        }
    }

    /// An app that isn't in front 50 ms after it was asked is asked once more, and it does both. The person has gone on by then.
    /// Seeds 231 and 177.
    @Test(arguments: ["focus right", "click -1", "workspace 2"]) func f2AnAppThatIsAskedTwiceComesTwice(_ step: String) {
        on(world([usual, comes(100.ms), usual], [w(0, 1), w(1, 1), w(2, 1), w(0, 2)])) { run in
            run.does("focus right; wait 70; \(step); wait 2000")
            switch step {
                case "focus right": run.expect(1, 3)
                case "click -1": run.expect(1, 1)
                default: run.expect(2, 4)
            }
        }
    }

    /// The same with Cmd-Tab between the two. The person has chosen an app on another workspace, and the slow one, which was asked for before
    /// that, comes once more on top of it. The second time can take a little longer. In seeds 10939 and 10148 it is more than 100 ms longer, and
    /// then the keys go to the slow one.
    @Test(arguments: [1, 40, 80], [100, 180, 250]) func f19CmdTabBetweenTheTwo(_ cost: Int, _ later: Int) {
        for (seed, pause) in [60, 120, 180, 240, 300, 360, 420, 500].enumerated() {
            var slow = takes(cost.ms)
            slow.comesAfter = later.ms ... (later + 80).ms
            var world = world([usual, usual, slow], [w(0, 1), w(1, 3), w(2, 4)])
            (world.seed, world.habits.holdsCommandFor) = (UInt64(seed + 1), 60.ms)
            on(world) { run in
                run.does("workspace 3; wait 800; workspace 1; wait 1500; workspace 4; wait \(pause); tab 1; wait 3000")
                #expect(run.focused == "3", "pause \(pause)")
                run.expect(3, 2)
            }
        }
    }

    /// An app that is slow to come is asked twice, and comes once. That is no reason to take the keys from a window that it opens later.
    @Test(arguments: [30, 60, 120], [300, 600, 900]) func f18AWindowThatOpensKeepsTheKeys(_ later: Int, _ pause: Int) {
        for last in [1, 3] {
            on(world([usual, comes(later.ms), usual, usual], [w(0, 1), w(2, 2), w(1, 3), w(3, 4)])) { run in
                run.does("workspace 3; wait 800; workspace 4; wait 800; workspace \(last); wait \(pause); open 1; wait 3000")
                run.expect(last, 5)
            }
        }
    }

    /// Within a second of the key the person has done nothing that could have brought it.
    @Test(arguments: [500, 1500]) func f2AnAppThatNobodyAskedForIsFollowedLater(_ later: Int) {
        on(usualWorld) { run in
            run.does("click -1; wait 400; workspace 3; wait \(later); comes 3; wait 1500")
            run.expect(later < 1000 ? 3 : 4, later < 1000 ? 3 : 4)
        }
        // Its window is in view on the other display
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            run.does("click -1; wait 400; workspace 2; wait \(later); comes 2; wait 1500")
            run.expect(later < 1000 ? 2 : 3, later < 1000 ? 2 : 3)
        }
    }

    @Test func f2AnotherShortcutAfterABurstChangesNothing() {
        on(world([usual, comes(300.ms), usual, usual], one)) { run in
            run.does("workspace 2; wait 40; workspace 3; wait 40; fullscreen; wait 2000")
            run.expect(3, 3)
        }
    }

    /// Of a slow app, on the screen for a while when they go on, and the engine doesn't know yet what it is. It doesn't follow them.
    @Test(arguments: [1, 15, 40, 120], [300, 600, 1200, 2400]) func aNewWindowBelongsWhereItCameUp(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait \(1500 + 10 * cost); open 0; wait \(pause); workspace 2; wait \(3000 + 40 * cost)")
            run.expect(2, 3)
            #expect(run.home(of: 4) == "1")
            run.does("workspace 1; wait \(2000 + 20 * cost)")
            #expect(run.window(4).shown.minX < 1900 && run.window(4).isOnScreen)
        }
    }

    /// The same if it is the first window of an empty workspace, which the engine has forgotten by then. It comes back on its display.
    @Test(arguments: [1, 40, 120], [700, 1500]) func aFirstWindowBelongsWhereItCameUp(_ cost: Int, _ pause: Int) {
        for display in [1, 2] {
            on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 2), w(2, 3)], displays: two)) { run in
                run.does("click -1; wait \(1500 + 10 * cost); workspace 5; wait 1500")
                if display == 2 { run.does("move-workspace-to-monitor --wrap-around next; wait 1500") }
                run.does("open 0; wait \(pause); workspace \(display == 2 ? 3 : 1); wait \(3000 + 40 * cost)")
                #expect(run.home(of: 4) == "5")
                run.does("workspace 5; wait \(2000 + 20 * cost)")
                #expect(run.home(of: 4) == "5" && run.window(4).isOnScreen, "from display \(display)")
                #expect((run.window(4).shown.midX < 1920) == (display == 1), "from display \(display): \(run.window(4).shown)")
            }
        }
    }

    /// J1, seeds 10294 and 60159. The display shows a window in native fullscreen, and a key that names the display goes to that one
    /// and not to the workspace behind it.
    @Test(arguments: ["focus-monitor --wrap-around next", "focus-monitor --wrap-around prev", "focus-monitor main",
                      "focus --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors left"])
    func j1AKeyToADisplayGoesToItsFullscreen(_ command: String) {
        let windows = [w(0, 1), w(1, 1), w(2, 3)]
        if !command.hasPrefix("focus --") {
            on(world([usual, usual, usual], windows)) { run in
                run.does("native; wait 2000; \(command); wait 2000")
                #expect(run.mac.keyWindow?.id == 1 && run.window(1).isOnScreen)
            }
        }
        // Whether `focus` goes to another display, the judge doesn't know
        on(world([usual, usual, usual], windows, displays: two), allows: command.hasPrefix("focus --") ? [.shown] : []) { run in
            run.does("native; wait 2000; focus-monitor right; wait 1000")
            #expect(run.mac.keyWindow?.id == 3)
            // From the second display there is only the one on the left, or for the last command the one to wrap around to
            run.does("\(command.replacingOccurrences(of: " left", with: " right")); wait 2000")
            #expect(run.mac.keyWindow?.id == 1 && run.window(1).isOnScreen)
        }
    }

    /// J4, seed 60128. A tile is moved a little right after a switch, while it is still asked for its place. It goes back when they let go.
    @Test(arguments: [5, 45, 100, 200, 400], [1, 15, 70]) func j4ATileInTheHandIsAskedAgainWhenItIsLetGo(_ pause: Int, _ cost: Int) {
        for steps in ["drag -1 8 -3", "grab -1 8 -3; wait 700; letGo"] {
            on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
                run.does("wait 1500")
                let places = [1, 2].map { run.window($0).shown }
                run.does("workspace 2; wait 1500; workspace 1; wait \(pause); \(steps); wait 3000")
                for (id, place) in zip([1, 2] as [UInt32], places) {
                    let frame = run.window(id).shown
                    #expect(frame.size == place.size && abs(frame.minX - place.minX) <= 1 && abs(frame.minY - place.minY) <= 1, "\(steps): window \(id) at \(frame), not \(place)")
                }
            }
        }
    }

    @Test func f2AWorkspaceWaitsForItsAppThatHangs() {
        on(usualWorld) { run in
            run.does("hangs 2 2000; workspace 3; wait 4000")
            run.expect(3, 3)
        }
    }

    @Test func f2CmdTabAwayFromAnAppThatHangs() {
        on(usualWorld) { run in
            run.does("hangs 1 2000; workspace 2; wait 300; tab 2; wait 4000")
            run.expect(3, 3)
        }
    }

    /// Its app is in front all the time, with a window on each of the two.
    @Test func f3TheRightOneOfTwoWindowsOfAnApp() {
        on(world([usual, takes(80.ms)], [w(0, 1), w(1, 2), w(1, 3)])) { run in
            run.does("workspace 2; wait 40; workspace 1; wait 40; workspace 3; wait 4000")
            run.expect(3, 3)
        }
    }

    @Test func f3AnAppThatHangsStillComesToTheFront() {
        on(world([usual, usual], [w(0, 1), w(1, 1), w(1, 3)], displays: two)) { run in
            run.does("hangs 1 1500; workspace 3; wait 200")
            #expect(run.mac.front === run.mac.apps[1])
            run.does("wait 3000")
            run.expect(3, 3)
        }
    }

    /// Cmd-Q on the only window of 3. macOS brings the app from 4.
    @Test func f4TheAppInFrontQuits() {
        on(usualWorld) { run in
            run.does("workspace 4; wait 1000; workspace 3; wait 1000")
            let written = run.window(4).positions
            run.does("quits 2; wait 2000")
            run.expect(3, nil)
            #expect(run.window(4).positions == written)
        }
    }

    @Test func f4AWindowClosesAfterTheSwitchAwayFromIt() {
        on(usualWorld) { run in
            run.does("workspace 3; wait 560; shut -1; wait 1500")
            run.expect(3, 3)
        }
    }

    /// Seed 136: the app is slow to say that its window is gone.
    @Test(arguments: [1, 40, 70, 100]) func f4TheOtherWindowOfTheAppIsOnAnotherWorkspace(_ cost: Int) {
        on(world([usual, takes(cost.ms)], [w(0, 1), w(1, 2), w(1, 4)])) { run in
            run.does("workspace 4; wait 1500; close; wait 5000")
            run.expect(4, nil)
            run.does("workspace 2; wait 2500; shut -2; wait 5000")
            run.expect(2, nil)
        }
    }

    /// Seeds 174 and 189: the window before it belongs to another app, and macOS shows the other window of the same app first.
    @Test(arguments: [15, 100, 200]) func f4AfterCloseTheWindowBeforeItKeepsTheKeys(_ later: Int) {
        on(world([usual, comes(later.ms)], [w(0, 1), w(1, 1), w(0, 1)])) { run in
            run.does("click -2; wait 1500; click -3; wait 1500; close; wait 3000")
            run.expect(1, 2)
        }
    }

    /// The same in an app with a window that nobody has ever seen. It could be a tab, so the closed window keeps its place until it is gone. No
    /// tab shows, and the keys go to the window used before, which isn't the one that macOS has for this app.
    @Test(arguments: [1, 40], [nil, 230]) func f55AfterCloseInAnAppWithAHiddenWindow(_ cost: Int, _ fades: Int?) {
        for isSameApp in [true, false] {
            var app = takes(cost.ms)
            app.hasHiddenWindow = true
            var world = world([app, usual], [w(0, 1), w(isSameApp ? 0 : 1, 1), w(0, 1)])
            world.habits.fadesFor = fades?.ms
            on(world) { run in
                run.does("click -1; wait 1500; click -2; wait 1500; click -3; wait \(1500 + cost * 25); close; wait 3000")
                run.expect(1, 2)
            }
        }
    }

    /// And the person does something else right after that `close`. It is newer than anything the app or the closed window still does.
    @Test(arguments: ["click -1", "tab 2", "workspace 3"], [nil, 230]) func f55SomethingElseAfterThatClose(_ step: String, _ fades: Int?) {
        for cost in [1, 40] {
            for pause in [40, 80, 130, 200, 300, 450] {
                var app = takes(cost.ms)
                app.hasHiddenWindow = true
                var world = world([app, usual, usual], [w(0, 1), w(1, 1), w(0, 1), w(2, 2), w(1, 3)])
                (world.habits.fadesFor, world.habits.holdsCommandFor) = (fades?.ms, 60.ms)
                on(world) { run in
                    run.does("click -1; wait 1500; click -2; wait 1500; click -3; wait \(1500 + cost * 25); close; wait \(pause); \(step); wait 3000")
                    switch step {
                        case "click -1": run.expect(1, 1)
                        case "tab 2": run.expect(2, 4)
                        default: run.expect(3, 5)
                    }
                }
            }
        }
    }

    /// The app quits with its last window, and only with that. `before`: what it still has, and Accessibility names none of these: a tab behind,
    /// a window in native fullscreen, or one that nobody has ever seen.
    @Test(arguments: ["changeTab front", "native", "old tabs", "minimise -4"], [1, 40]) func e54NoAppQuitsThatHasMore(_ before: String, _ cost: Int) {
        for fades in [nil, 230] {
            var window = w(0, 1)
            if before == "old tabs" { window.tabs = 3 }
            var world = world([takes(cost.ms), usual, usual], [window, w(1, 1), w(2, 2)] + (before == "native" || before == "minimise -4" ? [w(0, 1)] : []))
            world.habits.fadesFor = fades?.ms
            on(world, allows: before == "minimise -4" ? [.keysLate] : []) { run in
                run.does("click -\(before == "old tabs" ? 3 : 1); wait \(1500 + cost * 25)")
                if before == "native" { run.does("click -4; wait 1500; native; wait 2500; click 1; wait 1500") } else if before != "old tabs" { run.does("\(before); wait 1500") }
                run.does("click -\(before == "old tabs" ? 3 : 1); wait 1500; close --quit-if-last-window; wait 3000")
                #expect(!run.mac.apps[0].hasEnded, "\(before)")
            }
        }
    }
    /// tabs-2: many apps keep a window that they have closed or never shown. Nobody can go back to that one.
    @Test(arguments: [1, 40]) func e54TheAppQuitsWithAWindowThatItOnlyKeeps(_ cost: Int) {
        var app = takes(cost.ms)
        app.hasHiddenWindow = true
        on(world([app, usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait \(1500 + cost * 25); close --quit-if-last-window; wait 3000")
            #expect(run.mac.apps[0].hasEnded)
        }
    }
    @Test(arguments: [nil, 230], [1, 40]) func e54TheAppQuitsWithItsLastWindow(_ fades: Int?, _ cost: Int) {
        var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 1)])
        world.habits.fadesFor = fades?.ms
        on(world) { run in
            run.does("click -1; wait \(1500 + cost * 25); shut -4; wait 2500; click -1; wait 1500; close --quit-if-last-window; wait 3000")
            #expect(run.mac.apps[0].hasEnded)
            run.expect(1, 2)
        }
    }

    /// "Do you want to save?" The person has to answer that.
    @Test func f4AWindowThatAsksBeforeItClosesKeepsTheKeys() {
        on(world([asks, usual, usual], [w(0, 1), w(1, 1), w(2, 3)]), allows: [.slides, .sizes]) { run in
            run.does("close; wait 2000")
            run.expect(1, 1)
        }
    }

    /// Cmd-W, Cmd-H and Cmd-Q. macOS goes on with an app from another workspace, and nobody has chosen that one. The engine hears only
    /// of Command, as with Cmd-Tab. `held`: it is let go before macOS has the next app in front, or after that.
    @Test(arguments: ["shut -1", "hide 0", "quits 0"], [30, 100, 200]) func f15CommandWithAnotherKeyIsNoCmdTab(_ step: String, _ held: Int) {
        for (seed, cost) in [1, 10, 40, 100, 1, 10, 40, 100, 200, 200].enumerated() {
            var world = world([takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 2), w(2, 3), w(3, 4)])
            world.seed = UInt64(seed)
            (world.habits.holdsCommandFor, world.habits.tellsHiddenAfter) = (held.ms, 100.ms)
            on(world) { run in
                run.does("workspace 2; wait 1000; workspace 1; wait 2000; \(step); wait 3000")
                run.expect(1, nil)
            }
        }
    }

    /// A window goes, and its app has another one on another workspace. macOS shows that one at once, and nobody has chosen it, not with
    /// Cmd-` either. `told`: the app says only then that the first one is in the Dock. `held`: Cmd-M or Cmd-W, else the pointer. Seed 68.
    @Test(arguments: ["minimise -3", "shut -3"], [0, 330]) func f16TheOtherWindowOfAnAppIsNotFollowed(_ step: String, _ told: Int) {
        for (seed, cost) in [1, 40, 100].enumerated() {
            for held in [nil, 30, 140] {
                for pause in cost == 100 ? [300, 2500] : [150, 300, 2500] { // Before that its app is still to raise it
                    var world = world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 2), w(1, 4), w(2, 3)])
                    world.seed = UInt64(seed)
                    (world.habits.holdsCommandFor, world.habits.tellsMinimisedAfter) = (held?.ms, told.ms)
                    on(world, isRead: true) { run in
                        run.does("workspace 4; wait \(pause); \(step)")
                        let raises = run.raises(of: 3)
                        run.does("wait 4000")
                        run.expect(4, nil)
                        // On a real Mac that could bring it back from the Dock
                        if pause == 2500, step == "minimise -3" { #expect(run.raises(of: 3) == raises) }
                    }
                }
            }
        }
    }

    /// The last window of a workspace closes, and its app stays in front, as most do. The engine is still at it when the person has
    /// chosen another app already. An empty workspace gives the keys to the desktop, but not then. `first`: what a call takes in the
    /// app of the closed window.
    @Test(arguments: [10, 40, 100], [60, 80, 100, 120, 140, 170, 200, 300]) func f17TheEmptyDesktopDoesntTakeTheKeysFromAChosenApp(_ first: Int, _ pause: Int) {
        for (seed, cost) in [1, 100].enumerated() {
            for choice in ["tab 2", "dock 2"] {
                var world = world([takes(first.ms), usual, takes(cost.ms), usual], [w(0, 1), w(1, 2), w(2, 3), w(3, 4)])
                world.seed = UInt64(seed)
                world.habits.holdsCommandFor = 60.ms
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 2000; shut -1; wait \(pause); \(choice); wait 3000")
                    run.expect(3, 3)
                }
            }
        }
    }

    /// f15 and f16 with a window beside it, which gets the keys. `isSame`: the app of the one that goes has another window on workspace 2.
    @Test(arguments: ["minimise -1", "shut -1"], [true, false]) func f16TheWindowBesideItGetsTheKeys(_ step: String, _ isSame: Bool) {
        for (seed, cost) in [1, 40, 100, 1, 40, 100].enumerated() {
            for held in [nil, 30, 140] {
                var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(isSame ? 0 : 2, 2)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.tellsMinimisedAfter) = (held?.ms, 330.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 1000; click -1; wait 2000; \(step); wait 4000")
                    run.expect(1, 2)
                    #expect(run.window(1).place == (step == "shut -1" ? .closed : .dock))
                }
            }
        }
    }

    /// The other side of f15 and f16: a window goes, and then the person chooses an app with Cmd-Tab or in the Dock. `cost`: what an
    /// answer of the first app takes, so that the engine can hear of the window later than of the choice. Most apps stay in front.
    @Test(arguments: ["shut -1", "minimise -1"], ["tab 1", "dock 1"]) func f15AChoiceAfterThatIsFollowed(_ step: String, _ choice: String) {
        for (cost, stays) in [(1, false), (40, false), (100, false), (1, true), (40, true), (100, true), (300, true)] {
            for held in [nil, 60, 140] {
                for pause in [90, 160, 300, 700, 2500] {
                    // The one that may end is the last, so that the others keep their numbers
                    var world = world([usual, usual, usual, takes(cost.ms, ends: !stays)], [w(3, 1), w(0, 2), w(1, 3), w(2, 4)])
                    (world.habits.holdsCommandFor, world.habits.tellsMinimisedAfter) = (held?.ms, 330.ms)
                    on(world) { run in
                        run.does("workspace 2; wait 1000; workspace 1; wait 2000; \(step); wait \(pause); \(choice); wait 3000")
                        #expect(run.focused == "3" && run.mac.keyWindow?.id == 3, "\(cost) ms, stays: \(stays), held \(held ?? 0) ms, \(pause) ms later")
                    }
                }
            }
        }
    }

    /// The person types in something that isn't ours, such as a password dialog.
    @Test func f4AWindowThatDidntHaveTheKeysCloses() {
        on(world([usual, usual], [w(0, 1), w(1, 1), w(1, 2)])) { run in
            run.judge.leaves()
            run.mac.comesToFront(nil)
            run.does("wait 500; shut -2; wait 1500")
            #expect(run.mac.front == nil && !run.mac.isProgramInFront)
        }
    }

    @Test(arguments: ["workspace 2", "move-node-to-workspace 3", "close", "shut -1", "minimise -1"]) func f5AnEmptyWorkspaceTakesTheKeys(_ step: String) {
        on(world([usual, usual, usual, usual], [w(0, 1), w(1, 3), w(2, 3), w(3, 4)])) { run in
            run.does("\(step); wait 2000")
            run.expect(step == "workspace 2" ? 2 : 1, nil)
            #expect(run.hasNobodyTheKeys)
        }
    }

    /// macOS loses the first request, or the first two, and the app that was left keeps the keys.
    @Test(arguments: [50, 200]) func f5TheEmptyDesktopIsAskedForAgain(_ time: Int) {
        var world = world([usual, usual, usual, usual], [w(0, 1), w(1, 3), w(2, 3), w(3, 4)])
        world.habits.losesProgramFor = time.ms
        on(world) { run in
            run.does("workspace 2; wait 30")
            #expect(!run.mac.isProgramInFront)
            run.does("wait 1000")
            run.expect(2, nil)
            #expect(run.mac.isProgramInFront)
        }
    }

    /// The person presses ⌘M or clicks in another app, and macOS takes the last shortcut of ours for the time of a usual request:
    /// it drops every one, however often it comes. As if a click had asked, it takes the first. Seen on a real Mac (x19, 27.2.1).
    @Test(arguments: ["minimise -1", "shut -1", "hide 0", "quits 0"], [false, true]) func f5AnExpiredRequestBringsNobody(_ step: String, _ asUser: Bool) {
        var world = world([usual, usual, usual, usual], [w(0, 1), w(0, 3), w(1, 2), w(2, 4)])
        (world.habits.takesUserRequests, world.habits.holdsCommandFor) = (asUser, 30.ms)
        on(world, allows: asUser ? [] : [.keysWrong, .keysHidden, .keysLate, .model]) { run in
            run.does("workspace 3; wait 1000; workspace 1; wait 2500; \(step); wait 1500")
            #expect(run.mac.isProgramInFront == asUser)
            if asUser { #expect(run.focused == "1") }
            run.does("workspace 2; wait 1000; workspace 5; wait 500")
            #expect(run.mac.isProgramInFront) // Our own shortcut is the last key, so this one is never old
        }
    }

    /// The same from the command line, with a click in an app as the last thing that the person did.
    @Test(arguments: [false, true]) func f5AnExpiredRequestFromTheCommandLineBringsNobody(_ asUser: Bool) {
        var world = world([usual, usual], [w(0, 1), w(1, 3)])
        world.habits.takesUserRequests = asUser
        on(world, allows: asUser ? [] : [.keysWrong, .keysHidden, .keysLate, .model]) { run in
            run.does("workspace 1; wait 1500; click 0; wait 1500")
            run.judge.presses("workspace 2")
            run.engine.hearsFromCommandLine("workspace 2")
            run.does("wait 1500")
            #expect(run.mac.isProgramInFront == asUser)
            if asUser { run.expect(2, nil) }
        }
    }

    /// The only window of the workspace goes, and its app has another one on a hidden workspace. macOS gives that one the keys. Seen on a
    /// real Mac: they stayed there. `lost`: macOS loses the requests for the desktop for that long. `again`: its app takes the keys once more, and
    /// nobody is told if that is less than nothing.
    @Test(arguments: ["minimise -1", "shut -1", "hide 0", "quits 0", "close", "move-node-to-workspace 4"], [0, 50, 200, 400]) func f5NoHiddenWindowKeepsTheKeysOfAnEmptyWorkspace(_ step: String, _ lost: Int) {
        for (seed, told) in [0, 160, 330].enumerated() {
            for held in [nil, 30, 200] {
                for (pause, again) in [(300, nil), (2500, nil), (2500, 60), (2500, 330), (2500, -330)] as [(Int, Int?)] {
                    var world = world([usual, usual, usual, usual], [w(0, 1), w(0, 3), w(1, 2), w(2, 4)])
                    world.seed = UInt64(seed + 1)
                    (world.habits.takesKeysAgainAfter, world.habits.takesKeysUnheard) = (again.map { abs($0).ms }, again.map { $0 < 0 } ?? false)
                    (world.habits.tellsMinimisedAfter, world.habits.holdsCommandFor, world.habits.losesProgramFor) = (told.ms, held?.ms, lost.ms)
                    // The judge takes what nobody is told for what the person wants. Only the end counts then
                    on(world, allows: again ?? 0 < 0 ? [.keysWrong, .keysHidden, .model] : []) { run in
                        run.does("workspace 3; wait 1000; workspace 1; wait \(pause); \(step); wait 1500")
                        #expect(run.mac.isProgramInFront && run.focused == "1", "told \(told) held \(held ?? 0) pause \(pause) again \(again ?? 0)")
                    }
                }
            }
        }
    }

    /// An app opens a window by itself on an empty workspace. The engine doesn't know that window yet, only the ones of the app that are
    /// out of sight, and the desktop must not take the keys back. Seed 10209 at 400 ms.
    @Test(arguments: [1, 40, 100], [50, 200, 400, 600]) func f5AWindowThatOpensThereKeepsTheKeys(_ cost: Int, _ pause: Int) {
        on(world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 2), w(2, 1)])) { run in
            run.does("workspace 2; wait 800; workspace 1; wait 800; workspace 3; wait \(pause); open 1")
            var hasCome = false
            for _ in 0 ..< 60 {
                run.does("wait 50")
                if run.mac.keyWindow?.id == 4 { hasCome = true } else { #expect(!hasCome) }
            }
            run.expect(3, 4)
        }
    }

    @Test func f6TheKeyForTheWorkspaceInFrontBringsItsWindow() {
        on(usualWorld) { run in
            run.judge.leaves()
            run.mac.comesToFront(nil)
            run.does("wait 500; list-workspaces --focused; wait 1000")
            #expect(run.mac.front == nil)
            run.does("workspace 1; wait 1000")
            run.expect(1, 1)
        }
    }

    @Test func f8FromNativeFullscreenToAnEmptyWorkspace() {
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 3)])) { run in
            run.does("native; wait 1500; workspace 2; wait 2000")
            run.expect(2, nil)
            #expect(run.mac.isProgramInFront)
        }
    }

    /// While the Space is in front nobody sees the desktop, so what is left on it can go at once.
    @Test(arguments: [0, 450]) func f8FromNativeFullscreenToAnotherWorkspace(_ slide: Int) {
        var world = world([usual, usual, usual], [w(0, 1), w(1, 1, free), w(2, 2)])
        world.habits.slidesSpacesFor = slide.ms
        on(world) { run in
            run.does("native; wait 1500; workspace 2; wait 250")
            #expect(run.mac.isOutOfSight(run.window(2).own))
            run.does("wait 2000")
            run.expect(2, 3)
        }
    }

    /// The free window has said yes and was still seen in the corner when the desktop went aside. Seed 112.
    @Test func o8NativeFullscreenBeforeAWindowHasArrived() {
        var world = world([usual, usual, shows(250.ms)], [w(0, 1), w(2, 2, free), w(1, 2)])
        world.habits.slidesSpacesFor = 450.ms
        on(world) { run in
            run.does("workspace 2; wait 1500; workspace 1; wait 1500; workspace 2; wait 60; native; wait 1500; workspace 1; wait 300")
            #expect(run.mac.isOutOfSight(run.window(2).own))
            run.does("wait 2000")
            run.expect(1, 1)
        }
    }

    /// An app says yes, and its window stays in the corner, with a piece in view. Behind a fullscreen Space nobody can see that. The corner
    /// is not where the person had it.
    @Test func o8AWindowThatStaysInItsCornerBehindNativeFullscreen() {
        var sticky = usual
        sticky.sliver = CGSize(width: 18, height: 76)
        var world = world([usual, usual, sticky], [w(0, 1), w(2, 2, free), w(1, 2)]), hasLied = false
        world.habits.slidesSpacesFor = 450.ms
        let sabotage = Sabotage(app: { app in
            FaultyApp(fake: app, moves: { app, id, point, go in
                if hasLied || id != 2 || !app.isInView(point) { return go(point) }
                hasLied = true
                return .answer(())
            })
        })
        on(world, sabotage) { run in
            run.does("workspace 2; wait 60; native; wait 1500; leave; wait 3000")
            #expect(hasLied && run.window(2).own == free)
        }
    }

    /// The click is late, because its app hangs.
    @Test func f13TheClickedWindowIsTheOneToComeBackTo() {
        on(world([usual, usual], [w(0, 1), w(0, 1), w(1, 2)])) { run in
            run.does("hangs 0 1500; click -2; wait 40; workspace 2; wait 3000; workspace 1; wait 1500")
            run.expect(1, 2)
        }
    }

    // MARK: Owner

    @Test func o1MacOSMovesAWindowThatIsAway() {
        on(world([usual, usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("workspace 2; wait 1000")
            run.mac.pullBack(run.window(1))
            run.does("wait 1000; workspace 1; wait 1500")
            #expect(run.window(1).shown == free)
        }
    }

    /// `slide`: how long the desktop slides aside. On the way, windows that wait in a corner look as if they were in view: macOS leaves
    /// their title bar on the screen.
    @Test(arguments: ["wait 1000", "wait 20"], [0, 450]) func o1NativeFullscreenChangesNoPlace(_ pause: String, _ slide: Int) {
        var app = usual
        app.lift = 32
        var world = world([app, app, app, app], [w(0, 1, free), w(1, 2), w(2, 3), w(3, 4)])
        world.habits.slidesSpacesFor = slide.ms
        on(world) { run in
            run.does("workspace 2; wait 1000; workspace 1; \(pause); native; wait 1500; workspace 2; wait 1500; workspace 1; wait 1000")
            run.does("tab 0; wait 1000; leave; wait 1500")
            #expect(run.window(1).shown == free)
        }
    }

    @Test func o1AnAppThatStaysInSightInItsCorner() {
        var sticky = usual
        sticky.sliver = CGSize(width: 18, height: 76)
        on(world([sticky, usual], [w(0, 1, free), w(1, 2)])) { run in
            for _ in 0 ..< 3 { run.does("workspace 2; wait 1000; workspace 1; wait 1000") }
            #expect(run.window(1).shown == free)
        }
    }

    /// The notebook has its Dock at the bottom, and the display beside it reaches down to just below that. The window hangs over
    /// there. In the other corner nothing would. Seed 1078.
    @Test func o1AnAppThatStaysInSightBesideAnUprightDisplay() {
        var sticky = usual
        sticky.sliver = CGSize(width: 18, height: 76)
        let desk = [FakeMac.Display(1, FakeMac.Display.desk[0].frame, menuBar: 33, dock: .bottom), FakeMac.Display.desk[1]]
        on(world([sticky, usual], [w(0, 1), w(1, 2)], displays: desk)) { run in
            run.does("workspace 2; wait 2000; workspace 1; wait 1500")
        }
    }

    /// Both lower corners of its display have a neighbour. Nobody knows of the part that stays in view before it is seen, but then the
    /// window goes to a corner where nothing else shows more of it. J's 30033, and one display below two others.
    @Test(arguments: 0 ..< 6, [CGSize(width: 18, height: 76), CGSize(width: 1, height: 51), CGSize(width: 0, height: 51)])
    func o1AnAppThatStaysInSightBetweenOtherDisplays(_ kind: Int, _ sliver: CGSize) {
        var sticky = usual
        if sliver.width == 0 { sticky.lift = sliver.height } else { sticky.sliver = sliver }
        let frames = [[CGRect(x: 1280, y: -280, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1280, height: 800), CGRect(x: 3200, y: 322, width: 1920, height: 1080)],
                      [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 1080, width: 1920, height: 1080), CGRect(x: 1920, y: 1080, width: 1920, height: 1080)]][kind / 3]
        let displays = (0 ..< 3).map { frames[($0 + kind % 3) % 3] }.enumerated().map { // Each of them is the first once
            FakeMac.Display(UInt32($0 + 1), $1, menuBar: 30) }
        on(world([sticky, usual], [w(0, 1), w(1, 2), w(0, 1)], displays: displays)) { run in
            run.judge.disturbs() // The first time
            run.does("workspace 2; wait 2000; workspace 1; wait 1500; workspace 2; wait 1500")
            for number in [1, 3] {
                let frame = run.window(UInt32(number)).shown
                let parts = displays.map { $0.frame.intersection(frame) }.filter { !$0.isNull }.map { $0.width * $0.height }
                #expect(parts.reduce(0, +) <= sliver.width * sliver.height + 1200, "\(number) at \(frame)")
            }
            run.does("workspace 1; wait 1500")
        }
    }

    /// The same for windows that are hidden from the start on, without any step. J's 30523, 30033 and others.
    @Test(arguments: 0 ..< 6, [CGSize(width: 18, height: 76), CGSize(width: 0, height: 28), CGSize(width: 0, height: 51)])
    func o1AnAppThatStaysInSightFromTheStart(_ kind: Int, _ sliver: CGSize) {
        var sticky = usual
        if sliver.width == 0 { sticky.lift = sliver.height } else { sticky.sliver = sliver }
        let frames = [[CGRect(x: 1280, y: -280, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1280, height: 800), CGRect(x: 3200, y: 322, width: 1920, height: 1080)],
                      [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 1080, width: 1920, height: 1080), CGRect(x: 1920, y: 1080, width: 1920, height: 1080)]][kind / 3]
        let displays = (0 ..< 3).map { frames[($0 + kind % 3) % 3] }.enumerated().map { FakeMac.Display(UInt32($0 + 1), $1, menuBar: 30) }
        on(world([sticky, usual], [w(1, 1), w(0, 2), w(0, 2)], displays: displays)) { run in
            run.judge.disturbs()
            run.does("wait 5000")
            for number in [2, 3] {
                let frame = run.window(UInt32(number)).shown
                let parts = displays.map { $0.frame.intersection(frame) }.filter { !$0.isNull }.map { $0.width * $0.height }
                #expect(parts.reduce(0, +) <= sliver.width * sliver.height + 1200, "\(number) at \(frame)")
            }
            run.does("workspace 2; wait 2000; workspace 1; wait 2000")
        }
    }

    @Test(arguments: Array(stride(from: 0, through: 480, by: 60))) func o1ASwitchInMissionControl(_ after: Int) {
        on(world([usual, usual], [w(0, 1, free), w(1, 2)])) { run in
            run.judge.disturbs()
            run.mac.beginsMissionControl()
            run.does("wait \(after); workspace 2; wait 200")
            run.mac.endsMissionControl()
            run.does("wait 1500; workspace 1; wait 1500")
            #expect(run.window(1).shown == free)
        }
    }

    /// A list that is no use says nothing, and then somebody has to look once more. Seeds 1416 and 4642.
    @Test(arguments: ["mission 200; moves 0", "drag -1 60 0; mission 600"]) func o2AWindowThatMovedAroundMissionControl(_ steps: String) {
        on(world([usual, usual], [w(0, 1), w(1, 2)])) { run in
            let slot = run.window(1).shown
            run.does("\(steps); wait 3000")
            #expect(run.window(1).shown == slot)
        }
    }

    /// Its app answers at once and shows what it did 110 ms later. So the window seems to be back while it hasn't even gone. Then it
    /// shows up in its corner, with 18x76 of it in sight, and that is no place that anybody has chosen.
    @Test(arguments: [20, 60, 100, 140]) func o2AWindowComesBackBeforeItHasGone(_ later: Int) {
        var late = shows(110.ms)
        late.sliver = CGSize(width: 18, height: 76)
        on(world([usual, late], [w(0, 1), w(1, 1, free), w(0, 2)])) { run in
            run.does("workspace 2; wait \(later); workspace 1; wait 3000")
            #expect(run.window(2).shown == free)
        }
    }

    @Test func o1ANewSizeIsThereAfterQuitting() {
        on(world([usual, usual], [w(0, 1, free), w(1, 2)])) { run in
            let frame = CGRect(x: 300, y: 200, width: 900, height: 700)
            run.judge.moves(1)
            run.mac.put(run.window(1), at: frame)
            run.does("wait 500; workspace 2; wait 500; quit; wait 3000")
            #expect(run.window(1).shown == frame)
        }
    }

    @Test(arguments: ["start", "unhide", "pause", "quit"]) func o2AFreeWindowInTheCornerWithoutAHistory(_ when: String) {
        let corner = CGRect(x: 1919, y: 1079, width: 640, height: 480)
        on(world([usual, usual, usual, usual], [w(0, 1), w(1, 1, when == "start" ? corner : free), w(2, 2), w(3, 3)])) { run in
            if when != "start" {
                run.judge.moves(2)
                if when == "unhide" { run.does("hide 1; wait 500") }
                run.mac.put(run.window(2), at: corner)
                run.does(when == "unhide" ? "unhide 1" : "wait 300; \(when)")
                run.does("wait 3000")
            }
            #expect(!run.mac.isOutOfSight(run.window(2).shown))
        }
    }

    @Test func o2AWindowThatThePersonPushedAsideStaysThere() {
        on(world([usual, usual], [w(0, 1), w(1, 1, free)])) { run in
            let aside = CGRect(x: 1860, y: 300, width: 640, height: 480)
            run.judge.moves(2)
            run.mac.put(run.window(2), at: aside)
            run.does("wait 3000")
            #expect(run.window(2).positions == run.before[2]!.positions)
            #expect(run.window(2).shown == aside)
        }
    }

    /// Also X3.
    @Test(arguments: [1, 10, 40, 120]) func o3QuitRightAfterASwitch(_ wait: Int) {
        on(world([takes(300.ms), usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("workspace 2; wait \(wait); quit; wait 3000")
            #expect(!run.mac.isOutOfSight(run.window(1).shown))
        }
    }

    @Test func o3TwoSizesAtOnce() {
        on(world([takes(20.ms), usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("resize width 800; resize height 600; wait 1500")
            #expect(run.window(1).shown.size == CGSize(width: 800, height: 600))
        }
    }

    /// Its app takes that long to do it, or macOS that long to show it. Then it is still seen at its place when the person is back, but it has yet to go.
    @Test(arguments: [30, 70, 130, 200], [false, true]) func o4BackAndForthWhileAWindowIsOnItsWayOut(_ latency: Int, isSeenLate: Bool) {
        on(world([isSeenLate ? shows(latency.ms) : takes(latency.ms), usual, usual, usual], one)) { run in
            run.does("workspace 2; wait 35; workspace 1; wait 2000")
            run.expect(1, 1)
        }
    }

    @Test func o5ATileGoesBackAndAFreeWindowStays() {
        on(world([usual, usual], [w(0, 1), w(1, 1, free)])) { run in
            let slot = run.window(1).shown
            run.does("wait 1000; moves -1")
            run.judge.moves(2)
            run.mac.put(run.window(2), at: free.offsetBy(dx: 40, dy: 20))
            run.does("wait 1500")
            #expect(run.window(1).shown == slot)
            #expect(run.window(2).shown == free.offsetBy(dx: 40, dy: 20))
            #expect(run.window(2).positions == run.before[2]!.positions)
        }
    }

    /// The hand holds it still after the key, so it still belongs to 1.
    @Test func o5TheHeldWindowIsAskedForNothing() {
        on(world([usual, usual, usual], [w(0, 1, free), w(1, 1), w(2, 2)])) { run in
            run.does("grab -1 200 100; wait 300")
            let written = run.window(1).positions
            run.does("workspace 2; wait 1000")
            #expect(run.window(1).positions == written)
            #expect(run.window(1).shown == free.offsetBy(dx: 200, dy: 100))
            run.expect(2, 3)
            run.does("letGo; wait 1500; workspace 1; wait 1500")
            #expect(run.home(of: 1) == "1")
            #expect([free, free.offsetBy(dx: 200, dy: 100)].contains(run.window(1).shown))
        }
    }

    /// 14 in the judge's second list: the slow app says where its window is when the next workspace is there already.
    @Test(arguments: ["workspace 2", "tab 1"], [1, 70, 120]) func j14ADraggedWindowStaysOnItsWorkspace(_ next: String, _ cost: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1, free), w(1, 2), w(2, 1)])) { run in
            run.does("drag -1 200 100; \(next); wait 2500")
            #expect(run.home(of: 1) == "1")
            run.expect(2, 2)
            run.does("workspace 1; wait 2000")
            #expect(run.window(1).shown == free.offsetBy(dx: 200, dy: 100))
        }
    }

    /// Somebody only nudges a tile. It stands where it was as soon as they let go, and not a few points beside its place. One point is as good
    /// as none, because apps round, but two times one are not.
    @Test(arguments: [(1, 0), (3, 0), (-2, 5), (0, 4), (0, 12), (-3, -11), (5, 0), (0, 20)]) func aTileMovedALittleGoesBack(_ x: Int, _ y: Int) {
        on(world([usual, usual], [w(0, 1), w(1, 1)])) { run in
            run.does("wait 1500")
            let places = run.frames
            run.does("drag -1 \(x) \(y); wait 2500; drag -1 \(x) \(y); wait 2500; drag -1 \(x) \(y); wait 2500")
            for (window, place) in places {
                let frame = run.window(window).shown
                #expect(frame.size == place.size && abs(frame.minX - place.minX) <= 1 && abs(frame.minY - place.minY) <= 1, "window \(window) at \(frame), not \(place)")
            }
        }
    }

    /// The same right after a switch, while the engine still asks for the places. Seed 60128.
    @Test(arguments: [5, 45, 100, 200, 400], [1, 15, 70]) func aTileMovedALittleRightAfterASwitchGoesBack(_ pause: Int, _ cost: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("wait 1500")
            let places = run.frames
            run.does("workspace 2; wait 1500; workspace 1; wait \(pause); drag -1 8 -3; wait 3000")
            for (window, place) in places where window != 3 {
                let frame = run.window(window).shown
                #expect(frame.size == place.size && abs(frame.minX - place.minX) <= 1 && abs(frame.minY - place.minY) <= 1, "window \(window) at \(frame), not \(place)")
            }
        }
    }

    /// `on-focus-changed = ['move-mouse window-lazy-center']`: the pointer goes to where the window will be. It is told before the windows get
    /// their places. Seeds 60021, 60051, 60052, 60134, 60136, 60194, 60249 and 60279.
    @Test(arguments: [
        "focus right; wait 900; focus left; wait 900; swap --swap-focus right", // The other one comes to where the pointer is
        "focus right; wait 900; move --boundaries all-monitors-outer-frame right", // It goes to the other display
        "workspace 3", // It keeps its own size, and doesn't fill its tile
        "workspace 3; wait 900; workspace 4; wait 900; workspace 1; wait 900; move-node-to-workspace 3; wait 900; workspace 3", // Its tile has changed out of sight
    ]) func aPointerThatFollowsGoesWhereTheWindowWillBe(_ steps: String) {
        var fixed = usual
        fixed.refusesSizes = true
        var world = world([usual, usual, fixed], [w(0, 1), w(1, 1), w(2, 3)], displays: two)
        world.habits.pointerFollows = .window
        on(world) { run in
            run.does("wait 900; \(steps); wait 2500")
            let window = run.mac.keyWindow, hand = run.mac.hand.at
            #expect(window?.shown.contains(hand) == true, "the pointer is at \(hand), and the window at \(window.map { "\($0.shown)" } ?? "none")")
        }
    }

    /// In one quick move to the other display, let go at once, and the app is slow to say where it is.
    @Test(arguments: [1, 15, 40, 70, 120]) func p1AQuickDragToTheOtherDisplayStays(_ cost: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1, free), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("drag -1 1900 60; wait 2500")
            #expect(run.home(of: 1) == "3" && run.window(1).shown == free.offsetBy(dx: 1900, dy: 60))
            run.does("drag -1 -1900 -60; wait 2500")
            #expect(run.home(of: 1) == "1" && run.window(1).shown == free)
        }
    }

    /// The same with a tile, to the other display and onto the tile beside it (seed 110712). Each step of the hand asks the app and ends the step
    /// before it. With an app that needs a while for its answers nobody has looked yet where the hand is when it lets go, and the window goes back.
    @Test(arguments: [1, 8, 15, 40, 90], [true, false]) func p13ATileStaysWhereItIsLetGo(_ cost: Int, _ isFar: Bool) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("wait 1500; drag -1 \(isFar ? 1500 : 800) 0; wait 2500")
            #expect(run.home(of: 1) == (isFar ? "3" : "1"))
            if !isFar { #expect(run.window(1).shown.minX > run.window(2).shown.minX) }
        }
    }

    // MARK: Focus that follows the pointer

    private func following(_ apps: [FakeApp.Traits], _ windows: [MacWorld.Window], displays: [FakeMac.Display] = [.wide]) -> MacWorld {
        var world = world(apps, windows, displays: displays)
        world.habits.focusFollowsPointer = true
        return world
    }

    /// The window that the pointer comes into gets the keys, also on the other display and from an empty workspace.
    @Test(arguments: [1, 40, 100]) func p4TheFocusFollowsThePointer(_ cost: Int) {
        on(following([usual, takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("wait 1500")
            for (window, workspace) in [(1, 1), (2, 1), (3, 3), (1, 1), (2, 1)] as [(UInt32, Int)] {
                run.does("hover -\(window)")
                run.expect(workspace, window)
                run.does("nudge; wait 600")
                run.expect(workspace, window)
            }
            run.does("workspace 5; wait 1500")
            run.expect(5, nil)
            run.does("hover -3; wait 600")
            run.expect(3, 3)
        }
    }

    /// The person hasn't chosen what a key puts below the pointer, and the next small movement of a hand doesn't choose it either.
    @Test(arguments: ["workspace 2", "swap right", "move right", "focus right", "fullscreen", "pan -900 400 0"]) func p5WhatIsPutBelowThePointerGetsNoKeys(_ what: String) {
        let isRow = what.hasPrefix("pan"), there = isRow ? 1 : 2
        var world = following([usual, usual, usual, usual], [w(0, 1), w(1, 1), w(2, there), w(3, there)])
        if isRow { world.layouts = [1: .scrolling] }
        on(world) { run in
            run.does("workspace 2; wait 900; focus right; wait 900; workspace 1; wait 900; hover -2; hover -1; \(what); wait 2500")
            let window = run.mac.keyWindow?.id
            for _ in 0 ..< 3 { run.does("nudge; wait 400") }
            #expect(run.mac.keyWindow?.id == window && window != nil)
        }
    }

    /// Both options at once: the pointer goes where the focus goes. What lies in the middle of the display is not what the key has chosen.
    @Test(arguments: [FakeMac.PointerFollows.display, .window]) func p6AKeyThatTakesThePointerAlong(_ what: FakeMac.PointerFollows) {
        var world = following([usual, usual, usual, usual], [w(0, 1), w(1, 1), w(2, 3), w(3, 3)], displays: two)
        world.habits.pointerFollows = what
        on(world) { run in
            for (from, to) in [(4, 3), (3, 4)] as [(UInt32, UInt32)] {
                run.does("click -\(from); wait 900; click -\(to); wait 900; click -1; wait 900; focus-monitor right; wait 2000")
                run.expect(3, to)
                run.does("nudge; wait 900")
                run.expect(3, to)
            }
            run.does("focus left; wait 1500; focus left; wait 1500")
            let window = run.mac.keyWindow?.id
            run.does("nudge; wait 900")
            #expect(run.mac.keyWindow?.id == window)
        }
    }

    /// The pointer moves over a window in native fullscreen. The tiles behind it don't get the focus, that would end the full screen.
    @Test(arguments: [1, 40]) func p7ThePointerInNativeFullscreen(_ cost: Int) {
        on(following([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("hover -1; wait 900; native; wait 2500; point 0; wait 1500")
            #expect(!run.mac.spaces.isEmpty && run.mac.keyWindow?.id == 1)
            run.does("nudge; wait 1500")
            #expect(!run.mac.spaces.isEmpty && run.mac.keyWindow?.id == 1)
            run.does("hover -3; wait 900; point 0; wait 1500")
            #expect(!run.mac.spaces.isEmpty && run.mac.keyWindow?.id == 1)
        }
    }

    /// Its window says at every step that it has moved. That was one question more for each: 36, and 47 with the mouse.
    @Test(arguments: [false, true]) func aSlidingWindowAsksASlowAppLittle(_ isInHand: Bool) {
        on(world([takes(70.ms), usual, usual], [w(0, 1, free), w(1, 2), w(2, 3)])) { run in
            run.does("wait 2000")
            let app = run.window(1).app, before = app.requests
            if isInHand { run.does("grab -1 60 60") }
            for step in 1 ... 15 {
                run.mac.pass(16.ms)
                run.mac.put(run.window(1), at: free.offsetBy(dx: 60 + CGFloat(step) * 10, dy: 60))
            }
            if isInHand { run.does("letGo") }
            run.does("workspace 2; wait 700; workspace 3; wait 2250")
            run.expect(3, 3)
            let asked = app.requests - before
            #expect(asked <= 24, "\(asked) questions")
        }
    }

    /// It moves itself away after every request, and in the end it stays where it wants to be.
    @Test func o6AWindowThatDoesntWantToStay() {
        on(world([usual, usual], [w(0, 1), w(1, 2)]), allows: [.place]) { run in
            let window = run.window(2)
            var written = window.positions
            run.does("workspace 2")
            run.judge.disturbs()
            for _ in 0 ..< 60 {
                run.does("wait 50")
                if window.positions == written { continue }
                written = window.positions
                run.judge.moves(2)
                run.mac.put(window, at: window.own.offsetBy(dx: 90, dy: 30))
            }
            #expect(window.positions - run.before[2]!.positions <= 3)
        }
    }

    @Test func o7AnAppThatPutsEverythingLower() {
        var low = usual
        low.shift = CGPoint(x: 0, y: 30)
        on(world([usual, low], [w(0, 1), w(1, 2)])) { run in
            for visit in 1 ... 5 {
                let written = run.window(2).positions
                run.does("workspace 2; wait 1500; workspace 1; wait 1500")
                #expect(visit == 1 || run.window(2).positions - written == 2, "visit \(visit)")
            }
        }
    }

    /// 820 for 752: one size on the first visit and none later.
    @Test func o7AnAppWithASmallestSize() {
        var wide = usual
        wide.smallest = CGSize(width: 1200, height: 300)
        on(world([usual, wide, usual], [w(0, 1), w(1, 2), w(2, 2)])) { run in
            for visit in 1 ... 5 {
                let written = run.window(2).sizes
                run.does("workspace 2; wait 1500; workspace 1; wait 1500")
                #expect(visit == 1 || run.window(2).sizes == written, "visit \(visit)")
            }
        }
    }

    @Test func o7AnAppThatGrowsGoesBack() {
        on(world([usual, usual], [w(0, 1), w(1, 2)])) { run in
            run.does("workspace 2; wait 2000")
            let window = run.window(2), slot = window.shown, written = window.sizes
            run.judge.disturbs()
            run.mac.put(window, at: CGRect(x: slot.minX, y: slot.minY, width: slot.width - 60, height: slot.height))
            run.does("wait 1500")
            #expect(window.shown == slot)
            #expect(window.sizes == written + 1)
        }
    }

    /// A status bar asks for the list all the time, and the app of the new workspace says nothing.
    @Test func o8AProgramThatPolls() {
        on(usualWorld) { run in
            run.does("hangs 1 3000; workspace 2")
            for _ in 0 ..< 2 { run.does("list-workspaces --focused; wait 299") }
            run.does("list-workspaces --focused; wait 60")
            #expect(run.mac.isOutOfSight(run.window(1).shown))
            run.does("wait 4000")
            run.expect(2, 2)
        }
    }

    @Test func o9NoPictureStaysForAnAppThatHangs() {
        var world = usualWorld
        world.habits.covers = .works
        on(world) { run in
            run.does("hangs 0 3000; workspace 2; wait 650")
            #expect(run.mac.covers.isEmpty)
            run.does("wait 4000")
            run.expect(2, 2)
        }
    }

    /// Two tiles on 1. One of them goes, and the app of the other one hangs until long after that.
    @Test(arguments: [0, 1], [60_000, 600_000]) func o10AnAppThatHungGetsItsSizeWhenItWakesUp(_ app: Int, _ time: Int) {
        on(world([usual, usual], [w(0, 1), w(1, 1)])) { run in
            run.does("focus \(app == 0 ? "right" : "left"); wait 1000; hangs \(app) \(time); move-node-to-workspace 2; wait \(time + 7000)")
            #expect(run.window(UInt32(app + 1)).shown == CGRect(x: 0, y: 25, width: 1920, height: 1054))
        }
    }

    /// The layout of 2 changes while it is hidden.
    @Test func o11HiddenTilesGetTheirSizeBefore() {
        on(usualWorld) { run in
            run.does("move-node-to-workspace 2; wait 1500")
            let written = run.window(2).sizes
            run.does("workspace 2; wait 1500")
            run.expect(2, nil, isAnyWindow: true)
            #expect(run.window(2).sizes == written)
        }
    }

    /// Mission Control hides that a write was lost.
    @Test func o12TheLookAfterwardsIsNotGivenUp() {
        var isLost = false
        let sabotage = Sabotage(app: { app in
            FaultyApp(fake: app, moves: { app, id, point, go in
                guard id == 2, app.isInView(point), !isLost else { return go(point) }
                isLost = true
                return .answer(())
            })
        })
        on(usualWorld, sabotage) { run in
            run.judge.disturbs()
            run.mac.beginsMissionControl()
            run.does("workspace 2; wait 900")
            run.mac.endsMissionControl()
            run.does("wait 1500")
            #expect(isLost)
            run.expect(2, 2)
        }
    }

    /// The first of two displays goes, and the other one is now at zero.
    @Test func o13TheMainDisplayGoesAndComesBack() {
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            run.judge.displaysChange()
            run.mac.setDisplays([FakeMac.Display(2, CGRect(x: 0, y: 0, width: 1600, height: 900))])
            run.does("wait 3000")
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", "2", "3", "4"])
            #expect(Workspace.get(byName: run.focused).isVisible)
            run.judge.displaysChange()
            run.mac.setDisplays(two)
            run.does("wait 3000")
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", "2", "3", "4"])
        }
    }

    // MARK: Writer

    @Test func w1AWindowThatMovesTwiceGoesBackTwice() {
        on(world([usual, usual], [w(0, 1), w(1, 2)])) { run in
            let slot = run.window(1).shown
            for _ in 0 ..< 2 {
                run.does("moves 0; wait 2500")
                #expect(run.window(1).shown == slot)
            }
        }
    }

    @Test func w3AWindowThatMovedWithoutAWord() {
        on(world([usual, usual], [w(0, 1, free), w(1, 2)])) { run in
            let moved = free.offsetBy(dx: 200, dy: 100)
            run.judge.moves(1)
            run.mac.put(run.window(1), at: moved)
            run.does("workspace 2; wait 1500; workspace 1; wait 1500")
            #expect(run.window(1).shown == moved)
        }
    }

    /// Fifteen windows of an app with 100 ms per request, and two seconds.
    @Test func w4QuitWithManyWindowsAway() {
        on(world([usual, takes(100.ms)], [w(0, 1)] + (0 ..< 15).map { w(1, 2, free.offsetBy(dx: CGFloat($0) * 20, dy: 0)) })) { run in
            run.does("quit; wait 5000")
            for id in 2 ... 16 { #expect(!run.mac.isOutOfSight(run.window(UInt32(id)).own), "window \(id)") }
        }
    }

    /// With the flag on, and another program that sets it again.
    @Test(arguments: [nil, 30]) func w6ASlowAppStillLandsInTime(_ again: Int?) {
        var slow = takes(70.ms)
        slow.flagAgainAfter = again?.ms
        var world = world([usual, slow, usual, usual], one)
        world.apps[1].flag = true
        on(world) { run in
            run.does("workspace 2; wait 500")
            #expect(!run.mac.isOutOfSight(run.window(2).shown))
            run.does("wait 3000")
            run.expect(2, 2)
        }
    }

    @Test func w8MissionControlMovesNothing() {
        on(usualWorld) { run in
            let written = run.positions
            run.does("mission 1500; wait 1500")
            #expect(run.positions == written)
        }
    }

    /// The lid is closed at a desk with a display and opened at another one without it, and in the evening the other way round. Every window is
    /// where it was once the display is back, and in between each workspace shows with all that it has.
    @Test(arguments: [1, 40, 120], [false, true]) func w9TheLidIsClosedAtOneDeskAndOpenedAtAnother(_ cost: Int, _ isScrolling: Bool) {
        for gone in [0, 1] {
            var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(1, 3), w(0, 2)], displays: two)
            if isScrolling { world.layouts = [1: .scrolling, 2: .scrolling] }
            (world.habits.tellsDisplaysAfter, world.habits.repeatsAfter, world.habits.pullsAfterWaking) = (0 ... 40.ms, 40.ms ... 250.ms, 30)
            on(world) { run in
                run.does("click -1; wait 2000")
                @MainActor func places() -> [CGRect] { ([1, 2, 3, 5] as [UInt32]).map { run.window($0).shown } } // The fourth one waits in a corner
                let before = places()
                // What another display shows when this one comes back stays there. So they are on a third workspace then
                run.does("sleeps \(gone) 4000; wait 3000; workspace 2; wait 1500; workspace 1; wait 1500; workspace \(gone == 0 ? 3 : 1); wait 1500")
                run.does("sleeps \(gone) 4000; wait 3000; workspace 2; wait 1500; workspace 1; wait 1500")
                #expect(places() == before && run.gone.isEmpty, "\(gone): \(before), \(places())")
            }
        }
    }

    /// "Click wallpaper to reveal desktop", which every Mac does since macOS 14: a click beside the windows, or on an empty workspace of the other
    /// display, moves them all aside. The next key works as if they stood where they belong, and nothing that is aside counts as moved there.
    @Test(arguments: [1, 15, 40, 100], [0, 1]) func w10TheDesktopIsRevealed(_ cost: Int, _ clicked: Int) {
        let keys = ["workspace 2", "focus right", "move right", "workspace 4", "mouse workspace 2", "layout floating tiling", "resize width +100",
                    "move-node-to-workspace 2", "focus-monitor right", "workspace 1", "dock 1", "wallpaper \(clicked)", "click -2", "open 1"]
        for key in keys {
            for pause in [60, 500, 2000] {
                for covers in [FakeMac.Covers.none, .works] {
                    var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 2), w(2, 1, free)], displays: two)
                    (world.gap, world.habits.revealsDesktop, world.habits.covers) = (12, true, covers)
                    on(world) { run in
                        run.does("click -1; wait \(1500 + cost * 25); wallpaper \(clicked); wait \(pause)")
                        if clicked == 0 || pause > 100 { #expect(run.mac.isDesktopRevealed) }
                        run.does("\(key); wait 3000; workspace 2; wait 2500; workspace 1; wait 2500")
                        #expect(run.gone.isEmpty)
                    }
                }
            }
        }
    }

    /// Somebody tries the gap between the windows in the settings, and each number is written and read anew. Both displays follow, and a hidden
    /// workspace has the last gap as soon as it comes. In the end all is as if it had been so from the beginning.
    @Test(arguments: [1, 40, 120], [false, true]) func y1TheGapsAreChanged(_ cost: Int, _ isScrolling: Bool) {
        for quick in [60, 400, 1500] {
            var seen: [[String: CGRect]] = []
            for first in [8, 0] {
                var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 2), w(1, 3), w(2, 1)], displays: two)
                if isScrolling { world.layouts = [1: .scrolling, 2: .scrolling] }
                world.gap = first
                on(world) { run in
                    run.does("click -1; wait 2000")
                    if first == 0 { run.does("gaps 12; wait \(quick); gaps 30; wait \(quick); gaps 8") }
                    run.does("wait \(1500 + cost * 20)")
                    var places: [String: CGRect] = [:]
                    for name in ["1", "3", "2", "1"] {
                        run.does("workspace \(name); wait \(1200 + cost * 15)")
                        for window in run.mac.windows.values where window.isOnScreen && run.home(of: window.id) == name { places["\(name): \(window.id)"] = window.shown }
                    }
                    #expect(places.count == 6)
                    seen.append(places)
                }
            }
            let other = seen[0].filter { name, place in
                guard let now = seen[1][name] else { return true }
                return !place.insetBy(dx: -2, dy: -2).contains(now) || !now.insetBy(dx: -2, dy: -2).contains(place)
            }
            #expect(other.isEmpty, "\(quick) ms between two numbers: \(other), and after the changes \(seen[1])")
        }
    }

    // MARK: What the configuration says

    /// "Always open this app on workspace 3." The person opens a window of it, or starts it, and is on that workspace with it. The one that they come
    /// from is as it was. If they have gone on by then, they stay where they went.
    @Test(arguments: [1, 15, 40, 120], [2, 3]) func b1AnAppThatAlwaysOpensOnOneWorkspace(_ cost: Int, _ target: Int) {
        for isBound in [false, true] {
            for step in ["open 1", "launch 1 300 340", "launch 1 600 1500"] {
                var world = world([usual, takes(cost.ms), usual], [w(0, 1), w(2, 1), w(0, 3), w(2, 2)], displays: two)
                for app in ["app1", "app3", "app4"] { world.habits.sends[app] = "\(target)" }
                if isBound { world.habits.binds = ["1": 1, "2": 1, "3": 2] }
                on(world) { run in
                    run.does("click -1; wait 1500; \(step); wait \(3500 + cost * 10)")
                    run.expect(target, 5)
                    #expect(run.home(of: 5) == "\(target)", "\(step)")
                    run.does("workspace 1; wait 1500")
                    run.expect(1, 1)
                    run.does("\(step); wait 150; focus right; wait \(3500 + cost * 10)")
                    #expect(run.home(of: 6) == "\(target)", "\(step), and a key right after it")
                }
            }
        }
    }

    /// All workspaces that somebody uses are bound to the display of the notebook, and the one beside it shows another one. A shortcut for a bound
    /// workspace works from there too, a window can be sent over, and after the display was away everything is where it was.
    @Test(arguments: [1, 40, 120], [false, true]) func b2TheWorkspacesAreBoundToADisplay(_ cost: Int, _ isOtherBound: Bool) {
        var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 2), w(1, 4), w(2, 4)], displays: two)
        world.places = [0, 0, 0, 1]
        world.habits.binds = ["1": 1, "2": 1, "3": 1]
        if isOtherBound { world.habits.binds["4"] = 2 }
        on(world) { run in
            let rest = "wait \(1200 + cost * 15)"
            run.does("click -1; wait 2000; focus-monitor right; \(rest)")
            #expect(run.focused == "4")
            run.does("workspace 2; \(rest)")
            #expect(run.focused == "2" && Workspace.get(byName: "4").isVisible)
            run.does("focus-monitor right; \(rest)")
            let sent = run.mac.keyWindow!.id
            run.does("move-node-to-workspace 3; \(rest)")
            #expect(run.focused == "4" && run.home(of: sent) == "3" && Workspace.get(byName: "2").isVisible)
            run.does("workspace 3; \(rest)")
            run.expect(3, sent)
            run.does("move-node-to-monitor right; \(rest)")
            #expect(run.home(of: sent) == "4")
            run.does("workspace 1; \(rest); workspace-back-and-forth; \(rest); workspace 1; \(rest)")
            run.does("unplug; wait 2500; workspace 4; \(rest); workspace 1; \(rest); plug; wait 3000; workspace 4; \(rest)")
            #expect(run.home(of: sent) == "4" && Workspace.get(byName: "4").isVisible && Workspace.get(byName: "1").isVisible)
        }
    }

    /// In the panel somebody drags the card of a window onto another workspace. It goes there, and they stay where they are: the keys stay in their
    /// window, or go to the next one if it was that. The last one leaves an empty workspace.
    @Test(arguments: [1, 40, 120], [2, 3]) func b3ACardIsDraggedOntoAWorkspace(_ cost: Int, _ target: Int) {
        for (first, second) in [(1, 2), (2, 1)] {
            on(world([takes(cost.ms), takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 2), w(2, 3)], displays: two)) { run in
                let rest = "wait \(1500 + cost * 15)"
                run.does("click -1; wait 2000; card -\(first) \(target); \(rest)")
                run.expect(1, UInt32(second == 1 ? 1 : 2))
                #expect(run.home(of: UInt32(first)) == "\(target)")
                run.does("workspace \(target); \(rest); workspace 1; \(rest); card -\(second) \(target); \(rest)")
                run.expect(1, nil)
                #expect(run.home(of: UInt32(second)) == "\(target)")
                run.does("workspace \(target); \(rest); workspace 1; \(rest)")
            }
        }
    }

    /// 18 in the judge's second list: it goes to the Dock, closes, or its app takes it off the screen while everything is small.
    @Test(arguments: ["minimise -2", "shut -2", "hide 1", "minimise -1"]) func j18TheEngineRestsAfterMissionControl(_ step: String) {
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1)])) { run in
            run.does("workspace 1; wait 1000") // A look at rest, so that their sizes are known
            run.judge.disturbs()
            run.mac.beginsMissionControl()
            run.does("wait 400; workspace 1; wait 100; \(step); wait 700")
            run.mac.endsMissionControl()
            run.does("wait 3000")
        }
    }

    // MARK: Plan

    @Test(arguments: ["unplug", "resolution"]) func p1AFreeWindowComesBackIntoView(_ change: String) {
        let far = CGRect(x: change == "unplug" ? 3000 : 1300, y: 500, width: 500, height: 380)
        on(world([usual, usual, usual, usual], [w(0, 1), w(1, 2), w(2, change == "unplug" ? 3 : 2, far), w(3, 4)], displays: two)) { run in
            run.does("workspace 4; wait 500; workspace 1; wait 500; \(change); wait 2000; workspace 3; wait 1000; workspace 2; wait 1500; workspace \(change == "unplug" ? 3 : 2); wait 1500")
            let window = run.window(3).shown, area = run.mac.displays[0].area
            #expect(area.contains(window), "\(window)")
        }
    }

    @Test func p3AKeyRightAfterTheDisplayHasAnotherSize() {
        on(usualWorld) { run in
            run.does("resolution; wait 100; workspace 2; wait 3000")
            run.expect(2, 2)
            #expect(run.mac.displays[0].area.insetBy(dx: -1, dy: -1).contains(run.window(2).shown))
        }
    }

    // MARK: Refresh

    @Test(arguments: [50, 500, 3000]) func r1NoDisplayForAMoment(_ time: Int) {
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            let before = run.frames
            run.does("noDisplay \(time); wait 3000")
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", "2", "3", "4"])
            #expect(run.frames == before)
        }
    }

    @Test func r1TwoDisplaysInOnePlace() {
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            run.judge.displaysChange()
            run.mac.setDisplays([.wide, FakeMac.Display(2, FakeMac.Display.wide.frame)])
            run.does("wait 1500")
            run.judge.displaysChange()
            run.mac.setDisplays(two)
            run.does("wait 3000")
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", "2", "3", "4"])
        }
    }

    @Test(arguments: [1, 2]) func r2TheDisplayWithTheFocusOrTheOtherOneGoes(_ focused: Int) {
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            run.does("workspace \(focused == 2 ? 3 : 1); wait 1000; unplug; wait 3000")
            #expect(Workspace.get(byName: run.focused).isVisible)
            let key = run.mac.keyWindow
            #expect(key.map { run.home(of: $0.id) } == run.focused)
        }
    }

    @Test(arguments: [1, 70]) func r2AKeyAfterADisplayHasGone(_ cost: Int) {
        on(world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 3), w(2, 3)], displays: two)) { run in
            run.does("workspace 3; wait 1000; focus left; wait 1000; workspace 1; wait 600; unplug; workspace 3; wait 600; focus right; wait 3000")
            run.expect(3, 3)
        }
    }

    /// Workspace 4 is empty and the person has left it when the engine gets to know the window.
    @Test func r3AWindowOfASlowAppOnAWorkspaceThatIsGone() {
        on(world([usual, usual, takes(200.ms), usual], [w(0, 1), w(1, 2), w(2, 3), w(3, 3)])) { run in
            run.does("workspace 4; wait 1000; open 2; wait 50; workspace 1; wait 5000")
            #expect(run.home(of: 5) != nil)
            run.does("tab 2; wait 3000")
            #expect(run.mac.keyWindow.map { run.home(of: $0.id) } == run.focused)
        }
    }

    /// The permission is taken away for a while.
    @Test func r4EveryAppRefusesForTenSeconds() {
        on(world([usual, usual, usual, usual], [w(0, 1, free), w(1, 2), w(2, 3), w(3, 4)])) { run in
            run.judge.isDisturbedBy(nil)
            run.mac.isPermitted = false
            run.does("wait 5000; workspace 2; wait 5000")
            run.mac.isPermitted = true
            run.mac.main.post("the host looks") { _ = WindowPermission.shared.mayRunForHost() }
            run.does("wait 3000; workspace 1; wait 1500")
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", "2", "3", "4"])
            #expect(run.window(1).shown == free)
        }
    }

    /// Two tabs beside another tile. The one that shows closes, and the other one is there at once.
    @Test func r5TheTabThatShowsCloses() {
        on(world([usual, usual], [w(0, 1), w(1, 1), w(0, 2)])) { run in
            run.does("changeTab -1; wait 1500")
            let written = run.window(2).positions, slot = run.window(4).shown
            run.does("shut -4; wait 1500")
            #expect(run.window(2).positions == written)
            #expect(run.window(1).shown == slot)
            run.expect(1, 1)
        }
    }

    @Test func r5TheOthersTakeThePlaceOfAClosedTile() {
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1)])) { run in
            run.does("wait 500; close; wait 150")
            let slots = [run.window(2).own, run.window(3).own]
            run.does("wait 2000")
            #expect([run.window(2).own, run.window(3).own] == slots)
        }
    }

    /// "Do you want to save?" The other tile takes the room at once and gives it back. Who has the keys, F4 asks.
    @Test(arguments: ["wait 2000", "wait 30; workspace 3; wait 2000"]) func r6AnAppThatDoesntCloseItsWindow(_ steps: String) {
        on(world([asks, usual, usual], [w(0, 1), w(1, 1), w(2, 3)]), allows: [.slides, .sizes, .keysWrong, .keysTaken]) { run in
            let before = run.frames
            run.does("close; \(steps)")
            #expect(run.home(of: 1) == "1")
            run.does("workspace 1; wait 1500")
            #expect(run.frames[1] == before[1] && run.frames[2] == before[2])
        }
    }

    @Test func r7AWindowOpensWhileTheButtonIsDown() {
        on(world([usual, usual], [w(0, 1), w(1, 2)])) { run in
            run.mac.moveHand(isDown: true)
            run.does("open 1; wait 1000")
            run.mac.moveHand(isDown: false)
            run.mac.tell("button") { $0.buttonUp() }
            run.does("wait 1500")
            #expect(run.home(of: 3) == "1")
        }
    }

    // MARK: Restore

    /// After unlocking, two apps answer late, and the person has gone on in between.
    @Test func t1TheWorkspaceChosenAfterUnlockingStays() {
        on(usualWorld) { run in
            run.judge.isDisturbedBy(run.mac.apps[1])
            run.judge.isDisturbedBy(run.mac.apps[3])
            run.mac.lock()
            run.does("wait 2000")
            run.mac.apps[1].hangs(for: 500.ms)
            run.mac.apps[3].hangs(for: 2000.ms)
            run.mac.wake()
            run.does("wait 1000; workspace 3; wait 4000")
            run.expect(3, 3)
        }
    }

    @Test(arguments: [false, true]) func t4ADisplayComesBack(_ isMoved: Bool) {
        on(world([usual, usual, usual, usual], one, displays: two)) { run in
            run.does("workspace 4; wait 1000; unplug; wait 2000")
            if isMoved { run.does("workspace 2; wait 1000; move-node-to-workspace 1; wait 1000") }
            run.does("plug; wait 3000")
            #expect(run.shown == (isMoved ? ["2", "4"] : ["1", "4"]))
            #expect((1 ... 4).map { run.home(of: UInt32($0)) } == ["1", isMoved ? "1" : "2", "3", "4"])
        }
    }

    /// Decided by the owner: a window that was away for a while comes back to its place. `isReal`: with the delays of a real Mac.
    @Test(arguments: ["native; wait 1500; leave", "minimise -2; wait 1000; restore 0", "hide 1; wait 1000; unhide 0"], [false, true]) func tAWindowComesBackToItsPlace(_ steps: String, isReal: Bool) {
        var world = world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1)])
        if isReal { (world.habits.slidesSpacesFor, world.habits.tellsMinimisedAfter, world.habits.tellsHiddenAfter) = (450.ms, 330.ms, 100.ms) }
        on(world) { run in
            let slots = run.frames
            run.does("click -2; wait 500; \(steps); wait 2000")
            #expect(run.frames == slots)
        }
    }

    /// Whether its app says first that it has the keys, or that it is out of the Dock, is a matter of a millisecond.
    @Test(arguments: 1 ... 30 as ClosedRange<UInt64>) func aWindowFromTheDockHasTheFocus(_ seed: UInt64) {
        var world = world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1)])
        world.seed = seed
        on(world) { run in
            run.does("click -2; wait 500; minimise -2; wait 1000; restore 0; wait 2000")
            run.expect(1, 2)
        }
    }

    /// The command still waits for its app when the program ends. The run has to come to its end too. Seed 3380.
    @Test(arguments: [10, 100], [0, 40]) func theProgramEndsRightAfterAClose(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("wait 600; close; wait \(pause); quit; wait 500")
        }
    }

    // MARK: What a day brings besides switching. The lab tries the same on a real Mac

    /// Wrong in 5 of 5 on a real Mac. The next app is in front before macOS says that the first one is hidden. The engine still had
    /// its window, asked for its focus, and so the app showed again. More than a second after a command it went to the workspace of
    /// the next app. There a program hid it. With the pointer it is "Hide" in the menu bar.
    @Test(arguments: [0, 40, 100, 200], [600, 3000]) func d1AHiddenAppStaysHidden(_ told: Int, _ pause: Int) {
        for isDoneByProgram in [true, false] {
            var world = world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2)])
            (world.habits.tellsHiddenAfter, world.habits.isDoneByProgram) = (told.ms, isDoneByProgram)
            on(world) { run in
                let slots = run.frames
                run.does("workspace 2; wait 600; workspace 1; wait \(pause); hide 0; wait 3000")
                #expect(run.mac.apps[0].isHidden)
                run.expect(1, 2)
                run.does("unhide 0; wait 2000")
                run.expect(1, 1)
                #expect(run.frames == slots)
            }
        }
    }

    /// Nobody has the keys then.
    @Test(arguments: [0, 40, 100, 200], [600, 3000]) func d2TheOnlyAppOfAWorkspaceStaysHidden(_ told: Int, _ pause: Int) {
        for isDoneByProgram in [true, false] {
            var world = world([usual, usual, usual], [w(0, 1), w(1, 2), w(2, 3)])
            (world.habits.tellsHiddenAfter, world.habits.isDoneByProgram) = (told.ms, isDoneByProgram)
            on(world) { run in
                run.does("workspace 2; wait 600; workspace 1; wait \(pause); hide 0; wait 3000")
                #expect(run.mac.apps[0].isHidden)
                run.expect(1, nil)
                run.does("unhide 0; wait 2000")
                run.expect(1, 1)
            }
        }
    }

    /// Seen on a real Mac: the other display showed the workspace of the app that macOS had brought instead of the hidden one, and
    /// kept it when the hidden one was back. Whatever ends or hides the window with the keys, both displays keep their workspaces.
    @Test(arguments: ["hide 0", "minimise -1", "shut -1", "quits 0"], [false, true]) func d7NoDisplayShowsTheWorkspaceOfTheNextApp(_ step: String, unhides: Bool) {
        for (seed, told) in [0, 40, 100, 200, 250].enumerated() {
            if told > 0, step != "hide 0" { break } // Only about apps that hide
            for (seen, hand) in [0, 15, 30, 60].flatMap({ seen in ["Command", "tap", "pointer", "program"].map { (seen, $0) } }) {
                for hasNeighbour in [true, false] {
                    var world = beside(FakeMac.Display.desk, hasNeighbour)
                    world.seed = UInt64(seed + 1)
                    (world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter, world.habits.unhidesApps) = (told.ms, seen.ms, unhides)
                    (world.habits.holdsCommandFor, world.habits.isDoneByProgram) = (["Command": 100.ms, "tap": 1.ms][hand], hand == "program")
                    on(world) { run in
                        run.does(toWorkspace3)
                        #expect(run.shown == ["1", "3"])
                        let before = run.positions[3]
                        run.does("\(step); wait 3000")
                        // Its workspace isn't shown for a moment either
                        if hand == "Command", seen < 50 { #expect(run.positions[3] == before) }
                        #expect(run.shown == ["1", "3"], "\(told) \(seen) \(hand) \(hasNeighbour)")
                        #expect(run.focused == "3")
                        if unhides, step == "hide 0" { run.expect(3, 1) }
                    }
                }
            }
        }
    }

    /// `held`: Command goes up this long after the H. A quick tap looks like Cmd-Tab, so only that the app hides tells the two apart.
    /// The next app can be slow to say which window it has, and by then the hidden one can be back.
    @Test(arguments: [nil, 1, 10, 30, 60, 200], [false, true]) func d7CmdHStaysWhereItIsHoweverShort(_ held: Int?, unhides: Bool) {
        for displays in [FakeMac.Display.desk, [FakeMac.Display.desk[0]]] {
            for (seed, told) in [0, 40, 100, 250].enumerated() {
                for (seen, hasNeighbour, cost) in [(0, true, 0), (15, false, 0), (15, true, 60), (30, false, 120), (30, true, 0), (60, false, 60)] {
                    var world = beside(displays, hasNeighbour, next: takes(cost.ms))
                    world.seed = UInt64(seed + 1)
                    (world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter, world.habits.unhidesApps) = (told.ms, seen.ms, unhides)
                    world.habits.holdsCommandFor = held?.ms
                    on(world) { run in
                        run.does(toWorkspace3)
                        let before = run.positions[3], shown = run.shown
                        run.does("hide 0; wait 3000")
                        if held == 200, seen < 50 { #expect(run.positions[3] == before) }
                        #expect(run.shown == shown && run.focused == "3", "told \(told) seen \(seen) cost \(cost) \(hasNeighbour) \(displays.count)")
                        if unhides { run.expect(3, 1) } else { #expect(run.mac.apps[0].isHidden) }
                    }
                }
            }
        }
    }

    /// Workspace 1 is empty and in view on the first display in the end, and window 3 on workspace 2 was used last there.
    private let toWorkspace3 = "workspace 3; wait 600; workspace 2; wait 1500; workspace 1; wait 600; workspace 3; wait 600; click -1; wait 2000"
    private func beside(_ displays: [FakeMac.Display], _ hasNeighbour: Bool, next: FakeApp.Traits? = nil) -> MacWorld {
        world([usual, usual, next ?? usual, usual], [w(0, 3), w(hasNeighbour ? 1 : 0, hasNeighbour ? 3 : 4), w(2, 2), w(3, 5)], displays: displays)
    }

    /// What the person does right after Cmd-H is newer than that, also if macOS says later that the app is hidden.
    @Test(arguments: ["workspace 4", "tab 3", "click -4"], [false, true]) func d8SomethingElseRightAfterCmdH(_ step: String, unhides: Bool) {
        for (seed, pause) in [10, 40, 90, 150, 300].enumerated() {
            for (told, seen, held) in [(0, 0, 30), (100, 15, 1), (100, 15, 30), (250, 15, 1), (250, 15, 30), (250, 60, 1), (250, 60, 30)] {
                var world = world([usual, usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(3, 4)], displays: FakeMac.Display.desk)
                world.seed = UInt64(seed + 1)
                (world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter, world.habits.unhidesApps) = (told.ms, seen.ms, unhides)
                world.habits.holdsCommandFor = held.ms
                // After a quick tap, or if the windows go late, the first display can show 2 when the next key goes down, and that goes back
                on(world, allows: held == 1 || seen == 60 ? [.shown] : []) { run in
                    run.does("workspace 4; wait 600; workspace 2; wait 600; workspace 1; wait 600; click -1; wait 2000") // macOS goes on with 3
                    run.does("hide 0; wait \(pause); \(step); wait 3000")
                    #expect(run.shown == ["1", "4"], "\(pause) \(told) \(seen)")
                    run.expect(4, 4)
                }
            }
        }
    }

    /// Its windows are still on the screen when macOS has the next app in front. For the switch before, that one was asked to come
    /// twice, and it came once. So it looks like the late answer to that, and the hidden app is asked to come back.
    @Test(arguments: [0, 15, 30], [15, 60, 120]) func d9AnAppHiddenSoonAfterASwitchStaysHidden(_ seen: Int, _ later: Int) {
        for (seed, pause) in [300, 600, 900].enumerated() {
            for held in [nil, 60, 100] as [Int?] {
                var world = world([usual, comes(later.ms), usual], [w(0, 1), w(1, 2), w(2, 1)])
                (world.seed, world.habits.hidesWindowsAfter, world.habits.tellsHiddenAfter, world.habits.holdsCommandFor) = (UInt64(seed + 1), seen.ms, 40.ms, held?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 800; workspace 1; wait \(pause); hide front; wait 3000")
                    #expect(run.mac.apps[0].isHidden)
                    run.expect(1, 3)
                }
            }
        }
    }

    /// Command is up again before anybody hears that the next app is in front. After Cmd-Tab it would be the same.
    @Test(arguments: [nil, 20, 40, 60], [0, 40, 80]) func d10CommandIsUpBeforeTheNextAppIsHeard(_ held: Int?, _ heard: Int) {
        for (seed, told) in [0, 40, 100, 200].enumerated() {
            for seen in [0, 15, 30] {
                var late = usual
                late.tellsAfter = heard.ms ... heard.ms
                var world = world([usual, late, usual], [w(0, 1), w(1, 2), w(2, 1)])
                (world.seed, world.habits.hidesWindowsAfter, world.habits.tellsHiddenAfter, world.habits.holdsCommandFor) = (UInt64(seed + 1), seen.ms, told.ms, held?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1500; workspace 1; wait 2000; hide front; wait 3000")
                    #expect(run.mac.apps[0].isHidden)
                    run.expect(1, 3)
                }
            }
        }
    }

    /// Something in a menu opens another app, "Show in Finder" for example. That one is chosen. `later`: it takes its time.
    @Test(arguments: [1, 40, 200], [1, 40]) func d12AnAppThatAMenuOpensIsFollowed(_ later: Int, _ cost: Int) {
        for pause in [300, 2500] {
            var next = takes(cost.ms)
            next.comesAfter = later.ms ... later.ms
            on(world([usual, next, usual], [w(0, 1), w(1, 2), w(2, 1)])) { run in
                run.does("workspace 2; wait 600; workspace 1; wait \(pause); menu 1; wait 3000")
                run.expect(2, 2)
            }
        }
    }

    /// The other side of d1. With Option held a click in the Dock hides the app in front, too, but the one that comes has been chosen.
    @Test(arguments: [0, 40, 100, 200], [0, 15, 30]) func d15AClickInTheDockWithOptionIsFollowed(_ told: Int, _ seen: Int) {
        for pause in [300, 2500] {
            var world = world([usual, usual, usual], [w(0, 1), w(1, 2), w(2, 1)])
            (world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter) = (told.ms, seen.ms)
            on(world) { run in
                run.does("workspace 2; wait 600; workspace 1; wait \(pause); dockOption 1; wait 3000")
                #expect(run.mac.apps[0].isHidden)
                run.expect(2, 2)
            }
        }
    }

    /// Somebody goes to an app and on to another one before the first has come. After Cmd-H macOS brings the first one, and that is
    /// not the late answer to the request. `cost`: what a call takes in it. Seeds 10012, 10025 and 10309 at 400 ms.
    @Test(arguments: [15, 40, 100, 200], ["click -3", "workspace 3"]) func d13AnAppHidesWhileAnotherIsStillToCome(_ cost: Int, _ next: String) {
        for (seed, pause) in [40, 100, 200, 300, 400].enumerated() {
            for (rest, seen, held) in [(100, 0, 60), (200, 15, 100), (300, 30, 60), (400, 15, 100), (600, 30, 100), (100, 15, 1), (300, 15, 1)] {
                var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 2), w(2, 3)], displays: two)
                (world.seed, world.habits.hidesWindowsAfter, world.habits.tellsHiddenAfter, world.habits.holdsCommandFor) = (UInt64(seed + 1), seen.ms, 40.ms, held.ms)
                on(world) { run in
                    run.does("workspace 3; wait 600; workspace 2; wait 1500; workspace 1; wait \(pause); \(next); wait \(rest); hide 2; wait 3000")
                    #expect(run.mac.apps[2].isHidden, "\(pause), \(rest)")
                }
            }
        }
    }

    /// It has just come and hasn't said yet which window it has when the person hides or quits it. So nobody knows what the keyboard has
    /// left, and the app that macOS goes on with is taken for a choice. Seeds 10602, 10421, 10023, 10072, 10148, 10578 and 10443 at 400 ms.
    @Test(arguments: [40, 100, 200], ["hide 0", "quits 0"]) func d16AnAppGoesBeforeItHasSaidWhichWindowItHas(_ cost: Int, _ step: String) {
        for (seed, pause) in [0, 20, 60, 120, 200].enumerated() {
            for (seen, told, held) in [(0, 40, 60), (15, 100, 100), (30, 200, 60), (15, 100, nil)] as [(Int, Int, Int?)] {
                var world = world([takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 2), w(2, 1), w(3, 3)])
                world.seed = UInt64(seed + 1)
                (world.habits.hidesWindowsAfter, world.habits.tellsHiddenAfter, world.habits.holdsCommandFor) = (seen.ms, told.ms, held?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1500; workspace 1")
                    for _ in 0 ..< 300 where run.mac.front !== run.mac.apps[0] { run.does("wait 5") }
                    run.does("wait \(pause); \(step); wait 3000")
                    #expect(run.mac.apps[0].isHidden || run.mac.apps[0].hasEnded)
                    run.expect(1, 3)
                }
            }
        }
    }

    /// The other side of d13. Command is held and a key has gone down with it, but that was our shortcut, and it hides nothing. The app
    /// from before comes late, and the keys go back at once.
    @Test(arguments: [100, 200, 300]) func d14ALateAppMeetsAShortcutWithCommand(_ later: Int) {
        var world = world([comes(later.ms), usual, usual], [w(0, 1), w(1, 2), w(2, 3)])
        world.habits.holdsCommandForShortcuts = 500.ms
        on(world, isRead: true) { run in
            run.does("workspace 3; wait 2000; workspace 1; wait 30; workspace 2; wait 3000")
            run.expect(2, 2)
            let came = run.time(of: "in front: app0, window 1") ?? 0, again = run.time(of: "focus: window 2 sent") ?? 0
            #expect(came > 2000 && came ..< came + 20 ~= again, "\(came), \(again)")
        }
    }

    /// Somebody quits an app and goes on to another one right away. The app that macOS brings instead is slow and hasn't said yet which
    /// window it has. So the closed window is still the last one that had the keyboard when the chosen app reports. Its end counts once
    /// more, as if it was now, and the choice is taken for the pick of macOS.
    @Test(arguments: [40, 70, 100], [150, 200, 300, 400]) func d17AnotherAppRightAfterCmdQ(_ cost: Int, _ pause: Int) {
        for seed in 1 ... 8 {
            var world = world([takes(cost.ms), usual, usual, takes(cost.ms)], [w(0, 2), w(1, 2), w(2, 1), w(3, 3), w(1, 4)])
            (world.seed, world.habits.holdsCommandFor) = (UInt64(seed), seed % 3 == 0 ? nil : 100.ms)
            on(world) { run in
                run.does("workspace 1; wait 1500; workspace 2; wait 1000; click -2; wait 2000")
                #expect(run.mac.front === run.mac.apps[1])
                run.does("quits 1; wait \(pause); tab 1; wait 3000") // That is app 2, the one that has quit doesn't count
                run.expect(1, 3)
            }
        }
    }

    /// Somebody quits the only app of a workspace. The app that macOS goes on with, on the other display, comes just before the empty
    /// desktop does, which was asked for already. `cost`: it can say only after that which window it has. `late`: the desktop takes up to
    /// that long. `lost`: macOS loses the requests for it for that long.
    @Test(arguments: ["click -2", "workspace 4"], [nil, 1, 60, 100]) func d18TheOnlyAppOfAWorkspaceQuits(_ before: String, _ held: Int?) {
        for seed in 1 ... 3 as ClosedRange<UInt64> {
            for (cost, late, lost) in [(0, 0, 0), (0, 40, 0), (20, 40, 0), (60, 40, 0), (60, 40, 200)] {
                var world = world([usual, takes(cost.ms), usual, usual], [w(0, 1), w(1, 4), w(2, 4), w(3, 2)], displays: two)
                (world.seed, world.habits.holdsCommandFor, world.habits.programComesAfter) = (seed, held?.ms, 0 ... late.ms)
                world.habits.losesProgramFor = lost.ms
                on(world) { run in
                    run.does("workspace 4; wait 1500; \(before); wait 400; workspace 1; wait \(seed == 2 ? 3000 : 400); quits front; wait 3000")
                    #expect(run.shown == ["1", "4"], "cost \(cost) late \(late) lost \(lost) seed \(seed)")
                    run.expect(1, nil)
                }
            }
        }
    }

    /// Its window only looks as if it had gone when Command goes down: another tab is in front of it, or it comes out of the Dock just now,
    /// and its slow app hasn't said so yet. The end comes with the key, and what macOS brings after that is no choice of the person.
    /// Seeds 10469, 10063 and 10672 at 400 ms, with the first fix for 43.
    @Test(arguments: ["changeTab -1", "minimise -1; wait 1500; restore 0"], ["quits front", "hide front"]) func d19AnAppGoesWhoseWindowOnlyLookedGone(_ before: String, _ step: String) {
        for (seed, pause) in [150, 250, 400, 600].enumerated() {
            for cost in [1, 40, 70] {
                var world = world([takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(3, 3)])
                (world.seed, world.habits.holdsCommandFor) = (UInt64(seed + 1), 100.ms)
                on(world) { run in
                    run.does("click -1; wait 600; workspace 2; wait 1000; workspace 1; wait 1500; layout floating tiling; wait 400; \(before); wait \(pause); \(step); wait 3000")
                    run.expect(1, 2)
                }
            }
        }
    }

    /// Two apps in a row. macOS brings the second one, which is slow and hasn't said which window it has when its turn comes, or our own
    /// next one is there by then. Nobody has chosen what comes after that. Seed 10166 at 400 ms, with a fix for 43 that asks only about
    /// the first app.
    @Test(arguments: ["quits front", "hide front"], ["quits front", "hide front"]) func d20TwoAppsGoInARow(_ first: String, _ second: String) {
        for (seed, (cost, pause)) in [1, 40, 100].flatMap({ cost in [100, 200, 400].map { (cost, $0) } }).enumerated() {
            for (told, settled) in [(0, 60), (40, 400), (150, 2000)] {
                var world = world([usual, takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 3), w(2, 2), w(3, 1), w(4, 4), w(1, 3)])
                (world.seed, world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter) = (UInt64(seed + 1), told.ms, [0, 15.ms, 30.ms][seed % 3])
                world.habits.holdsCommandFor = seed % 4 == 3 ? nil : 100.ms
                on(world) { run in
                    run.does("click -1; wait 600; workspace 2; wait 1000; workspace 3; wait 1500; workspace 1; wait \(settled); \(first); wait \(pause); \(second); wait 3000")
                    let gone = run.mac.apps.map { $0.isHidden || $0.hasEnded }
                    #expect(gone.count { $0 } == 2)
                    run.expect(1, gone[0] ? gone[3] ? nil : 4 : 1)
                }
            }
        }
    }

    /// The window of a slow app closes before the app has said that this is the one it has. It goes on with its other window, which is on
    /// another workspace. Nobody has chosen that. Seeds 10282 and 10744 at 400 ms, with a fix for 43 that takes the app before for one
    /// in between.
    @Test(arguments: [1, 60, 100, 200], [100, 200, 400]) func d21TheAppGoesOnWithItsOtherWindow(_ cost: Int, _ pause: Int) {
        for seed in 1 ... 3 as ClosedRange<UInt64> {
            var world = world([usual, takes(cost.ms)], [w(0, 1), w(1, 3), w(1, 4)])
            (world.seed, world.habits.holdsCommandFor) = (seed, seed == 3 ? nil : 100.ms)
            on(world) { run in
                run.does("workspace 3; wait 1500; workspace 1; wait 1500; workspace 4; wait \(pause); shut front; wait 3000")
                #expect(run.focused == "4" && run.shown == ["4"])
            }
        }
    }

    /// Its last window closes, and it ends. macOS goes on with the app that was in front before, on the other display, and that is heard late. Command is
    /// still down then, or it was the pointer. Right after Command has gone up it would look like Cmd-Tab: see d37.
    @Test(arguments: [0, 40, 80, 150], [nil, 400]) func d11TheNextAppIsHeardLateAfterCmdW(_ heard: Int, _ held: Int?) {
        // If the neighbour's app is quick, ours can have it in front before macOS picks the other one
        for (seed, cost) in (1 ... 3 as ClosedRange<UInt64>).flatMap({ seed in [0, 40].map { (seed, $0) } }) {
            var late = usual
            late.tellsAfter = heard.ms ... heard.ms
            var world = world([late, takes(1.ms, ends: true), takes(cost.ms)], [w(0, 1), w(1, 3), w(2, 3)], displays: two)
            (world.seed, world.habits.holdsCommandFor) = (seed, held?.ms)
            on(world) { run in
                run.does("workspace 3; wait 600; click -1; wait 600; click -2; wait 2000; shut front; wait 3000")
                #expect(run.shown == ["1", "3"])
                run.expect(3, 3)
            }
        }
    }

    /// A click into its window, and Cmd-H soon after that. Seed 184, there with another tab in between.
    @Test(arguments: [100, 200, 500], [false, true]) func d3AnAppIsHiddenRightAfterAClick(_ pause: Int, isTabbed: Bool) {
        for (seed, cost) in [1, 40].enumerated() {
            for told in [0, 100] {
                var world = world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 2)])
                world.seed = UInt64(seed)
                (world.habits.tellsHiddenAfter, world.habits.holdsCommandFor) = (told.ms, 100.ms)
                on(world) { run in
                    run.does("wait 2000; click -2; wait \(pause); \(isTabbed ? "changeTab -2; wait \(pause); " : "")hide 1; wait 3000")
                    #expect(run.mac.apps[1].isHidden)
                    run.expect(1, 1)
                }
            }
        }
    }

    /// The window has gone, and the person takes another app than macOS did. This one they did choose. `stays`: the app of the
    /// window stays in front without one. It is the last of all, so that the others keep their numbers when it has gone.
    @Test(arguments: ["shut -1", "minimise -1", "hide 3", "quits 3"], [false, true]) func d4AnotherAppRightAfterAWindowHasGone(_ step: String, _ stays: Bool) {
        for (seed, cost) in [1, 10, 40, 100].enumerated() {
            for pause in [100, 200, 400, 800] {
                var world = world([usual, usual, usual, takes(cost.ms, ends: !stays)], [w(3, 1), w(0, 2), w(1, 3), w(2, 4)])
                world.seed = UInt64(seed)
                world.habits.holdsCommandFor = 60.ms
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 2000; \(step); wait \(pause); tab 1; wait 3000")
                    run.expect(3, 3)
                }
            }
        }
    }

    /// The same with Command kept down in between: Cmd-W, and then only Tab. Nobody hears of a new Command then. The app comes when Command goes up.
    @Test(arguments: ["shut -1", "minimise -1", "hide 3", "quits 3"], [false, true]) func d6AnotherAppWithCommandStillDown(_ step: String, _ stays: Bool) {
        for (seed, cost) in [1, 10, 40, 100].enumerated() {
            for pause in [100, 200, 400, 800] {
                var world = world([usual, usual, usual, takes(cost.ms, ends: !stays)], [w(3, 1), w(0, 2), w(1, 3), w(2, 4)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.tellsMinimisedAfter) = (2000.ms, true, 330.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 2000; \(step); wait \(pause)")
                    if run.mac.front === run.mac.apps[1] { return } // macOS has brought it itself
                    run.chooses(run.mac.apps[1], held: 60, comes: 10)
                    run.does("wait 3000")
                    #expect(run.focused == "3" && run.mac.keyWindow?.id == 3, "\(cost) ms, stays: \(stays), \(pause) ms later")
                }
            }
        }
    }

    /// The only window here closes and still fades when the person takes another app, with Command kept down since Cmd-W. The empty
    /// desktop has the keys by then, and it was asked for by us. Seen on a real Mac in 2 of 5 tries: we took the front back 14 ms later.
    @Test(arguments: [false, true], [nil, 150, 230]) func d28AnotherAppWhileTheClosedWindowFades(_ stays: Bool, _ fades: Int?) {
        for (seed, cost) in [1, 10, 40].enumerated() {
            for pause in stride(from: 60, through: 420, by: 20) {
                var world = world([takes(cost.ms), usual, usual, takes(1.ms, ends: !stays)], [w(3, 1), w(0, 2), w(1, 3), w(2, 4)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, fades?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 2000; shut -1; wait \(pause); tab 0; wait 3000")
                    #expect(run.focused == "2" && run.mac.keyWindow?.id == 2, "\(cost) ms, \(pause) ms later")
                }
            }
        }
    }

    /// The same if the Mac is so busy that the chosen app is late, or its program is told late. Seen once in 240 tries on a real one: the app
    /// came 420 ms after the window had gone, and 200 ms later the empty desktop was asked for.
    @Test(arguments: [false, true], [nil, 230]) func d30TheChosenAppIsLateAfterCmdW(_ stays: Bool, _ fades: Int?) {
        for (seed, (comes, tells)) in [100, 200, 300, 450, 600].flatMap({ comes in [0, 60, 150].map { (comes, $0) } }).enumerated() {
            for pause in [100, 200, 450] {
                for cost in [1, 40] {
                    let first = takes(cost.ms, ends: !stays)
                    var other = usual
                    // For the judge, and if macOS brings it itself
                    (other.comesAfter, other.tellsAfter) = (comes.ms ... comes.ms, tells.ms ... tells.ms)
                    var world = world([first, other], [w(0, 1), w(1, 2)])
                    world.seed = UInt64(seed)
                    (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, fades?.ms)
                    on(world, allows: [.keysLate]) { run in
                        run.does("workspace 2; wait 2000; workspace 1; wait 2000; shut -1; wait \(pause)")
                        // macOS has brought it itself: there is nothing to choose
                        if run.mac.front === run.mac.apps[1] { return }
                        run.chooses(run.mac.apps[1], held: 100, comes: comes)
                        run.does("wait 4000")
                        #expect(run.focused == "2" && run.mac.keyWindow?.id == 2, "\(cost) ms, \(pause) ms later, comes after \(comes), told after \(tells)")
                    }
                }
            }
        }
    }

    /// The same as a real Mac does it: the app comes as Command goes up. The closed window has left the screen by then, the window list still
    /// has it, and its slow app hasn't said yet that it is gone. That is no app that hides.
    @Test(arguments: [false, true], [20, 60, 230]) func d31TheClosedWindowIsStillListed(_ stays: Bool, _ fades: Int) {
        for (seed, cost) in [1, 15, 40, 90].enumerated() {
            for pause in [60, 100, 200, 300] {
                // An app that goes on by itself, and is too slow to say why: macOS brings the next one while Command is still down, and that looks like
                // a second W (d29), or it brings it while the window still fades, and that looks like a Tab. Nobody can tell them apart
                for held in [30, 100] where stays || cost < 90 {
                    var world = world([takes(cost.ms, ends: !stays), usual], [w(0, 1), w(1, 2)])
                    world.seed = UInt64(seed)
                    (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, fades.ms)
                    on(world, allows: [.keysLate]) { run in
                        run.does("workspace 2; wait 2000; workspace 1; wait 2000; shut -1; wait \(pause)")
                        if run.mac.front === run.mac.apps[1] { return }
                        run.chooses(run.mac.apps[1], held: held, comes: 5)
                        run.does("wait 4000")
                        #expect(run.focused == "2" && run.mac.keyWindow?.id == 2, "\(cost) ms, \(pause) ms later, held for \(held)")
                    }
                }
            }
        }
    }

    /// The times of the lab's record of x34, ten times wrong out of ten, and right in x29: 50 ms after Command W goes down, 150 ms after that Tab,
    /// and 100 ms later Command goes up. The chosen app is in front 15 ms after that, and the closed window still fades. It leaves the screen
    /// a moment later. `closes`: its app says that long after W that it has closed.
    @Test(arguments: [false, true], [60, 80, 100, 120, 140, 180]) func d35AsInTheLab(_ isTwo: Bool, _ closes: Int) {
        for (seed, leaves) in [265, 275, 285, 295, 305, 340].enumerated() {
            for others in [1, 2] {
                var world = world([usual, usual, usual], [w(0, 1), w(1, 2)] + (others == 2 ? [w(2, 2)] : []), displays: isTwo ? [.wide, .right] : [.wide])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, (leaves - closes).ms)
                on(world, isRead: true) { run in
                    run.does("workspace 2; wait 2000; workspace 1; wait 2000")
                    let mac = run.mac, window = run.window(1)
                    mac.pressCommand(holdingFor: 2000.ms)
                    mac.later(closes.ms) { mac.close(window) }
                    mac.pass(110.ms)
                    run.chooses(mac.apps[1], held: 100, comes: 15)
                    run.does("wait 3000")
                    #expect(run.focused == "2" && mac.keyWindow?.id == 2, "closed \(closes) ms after W, off the screen after \(leaves)")
                    if run.focused != "2", let folder = ProcessInfo.processInfo.environment["WM_CASE_LOGS"] {
                        try? run.mac.trace.text.write(toFile: "\(folder)/d35-\(isTwo ? 2 : 1)-\(closes)-\(leaves)-\(others).txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    /// The same on a Mac that is busy: the chosen app comes only so long after Command has gone up.
    @Test(arguments: [60, 90, 120, 200, 300], [80, 120, 180]) func d36TheChosenAppIsLateInTheLab(_ comes: Int, _ closes: Int) {
        for (seed, leaves) in [265, 285, 305].enumerated() {
            var world = world([usual, usual, usual], [w(0, 1), w(1, 2)])
            world.seed = UInt64(seed)
            (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, (leaves - closes).ms)
            on(world, allows: [.keysLate]) { run in
                run.does("workspace 2; wait 2000; workspace 1; wait 2000")
                let mac = run.mac, window = run.window(1)
                mac.pressCommand(holdingFor: 2000.ms)
                mac.later(closes.ms) { mac.close(window) }
                mac.pass(110.ms)
                run.chooses(mac.apps[1], held: 100, comes: comes)
                run.does("wait 3000")
                #expect(run.focused == "2" && mac.keyWindow?.id == 2, "off the screen after \(leaves)")
            }
        }
    }

    /// The other side of these: only Cmd-W, and nothing else. The app ends with its last window, and macOS puts the next one in front. Nobody has chosen that,
    /// and they stay where they are. If it comes right after Command has gone up, nobody can tell it from Cmd-Tab. Then they may land at the next app, but
    /// there it has the keyboard. `closes`: the window has closed that long after W.
    @Test(arguments: [nil, 175, 230], [60, 100, 140, 200]) func d37OnlyCmdWOnTheLastWindow(_ fades: Int?, _ closes: Int) {
        for (seed, held) in stride(from: 30, through: 420, by: 10).enumerated() {
            for cost in [1, 15] {
                var world = world([takes(cost.ms, ends: true), usual, usual], [w(0, 1), w(1, 2), w(2, 3)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.fadesFor) = (2000.ms, fades?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 2000; workspace 1; wait 2000")
                    let mac = run.mac, window = run.window(1)
                    mac.pressCommand(holdingFor: held.ms)
                    mac.later(closes.ms) { mac.close(window) }
                    run.does("wait 4000")
                    let isOpen = held > closes - 15 && held < closes + 100, isThere = run.focused == "2" && mac.keyWindow?.id == 2
                    #expect(run.focused == "1" || isOpen && isThere, "\(cost) ms, Command goes up \(held) ms after W")
                    if run.focused != "1", Self.logs != nil { print("d37: closes \(closes), Command up after \(held), fades \(fades ?? 0), \(cost) ms: they land at the next app") }
                }
            }
        }
    }

    /// The app ends with its last window, as System Settings does, and macOS puts the next one in front itself. That is nobody's choice, and they stay on the
    /// empty workspace. If they take an app with Tab after that, or at the same time, they get it. `ends`: that long after the window has closed.
    /// Only Cmd-W here. Command goes up while nothing else happens: before the window has closed, or long after the next app has come.
    @Test(arguments: [nil, 175], [5, 40, 120, 300]) func d38AnAppEndsWithItsLastWindow(_ fades: Int?, _ ends: Int) {
        for (seed, held) in [40, 80, 700, 1200].enumerated() {
            for (cost, closes) in [(1, 100), (1, 200), (15, 130)] {
                for others in [1, 2] {
                    var first = takes(cost.ms)
                    first.endsWithLastWindow = ends.ms ... ends.ms
                    var world = world([first, usual, usual], [w(0, 1), w(1, 2)] + (others == 2 ? [w(2, 3)] : []))
                    world.seed = UInt64(seed)
                    (world.habits.holdsCommandFor, world.habits.fadesFor) = (2000.ms, fades?.ms)
                    on(world) { run in
                        run.does("workspace 2; wait 2000; workspace 1; wait 2000")
                        let mac = run.mac, window = run.window(1)
                        mac.pressCommand(holdingFor: held.ms)
                        mac.later(closes.ms) { mac.close(window) }
                        run.does("wait 4000")
                        #expect(run.focused == "1", "\(cost) ms, closed after \(closes), Command goes up after \(held)")
                    }
                }
            }
        }
    }

    /// The same app, and with Command still down they press Tab: `pause` after W. macOS may have brought another app by then, also the one that they take.
    @Test(arguments: [nil, 175], [5, 40, 120, 300]) func d39AnotherAppWhileOneEnds(_ fades: Int?, _ ends: Int) {
        for (seed, pause) in [110, 150, 200, 300, 450, 700].enumerated() {
            for held in [60, 100, 250] {
                for (cost, takesThird) in [(1, false), (1, true), (15, false)] {
                    var first = takes(cost.ms)
                    first.endsWithLastWindow = ends.ms ... ends.ms
                    var world = world([first, usual, usual], [w(0, 1), w(1, 2), w(2, 3)])
                    world.seed = UInt64(seed)
                    (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (2000.ms, true, fades?.ms)
                    on(world, allows: [.keysLate]) { run in
                        run.does("workspace 3; wait 2000; workspace 2; wait 2000; workspace 1; wait 2000")
                        let mac = run.mac, window = run.window(1), next = takesThird ? 2 : 1
                        mac.pressCommand(holdingFor: 2000.ms)
                        mac.later(100.ms) { mac.close(window) }
                        mac.pass((pause - 40).ms)
                        run.chooses(mac.apps[next], held: held, comes: 15)
                        run.does("wait 4000")
                        #expect(run.focused == "\(next + 1)" && mac.keyWindow?.id == UInt32(next + 1), "\(cost) ms, Tab \(pause) ms after W, held for \(held)")
                    }
                }
            }
        }
    }

    /// The other side of d28: with Command kept down, W closes both windows here, one after the other. The second W also goes down after a window
    /// has ended, and it is no Tab. What macOS brings after that is no choice of the person, and they stay on the empty workspace.
    /// `held`: Command goes up that long after the last W. Not with a slow app whose window still fades: until it has answered, nothing tells
    /// the app that macOS brings from one that the person has chosen, not even after a single Cmd-W.
    @Test(arguments: [false, true], [30, 60, 120, 300]) func d29TwoWindowsCloseWithCommandKeptDown(_ stays: Bool, _ held: Int) {
        for (seed, cost) in [1, 10, 40, 100].enumerated() {
            for (pause, fades) in [150, 250, 400, 700].flatMap({ pause in (cost < 40 ? [nil, 230] : [nil]).map { (pause, $0) } }) {
                let app = takes(cost.ms, ends: !stays)
                var world = world([app, app, usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(3, 3)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.keepsCommand, world.habits.fadesFor) = (held.ms, true, fades?.ms)
                on(world) { run in
                    run.does("workspace 2; wait 1000; workspace 1; wait 1500; click -1; wait 1500")
                    run.mac.habits.holdsCommandFor = 2000.ms
                    run.does("shut front; wait \(pause)")
                    run.mac.habits.holdsCommandFor = held.ms
                    run.does("shut front; wait 4000")
                    // The app has ended, and Command goes up right before the next one is there: that looks like a Tab
                    if !stays, held < 100, let key = run.mac.keyWindow?.id, run.focused == "\(key - 1)" { return }
                    #expect(run.focused == "1", "\(cost) ms, \(pause) ms later, fades for \(fades ?? 0) ms")
                }
            }
        }
    }

    /// The app says only after 330 ms that its window is in the Dock, and until then nobody knows why the next one shows. What the
    /// person does meanwhile doesn't wait for that.
    @Test(arguments: ["workspace 1", "tab 2"], [30, 120, 250, 400]) func d5SomethingElseWhileAWindowGoesToTheDock(_ step: String, _ pause: Int) {
        for (seed, cost) in [1, 40].enumerated() {
            for held in [nil, 60] {
                var world = world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 2), w(1, 4), w(2, 3)])
                world.seed = UInt64(seed)
                (world.habits.holdsCommandFor, world.habits.tellsMinimisedAfter) = (held?.ms, 330.ms)
                on(world) { run in
                    run.does("workspace 4; wait 2500; minimise -3; wait \(pause); \(step); wait 4000")
                    if step == "workspace 1" { run.expect(1, 1) } else { run.expect(3, 4) }
                }
            }
        }
    }

    // MARK: Takeover

    @Test func x6TwoResizesAddUp() {
        on(world([takes(20.ms), usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("resize width +50; resize width +50; wait 1500")
            #expect(run.window(1).shown.width == free.width + 100)
        }
    }

    /// The answer to the first command is slow, and a newer one has moved the window meanwhile.
    @Test func x7AWindowThatIsTiledWhileItMoves() {
        on(world([takes(100.ms), usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("layout tiling; wait 10; move-node-to-workspace 3; wait 3000")
            #expect(run.home(of: 1) == "3")
            #expect(run.engine.window(1)?.isFloating == false)
        }
    }

    // MARK: Scrolling workspaces

    /// Two columns are in view. What the judge asks of the columns at every rest: see `judgeStrips`.
    private var row: MacWorld {
        var world = world([usual, usual, usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1), w(3, 1), w(4, 1), w(0, 2), w(1, 3)])
        world.layouts = [1: .scrolling]
        return world
    }

    @Test(arguments: [1500, 40]) func s1ThroughAllColumnsAndBack(_ pause: Int) {
        on(row) { run in
            for _ in 1 ... 4 { run.does("focus right; wait \(pause)") }
            run.does("wait 1500")
            run.expect(1, 5)
            for _ in 1 ... 4 { run.does("focus left; wait \(pause)") }
            run.does("wait 1500")
            run.expect(1, 1)
        }
    }

    @Test func s2ColumnsChange() {
        on(row) { run in
            for step in ["focus right", "resize width +200", "focus right", "resize width -200", "move left", "move right", "join-with left", "focus up", "focus down", "join-with right",
                         "fullscreen", "fullscreen", "balance-sizes", "layout floating tiling", "layout floating tiling", "flatten-workspace-tree"]
            { run.does("\(step); wait 1500") }
        }
    }

    @Test func s3OneInTheMiddleClosesAndOneOpens() {
        on(row) { run in
            run.does("focus right; wait 1500; focus right; wait 1500; close; wait 1500; open 0; wait 1500; focus left; wait 1500; focus right; wait 1500")
        }
    }

    @Test(arguments: [5, 40, 1500]) func s4AwayInTheMiddleOfAScroll(_ pause: Int) {
        on(row) { run in
            run.does("focus right; wait 1500; focus right; wait \(pause); workspace 2; wait \(pause); workspace 1; wait 1500")
            run.expect(1, 3)
            run.does("move-node-to-workspace 2; wait \(pause); workspace 2; wait 1500; move-node-to-workspace --focus-follows-window 1; wait 1500")
            run.expect(1, 3)
        }
    }

    /// Window 5 waits out of view.
    @Test func s5TheAppOfAColumnOutOfViewComes() {
        on(row) { run in
            run.does("tab 4; wait 1500")
            run.expect(1, 5)
            run.does("tab 2; wait 1500")
            run.expect(1, 3)
        }
    }

    /// Nothing stands on the other display, and all columns are in view when the engine lets go.
    @Test(arguments: ["pause", "quit"]) func s6WithAnotherDisplayBeside(_ end: String) {
        var world = row
        world.displays = two
        on(world) { run in
            for step in ["focus right", "focus right", "focus right", "focus right", "focus left", "focus left", "resize width +200", "workspace 3", "workspace 1"] { run.does("\(step); wait 1500") }
            run.does("\(end); wait 3000")
            for id in 1 ... 5 { #expect(run.mac.displays[0].area.insetBy(dx: -1, dy: -1).contains(run.window(UInt32(id)).shown), "window \(id)") }
        }
    }

    /// The owner's row: the one in the middle takes more than half of the display. Of the next one shows what fits, and it
    /// stays a window of this display, also when somebody clicks what shows of it.
    @Test(arguments: [1500, 40]) func s8AWideColumnBesideAnotherDisplay(_ pause: Int) {
        var wide = usual
        wide.smallest = CGSize(width: 1100, height: 300)
        var world = world([usual, wide, usual], [w(0, 1), w(1, 1), w(2, 1), w(0, 2)])
        world.layouts = [1: .scrolling]
        world.displays = two
        on(world) { run in
            @MainActor func inView() -> Set<UInt32> { Set(run.frames.filter { $0.key <= 3 && !run.mac.isOutOfSight($0.value) }.keys) }
            for step in ["focus right", "focus right", "focus left", "focus left"] { run.does("\(step); wait \(pause)") }
            run.does("wait 1500")
            run.expect(1, 1)
            #expect(inView() == [1, 2] && run.window(2).shown.maxX > run.mac.displays[0].frame.maxX + 50)
            run.does("click -2; wait 1500")
            run.expect(1, 2)
            #expect(inView() == [1, 2] && run.window(1).shown.minX < run.mac.displays[0].frame.minX - 50)
            run.does("focus right; wait 1500; click -2; wait 1500")
            run.expect(1, 2)
            #expect(inView() == [2, 3])
            run.does("workspace 2; wait \(pause); workspace 1; wait 1500")
            #expect(inView() == [2, 3])
        }
    }

    /// The same columns are in view at the same places, and the same one has the keys.
    @Test(arguments: ["workspace 2; wait 1500; workspace 1", "workspace 2; wait 40; workspace 3; wait 40; workspace 1", "lock 4000", "resolution; wait 1500; resolution"]) func s7ComesBackAsItWas(_ steps: String) {
        on(row) { run in
            run.does("focus right; wait 1500; resize width +100; wait 1500; focus right; wait 1500; focus left; wait 1500")
            @MainActor func columns() -> [UInt32: CGRect] { run.frames.filter { (1 ... 5).contains($0.key) && !run.mac.isOutOfSight($0.value) } }
            let before = columns()
            #expect(before.count >= 2)
            run.does("\(steps); wait 2500")
            #expect(columns() == before)
            run.expect(1, 2)
        }
    }

    /// As on a real Mac: the app has forgotten the tab before the window list swaps the two. `isListed`: the window list has the tabs that
    /// wait. If it doesn't, nobody can know that there are any. Nothing beside them may close, and in the end the keys are in the tab.
    @Test(arguments: [0, 10, 70, 150], [true, false]) func e46TheWindowListIsLate(_ late: Int, _ isListed: Bool) {
        for pause in [0, 30, 80, 150, 250, 400, 700] {
            for cost in [1, 15, 40, 100] {
                for beside in [0, 1] {
                    var window = w(0, 1)
                    window.tabs = 3
                    var world = world([takes(cost.ms), usual, usual], [window, w(beside, 1), w(2, 2)])
                    (world.breath, world.habits.swapsTabsAfter) = (0, late.ms)
                    let run = MacRun(world, isTraced: Self.logs != nil)
                    if !isListed { run.listsNoTabs() }
                    run.does("click -3; wait \(1500 + cost * 25); close; wait \(pause); close; wait 4000")
                    let gone = run.mac.windows.values.filter { $0.place == .closed }.map(\.id).sorted(), what: Comment = "pause \(pause), cost \(cost), beside app \(beside): gone \(gone), keys \(run.mac.keyWindow?.id ?? 0)"
                    #expect(!gone.isEmpty && gone.allSatisfy { $0 <= 3 }, what)
                    if isListed { #expect(run.mac.keyWindow.map { $0.id <= 3 } == true, what) }
                    _ = run.end()
                    if let folder = Self.logs {
                        try? run.mac.trace.text.write(toFile: "\(folder)/late-\(late)-\(isListed ? "listed" : "unlisted")-\(pause)-\(cost)-\(beside).txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    /// The other side: windows without tabs. A second press that comes when the first window has gone closes the next one, and so it does at
    /// any time if the person has gone there themselves. A slow app needs longer until its window has gone.
    @Test(arguments: [1, 15, 40], [true, false]) func e46TwoWindowsClose(_ cost: Int, _ isChosen: Bool) {
        for beside in [0, 1] {
            var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(beside, 1), w(2, 1), w(2, 2)])
            world.breath = 0
            on(world) { run in
                run.does("click -1; wait 1500; close; wait \(isChosen ? 30 : 100 + cost * 10); \(isChosen ? "focus left; wait 30; " : "")close; wait 3000")
                #expect(run.mac.windows.values.count { $0.place == .closed } == 2, "beside app \(beside)")
            }
        }
    }

    // MARK: Found by the random runs, with their number in the judge's lists

    /// 14, seed 480. Its app takes so long to say where the window is that another workspace is in view meanwhile.
    @Test func j14ADraggedWindowStaysOnItsWorkspace() {
        on(world([takes(70.ms), usual], [w(0, 1, free), w(1, 2)])) { run in
            run.does("drag -1 200 100; wait 30; tab 1; wait 3000")
            #expect(run.home(of: 1) == "1")
            run.expect(2, 2)
        }
    }

    /// 45, seed 3703. With the other hand on the shortcut for the pause. The window is let go all the same, and doesn't stay in view on every
    /// workspace.
    @Test(arguments: [true, false]) func j45ADragEndsWhilePaused(_ isFree: Bool) {
        on(world([usual, usual], [w(0, 1, isFree ? free : nil), w(1, 2)])) { run in
            run.does("grab -1 60 60")
            run.pauses()
            run.does("wait 300; letGo; wait 500; resume; wait 1500; workspace 2; wait 1500")
            run.expect(2, 2)
        }
    }

    /// 15, seed 344.
    @Test func j15ATileDraggedToTheOtherDisplayKeepsTheKeys() {
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("drag -1 1500 0; wait 3000")
            #expect(run.home(of: 1) == "3")
            run.expect(3, 1)
        }
    }

    /// 18, seeds 472 and 86. A window goes off the screen while everything is still small. At the end the judge asks whether the
    /// engine still works although nothing happens.
    @Test(arguments: ["minimise -2", "changeTab -2"]) func j18QuietAfterMissionControl(_ step: String) {
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in run.does("mission 600; \(step); wait 3000") }
    }

    /// 21, seed 35.
    @Test(arguments: [1, 40, 100]) func j21ANewTabStaysWhereItsWindowIs(_ cost: Int) {
        on(world([takes(cost.ms), usual], [w(0, 1), w(1, 2)])) { run in
            run.does("changeTab -1; wait 40; workspace 2; wait 3000")
            run.expect(2, 2)
            #expect(Workspace.get(byName: "2").allLeafWindowsRecursive.count == 1)
            run.does("workspace 1; wait 3000")
        }
    }

    /// 32, seed 22. The key comes before the engine has learnt that the window it moves is a tab of the one before it.
    @Test(arguments: [1, 40, 70], [100, 200, 300, 400, 600]) func j32ATabThatWasMovedStaysThere(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual], [w(0, 1), w(1, 2)])) { run in
            run.does("changeTab -1; wait \(pause); move-node-to-workspace 2; wait 4000")
            #expect(run.home(of: 3) == "2")
        }
    }

    /// 24, seeds 69 and 187. The tab that goes has the new size by now, and the one that comes still has the old one.
    @Test(arguments: [1, 40, 100]) func j24ATabChangesWhileItsWindowGetsAnotherSize(_ cost: Int) {
        on(world([usual, takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("focus left; wait 1000; move-node-to-workspace 3; wait 5; changeTab -2; wait 4000")
            #expect(run.window(4).shown.width > 1900)
            run.does("workspace 2; wait 3000")
            #expect(run.home(of: 4) == "1")
        }
    }

    /// 46, seeds 10419 and 10455. The next tab takes the place and the keys of the one that closes, and nothing beside it moves.
    @Test(arguments: ["close", "shut front"], [1, 40, 100]) func j46ATabCloses(_ step: String, _ cost: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait 1500; changeTab -1; wait 1500; wait \(cost * 25)")
            let sizes = run.window(2).sizes
            run.does("\(step); wait 2000")
            run.expect(1, 1)
            #expect(run.window(2).sizes == sizes)
        }
    }

    /// Twice for two tabs, 0 to 400 ms apart. Nothing else may close, whatever the engine knows by then. If the second press does
    /// nothing, that is all right. `areOld`: they were open before the engine started. `beside`: the app of the window next to them.
    @Test(arguments: [2, 3], [0, 50, 150, 400]) func j46TwoTabsClose(_ tabs: Int, _ pause: Int) {
        for areOld in [false, true] {
            for beside in [0, 1] {
                for cost in [1, 40, 100] {
                    for asks in [false, true] {
                        var app = takes(cost.ms), window = w(0, 1)
                        app.asksBeforeClosing = asks
                        if areOld { window.tabs = tabs }
                        var world = world([app, usual, usual], [window, w(beside, 1), w(2, 2)])
                        world.breath = 0
                        let run = MacRun(world, isTraced: Self.logs != nil)
                        var ours = areOld ? (1 ... UInt32(tabs)).map { $0 } : [1]
                        let others = run.mac.windows.keys.filter { !ours.contains($0) }.sorted()
                        for _ in ours.count ..< tabs {
                            run.does("click -\(ours.last!); wait \(1500 + cost * 25); changeTab \(MacStep.front); wait \(1500 + cost * 25)")
                            ours = run.mac.windows.keys.filter { !others.contains($0) }.sorted()
                        }
                        run.does("click -\(ours.last!); wait \(1500 + cost * 25); close; wait \(pause); close; wait 4000")
                        let left = ours.filter { run.window($0).place != .closed }, gone = others.filter { run.window($0).place == .closed }
                        let what = "\(areOld ? "old" : "known") tabs, \(cost) ms, beside app \(beside), asks: \(asks). Left \(left), keys \(run.mac.keyWindow?.id ?? 0)"
                        #expect(gone.isEmpty, "\(what)")
                        #expect(left.isEmpty || left.contains(run.mac.keyWindow?.id ?? 0), "\(what)")
                        _ = run.end()
                        if let folder = Self.logs {
                            try? run.mac.trace.text.write(toFile: "\(folder)/two-\(tabs)-\(pause)-\(what).txt", atomically: true, encoding: .utf8)
                        }
                    }
                }
            }
        }
    }

    /// Seeds 20444, 20659 and 20771. A window in its corner closes or changes its tab, and before the engine knows which one shows there now,
    /// it lets go. Nobody else brings that one out.
    @Test(arguments: ["pause", "quit"], ["shut -3", "changeTab -3", "shut -3; shut -2"]) func e58ATabInTheCornerComesOut(_ end: String, _ step: String) {
        for cost in [1, 40, 100] {
            for wait in [0, 30, 100, 400] {
                for isFree in [false, true] {
                    var window = w(0, 1, isFree ? free : nil)
                    window.tabs = 3
                    var world = world([takes(cost.ms), usual], [window, w(1, 2)])
                    world.breath = 0
                    let run = MacRun(world, isTraced: Self.logs != nil)
                    run.does("workspace 2; wait \(1500 + cost * 25); \(step); wait \(wait)")
                    if end == "pause" { run.pauses() } else { run.does("quit") }
                    run.does("wait \(3000 + cost * 40)")
                    let what = "\(step), \(wait) ms later \(end), \(cost) ms, \(isFree ? "free" : "tiled")"
                    // An app that shows the next tab only after we have ended can't be helped any more
                    for window in run.mac.windows.values where window.isOnScreen && window.place == .desktop && (end == "pause" || wait > 0) {
                        #expect(FakeMac.Display.wide.area.contains(window.shown.insetBy(dx: 5, dy: 5)), "\(what): window \(window.id) at \(window.shown)")
                    }
                    _ = run.end()
                    if let folder = Self.logs {
                        try? run.mac.trace.text.write(toFile: "\(folder)/corner \(what).txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    /// Right after another tab has come to the front. The one that closes is the one in front, or none.
    @Test(arguments: [0, 50, 150, 400, 1500], [true, false]) func j46ATabClosesRightAfterTheChange(_ pause: Int, _ isNew: Bool) {
        for cost in [1, 40, 100] {
            var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])
            world.breath = 0
            let run = MacRun(world, isTraced: Self.logs != nil)
            run.does("click -1; wait \(1500 + cost * 25); changeTab \(MacStep.front)")
            if !isNew {
                run.does("wait \(1500 + cost * 25)")
                _ = run.mac.changeTab(run.mac.keyWindow!, isNew: false)
            }
            let front = run.mac.keyWindow!.id
            run.does("wait \(pause); close; wait 4000")
            let gone = run.mac.windows.values.filter { $0.place == .closed }.map(\.id).sorted()
            let what = "\(cost) ms, \(front) was in front. Gone \(gone), keys \(run.mac.keyWindow?.id ?? 0)"
            #expect(gone.isEmpty || gone == [front], "\(what)")
            #expect(run.mac.keyWindow?.app === run.mac.apps[0], "\(what)")
            _ = run.end()
            if let folder = Self.logs {
                try? run.mac.trace.text.write(toFile: "\(folder)/after-\(pause)-\(isNew ? "new" : "known")-\(what).txt", atomically: true, encoding: .utf8)
            }
        }
    }

    /// 56. The window had its tabs before the engine started, so the engine knows only the one in front. The app goes to another one, as with
    /// Ctrl-Tab. The first `close` closes the tab in front, and nothing else.
    @Test(arguments: [60, 300, 1000, 2500], [1, 15, 40, 100]) func e56AnUnknownTabComesToTheFrontAndCloses(_ pause: Int, _ cost: Int) {
        for beside in [0, 1] {
            var window = w(0, 1)
            window.tabs = 4
            var world = world([takes(cost.ms), usual, usual], [window, w(beside, 1), w(2, 2)])
            world.breath = 0
            on(world) { run in
                run.does("click -4; wait \(1500 + cost * 25)")
                let front = run.mac.changeTab(run.mac.keyWindow!, isNew: false).id
                run.does("wait \(pause); close; wait 3000")
                let what: Comment = "beside app \(beside)"
                #expect(front < 4 && run.gone == [front], what)
                #expect(run.mac.keyWindow.map { $0.id <= 4 } == true, what)
                run.does("close; wait 3000")
                #expect(run.gone.count == 2 && run.gone.allSatisfy { $0 <= 4 }, what)
            }
        }
    }

    /// 56. As the lab does it on a real Mac: the engine has seen all three tabs, the app selects one of them, and the key comes twice. Each press
    /// closes the tab in front, and the second one the next tab, also if the first has not closed yet when it goes down.
    @Test(arguments: [60, 300, 1000, 2500], [1, 40, 100]) func e56AKnownTabIsSelectedAndClosedTwice(_ pause: Int, _ cost: Int) {
        for again in [300, 1000, 3300] {
            for back in [1, 2] {
                var window = w(0, 1)
                window.tabs = 3
                var world = world([takes(cost.ms), usual, usual], [window, w(1, 1), w(2, 2)])
                world.breath = 0
                on(world) { run in
                    run.does("click -3; wait \(1500 + cost * 25)")
                    for _ in 0 ..< 3 + back {
                        run.changesTab(isNew: false)
                        run.does("wait \(1000 + cost * 25)")
                    }
                    run.changesTab(isNew: false)
                    let front = run.mac.keyWindow!.id, what: Comment = "again after \(again), back \(back)"
                    run.does("wait \(pause); close; wait \(again)")
                    guard let next = run.mac.keyWindow?.id else { Issue.record("nothing has the keys: \(what)"); return }
                    run.does("close; wait 5000")
                    #expect(run.gone.contains(front) && run.gone.allSatisfy { run.window($0).app === run.mac.apps[0] }, what)
                    #expect(run.gone.count == 2 && (next == front || run.gone.contains(next)) || run.gone.count == 1 && again < 3300, what)
                }
            }
        }
    }

    /// `close` reaches no window that the person didn't have in front at the press: neither the one that had the focus before, in view on the
    /// other display, nor one on a hidden workspace. `way`: what happens around the press. The app of the closed window can end while the key
    /// still waits for its answer, and macOS then brings the app before it.
    @Test(arguments: [1, 40, 100], ["ends", "ends after two", "ends first", "hangs and ends", "asks and ends", "empty"]) func e58CloseReachesNoOther(_ cost: Int, _ way: String) {
        for pause in stride(from: 0, through: 900, by: 60) {
            for back in [3, 2] {
                var app = takes(cost.ms), front = w(0, 1)
                app.asksBeforeClosing = way == "asks and ends"
                front.tabs = 3
                let run = MacRun(world([app, usual, usual, usual], [front, w(1, 3), w(2, 2), w(3, 4)], displays: two), isTraced: true)
                // The one that had the focus before
                run.does("workspace \(back); wait 1500; workspace \(way == "empty" ? 6 : 1); wait \(1500 + cost * 25)")
                let others = run.mac.windows.values.filter { $0.app !== run.mac.apps[0] }.map(\.id)
                func ends() {
                    run.judge.loses(run.mac.apps[0].windows.map(\.id))
                    run.mac.quits(run.mac.apps[0])
                }
                switch way {
                    case "ends": run.does("close; wait \(pause)"); ends()
                    case "ends first": ends(); run.does("wait \(pause); close")
                    case "hangs and ends": run.does("hangs 0 2000; close; wait \(pause); close; wait \(pause)"); ends()
                    case "empty": run.does("wait \(pause); close; wait 80; close")
                    default: run.does("close; wait 80; close; wait \(pause)"); ends()
                }
                run.does("wait 5000")
                let closed = others.filter { run.window($0).place == .closed }
                #expect(closed.isEmpty, "\(pause) ms, \(back) before: \(closed)")
                _ = run.end()
                if !closed.isEmpty, let folder = ProcessInfo.processInfo.environment["WM_CASE_LOGS"] {
                    try? run.mac.trace.text.write(toFile: "\(folder)/other-\(way)-\(cost)-\(pause)-\(back).txt", atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// A second press while the next tab comes to the front: for a moment the window beside is the first in the window list. `beside`: of the same
    /// app or of another one.
    @Test(arguments: [1, 15, 40], [0, 1]) func e59ASecondCloseLeavesTheWindowBesideTheTabs(_ cost: Int, _ beside: Int) {
        for late in [0, 5, 30, 70] {
            for pause in stride(from: 0, through: 300, by: 15) {
                var window = w(0, 1)
                window.tabs = 3
                var world = world([takes(cost.ms), usual, usual], [window, w(beside, 1), w(2, 2)])
                world.habits.swapsTabsAfter = late.ms
                let run = MacRun(world, isTraced: true)
                run.does("click -3; wait \(1500 + cost * 25); close; wait \(pause); close; wait 4000")
                #expect(!run.gone.isEmpty && run.gone.allSatisfy { $0 <= 3 }, "\(pause) ms later, the list \(late) ms late: \(run.gone)")
                _ = run.end()
            }
        }
    }

    /// The other side, seen on macOS 27: the first window has left the screen, and its app hasn't said so yet. The person sees the next one in
    /// front, and the second press closes it.
    @Test(arguments: [1, 15, 40], [nil, 140, 300]) func e59ASecondCloseReachesTheNextWindow(_ cost: Int, _ fades: Int?) {
        // In the first milliseconds the keys can still go on to another one. Then nothing closes
        for later in stride(from: 20, through: 200, by: 10) {
            var world = world([takes(cost.ms), usual], [w(0, 1), w(0, 1), w(0, 1), w(1, 2)])
            world.habits.fadesFor = fades?.ms
            let run = MacRun(world, isTraced: true)
            run.does("click -1; wait \(1500 + cost * 25); close")
            for _ in 0 ..< 200 where run.window(1).stillSeen ?? run.window(1).isOnScreen { run.does("wait 5") }
            for _ in 0 ..< 200 where run.mac.keyWindow == nil || run.mac.order.first(where: \.isOnScreen) !== run.mac.keyWindow { run.does("wait 5") }
            run.does("wait \(later); close; wait 4000")
            #expect(run.gone.count == 2 && run.gone.contains(1), "\(later) ms later: \(run.gone)")
            _ = run.end()
            if run.gone.count != 2, let folder = ProcessInfo.processInfo.environment["WM_CASE_LOGS"] {
                try? run.mac.trace.text.write(toFile: "\(folder)/next-\(cost)-\(fades ?? 0)-\(later).txt", atomically: true, encoding: .utf8)
            }
        }
    }

    /// A bubble of a browser lies on its window: a download, or a question whether the page may do something. The window server has it in front,
    /// Accessibility knows nothing of it, and the keys are in the window. `close` closes that window.
    @Test(arguments: [1, 15, 40], [100, 700]) func e60ABubbleLiesOnTheWindow(_ cost: Int, _ pause: Int) {
        for beside in [0, 1] {
            on(world([takes(cost.ms), usual], [w(0, 1), w(beside, 1), w(1, 2)])) { run in
                run.does("click -1; wait \(1500 + cost * 25); bubble 5000; wait \(pause); close; wait 3000")
                #expect(Set(run.gone) == [1], "\(beside == 0 ? "the same app" : "another one") beside it: \(run.gone)")
            }
        }
    }

    /// A program draws a frame around each window, right above it. It is no app, and nobody means a frame.
    @Test(arguments: [1, 15, 40]) func e61AFrameIsDrawnAroundTheWindow(_ cost: Int) {
        var world = world([takes(cost.ms), usual], [w(0, 1), w(1, 1), w(1, 2)])
        world.habits.drawsFrames = true
        on(world) { run in
            run.does("click -1; wait \(1500 + cost * 25); close; wait 3000; close; wait 3000")
            #expect(Set(run.gone) == [1, 2], "\(run.gone)")
        }
    }

    /// A note that somebody keeps on top, or a player, is on a level of its own, and so is a file dialog. `close` closes that window if it has the
    /// keys, and otherwise the one that has them.
    @Test(arguments: [1, 15, 40, 150], [3, 8]) func e62AWindowOnAnotherLevel(_ cost: Int, _ level: Int) {
        for (front, beside) in [(1, 0), (1, 1), (2, 1)] {
            on(world([takes(cost.ms), usual], [w(0, 1), w(beside, 1), w(1, 2)])) { run in
                run.window(1).level = level
                run.does("click -\(front); wait \(1500 + cost * 25); close; wait \(3000 + cost * 10)")
                #expect(run.gone.allSatisfy { $0 == front }, "window \(front) had the keys, and \(beside == 0 ? "the same app" : "another one") is beside: \(run.gone)")
                #expect(cost > 40 || run.gone == [UInt32(front)], "window \(front) had the keys, and \(beside == 0 ? "the same app" : "another one") is beside: \(run.gone)")
            }
        }
    }

    /// What is in front has opened just now, or stays on top of the others, so only its app can say whether it has the keys. The app is slow, and before
    /// it answers they are in another of its windows. What it names then is not what they pressed for. Seeds 20193, 120077, 120195, 120245 and 120267.
    @Test(arguments: [1, 15, 40, 70, 120], ["click -2", "cycle"]) func e64TheAnswerComesTooLate(_ cost: Int, _ goes: String) {
        for before in ["top", "changeTab front", "dialog", "open 0"] {
            for pause in [30, 100, 200, 400, 800] {
                on(world([takes(cost.ms), usual], [w(0, 1), w(0, 1), w(1, 1), w(1, 2)])) { run in
                    run.does("click -1; wait \(1500 + cost * 25)")
                    if before == "top" { run.window(1).level = 3 } else { run.does("\(before); wait 300") }
                    let front = run.mac.keyWindow?.id
                    run.does("close; wait \(pause); \(goes); wait \(3000 + cost * 20)")
                    #expect(run.gone.allSatisfy { $0 == front }, "\(before), \(pause) ms: window \(front ?? 0) had the keys, and closed: \(run.gone)")
                }
            }
        }
    }

    /// `close` twice, a click on another app in the Dock, and `close` twice again: each closes the window in front, at the speed of a person. The Dock is on
    /// the first display, the windows are on the second, and one of another app stays on top there. On hosted Macs 252 of 400 presses did nothing.
    @Test(arguments: [1, 15, 40], [1, 2]) func e68CloseAfterAClickInTheDock(_ cost: Int, _ app: Int) {
        for (seed, pause) in [30, 100, 300, 600].enumerated() {
            for gap in [450, 600, 1500] {
                var world = world([takes(cost.ms), takes(cost.ms), usual, usual], [w(0, 1), w(0, 2), w(0, 2), w(0, 2), w(1, 2), w(1, 2), w(1, 2), w(2, 3), w(2, 3), w(2, 3), w(3, 2)], displays: [.wide, .right])
                world.seed = UInt64(seed)
                on(world) { run in
                    run.window(11).level = 3
                    run.does("workspace 3; wait 1000; workspace 2; wait 1000; click -2; wait 1500; close; wait \(gap); close; wait 1500")
                    #expect(run.gone.count == 2, "\(gap) ms between two: \(run.gone)")
                    run.does("dock \(app); wait \(pause + cost * 5); close; wait \(gap); close; wait 2000")
                    #expect(run.gone.count == 4, "\(pause) ms after the click, \(gap) ms between two: \(run.gone)")
                }
            }
        }
    }

    /// The other way round: Cmd-Tab to the app whose window stays on top, and `close`. As long as macOS names the app before, that window looks like one that
    /// another app keeps on top, and the one below it like the window in front. `workspace`: theirs, or one that isn't in view yet. Seeds 120044 and 120229.
    @Test(arguments: [1, 15, 40], [1, 2]) func e71ToAWindowOnTop(_ cost: Int, _ workspace: Int) {
        for (later, level) in [(0, 3), (20, 3), (40, 3), (40, 8)] {
            for pause in [1, 10, 20, 30, 45, 80, 150, 300] {
                var onTop = usual
                onTop.tellsAfter = later.ms ... later.ms
                on(world([takes(cost.ms), onTop, usual], [w(0, 1), w(1, workspace), w(2, 3)])) { run in
                    run.window(2).level = level
                    run.does("click -1; wait \(1500 + cost * 25); tab 1")
                    for _ in 0 ..< 200 where run.mac.keyWindow?.id != 2 { run.does("wait 1") }
                    run.does("wait \(pause); close; wait \(3000 + cost * 20)")
                    #expect(run.gone.allSatisfy { $0 == 2 }, "\(pause) ms after window 2 has come, and closed: \(run.gone)")
                }
            }
        }
    }

    /// Cmd-` to another window of the same app, one that stays on top on a workspace that isn't in view yet. The list has the window before in front, and macOS
    /// names the same app. Only the app can say it. Seeds 120104 and 120131.
    @Test(arguments: [1, 15, 40, 120]) func e72ToAWindowOnTopOfTheSameApp(_ cost: Int) {
        for pause in [1, 10, 30, 60, 120, 300, 800] {
            on(world([takes(cost.ms), usual], [w(0, 1), w(0, 2), w(1, 1), w(1, 2)])) { run in
                run.window(2).level = 3
                run.does("click -1; wait \(1500 + cost * 25); cycle; wait \(pause)")
                let front = run.mac.keyWindow?.id
                run.does("close; wait \(3000 + cost * 20)")
                #expect(run.gone.allSatisfy { $0 == front }, "\(pause) ms: window \(front ?? 0) had the keys, and closed: \(run.gone)")
            }
        }
    }

    /// "Open…" of a slow app, and `close` twice. It may close the dialog or nothing, never the window below as long as the dialog is there. On hosted Macs
    /// 13 of 198 tries closed that one. They had come to it with a command, and that one was still on its way for the engine.
    @Test(arguments: [1, 40, 100, 150], ["dialog", "dialog, no button", "no window", "no window, no button"]) func e69CloseWithAFileDialogInFront(_ cost: Int, _ kind: String) {
        for way in ["click -1", "focus --window-id 1", "focus --window-id 2; wait 60; focus --window-id 1"] {
            closesWithADialog(cost, kind, way, level: 8, fades: nil)
        }
    }

    /// The same with a dialog that isn't above the others, and with one that still shows for a moment after it has closed.
    @Test(arguments: [1, 40, 100], ["dialog", "dialog, no button", "no window", "no window, no button"]) func e70CloseWithAnotherDialogInFront(_ cost: Int, _ kind: String) {
        for (level, fades) in [(0, nil), (0, 230), (8, 230)] { closesWithADialog(cost, kind, "focus --window-id 1", level: level, fades: fades) }
    }

    private func closesWithADialog(_ cost: Int, _ kind: String, _ way: String, level: Int, fades: Int?, test: String = #function) {
        for before in [60, 1000] {
            for wait in [100, 300, 1000, 2000] {
                for pause in [100, 350, 600, 3000] {
                    var world = world([takes(cost.ms), usual], [w(0, 1), w(0, 1), w(0, 1), w(1, 2)])
                    world.habits.fadesFor = fades?.ms
                    // What is no window for Accessibility is on no workspace, and as long as it stays in front nothing else gets the keys
                    on(world, allows: [.lost, .keysWrong, .keysLate, .waiting], test: test) { run in
                        run.does("click -3; wait \(1500 + cost * 25); \(way)")
                        for _ in 0 ..< 1000 where run.mac.keyWindow?.id != 1 { run.does("wait 1") }
                        run.does("wait \(before); dialog")
                        guard let dialog = run.mac.windows.values.first(where: { $0.isDialog }) else { return #expect(Bool(false), "no dialog") }
                        (dialog.level, dialog.hasNoCloseButton, dialog.isNoWindow) = (level, kind.hasSuffix("no button"), kind.hasPrefix("no window"))
                        run.does("wait \(wait)")
                        let isThereFirst = dialog.isOnScreen
                        run.does("close; wait \(pause)")
                        // While it fades the window below can come before it. Then that one is in front
                        let isThere = dialog.isOnScreen || run.mac.stacked.first { $0.stillSeen ?? $0.isOnScreen } === dialog
                        run.does("close; wait \(3000 + cost * 20)")
                        let others = run.gone.filter { $0 != dialog.id }
                        #expect(others.count <= (isThere ? 0 : 1) + (isThereFirst ? 0 : 1), "WRONG \(way), \(before) ms; level \(level), \(wait) ms after it came, \(pause) ms between two, it was \(isThere ? "there" : "gone"): \(run.gone)")
                    }
                }
            }
        }
    }

    /// Cmd-Tab away from a window that stays on top of the others, and `close`. macOS says a little later which app is in front, but the window of that one
    /// is there. Seed 120044.
    @Test(arguments: [1, 15, 40], [3, 8]) func e65AwayFromAWindowOnTop(_ cost: Int, _ level: Int) {
        for later in [0, 20, 40] {
            for pause in [1, 10, 20, 30, 45, 80, 150, 300] {
                var other = usual
                other.tellsAfter = later.ms ... later.ms
                on(world([takes(cost.ms), other, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
                    run.window(1).level = level
                    run.does("click -1; wait \(1500 + cost * 25); tab 1")
                    for _ in 0 ..< 200 where run.mac.keyWindow?.id != 2 { run.does("wait 1") }
                    run.does("wait \(pause); close; wait \(3000 + cost * 20)")
                    #expect(run.gone.allSatisfy { $0 == 2 }, "\(pause) ms after window 2 has come, and closed: \(run.gone)")
                }
            }
        }
    }

    /// `workspace 2`, and the app there is slow to come. Meanwhile something else has come to the front, a new window or the next one of the app before.
    /// `close` is for what they see. Seeds 20254 and 120014.
    @Test(arguments: [1, 15, 40, 70, 120], ["cycle", "open 1"]) func e66SomethingElseHasComeFirst(_ cost: Int, _ comes: String) {
        for before in [5, 60] {
            for pause in [30, 60, 100, 200, 400] {
                on(world([takes(cost.ms), usual], [w(1, 1), w(1, 1), w(0, 2)])) { run in
                    run.does("click -1; wait 1500; workspace 2; wait \(before); \(comes); wait \(pause)")
                    let front = run.mac.keyWindow?.id
                    run.does("close; wait \(3000 + cost * 20)")
                    #expect(run.gone.allSatisfy { $0 == front }, "\(before) and \(pause) ms: window \(front ?? 0) had the keys, and closed: \(run.gone)")
                }
            }
        }
    }

    /// The app in front has another window, on a workspace that isn't in view, and that one stays on top of the others: a note, a player. In the list of
    /// the windows it comes first, in its corner. `close` works as ever, for the window in front. Seeds 120002, 120071, 120075 and 120113.
    @Test(arguments: [1, 15, 40, 120], [3, 8]) func e67AWindowOnTopThatIsHidden(_ cost: Int, _ level: Int) {
        for beside in [0, 1] {
            on(world([takes(cost.ms), usual], [w(0, 1), w(beside, 1), w(0, 2), w(1, 2)])) { run in
                run.window(3).level = level
                run.does("click -1; wait \(1500 + cost * 25); close; wait \(3000 + cost * 20)")
                #expect(run.gone == [1], "closed: \(run.gone)")
                run.does("workspace 2; wait 1500; click -3; wait \(1500 + cost * 25); close; wait \(3000 + cost * 20)")
                #expect(run.gone == [1, 3], "the one on top, once it is in view: \(run.gone)")
            }
        }
    }

    /// Cmd-Tab to an app that runs and has no window: the Finder often, or one whose last window has closed. Nothing moves and nobody has the keys. The
    /// next key works, `close` closes nothing that they aren't in, and a window that this app opens then comes here.
    @Test(arguments: [1, 40, 120]) func d33AnAppWithoutAWindow(_ cost: Int) {
        let stays = takes(cost.ms)
        for key in ["workspace 2", "workspace 1", "focus left", "focus right", "open 2", "close", "click -1", "tab 0", "dock 0"] {
            for pause in [30, 300, 1500] {
                on(world([takes(cost.ms), usual, stays], [w(0, 1), w(1, 1), w(0, 2), w(2, 3)])) { run in
                    run.does("workspace 3; wait 1500; shut -4; wait \(1500 + cost * 10); workspace 1; wait \(1500 + cost * 10); tabEmpty 2; wait \(pause)")
                    #expect(run.mac.keyWindow == nil)
                    run.does("\(key); wait \(3000 + cost * 10)")
                    #expect(run.gone == [4], "\(key), \(pause) ms later: \(run.gone)")
                    switch key {
                        case "workspace 2": run.expect(2, 3)
                        case "workspace 1": run.expect(1, nil, isAnyWindow: true)
                        case "open 2": run.expect(1, 5)
                        case "click -1", "tab 0", "dock 0": run.expect(1, 1)
                        default: #expect(run.focused == "1")
                    }
                    run.does("workspace 2; wait 1500; workspace 1; wait 1500")
                }
            }
        }
    }

    /// `close-all-windows-but-current`, right after the person has gone to another window of this workspace. That one stays, or nothing closes. Never
    /// the one that they are in.
    @Test(arguments: [1, 15, 40, 120], ["dock 1", "tab 1", "click -2"]) func e63CloseAllButTheOneInFront(_ cost: Int, _ goes: String) {
        for pause in [5, 20, 40, 80, 150, 300, 1500] {
            on(world([takes(cost.ms), takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 1), w(2, 2)])) { run in
                run.does("click -1; wait \(1500 + cost * 25); \(goes); wait \(pause)")
                let front = run.mac.keyWindow?.id
                run.does("close-all-windows-but-current; wait \(3000 + cost * 20)")
                #expect(front.map { !run.gone.contains($0) } ?? true, "\(goes), \(pause) ms later: window \(front ?? 0) had the keys, and closed: \(run.gone)")
                #expect(!run.gone.contains(4), "\(goes), \(pause) ms later: \(run.gone)")
                #expect(pause < 1000 || run.gone == [1, 3], "\(goes), \(pause) ms later: \(run.gone)")
            }
        }
    }

    /// tabs-3. The app is slow and asks "Save?", and the person presses the key again while its window is still in front. Nothing else closes.
    @Test(arguments: [1, 15, 40, 60, 100], [true, false]) func e56ASecondCloseWhileTheAppAsks(_ cost: Int, _ isSameApp: Bool) {
        for pause in stride(from: 100, through: 2500, by: 150) {
            var app = takes(cost.ms)
            app.asksBeforeClosing = true
            let run = MacRun(world([app, usual], [w(0, 1), w(isSameApp ? 0 : 1, 1), w(1, 2)]), isTraced: Self.logs != nil)
            run.does("click -1; wait \(1500 + cost * 25)")
            run.mac.apps[1].traits.asksBeforeClosing = false
            run.does("close; wait \(pause); close; wait 3000")
            #expect(run.gone.isEmpty && run.mac.keyWindow?.id == 1, "pause \(pause): keys \(run.mac.keyWindow?.id ?? 0)")
            _ = run.end()
            if let folder = Self.logs {
                try? run.mac.trace.text.write(toFile: "\(folder)/asks-\(cost)-\(isSameApp)-\(pause).txt", atomically: true, encoding: .utf8)
            }
        }
    }

    /// tabs-4. "Save?" is a window of its own, in an app that also keeps a hidden one. It gets the focus.
    @Test(arguments: [1, 15, 40, 80], [true, false]) func e56TheQuestionIsAWindow(_ cost: Int, _ hasHidden: Bool) {
        for pause in [0, 10, 20, 35, 50, 75, 100, 150, 200, 300, 450, 600, 900, 1300] {
            var app = takes(cost.ms)
            (app.asksBeforeClosing, app.hasHiddenWindow) = (true, hasHidden)
            let run = MacRun(world([app, usual], [w(0, 1), w(1, 1), w(1, 2)]), isTraced: Self.logs != nil)
            run.does("click -1; wait \(1500 + cost * 25); close; wait \(pause); open 0; wait \(2000 + cost * 25)")
            #expect(globalFocus.windowOrNil?.windowId == 4 && run.mac.keyWindow?.id == 4, "pause \(pause): keys \(run.mac.keyWindow?.id ?? 0)")
            _ = run.end()
            if let folder = Self.logs {
                try? run.mac.trace.text.write(toFile: "\(folder)/question-\(cost)-\(hasHidden)-\(pause).txt", atomically: true, encoding: .utf8)
            }
        }
    }

    /// tabs-5. The person says "Cancel", and later they close the same window with Cmd-W. Nobody goes to the workspace of the app that macOS brings.
    @Test(arguments: [30, 80, 150], [1, 40]) func e56CmdWAfterACloseThatWasRefused(_ held: Int, _ cost: Int) {
        var app = takes(cost.ms, ends: true)
        (app.asksBeforeClosing, app.hasHiddenWindow) = (true, true)
        var world = world([app, usual], [w(0, 1), w(1, 2)])
        world.habits.holdsCommandFor = held.ms
        on(world) { run in
            run.does("workspace 2; wait 1500; workspace 1; wait 1500; close; wait \(3000 + cost * 25)")
            run.mac.apps[0].traits.asksBeforeClosing = false
            run.does("shut front; wait 3000")
            #expect(run.gone == [1] && run.focused == "1")
        }
    }

    /// tabs-7. `close` is one of several commands on a key.
    @Test(arguments: [1, 40, 100], [60, 1000]) func e56AKeyWithCloseAndFocusAfterATabChange(_ cost: Int, _ pause: Int) {
        var window = w(0, 1)
        window.tabs = 4
        let run = MacRun(world([takes(cost.ms), usual], [window, w(1, 1), w(1, 2)]), isTraced: Self.logs != nil)
        run.does("click -4; wait \(1500 + cost * 25)")
        let front = run.mac.changeTab(run.mac.keyWindow!, isNew: false).id
        run.does("wait \(pause)")
        run.mac.main.post("key") { run.engine.pressed("close && focus right") }
        run.does("wait 3000")
        #expect(run.gone == [front])
        _ = run.end()
        if let folder = Self.logs {
            try? run.mac.trace.text.write(toFile: "\(folder)/key-\(cost)-\(pause).txt", atomically: true, encoding: .utf8)
        }
    }

    /// J's seeds 30093 and 30140. A shell ends or a page opens a tab by itself, while its window goes to its corner or comes back from there.
    /// The new tab belongs to the tile of the old one. The app puts its windows elsewhere than asked, and in its own size.
    @Test(arguments: [true, false], [1, 40, 100]) func e57TheTabChangesWhileItsWindowGoes(_ isLeaving: Bool, _ cost: Int) {
        for pause in [0, 1, 5, 20, 60, 120, 300, 700] {
            for isShifted in [false, true] {
                var app = takes(cost.ms)
                if isShifted { (app.shift, app.refusesSizes) = (CGPoint(x: 0, y: 6), true) }
                // The third one waits in the corner, where all windows of an app that refuses sizes look the same
                let run = MacRun(world([app, usual], [w(0, 1), w(1, 4), w(0, 3)]), isTraced: Self.logs != nil)
                run.does("wait \(1500 + cost * 40)")
                if !isLeaving { run.does("workspace 4; wait \(1500 + cost * 40)") }
                run.does(isLeaving ? "workspace 4; wait \(pause)" : "wait 1")
                if !isLeaving { run.mac.main.post("key") { run.engine.pressed("workspace 1") }; run.does("wait \(pause)") }
                let new = run.mac.changeTab(run.window(1), isNew: true).id
                run.does("wait \(3000 + cost * 60)")
                let end = isLeaving ? "4" : "1"
                #expect(run.home(of: new) == "1" && run.focused == end && run.shown == [end] && run.mac.keyWindow?.id == (isLeaving ? 2 : new),
                        "pause \(pause), shifted \(isShifted): on \(run.home(of: new) ?? "none"), shown \(run.shown), keys \(run.mac.keyWindow?.id ?? 0)")
                _ = run.end()
                if let folder = Self.logs {
                    try? run.mac.trace.text.write(toFile: "\(folder)/goes-\(isLeaving)-\(cost)-\(pause)-\(isShifted).txt", atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// J's seeds 30165, 30186 and 30276. The same while the displays are arranged anew or change their size: macOS moves the windows, and the
    /// new tab never stood where anybody saw the old one.
    @Test(arguments: ["moves", "shrinks", "goes"], [1, 40, 100]) func e57TheTabChangesWhileTheDisplaysChange(_ how: String, _ cost: Int) {
        for pause in [-300, -40, -1, 0, 1, 40, 300] {
            for isBeside in [false, true] {
                let run = MacRun(world([takes(cost.ms), usual], [w(0, 3), w(1, 3), w(1, 1)] + (isBeside ? [w(0, 3), w(0, 4)] : []), displays: two), isTraced: Self.logs != nil)
                run.does("wait \(1500 + cost * 40)")
                func change() {
                    run.judge.displaysChange()
                    let first = FakeMac.Display.wide, second = FakeMac.Display.right
                    run.mac.setDisplays(how == "goes" ? [first] : [first, how == "moves" ? second.moved(by: -first.frame.width - second.frame.width)
                            : .init(2, CGRect(x: second.frame.minX, y: second.frame.minY, width: 1280, height: 800))])
                }
                var new: UInt32 = 0
                func tab() { new = run.mac.changeTab(run.window(1), isNew: true).id }
                if pause < 0 { change() } else { tab() }
                if pause != 0 { run.does("wait \(abs(pause))") }
                if pause < 0 { tab() } else { change() }
                run.does("wait \(4000 + cost * 80)")
                #expect(run.home(of: new) == "3" && run.engine.window(1)?.lifeStatus == .invisible, "pause \(pause), beside \(isBeside): on \(run.home(of: new) ?? "none")")
                _ = run.end()
                if let folder = Self.logs {
                    try? run.mac.trace.text.write(toFile: "\(folder)/displays-\(how)-\(cost)-\(pause)-\(isBeside).txt", atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// 56, seed 22. A key right after a tab change, and the app needs long to say which tab it has now. What the person means is the window,
    /// whichever of its tabs the engine knows by then.
    @Test(arguments: [1, 40, 70, 100], [true, false]) func e56AKeyAfterATabChangeWorksOnTheWindow(_ cost: Int, _ isNew: Bool) {
        for pause in [0, 50, 150, 300, 600, 1000] {
            for step in ["move-node-to-workspace 2", "layout floating", "close"] {
                var window = w(0, 1)
                if !isNew { window.tabs = 2 }
                on(world([takes(cost.ms), usual, usual], [window, w(1, 1), w(2, 2)])) { run in
                    run.does("click -\(isNew ? 1 : 2); wait \(1500 + cost * 25)")
                    run.changesTab(isNew: isNew)
                    let front = run.mac.keyWindow!.id, what: Comment = "\(step), cost \(cost), pause \(pause)"
                    run.does("wait \(pause); \(step); wait \(4000 + cost * 40)")
                    switch step {
                        case "close": #expect(run.gone.isEmpty && pause < 100 || run.gone == [front], what)
                        case "layout floating": #expect(run.engine.window(front)?.isFloating == true, what)
                        default: #expect(run.home(of: front) == "2", what)
                    }
                }
            }
        }
    }

    /// 56. The engine hears at once that another tab has come to the front, also of one that it has never seen.
    @Test(arguments: [1, 40]) func e56AnUnknownTabHasTheFocusAtOnce(_ cost: Int) {
        var window = w(0, 1)
        window.tabs = 4
        on(world([takes(cost.ms), usual], [window, w(1, 1)])) { run in
            run.does("click -4; wait \(1500 + cost * 25)")
            let old = run.mac.keyWindow!, front = run.mac.changeTab(old, isNew: false).id
            run.judge.changesTab(old.id, front)
            run.does("wait \(200 + cost * 10)")
            #expect(globalFocus.windowOrNil?.windowId.rawId == UInt64(front))
        }
    }

    /// 47, seeds 10657, 10937 and 10680. The front tab is in the Dock or in native fullscreen, and the tab behind it is no window
    /// to go to. When nothing else is left on the workspace, the empty desktop keeps the keys. Else a hidden window gets them.
    @Test(arguments: ["minimise front", "native; wait 1500; workspace 1"], ["shut front", "hide front", "quits front"]) func j47TheTabBehindIsNoWindow(_ away: String, _ step: String) {
        for cost in [1, 40] {
            // App 0 has another window on workspace 2
            on(world([takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 1), w(0, 2), w(2, 3), w(3, 4)])) { run in
                run.does("click -1; wait 1500; changeTab front; wait \(1500 + cost * 25); \(away); wait 1500; click -2; wait 500; \(step); wait 3000")
                #expect(run.hasNobodyTheKeys && run.focused == "1")
                run.does("workspace 2; wait 1500; workspace 1; wait 1500")
                #expect(run.hasNobodyTheKeys && run.focused == "1")
            }
        }
    }

    /// 47, seed 10195. Its app was hidden and is back. The tab behind takes no space.
    @Test(arguments: [1, 40], [true, false]) func j47TabsComeBackFromHiding(_ cost: Int, _ isAlone: Bool) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(isAlone ? 1 : 0, isAlone ? 2 : 1), w(2, 3)])) { run in
            run.does("click -1; wait 1500; changeTab front; wait \(1500 + cost * 25); hide front; wait 1500; unhide 0; wait 3000")
            #expect(run.window(4).shown.width > (isAlone ? 1900 : 900))
        }
    }

    /// 49, seed 10195. An app with tabs is hidden, some time after its tab has changed, and comes back. The tab behind is still behind, and takes
    /// no space. The engine can look at the windows at any moment: after macOS has said that the app is hidden and before they are put away, and
    /// before the engine has them back. A slow app may not have said by then that it has another tab.
    @Test(arguments: [1, 40], [100, 500]) func j49ATabStaysBehindWhileItsAppIsHidden(_ cost: Int, _ pause: Int) {
        for told in [0, 4, 20, 100] {
            var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 3)])
            (world.habits.tellsHiddenAfter, world.habits.hidesWindowsAfter) = (told.ms, 15.ms)
            (world.habits.readsList, world.habits.thinks) = (1.ms ... 3.ms, 300 ... 2.ms)
            on(world) { run in
                run.does("click -1; wait 1500; changeTab front; wait \(pause); hide front; wait 1500; unhide 0; wait 3000")
                #expect(run.window(4).shown.width > 900, "\(cost) ms per call, told after \(told) ms")
            }
        }
    }

    /// 50, seed 20839. A slow app asks "Save?" before it closes its window. It keeps the keys, because the person has to answer.
    /// `count`: its windows. The more there are, the longer it takes to say that this one is still there.
    @Test(arguments: [1, 40, 70, 100], [1, 2, 3]) func j50ASlowAppAsksBeforeItCloses(_ cost: Int, _ count: Int) {
        var app = takes(cost.ms)
        app.asksBeforeClosing = true
        let world = world([app, usual, usual], [w(0, 1), w(1, 1), w(2, 2)] + (1 ..< count).map { _ in w(0, 3) })
        on(world) { run in
            run.does("click -1; wait \(1500 + cost * 25); close; wait 4000")
            run.expect(1, 1)
        }
    }

    /// 48, seed 20573. The last window of an app closes, the app stays in front, and it opens another one, as with a welcome window. The app
    /// says that it has the keyboard, and the window list has it a little later: between two looks, for example. It gets its place all the same.
    @Test(arguments: [1, 40]) func j48AWindowIsListedBetweenTwoLooks(_ cost: Int) {
        for late in stride(from: 250, to: 30.ms, by: 250) {
            var app = takes(cost.ms)
            app.opensAfter = 20.ms ... 20.ms
            var world = world([app, usual], [w(0, 1), w(1, 2)])
            (world.habits.readsList, world.habits.listsNewAfter) = (1.ms ... 1.ms, late)
            on(world) { run in
                run.does("click -1; wait 1500; close; wait 700; open 0; wait \(300 + cost * 25)")
                #expect(run.home(of: 3) == "1", "In the list after \(late) µs")
                run.does("wait 3000")
                #expect(run.home(of: 3) == "1", "In the list after \(late) µs")
            }
        }
    }

    // MARK: Found by the random runs

    struct Found: Sendable, CustomTestStringConvertible {
        let seed: UInt64, steps: String, known: Comment?
        init(_ seed: UInt64, _ steps: String, known: Comment? = nil) { (self.seed, self.steps, self.known) = (seed, steps, known) }
        var testDescription: String { "\(seed): \(steps)" }
    }

    /// Matters of a few milliseconds that nobody builds by hand: the random Mac of this seed, and the shortest sequence that was red
    /// on it. The judge says all there is to say.
    @Test(arguments: [
        // An app that keeps a part of its windows in view, and in this corner that is on two displays. They wait in another one
        Found(30448, "wait 20000"),
        Found(382, "move-node-to-workspace 1; move-node-to-workspace 2; workspace 4; workspace 2; tab 3; hide 1; wait 1500; workspace 3; wait 40; workspace 2; wait 40; workspace 2; wait 40; workspace 4; drag 7 60 0; wait 60; dock 2"),
        Found(219, "move-node-to-workspace 1; wait 250; workspace 4; workspace 1; wait 600; focus right; focus right; focus left; wait 120; wait 40; mission 200; move-node-to-workspace --focus-follows-window 2"),
        Found(361, "changeTab 9; changeTab 0; move-node-to-workspace 4; workspace 2; workspace 4; minimise 8; workspace 3; workspace 4; restore 4; wait 1500; workspace 1; wait 60; workspace 4; changeTab 11"),
    ]) func foundByChance(_ found: Found) {
        var sequence = MacSequence(seed: found.seed)
        sequence.steps = found.steps.split(separator: ";").map { MacStep($0.trimmingCharacters(in: .whitespaces)) }
        withKnownIssue(found.known, isIntermittent: true) { #expect(sequence.run().faults.isEmpty) } when: { found.known != nil }
    }

    /// 53, seeds 20519 and 20744. A shortcut to a window, and ⌘T twice. The second tab covers the first one before the engine knows it, or just after,
    /// so no pass has seen the first one on screen. It has no tile of its own. Then the second one is closed, and the person goes away and back
    /// with Cmd-Tab. The first tab is there again, but it hasn't come out of the Dock: it stays on its workspace.
    @Test(arguments: [(1, 1, 300, 20 ... 60), (15, 1, 100, 220 ... 270), (15, 100, 300, 260 ... 330), (40, 1, 300, 710 ... 760), (40, 100, 300, 940 ... 1000)])
    func j53TwoNewTabsAreOneWindow(_ cost: Int, _ beside: Int, _ before: Int, _ justKnown: ClosedRange<Int>) {
        for pause in [0, 60, 120, 180] + stride(from: justKnown.lowerBound, through: justKnown.upperBound, by: 10) {
            on(world([takes(cost.ms), takes(beside.ms), usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
                run.does("click -1; wait 1500; focus right; wait 500; focus left; wait \(before)")
                run.changesTab(isNew: true)
                run.does("wait \(pause)")
                run.changesTab(isNew: true)
                run.does("wait 3000; shut front; wait 400; workspace 2; wait 1000; tab 0; wait 3000")
                #expect(run.home(of: 4) == "1", "cost \(cost), beside \(beside), pause \(pause)")
            }
        }
    }

    /// 53. ⌘T, and at once back to the tab before it. The new one is behind, and there is no empty tile.
    @Test(arguments: [1, 15, 40, 100]) func j53ANewTabThatIsLeftAtOnceIsNoWindow(_ cost: Int) {
        for pause in [0, 20, 40, 60, 100, 150, 200, 250, 300, 400, 600, 800, 1000] {
            // The tab behind goes into its corner before the window in front does, and with 100 ms per call that shows
            on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)]), allows: cost == 100 ? [.oldStays] : []) { run in
                run.does("click -1; wait 1500")
                run.changesTab(isNew: true)
                run.does("wait \(pause)")
                run.changesTab(isNew: false)
                run.does("wait 3000; workspace 2; wait 1000; tab 0; wait 3000")
                #expect(run.window(4).place == .behindTab && run.home(of: 4) ?? "1" == "1", "cost \(cost), pause \(pause)")
            }
        }
    }

    /// 53. A window closes, and within a second the one that is in its place gets a new tab: another window of its app with "Maximize all", or one that
    /// has just opened. That isn't the next tab of the closed one.
    @Test(arguments: [1, 15, 40], [true, false]) func j53ANewTabWhereAWindowHasJustClosed(_ cost: Int, _ hasTwo: Bool) {
        for pause in stride(from: 100, through: 1000, by: 100) {
            var world = world([takes(cost.ms), usual], hasTwo ? [w(0, 1), w(0, 1), w(1, 2)] : [w(0, 1), w(1, 2)])
            if hasTwo { world.layouts = [1: .shaped(.maximize)] }
            on(world) { run in
                run.does("click -1; wait 1500; shut front; wait 50\(hasTwo ? "" : "; open 0"); wait \(pause)")
                run.changesTab(isNew: true)
                run.does("wait 3000")
            }
        }
    }

    // MARK: Found by the random desks

    /// Three displays in a row end at the same height, and windows of the one in the middle wait. macOS stops some a little above their corner, and
    /// some apps keep a piece in sight. Nothing of them shows on the displays beside it. Seeds 60020, 60106, 60132, 60183 and 60199 (33).
    @Test(arguments: [true, false], [0, 28, 51]) func o14NothingOfTheDisplayInTheMiddleShowsBesideIt(_ isSeparate: Bool, _ lift: Int) {
        var app = usual
        (app.lift, app.sliver) = (CGFloat(lift), lift == 0 ? CGSize(width: 18, height: 76) : nil)
        let middle = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let displays = [0, 1, -1].enumerated().map { FakeMac.Display(UInt32($0 + 1), middle.offsetBy(dx: CGFloat($1) * 1512, dy: 0)) }
        var world = world([app, app, app, app], [w(0, 1), w(1, 2), w(2, 3), w(3, 4)], displays: displays)
        world.places = [0, 1, 2, 0]
        world.habits.hasSeparateSpaces = isSeparate
        on(world) { run in run.does("workspace 4; wait 2000; workspace 1; wait 2000") }
    }

    /// An update while somebody watches a film in native fullscreen. No app says anything about the windows behind that until they are back.
    /// Then each is on its workspace. Seed 60060.
    @Test(arguments: ["restart 300", "crash 300"], ["leave", "workspace 1", "workspace 2"]) func r8TheProgramStartsBehindNativeFullscreen(_ start: String, _ back: String) {
        var world = world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 1), w(1, 2)])
        world.habits.slidesSpacesFor = 450.ms
        on(world) { run in
            run.does("wait 1500; native; wait 1500; \(start); wait 2000; \(back); wait 3000; workspace 2; wait 1500; workspace 1; wait 1500; leave; wait 2000")
            for (window, home) in [1: "1", 2: "1", 3: "1", 4: "2"] as [UInt32: String] { #expect(run.home(of: window) == home, "window \(window)") }
        }
    }

    /// A new tab, and at once the window goes to the Dock. The tab isn't known yet by then. No tile stays empty, and the keys go to a window here.
    /// Seed 110630.
    @Test(arguments: [40, 100, 200, 400], [1, 15, 40]) func j60ANewTabGoesToTheDockAtOnce(_ pause: Int, _ cost: Int) {
        for others in [true, false] {
            on(world([takes(cost.ms), usual, usual], [w(0, 1)] + (others ? [w(1, 1)] : []) + [w(2, 2)])) { run in
                run.does("click -1; wait 1500; changeTab front; wait \(pause); minimise front; wait 3500")
                run.expect(1, others ? 2 : nil)
            }
        }
    }

    /// An update. The window in front belongs to an app that always opens on another workspace, but they have put it here. The rule is for new windows:
    /// each display shows what it showed, and the same window has the keys. Seeds 110193, 110271 and 110279.
    @Test(arguments: ["restart 1500", "crash 1500"], [1, 40]) func r10ARuleForTheAppInFront(_ start: String, _ cost: Int) {
        for displays in [[.wide], two] {
            for target in ["2", "3", "6"] { // On the other display, hidden or empty
                var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(1, 2), w(2, 3), w(0, 3)], displays: displays)
                world.habits.sends["app0"] = target
                on(world) { run in
                    run.does("click -1; wait \(1500 + cost * 20)")
                    let before = (1 ... 5).map { run.home(of: UInt32($0)) }, shown = Workspace.all.filter(\.isVisible).map(\.name).sorted()
                    run.does("\(start); wait \(3000 + cost * 40)")
                    run.expect(1, 1)
                    #expect((1 ... 5).map { run.home(of: UInt32($0)) } == before, "The rule sends to \(target)")
                    #expect(Workspace.all.filter(\.isVisible).map(\.name).sorted() == shown, "The rule sends to \(target)")
                }
            }
        }
    }

    /// What has the keys goes to a display that shows a window in native fullscreen. They want to see it there, so the desktop has to come to the
    /// front. The window had the keys before, and that isn't enough. Seeds 60043 and 60080.
    @Test(arguments: ["move-workspace-to-monitor --wrap-around next", "move-node-to-monitor --focus-follows-window --wrap-around next", "move --boundaries all-monitors-outer-frame right"], [0, 450])
    func f56ToADisplayInNativeFullscreen(_ command: String, _ slide: Int) {
        var world = world([usual, usual, usual], [w(0, 3), w(1, 1), w(2, 3)], displays: two)
        (world.habits.hasSeparateSpaces, world.habits.slidesSpacesFor) = (true, slide.ms)
        on(world) { run in
            run.does("workspace 3; wait 1500; native; wait 1500; workspace 1; wait 1500; \(command); wait 3000")
            #expect(run.mac.spaces.isEmpty && run.mac.keyWindow?.id == 2)
        }
    }

    /// A swipe, and at once Cmd-Tab. The row chooses its column a moment later, and the app takes a moment to come. But Cmd-Tab is what they did
    /// last. Seed 60229.
    @Test(arguments: [0, 20, 40, 80, 120, 200, 300], [5, 60, 100]) func s9AnotherAppRightAfterASwipe(_ pause: Int, _ comes: Int) {
        // The row has asked for its window, and that app comes only after the chosen one
        var late = usual, slow = takes(15.ms)
        late.comesAfter = comes.ms ... comes.ms
        slow.comesAfter = 70.ms ... 70.ms
        var world = world([slow, slow, slow, slow, slow, late], [w(0, 1), w(1, 1), w(2, 1), w(3, 1), w(4, 1), w(5, 2)])
        world.layouts = [1: .scrolling]
        on(world) { run in
            run.does("wait 1500; pan -700 110 0; wait \(pause); tab 5; wait 3000")
            run.expect(2, 6)
        }
    }

    /// Cmd-T, and at once the fingers take the row. The new tab stands where the old one stood, wherever that is by now. It is no column of its own,
    /// and none stays empty. Seed 60086.
    @Test(arguments: [1, 15, 40], [1, 3]) func s10ANewTabWhileTheFingersHaveTheRow(_ cost: Int, _ count: Int) {
        for pause in [0, 40, 150, 400] {
            for way in [2339, -900] {
                var world = world([takes(cost.ms), usual, usual, usual], Array([w(0, 1), w(1, 1), w(2, 1)].prefix(count)) + [w(3, 2)])
                world.layouts = [1: .scrolling]
                on(world) { run in
                    run.does("wait 1500")
                    run.changesTab(isNew: true)
                    run.does("wait \(pause); pan \(way) 530 150; wait 3000")
                    let columns = scrollingStrip(of: "1")?.columns.count
                    #expect(columns == count, "\(columns ?? 0) columns, cost \(cost), pause \(pause), \(way) points")
                }
            }
        }
    }

    /// An app that needs more width than its column has. Another of its tabs shows, and the next column still stands beside it. Seed 60127.
    @Test(arguments: [1, 40], [true, false]) func s11AnotherTabInAColumnThatIsWiderThanAsked(_ cost: Int, _ isNew: Bool) {
        var wide = takes(cost.ms)
        wide.smallest = CGSize(width: 1100, height: 300)
        var world = world([wide, usual, usual], [w(0, 1), w(1, 1), w(2, 1), w(1, 2)])
        world.windows[0].tabs = 2
        world.layouts = [1: .scrolling]
        on(world) { run in
            run.does("wait 1500")
            run.changesTab(isNew: isNew)
            run.does("wait 3000; focus right; wait 1500; focus left; wait 1500")
        }
    }

    /// `close` closes a tab. Its app is slow, and by the time it says anything the person is on the other display. The next tab is where the closed one
    /// was. Seed 60158.
    @Test(arguments: [15, 40, 70, 100], [60, 300, 600]) func j54TheNextTabStaysWhereTheClosedOneWas(_ cost: Int, _ pause: Int) {
        // The app has a window on both displays, and there the next one takes the keys back to it
        var world = world([takes(cost.ms), usual, usual, usual], [w(0, 1), w(1, 1), w(0, 3), w(2, 3), w(3, 3)], displays: two)
        world.windows[0].tabs = 2
        on(world) { run in
            run.does("wait 1500; workspace 3; wait 1500; workspace 1; wait 5; close; wait \(pause); click -5; wait 600; layout floating tiling; wait 1500; close; wait 5000")
            for window in run.mac.windows.values where window.app === run.mac.apps[0] && window.place == .desktop {
                #expect(run.home(of: window.id) == (window.id == 4 ? "3" : "1"), "window \(window.id)")
            }
        }
    }

    /// Cmd-T in a slow app, and then to another workspace. `close` there asks an app that asks the person first. Meanwhile the slow app has
    /// told of its tab, and that is no reason to go back there. Seed 60074.
    @Test(arguments: [40, 70, 100], [1500, 2000, 2500, 3000]) func j55ATabIsKnownLateWhileSomethingCloses(_ cost: Int, _ pause: Int) {
        var world = world([asks, takes(cost.ms), usual], [w(0, 1), w(1, 3), w(1, 3), w(2, 1)])
        world.windows[1].tabs = 2
        on(world) { run in
            run.does("workspace 3; wait 2000")
            run.changesTab(isNew: true)
            run.does("wait 700; workspace 1; wait \(pause); click -1; wait 5; close; wait 4000")
            run.expect(1, 1)
        }
    }

    /// A window that isn't its app's main one shows another of its tabs, as when a script picks it. Its app says nothing about that. The next thing
    /// that happens on this Mac tells the engine, also if it has to do with another app. Seed 60156.
    @Test(arguments: ["tab 2", "click -4", "focus right", "workspace 2; wait 1000; workspace 1"]) func j56ATabThatChangesUnheard(_ next: String) {
        var world = world([usual, usual, usual], [w(0, 1), w(0, 1), w(1, 1), w(2, 1), w(1, 2)])
        world.windows[0].tabs = 2
        on(world) { run in
            run.does("click -3; wait 1500")
            // The second one is in front at the start
            run.judge.changesTab(2, run.mac.changeTab(run.window(2), isNew: false).id, byItself: true, isHeard: false)
            run.does("wait 1500; \(next); wait 3000")
            #expect(run.window(1).place == .desktop && run.home(of: 1) == "1")
        }
    }

    /// Somebody moves a tile a little, and clicks a window on the other display as soon as it is let go. By the time its app has answered, the button is down
    /// again, elsewhere. The tile stays on its display. Seed 60289.
    @Test(arguments: [1, 15, 40, 70, 120, 250], [0, 30, 100, 200, 350]) func p2ATileIsLetGoAndTheNextClickIsOnTheOtherDisplay(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 3)], displays: two)) { run in
            run.does("click -1; wait 1500; drag -1 7 2; wait \(pause); click -3; wait 3000")
            #expect(run.home(of: 1) == "1")
            run.expect(3, 3)
        }
    }

    /// The same with the tile beside it: the two don't change places.
    @Test(arguments: [1, 15, 40, 70, 120, 250], [0, 30, 100, 200, 350]) func p3ATileIsLetGoAndTheNextClickIsOnTheTileBesideIt(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait 1500")
            let (left, right) = (run.window(1).shown, run.window(2).shown)
            run.does("drag -1 7 2; wait \(pause); click -2; wait 3000")
            #expect(run.window(1).shown == left && run.window(2).shown == right)
            run.expect(1, 2)
        }
    }

    /// The same with the wallpaper of the other display, which shows an empty workspace. The press belongs to no window, and so not to the tile.
    @Test(arguments: [1, 15, 40, 70, 120, 250], [0, 30, 100, 200, 350]) func p8ATileIsLetGoAndTheNextClickIsOnTheWallpaper(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1)], displays: two)) { run in
            run.does("click -1; wait 1500; drag -1 7 2; wait \(pause); wallpaper 1; wait 3000")
            #expect(run.home(of: 1) == "1")
            run.expect(3, nil)
        }
    }

    /// Somebody clicks the wallpaper of the other display, which shows an empty workspace, and opens an app there. The window belongs to that display.
    /// Then they click the first display and come back.
    @Test(arguments: [1, 15, 70, 120], [0, 60, 400, 1500]) func p9TheWallpaperOfTheOtherDisplay(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), takes(cost.ms), takes(cost.ms)], [w(0, 1), w(1, 1)], displays: two)) { run in
            run.does("click -1; wait 1500; wallpaper 1; wait \(pause); open 2; wait 3000")
            run.expect(3, 3)
            #expect(run.home(of: 3) == "3")
            run.does("click -2; wait \(pause); shut -3; wait 1500; wallpaper 1; wait 2500")
            run.expect(3, nil)
            run.does("click -1; wait 2500")
            run.expect(1, 1)
        }
    }

    /// The other display shows a window with wallpaper around it. A click on the wallpaper goes there, and that window has the keys. On their own display
    /// the Finder gets them, as macOS does it, and nobody takes them from it. The next key goes on from the window that had the focus.
    @Test(arguments: [1, 15, 70, 120], [0, 60, 1500]) func p10TheWallpaperAroundAWindow(_ cost: Int, _ pause: Int) {
        let there = CGRect(x: FakeMac.Display.right.area.minX + 300, y: FakeMac.Display.right.area.minY + 200, width: 640, height: 480)
        on(world([takes(cost.ms), takes(cost.ms), takes(cost.ms)], [w(0, 1, free), w(1, 2), w(2, 3, there)], displays: two)) { run in
            run.does("click -1; wait 1500; wallpaper 1; wait 2500")
            run.expect(3, 3)
            run.does("wallpaper 1; wait 2500")
            #expect(run.mac.front == nil && !run.mac.isProgramInFront)
            run.does("wallpaper 0; wait \(pause); workspace 2; wait 2500")
            run.expect(2, 2)
            run.does("workspace 1; wait 2000; wallpaper 0; wait \(pause); focus-monitor right; wait 2500")
            run.expect(3, 3)
        }
    }

    /// A tile lies in front of a window that floats. The pointer moves in the tile, over where the other one is behind it, and nothing comes to the
    /// front. Seeds 80002, 80020 and 80021.
    @Test(arguments: [1, 40, 100]) func p11ATileInFrontOfAFloatingWindow(_ cost: Int) {
        on(following([takes(cost.ms), takes(cost.ms), usual], [w(0, 1, free), w(1, 1), w(2, 2)])) { run in
            run.does("wait 1500; over 100 900; wait 900; click -2; wait 1500; over 720 540; wait 1500")
            run.expect(1, 2)
            run.does("nudge; wait 900")
            run.expect(1, 2)
        }
    }

    /// An app keeps its window smaller than its tile. The pointer is over the wallpaper in that tile while a key chooses the other window, and then
    /// it goes to the small one. Seed 80004.
    @Test(arguments: [1, 40, 100]) func p12FromTheWallpaperOfATileToItsWindow(_ cost: Int) {
        var small = takes(cost.ms)
        small.refusesSizes = true
        on(following([small, takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            let frame = run.window(1).shown
            run.does("wait 1500; hover -1; wait 900; over \(Int(frame.midX)) \(Int(frame.maxY) + 150); wait 900; focus right; wait 1500")
            run.expect(1, 2)
            run.does("hover -1; wait 1500")
            run.expect(1, 1)
        }
    }

    /// The pointer was pushed against the lower edge of the other display, and the Dock went there. Later it comes back. The tiles on both follow, and
    /// everything else is as before.
    @Test(arguments: [1, 40], [false, true]) func r9TheDockGoesToTheOtherDisplay(_ cost: Int, _ isScrolling: Bool) {
        let displays = [FakeMac.Display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), dock: .bottom), .right]
        var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 2), w(1, 3)], displays: displays)
        if isScrolling { world.layouts = [1: .scrolling, 2: .scrolling] }
        on(world) { run in
            run.does("click -1; wait 2500")
            @MainActor func shown() -> [CGRect] { ([1, 2, 5] as [UInt32]).map { run.window($0).shown } }
            let before = shown()
            run.does("dockTo 1; wait 2500")
            run.expect(1, 1)
            #expect(shown().map(\.height) == [before[0].height + 80, before[1].height + 80, before[2].height - 80])
            run.does("dockTo 0; wait 2500")
            run.expect(1, 1)
            #expect(shown() == before)
        }
    }

    // MARK: Pictures beside a scrolling row

    private static let leftOne = FakeMac.Display(2, CGRect(x: -1600, y: 0, width: 1600, height: 900))
    private static let besides: [[FakeMac.Display]] = [[.wide, .right], [.wide, leftOne], [.wide, .right, FakeMac.Display(3, CGRect(x: -1600, y: 0, width: 1600, height: 900))]]

    /// Five columns beside other displays, the first one 1456 points wide.
    private func pictured(_ apps: [FakeApp.Traits], _ displays: [FakeMac.Display], isCut: Bool = true) -> MacWorld {
        var world = world(apps, apps.indices.map { w($0, 1) } + [w(0, 2)], displays: displays)
        world.layouts = [1: .scrolling]
        (world.habits.allowsPictures, world.habits.hasSeparateSpaces) = (true, isCut)
        world.habits.glides = true
        return world
    }

    /// macOS shows a window only where most of it is. The room beside a column that is left then shows the picture of the next one, and a click on it goes
    /// there. No part of the row is ever empty, from one end to the other and back.
    @Test(arguments: 0 ..< 3, [1, 40, 120]) func u1TheRoomBesideAWideColumn(_ desk: Int, _ cost: Int) {
        for isCut in [true, false] {
            on(pictured([takes(cost.ms), usual, takes(cost.ms), usual], Self.besides[desk], isCut: isCut)) { run in
                run.does("click -1; wait 2000; resize width +496; wait 2500")
                for step in ["focus right", "focus right", "focus right", "focus left", "focus left", "focus left"] { run.does("\(step); wait 2500") }
                run.expect(1, 1)
                #expect(desk == 1 || !run.mac.rowViews.isEmpty)
                let window = run.mac.rowViews.keys.sorted().first
                run.does("picture 0; wait 2500")
                run.expect(1, window ?? 1)
            }
        }
    }

    /// It goes as soon as the row does.
    @Test(arguments: ["workspace 2", "pause", "lock 3000", "panel free", "move-workspace-to-monitor right", "quit"]) func u2NoPictureWithoutItsRow(_ what: String) {
        on(pictured([usual, usual, usual, usual], Self.besides[0])) { run in
            run.does("click -1; wait 2000; resize width +496; wait 2500")
            #expect(run.mac.rowViews.count == 1)
            run.does("\(what); wait 400")
            // The screen is open again by then, and the judge has looked meanwhile
            #expect(run.mac.rowViews.isEmpty == (what != "lock 3000"))
            run.does("wait 3000")
        }
    }

    /// Under the fingers, with rests in between and let go at any place.
    @Test(arguments: [-700, -1500, 900], [1, 40, 120]) func u3PicturesUnderTheFingers(_ way: Int, _ cost: Int) {
        on(pictured([takes(cost.ms), usual, takes(cost.ms), usual], Self.besides[0])) { run in
            run.does("click -1; wait 2000; resize width +496; wait 2500; focus right; wait 2500; point 0; panHold \(way) 500; wait 900; panHold \(way / 2) 300; wait 900; lift; wait 3000")
        }
    }

    /// Somebody's focus follows the pointer. On a picture it goes to the window once the pointer rests there, and not when it only crosses it.
    @Test(arguments: [1, 40]) func u4ThePointerRestsOnAPicture(_ cost: Int) {
        var world = pictured([usual, takes(cost.ms), usual, usual], Self.besides[0])
        world.habits.focusFollowsPointer = true
        on(world) { run in
            run.does("click -1; wait 2000; resize width +496; wait 2500")
            let window = run.mac.rowViews.keys.sorted().first
            run.does("hoverPicture 0; wait 2500")
            run.expect(1, window)
            #expect(window == 2)
        }
    }

    /// macOS gives no picture of this window. Its column is asked for twice, and then the row does without.
    @Test func u5AWindowOfWhichThereIsNoPicture() {
        var secret = usual
        secret.refusesPictures = true
        on(pictured([usual, secret, usual, usual], Self.besides[0])) { run in
            run.does("click -1; wait 2000; resize width +496; wait 4000")
            #expect(run.mac.rowViews.isEmpty)
            run.expect(1, 1)
        }
    }

    // MARK: An app that is started

    /// How long it is busy with itself, and when its first window shows: a little before it answers, a little after, long after, and long before.
    private static let starts: [(busy: Int, shows: Int)] = [(300, 250), (300, 330), (600, 1500), (1500, 900)]

    /// Somebody starts an app and waits. Its window gets a place of its own and the keys soon after it shows and the app answers.
    @Test(arguments: 0 ..< 4, [1, 40]) func v1AnAppIsStarted(_ start: Int, _ cost: Int) {
        let (busy, shows) = Self.starts[start]
        for isScrolling in [false, true] {
            var world = world([takes(cost.ms), usual, usual], [w(1, 1), w(2, 1), w(1, 2)])
            if isScrolling { world.layouts = [1: .scrolling] }
            on(world) { run in
                run.does("click -1; wait 1500; launch 0 \(busy) \(shows); wait \(250 + max(busy, shows) + 400 + 16 * cost)")
                run.expect(1, 4)
                #expect(run.window(4).shown.height > 1000)
                run.does("wait 2000")
            }
        }
    }

    /// They go to another workspace when the app has come, and before its window shows. They stay there, and so do the keys.
    @Test(arguments: 0 ..< 4, [1, 40]) func v2TheyGoOnBeforeItsWindowShows(_ start: Int, _ cost: Int) {
        let (busy, shows) = Self.starts[start]
        on(world([takes(cost.ms), usual, usual], [w(1, 1), w(2, 1), w(1, 2)])) { run in
            run.does("click -1; wait 1500; launch 0 \(busy) \(shows); wait 255; workspace 2; wait \(max(busy, shows) + 2500)")
            run.expect(2, 3)
        }
    }

    /// They go on before it has come to the front. It may have the keys then or not, but they stay where they went.
    @Test(arguments: 0 ..< 4, [1, 40]) func v3TheyGoOnBeforeItComes(_ start: Int, _ cost: Int) {
        let (busy, shows) = Self.starts[start]
        for pause in [0, 30, 120, 200] {
            on(world([takes(cost.ms), usual, usual], [w(1, 1), w(2, 1), w(1, 2)])) { run in
                run.does("click -1; wait 1500; launch 0 \(busy) \(shows); wait \(pause); workspace 2; wait \(max(busy, shows) + 2500)")
                run.expect(2, nil, isAnyWindow: true)
            }
        }
    }

    /// The last window closes, and then they start something else. Or they do that on an empty workspace.
    @Test(arguments: 0 ..< 4, ["shut front; wait 50", "close; wait 300", "workspace 3; wait 40", "workspace 3; wait 1500"]) func v4AStartOnAnEmptyWorkspace(_ start: Int, _ before: String) {
        let (busy, shows) = Self.starts[start]
        on(world([usual, usual, usual, usual], [w(1, 1), w(2, 2), w(0, 2), w(3, 2)])) { run in
            run.does("click -1; wait 1500; \(before); launch 0 \(busy) \(shows); wait \(max(busy, shows) + 2500)")
            run.expect(before.hasPrefix("workspace") ? 3 : 1, 5)
        }
    }

    /// On the other display, while the app opens its windows on the first one. The window comes to where they are.
    @Test(arguments: 0 ..< 4) func v5AStartOnTheOtherDisplay(_ start: Int) {
        let (busy, shows) = Self.starts[start]
        on(world([usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(0, 3)], displays: [.wide, .right])) { run in
            run.does("focus-monitor right; wait 1500")
            let there = run.focused
            run.does("launch 0 \(busy) \(shows); wait \(max(busy, shows) + 2500)")
            run.expect(Int(there)!, 5)
            #expect(run.window(5).shown.minX >= 1920)
        }
    }

    /// It ends before it has shown anything. The window that they were in has the keys again.
    @Test(arguments: [600, 1500]) func v6ItEndsBeforeItShowsAnything(_ busy: Int) {
        on(world([usual, usual, usual, usual], [w(0, 1), w(1, 1), w(2, 2), w(3, 2)])) { run in
            run.does("click -1; wait 1500; launch 0 \(busy) 5000; wait 700; quits front; wait 3000")
            run.expect(1, nil, isAnyWindow: true)
        }
    }

    /// A dialog opens over the window that they are in: "Open…", for example. It floats where its app has put it and has the keys. Once it is closed the
    /// window below has them again, and nothing has moved.
    @Test(arguments: [1, 40, 120], [false, true]) func v7ADialogOverAWindow(_ cost: Int, _ isScrolling: Bool) {
        for way in ["shut front", "close"] {
            var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)], displays: [.wide, .right])
            if isScrolling { world.layouts = [1: .scrolling] }
            on(world) { run in
                @MainActor func tiles() -> [CGRect] { [run.window(1).shown, run.window(2).shown] }
                run.does("click -1; wait 2000")
                let before = tiles()
                run.does("dialog; wait 2000")
                run.expect(1, 4)
                #expect(run.window(4).shown.size == CGSize(width: 520, height: 360) && tiles() == before)
                run.does("\(way); wait 2000")
                run.expect(1, 1)
                #expect(tiles() == before)
            }
        }
    }

    /// They go to another workspace while it is open, and come back. It is there again, in front and with the keys.
    /// A new window, or a dialog, has been on the screen for a while when they go on. It stays where it came up, also if its app is so slow that nobody
    /// knows yet what it is: it doesn't follow them, and is there when they come back.
    @Test(arguments: [1, 15, 40, 120], ["open 0", "dialog"]) func v9ANewWindowStaysWhereItCameUp(_ cost: Int, _ step: String) {
        for pause in [300, 600, 1200, 2400] {
            on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
                run.does("click -1; wait \(1500 + 10 * cost); \(step); wait \(pause); workspace 2; wait \(3000 + 40 * cost)")
                run.expect(2, 3)
                #expect(run.home(of: 4) == "1", "\(pause) ms: \(run.home(of: 4) ?? "")")
                run.does("workspace 1; wait \(2000 + 20 * cost)")
                #expect(run.window(4).shown.minX < 1900, "\(pause) ms: \(run.window(4).shown)")
            }
        }
    }
    @Test(arguments: [1, 40, 120]) func v8ADialogWaitsOnItsWorkspace(_ cost: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait 2000; dialog; wait 2000")
            let place = run.window(4).shown
            run.does("workspace 2; wait 2000")
            run.expect(2, 3)
            run.does("workspace 1; wait 2000")
            run.expect(1, 4)
            #expect(run.window(4).shown == place)
        }
    }

    /// The first window of a slow app comes up on an empty workspace, and they go on before the app has said what it is. Nothing else is on that
    /// workspace, so the engine has forgotten it by then. The window belongs there all the same, on the same display.
    @Test(arguments: [1, 40, 120], [1, 2]) func v10TheFirstWindowOfAWorkspace(_ cost: Int, _ display: Int) {
        for pause in [700, 1500] {
            on(world([takes(cost.ms), usual, usual], [w(1, 1), w(2, 2)], displays: two)) { run in
                run.does("click -\(display); wait 1500; workspace 5; wait 1500; launch 0 300 250; wait \(pause); workspace \(display); wait \(3000 + 40 * cost)")
                run.expect(display, nil, isAnyWindow: true)
                #expect(run.home(of: 3) == "5", "\(pause) ms: \(run.home(of: 3) ?? "")")
                run.does("workspace 5; wait \(2000 + 20 * cost)")
                run.expect(5, 3)
                #expect((run.window(3).shown.midX > 1920) == (display == 2), "\(pause) ms: \(run.window(3).shown)")
            }
        }
    }

    /// The border between two tiles in somebody's hand. Both follow it, and it stays where they let it go.
    @Test(arguments: [1, 15, 40, 70, 120], [250, -300, 40]) func e1TheBorderBetweenTwoTiles(_ cost: Int, _ way: Int) {
        for isLeftSlow in [true, false] {
            on(world([isLeftSlow ? takes(cost.ms) : usual, isLeftSlow ? usual : takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
                run.does("click -1; wait 1500")
                let (left, right) = (run.window(1).shown, run.window(2).shown)
                run.does("edge -1 \(way) 0; wait 3000")
                let (first, second) = (run.window(1).shown, run.window(2).shown), what: Comment = "\(isLeftSlow ? "the left" : "the right") app is slow: \(first), \(second)"
                #expect(abs(first.width - left.width - CGFloat(way)) <= 10, what)
                #expect(first.minX == left.minX && abs(first.maxX - second.minX) <= 2 && abs(second.maxX - right.maxX) <= 2, what)
                run.expect(1, 1)
            }
        }
    }

    /// They let the border go and click the other tile at once. No window changes its place, and the two still share the display.
    @Test(arguments: [1, 15, 40, 70, 120], [0, 30, 100, 300]) func e2TheBorderIsLetGoAndTheOtherTileClicked(_ cost: Int, _ pause: Int) {
        on(world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 2)])) { run in
            run.does("click -1; wait 1500; edge -1 200 0; wait \(pause); click -2; wait 3000")
            let (first, second) = (run.window(1).shown, run.window(2).shown)
            #expect(first.minX < second.minX && abs(first.maxX - second.minX) <= 2, "\(first), \(second)")
            run.expect(1, 2)
        }
    }

    /// In a row they make a column wider, and the others go on beside it.
    @Test(arguments: [1, 15, 70], [250, -300]) func e3TheEdgeOfAColumn(_ cost: Int, _ way: Int) {
        var world = world([takes(cost.ms), takes(cost.ms), usual], [w(0, 1), w(1, 1), w(2, 1)])
        world.layouts = [1: .scrolling]
        on(world) { run in
            run.does("click -1; wait 1500")
            let width = run.window(1).shown.width
            run.does("edge -1 \(way) 0; wait 3000")
            #expect(abs(run.window(1).shown.width - width - CGFloat(way)) <= 10, "\(width) → \(run.window(1).shown.width)")
            run.expect(1, 1)
        }
    }

    /// ⌘` goes to the next window of the app in front. One that waits on another workspace brings that workspace along, and pressed once more it goes on.
    @Test(arguments: [1, 15, 70, 120], [0, 300, 1500]) func k1TheNextWindowOfTheSameApp(_ cost: Int, _ pause: Int) {
        for held in [nil, 0, 60, 400] as [Int?] {
            var world = world([takes(cost.ms), usual], [w(0, 1), w(0, 2), w(1, 2), w(0, 3)], displays: two)
            world.habits.holdsCommandFor = held?.ms
            on(world) { run in
                run.does("click -1; wait 1500; cycle; wait 2500")
                run.expect(2, 2)
                run.does("cycle; wait \(pause); cycle; wait 2500")
                run.expect(1, 1)
            }
        }
    }

    /// Both windows are on this workspace, and a key for the window in front comes right behind. It is about the one that has just come.
    @Test(arguments: [1, 15, 70, 120], [30, 100, 300]) func k2AKeyRightAfterTheNextWindow(_ cost: Int, _ pause: Int) {
        for held in [0, 60, 400] {
            var world = world([takes(cost.ms), usual], [w(0, 1), w(0, 1), w(1, 2)])
            world.habits.holdsCommandFor = held.ms
            on(world) { run in
                run.does("click -1; wait 1500; cycle; wait \(pause); move-node-to-workspace 3; wait 2500")
                #expect(run.home(of: 2) == "3" && run.home(of: 1) == "1")
                run.expect(1, 1)
            }
        }
    }

    /// The owner's screen on 26 December: five columns, and another display beside them. No part of the row stays empty as long as a column could show
    /// there, from the first to the last one and back.
    @Test(arguments: [[], [2], [3], [2, 3]], [true, false]) func s12NoPartOfTheRowStaysEmpty(_ beside: [UInt32], _ hasSpaces: Bool) {
        let others = [FakeMac.Display(2, CGRect(x: 1920, y: -420, width: 1080, height: 1920)), FakeMac.Display(3, CGRect(x: -1600, y: 0, width: 1600, height: 900))]
        var world = world([usual, usual, usual, usual, usual, usual], (0 ..< 5).map { w($0, 1) } + [w(5, 2)], displays: [.wide] + others.filter { beside.contains($0.id) })
        (world.gap, world.layouts, world.habits.hasSeparateSpaces) = (3, [1: .scrolling], hasSpaces)
        world.places = [0, 0] + beside.indices.map { $0 + 1 }
        on(world) { run in
            // 1456, 956, 1756, 1856 and 1556 points
            run.does("wait 1500; resize width +500; wait 900; focus right; wait 900; focus right; wait 600; resize width +800; wait 900; focus right; wait 600; resize width +900")
            run.does("wait 900; focus right; wait 600; resize width +600; wait 1500")
            for direction in ["left", "right", "left"] { for _ in 0 ..< 4 { run.does("focus \(direction); wait 1500") } }
        }
    }

    /// They have the row in their fingers, and close its focused window with a key of the other hand. The row stays where they have it. Once they lift them,
    /// it goes to a column.
    @Test(arguments: [1, 15, 40, 100]) func s13TheFocusedWindowClosesInTheirHand(_ cost: Int) {
        for way in [-300, -900, 500] {
            var world = world(Array(repeating: takes(cost.ms), count: 5), (0 ..< 5).map { w($0, 1) })
            world.layouts = [1: .scrolling]
            on(world) { run in
                run.does("wait 1500; focus right; wait 1200; focus right; wait 1200; panHold \(way) 400; wait 300; close; wait 1500; lift; wait 3000")
                #expect(run.home(of: 3) == nil && run.mac.keyWindow != nil)
            }
        }
    }

    /// Somebody closes a window and at once opens another one, in the same app or in the next. It has the keys, and keeps them: macOS picks no window that
    /// wasn't there when the other one closed. Seeds 20561, 20218, 20432 and 20138.
    @Test(arguments: [1, 15, 70], [300, 600, 900, 1500]) func j57ANewWindowRightAfterAClosedOne(_ cost: Int, _ pause: Int) {
        for (app, held) in [(1, nil), (1, 60), (2, nil), (2, 60)] as [(Int, Int?)] {
            var world = world([usual, takes(cost.ms), takes(cost.ms)], [w(0, 1), w(1, 1), w(2, 2), w(1, 3)])
            world.habits.holdsCommandFor = held?.ms
            on(world) { run in
                run.does("click -2; wait 1500; close; wait \(pause); open \(app); wait 3000")
                run.expect(1, 5)
            }
        }
    }

    /// The last window here closes, and its app hands over to the next one, which has its window elsewhere. macOS can be slow to say which app is in front.
    /// Nobody has pressed a key or clicked since, so nobody has chosen that app, and the person stays where they are. Seeds 20157 and 20243.
    @Test(arguments: [0, 60, 120, 200, 400], [nil, 60]) func j58AnAppThatTakesOverIsHeardLate(_ late: Int, _ held: Int?) {
        var next = usual
        next.tellsAfter = late.ms ... late.ms
        var world = world([usual, next], [w(0, 1), w(1, 2)])
        world.habits.holdsCommandFor = held?.ms
        on(world) { run in
            run.does("click -1; wait 1500; close; wait 3000")
            run.expect(1, nil)
        }
    }

    /// The next tab, and at once a new one. The tile is where it was, and there is only one. Seed 20256.
    @Test(arguments: [1, 15, 40], [5, 60, 150, 300]) func j59ANewTabRightAfterTheNextOne(_ cost: Int, _ pause: Int) {
        var world = world([takes(cost.ms), usual, usual], [w(0, 1), w(1, 1), w(2, 1)])
        world.windows[0].tabs = 2
        on(world) { run in
            run.does("click -2; wait 1500")
            let place = run.window(2).shown
            run.changesTab(isNew: false)
            run.does("wait \(pause)")
            run.changesTab(isNew: true)
            run.does("wait 4000")
            #expect(run.mac.keyWindow?.app === run.mac.apps[0] && run.mac.keyWindow?.shown == place)
        }
    }

    // MARK: Worlds

    /// Quick to answer, and like most apps not at once on the screen or in front.
    private let usual = FakeApp.Traits(cost: .steady(1.ms), showsAfter: 5.ms ... 5.ms, comesAfter: 15.ms ... 15.ms)
    /// Every run writes its log into this folder.
    private static let logs = ProcessInfo.processInfo.environment["WM_CASE_LOGS"]
    /// `ends`: it ends soon after its last window has closed. The others stay in front without one.
    private func takes(_ cost: Micro, ends: Bool = false) -> FakeApp.Traits {
        var app = usual
        app.cost = .steady(cost)
        if ends { app.endsWithLastWindow = 5.ms ... 60.ms }
        return app
    }
    private func shows(_ later: Micro) -> FakeApp.Traits { var app = usual; app.showsAfter = later ... later; return app }
    private func comes(_ later: Micro) -> FakeApp.Traits { var app = usual; app.comesAfter = later ... later; return app }
    private var asks: FakeApp.Traits { var app = usual; app.asksBeforeClosing = true; return app }

    private let free = CGRect(x: 400, y: 300, width: 640, height: 480)
    private let two = [FakeMac.Display.wide, .right]
    /// App 0 on workspace 1, app 1 on 2 and so on.
    private let one = (0 ..< 4).map { MacWorld.Window(app: $0, workspace: $0 + 1) }
    private var usualWorld: MacWorld { world([usual, usual, usual, usual], one) }

    /// Only a measure: how much of a processor a key costs with this many windows, the pretend Mac and the judge included. WM_MANY=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WM_MANY"] != nil)) func manyWindowsCostLittle() {
        for isScrolling in [false, true] {
            for count in [12, 40, 80, 160] {
                let apps = 12, windows = (0 ..< count).map { w($0 % apps, 1 + $0 * 10 / count) }
                var world = world(Array(repeating: usual, count: apps), windows, displays: two)
                if isScrolling { world.layouts = [1: .scrolling, 2: .scrolling, 3: .scrolling] }
                on(world, allows: Set(Question.allCases)) { run in
                    run.does("click -1; wait 3000")
                    @MainActor func cost(_ steps: [String]) -> Double {
                        let began = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                        for step in steps { run.does(step + "; wait 400") }
                        return Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - began) / 1e6 / Double(steps.count)
                    }
                    _ = cost((1 ... 10).map { "workspace \($0)" })
                    let switches = cost((0 ..< 40).map { "workspace \(1 + $0 * 3 % 10)" }), keys = cost((0 ..< 40).map { "focus \($0 % 8 < 4 ? "right" : "left")" })
                    let sends = cost((0 ..< 20).map { "move-node-to-workspace --focus-follows-window \(1 + $0 * 3 % 10)" }), rest = cost(["wait 4000"]) / 4.4
                    let text = [("a switch", switches), ("a focus key", keys), ("a move", sends), ("a second of rest", rest)].map { "\($0.0) \(String(format: "%.1f", $0.1)) ms" }.joined(separator: ", ")
                    print("MANY \(count) windows\(isScrolling ? ", three rows" : ""): \(text)")
                }
            }
        }
    }

    /// A window of this app on this workspace: a tile, or free with this frame.
    private func w(_ app: Int, _ workspace: Int, _ frame: CGRect? = nil) -> MacWorld.Window { MacWorld.Window(app: app, workspace: workspace, isFree: frame != nil, frame: frame) }
    private func world(_ apps: [FakeApp.Traits], _ windows: [MacWorld.Window], displays: [FakeMac.Display] = [.wide]) -> MacWorld {
        MacWorld(displays: displays, apps: apps.map { MacWorld.App(traits: $0) }, windows: windows)
    }

    /// Nothing that the judge finds is all right, unless an app hangs and nobody could do better.
    /// What is known to be wrong is in `OpenFaults`.
    /// `isRead`: the case reads the log. Without that and without `WM_CASE_LOGS` nobody writes it, because that takes longer than all the rest.
    private func on(_ world: MacWorld, _ sabotage: Sabotage = Sabotage(), allows: Set<Question> = [], isRead: Bool = false, test: String = #function, at place: SourceLocation = #_sourceLocation, _ body: (MacRun) -> Void) {
        let known = OpenFaults.of(test)
        withKnownIssue(known, isIntermittent: true) {
            let run = MacRun(world, sabotage, isTraced: isRead || Self.logs != nil)
            run.remember()
            body(run)
            let outcome = run.end(), findings = outcome.faults.filter { !allows.contains($0.question) }
            #expect(findings.isEmpty, "\(findings)", sourceLocation: place)
            if let folder = Self.logs {
                let name = "\(folder)/\(test.prefix { $0 != "(" })"
                let number = (1...).first { !FileManager.default.fileExists(atPath: "\(name)-\($0).txt") }!
                try? "\(findings.map(\.description).joined(separator: "\n"))\n\(outcome.log)".write(toFile: "\(name)-\(number).txt", atomically: true, encoding: .utf8)
            }
        } when: { known != nil }
    }
}

extension MacRun {
    fileprivate func window(_ id: UInt32) -> FakeWindow { mac.windows[id]! }
    /// The workspace that it is on.
    fileprivate func home(of window: UInt32) -> String? { engine.window(window)?.nodeWorkspace?.name }
    /// When the log said this last, in ms.
    fileprivate func time(of end: String) -> Double? { mac.trace.text.split(separator: "\n").last { $0.hasSuffix(end) }.flatMap { Double($0.prefix { $0 != " " }) } }
    /// ⌘T, or the shortcut back to the tab before. Other than in the steps, the engine needn't know the tab in front yet.
    fileprivate func changesTab(isNew: Bool) {
        let old = mac.keyWindow!
        mac.pressCommand(holdingFor: 30.ms)
        judge.changesTab(old.id, mac.changeTab(old, isNew: isNew).id)
    }
    /// ⌘Tab with its own times. The step lets go of Command as soon as Tab is down. `held`: Command goes up that long after the Tab, and with that
    /// they have chosen. `comes`: the app is in front that long after this.
    fileprivate func chooses(_ app: FakeApp, held: Int, comes: Int) {
        mac.pressCommand(holdingFor: held.ms)
        mac.later(held.ms) { [judge] in judge.picks(app.mainWindow?.id) }
        mac.later((held + comes).ms) { [mac] in mac.comesToFront(app) }
    }
    /// The step lets go of the window in the hand first.
    fileprivate func pauses() {
        judge.pauses()
        mac.main.post("pause") { [engine] in engine.enable(false) }
    }
    /// Our empty desktop is in front, or the app whose last window has closed: macOS leaves that one in front, without a window that anybody could type in.
    fileprivate var hasNobodyTheKeys: Bool { mac.isProgramInFront || mac.keyWindow == nil && mac.front.map { $0.windows.allSatisfy { !$0.isOnScreen } } == true }
    fileprivate var gone: [UInt32] { mac.windows.values.filter { $0.place == .closed }.map(\.id).sorted() }
    fileprivate func listsNoTabs() {
        let windows = nativeTabsServerForTests!.windows
        nativeTabsServerForTests?.windows = { windows($0).filter(\.value.isOnScreen) }
    }
    /// How often its app was asked to raise it.
    fileprivate func raises(of window: UInt32) -> Int { mac.trace.text.split(separator: "\n").count { $0.hasSuffix("is asked: raise \(window)") } }
    fileprivate var focused: String { globalFocus.workspace.name }
    /// The workspaces in view, by display.
    fileprivate var shown: [String] { globalUnsortedMonitorInfos.sorted { $0.monitorAppKitNsScreenScreensId < $1.monitorAppKitNsScreenScreensId }.map { $0.visibleWorkspace.name } }
    fileprivate var frames: [UInt32: CGRect] { mac.windows.mapValues(\.shown) }
    fileprivate var positions: [UInt32: Int] { mac.windows.mapValues(\.positions) }

    /// This workspace is in front, and this window has the keyboard. Nil: none has it.
    fileprivate func expect(_ workspace: Int, _ window: UInt32?, isAnyWindow: Bool = false, at place: SourceLocation = #_sourceLocation) {
        #expect(focused == "\(workspace)", sourceLocation: place)
        #expect(Workspace.get(byName: "\(workspace)").isVisible, sourceLocation: place)
        if !isAnyWindow { #expect(mac.keyWindow?.id == window, sourceLocation: place) }
    }
}
