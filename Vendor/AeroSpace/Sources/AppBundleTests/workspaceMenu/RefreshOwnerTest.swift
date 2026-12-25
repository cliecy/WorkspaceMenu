@testable import AppBundle
import AppKit
import Common
import Testing

/// `RefreshOwner` on the bench: who is asked, when the tree changes, and what the user sees meanwhile. The decisions alone
/// are in RefreshRequestsTest, the displays in DisplayChangesTest.
@MainActor
@Suite(.serializedGlobally)
struct RefreshOwnerTest {
    // MARK: Who is asked

    @Test func anEventAsksItsOwnAppAndNoOther() async throws {
        let bench = try await fifteenApps()
        let b = bench.windows[1], place = b.frame.topLeftCorner
        b.movesItself(to: Point(x: 300, y: 300)) // Another program moves a tile. No list of windows is needed for that
        try await bench.settle()
        #expect(b.frame.topLeftCorner == place && reads(bench).isEmpty, "\(bench.log.text)")

        let new = bench.open("new", app: "b")
        try await bench.settle()
        #expect(new.isBound && Set(reads(bench)) == ["b"])
        bench.log.clear()
        bench.close(new)
        try await bench.settle()
        #expect(!new.isBound && Set(reads(bench)) == ["b"])

        bench.log.clear()
        bench.quit(bench.app("w5"))
        try await bench.settle()
        #expect(reads(bench).isEmpty && !bench.windows[4].isBound)

        bench.refresh()
        try await bench.settle()
        #expect(Set(reads(bench)).count == 14 && reads(bench).count == 14)
        try await bench.finish()
    }

    /// The owner of the switch will say so. Nobody guesses it.
    @Test func aMoveThatWasOursStartsNothing() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        RefreshOwner.shared.isOurs = { $0 === bench.windows[0] }
        bench.windows[0].movesItself(to: Point(x: 300, y: 300))
        await bench.pass(1000)
        #expect(!bench.log.has(.readFocus("a")) && bench.windows[0].frame.minX == 300)
        bench.windows[1].movesItself(to: Point(x: 300, y: 300)) // One pass puts both back
        try await bench.settle()
        #expect(bench.windows[0].frame.minX == 0 && bench.windows[1].frame.minX == 960)
        try await bench.finish()
    }

    enum Wait: CaseIterable { case forItsWindows, forTheFocus, forANewWindow, toHideItsWindow }

    /// Cmd-Tab, while the engine waits for an app that hangs. Its answer comes later and changes nothing.
    @Test(arguments: Wait.allCases) func anAppThatComesToTheFrontShowsAtOnce(whileWaiting wait: Wait) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "3"), ("d", "1")])
        let a = bench.app("a")
        bench.click(bench.windows[wait == .forTheFocus ? 0 : 3])
        try await bench.settle()
        bench.log.clear()
        switch wait {
            case .forItsWindows:
                a.answers = .held
                bench.refresh()
                await bench.pass(10)
            case .forTheFocus: // It is in front
                a.answers = .held
                bench.refresh()
                await bench.pass(150)
                #expect(bench.log.has(.readFocus("a")))
            case .forANewWindow:
                a.answers = .after(10)
                bench.open("new", app: "a", inFront: false)
                await bench.pass(25)
                a.answers = .held
            case .toHideItsWindow: // The command itself does
                a.answers = .held
                bench.command("workspace 3")
                await bench.pass(200)
                #expect(globalFocus.workspace.name == "3" && !bench.windows[0].isInCorner)
        }
        #expect(!RefreshOwner.shared.isAtRest)
        bench.chooseApp(of: bench.windows[1])
        // The window that had the keyboard may have closed. Then macOS has chosen the next one, and only its app knows
        await bench.pass(wait == .forTheFocus ? Int(FocusOwner.endLimit / .milliseconds(1)) : 0)
        for _ in 0 ..< 60 {
            #expect(!bench.windows[1].isInCorner && globalFocus.workspace.name == "2", "\(bench.log.text)")
            await bench.pass(10)
            if bench.clock.now % 300 < 10 { a.answers = .after(0) }
        }
        try await bench.settle()
        #expect(!bench.windows[1].isInCorner && globalFocus.workspace.name == "2" && bench.windows[0].isInCorner)
        try await bench.finish()
    }

    /// Windows that move, open and close, and clicks from app to app, without a pause. All apps are asked again and again,
    /// except for one that hangs, and the tree follows all the time.
    @Test func aScanEndsWhileEventsKeepComing() async throws {
        let bench = try await fifteenApps()
        for (index, app) in bench.apps.enumerated() { app.answers = .after(index % 4 * 10) }
        bench.window("hangs", on: "1").benchApp.answers = .held
        let end = bench.clock.now + 10_000
        var scans = 0, step = 0, longest = 0, changed: [(window: BenchWindow, at: Int)] = []
        bench.log.clear()
        bench.refresh()
        while bench.clock.now < end {
            step += 1
            let shown = bench.windows[step % 3]
            switch step % 16 {
                case 5: changed.append((bench.open("new\(step)", app: "b"), bench.clock.now))
                case 13: bench.close(bench.windows.last!); changed.append((bench.windows.last!, bench.clock.now))
                case let other where other % 4 == 1: bench.click(shown)
                case let other where other % 4 == 3: bench.changeTitle(of: shown)
                default: shown.movesItself(to: Point(x: 200, y: 200))
            }
            for _ in 0 ..< 10 {
                await bench.pass(1)
                for (_, at) in changed { longest = max(longest, bench.clock.now - at) }
                changed.removeAll { window, _ in window.isClosed == (!window.isBound || window.lifeStatus == .dead) }
            }
            guard Set(reads(bench)).subtracting(["hangs"]).count == 15 else { continue }
            scans += 1
            bench.log.clear()
            bench.refresh()
        }
        // At worst a window has to wait for the pass that runs, and that one still reads where every hidden window is
        #expect(scans >= 30 && longest < 150, "\(scans) scans in 10 seconds, a window took up to \(longest) ms")
        try await bench.finish()
    }

    // MARK: Commands

    /// The question an app is answering just then is all it can wait for.
    @Test func aCommandDoesNotWaitForARefresh() async throws {
        func time(isScanning: Bool) async throws -> Int {
            let bench = try await fifteenApps()
            for app in bench.apps { app.answers = .after(30) }
            if isScanning { bench.refresh(); await bench.pass(10) }
            let start = bench.clock.now
            let command = bench.command("workspace 2")
            try await bench.until("it is done") { command.isDone }
            let time = bench.clock.now - start
            try await bench.finish()
            return time
        }
        let alone = try await time(isScanning: false), meanwhile = try await time(isScanning: true)
        #expect(meanwhile <= alone + 20, "\(alone) ms alone, \(meanwhile) ms during a scan")
    }

    /// A window opens, and a command comes at any moment of the refresh that takes it into the tree.
    @Test func aCommandThatCutsARefreshLosesNothing() async throws {
        for moment in 0 ... 60 {
            let bench = try await makeBench([("a", "1"), ("b", "2")])
            try await bench.show("5")
            for app in bench.apps + [bench.app("slow")] { app.answers = .after(12) }
            let new = bench.open("new", app: "slow", inFront: false)
            await bench.pass(moment)
            bench.command("workspace 1")
            try await bench.settle()
            #expect(new.nodeWorkspace.map { one in Workspace.all.contains { $0 === one } } == true, "at \(moment) ms")
            #expect(bench.log.count(.joined("new")) == 1, "at \(moment) ms") // Its rules run once
            #expect(new.isInCorner == !new.nodeWorkspace!.isVisible)
            bench.session("focus it") { _ = new.focusWindow() }
            try await bench.settle()
            #expect(globalFocus.windowOrNil === new && !new.isInCorner)
            try await bench.finish()
        }
    }

    /// A script that sends a command every 70 ms, for ever. The new window is there all the same.
    @Test func aStreamOfCommandsDoesNotKeepNewWindowsOut() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        bench.session("a command") {}
        await bench.pass(70)
        let new = bench.open("new", app: "b"), opened = bench.clock.now
        while !new.isBound, bench.clock.now < opened + 2000 {
            bench.session("a command") {}
            await bench.pass(70)
        }
        #expect(new.isBound && bench.clock.now - opened <= 350, "\(bench.log.text)")
        try await bench.settle()
        try await bench.finish()
    }

    @Test func aCommandThatFailsLosesNothing() async throws {
        let bench = try await makeBench([("a", "1")])
        let new = bench.open("new", inFront: false)
        bench.session("fails") { throw CancellationError() }
        try await bench.settle()
        #expect(new.isBound)
        try await bench.finish()
    }

    /// Even a command that does nothing lays out: the app counts on that after it has changed the layouts.
    @Test func everyCommandLaysOutAndIsFollowedByOneScan() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        bench.windows[0].refusesPositions = true
        bench.windows[0].movesItself(to: Point(x: 300, y: 300))
        bench.windows[0].refusesPositions = false
        bench.session("nothing") {}
        bench.log.clear()
        try await bench.settle()
        #expect(bench.windows[0].frame.minX == 0)
        #expect(reads(bench).sorted() == ["a", "b"])
        try await bench.finish()
    }

    /// It runs with every step of the mouse.
    @Test func theFocusThatFollowsTheMouseCutsAndHoldsNothing() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        for app in bench.apps { app.answers = .after(30) }
        bench.refresh()
        for _ in 0 ..< 10 { bench.session("mouse", .focusFollowsMouse) {}; await bench.pass(5) }
        try await bench.settle()
        #expect(reads(bench).sorted() == ["a", "b"])
        try await bench.finish()
    }

    /// Typeless keeps such a window. It gets neither a tile nor the keyboard.
    @Test func aWindowThatItsAppMakesTinyIsNoWindowToWorkWith() async throws {
        let bench = try await makeBench([("a", "1"), ("tiny", "1"), ("elsewhere", "2")])
        bench.windows[1].resizesItself(to: CGSize(width: 1, height: 1))
        try await bench.settle()
        bench.refresh()
        try await bench.settle()
        #expect(bench.windows[1].parent is MacosPopupWindowsContainer)
        #expect(bench.windows[0].frame.width == bench.windows[0].nodeMonitorInfo?.visibleRect.width)
        #expect(Workspace.get(byName: "1").allLeafWindowsRecursive.map(\.windowId) == [bench.windows[0].windowId])
        try await bench.show("2")
        try await bench.show("1")
        #expect(globalFocus.windowOrNil == bench.windows[0])
        try await bench.finish()
    }

    // MARK: Pausing, starting and quitting

    @Test func nothingIsReadWhilePausedAndEverythingAfterwards() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        _ = bench.pause()
        try await bench.settle()
        bench.log.clear()
        let new = bench.open("new")
        bench.close(bench.windows[1])
        bench.refresh()
        bench.wake()
        await bench.pass(5000)
        #expect(reads(bench).isEmpty && !bench.log.has(.readFocus("new")) && !new.isBound)
        _ = bench.resume()
        try await bench.settle()
        #expect(new.isBound && !bench.windows[1].isBound)
        try await bench.finish()
    }

    /// What happens while the first refresh waits for a slow app is seen to after it.
    @Test func startingFillsTheTreeAndThenCatchesUp() async throws {
        let bench = try await PassBench()
        for name in ["a", "b", "slow"] { bench.open(name) }
        bench.app("slow").answers = .after(200)
        let start = Task { @MainActor in await RefreshOwner.shared.start(bench.source) }
        await bench.pass(100)
        let late = bench.open("late", app: "a")
        #expect(bench.windows.filter(\.isBound).isEmpty)
        await bench.pass(1000)
        await start.value
        #expect(bench.windows.filter { !$0.isBound }.isEmpty && late.nodeWorkspace?.name == "1")
        #expect(Set(reads(bench)) == ["a", "b", "slow"])
        RefreshOwner.shared.stop()
        try await bench.finish()
    }

    @Test func nothingTouchesAWindowAfterQuitting() async throws {
        for moment in [0, 20, 50, 90, 130] {
            let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2")])
            for app in bench.apps { app.answers = .after(40) }
            bench.open("new", app: "a")
            bench.refresh()
            await bench.pass(moment)
            bench.quit()
            bench.log.clear()
            bench.windows[0].movesItself(to: Point(x: 300, y: 300))
            await bench.pass(3000)
            #expect(bench.log.all("ask").isEmpty && bench.log.all("hide").isEmpty && reads(bench).isEmpty, "at \(moment) ms")
            try await bench.finish()
        }
    }

    // MARK: Windows that are missing

    /// An app leaves out a window by mistake, once, while all are asked. The user sees nothing of it.
    @Test func aWindowMissingOnceStays() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        let b = bench.windows[1]
        b.isLeftOut = 1
        bench.refresh()
        let views = await views(bench)
        #expect(views.count == 1 && b.isLeftOut == 0 && b.lifeStatus == .alive)
        #expect(reads(bench).sorted() == ["a", "b", "b", "c"]) // Only that app is asked again
        try await bench.finish()
    }

    /// The same when the app has news just then. Now it looks like an ordinary close, and a moment later all is as before.
    @Test(arguments: [nil, LayoutRecipe.grid(stacked: nil)]) func aMistakeAmongNewsIsTakenBackExactly(layout: LayoutRecipe?) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        if let layout { workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .shaped(layout)]) }
        bench.refresh()
        try await bench.settle()
        let even = view(bench)
        bench.command("resize width +100")
        bench.windows[1].benchApp.answers = .after(1)
        try await bench.settle()
        #expect(view(bench) != even)
        bench.windows[1].isLeftOut = 1
        bench.changeTitle(of: bench.windows[1])
        let views = await views(bench)
        #expect(views.count == 3 && views.first == views.last, "\(views)")
        #expect(globalFocus.workspace.name == "1")
        try await bench.finish()
    }

    @Test func aWindowMissingTwiceGoes() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        bench.window("other", on: "2", app: "b")
        try await bench.show("1")
        let b = bench.windows[1]
        b.isLeftOut = 2
        bench.refresh()
        await bench.pass(99)
        #expect(b.isBound)
        await bench.pass(1)
        #expect(!b.isBound)
        try await bench.finish()
    }

    /// The others get its space with the first answer of its app, once and for good.
    @Test func aClosedWindowLeavesNoHole() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        bench.close(bench.windows[1])
        await bench.pass(0)
        #expect(bench.windows[0].frame.width == 960 && bench.windows[2].frame.minX == 960)
        let views = await views(bench)
        #expect(views.count == 1 && !bench.windows[1].isBound)
        try await bench.finish()
    }

    /// The only window of 7 closes, and macOS goes on to the app's other window on 3.
    @Test func closingTheLastWindowOfAWorkspaceStaysThere() async throws {
        let bench = try await PassBench()
        bench.window("other", on: "3", app: "x"); bench.window("a", on: "1"); let last = bench.window("last", on: "7", app: "x")
        bench.refreshesFollow = true
        for name in ["3", "1", "7"] { try await bench.show(name) }
        bench.close(last)
        var shown: Set<String> = []
        for _ in 0 ..< 500 { await bench.pass(1); shown.insert(mainMonitorInfo.visibleWorkspace.name) }
        #expect(shown == ["7"])
        #expect(bench.windows.allSatisfy { $0.isClosed || $0.isInCorner })
        try await bench.finish()
    }

    /// The shown tab closes while the next one appears in its place.
    @Test(arguments: [nil, LayoutRecipe.grid(stacked: nil)]) func aTabThatClosesGivesItsPlaceToTheNext(layout: LayoutRecipe?) async throws {
        let bench = try await makeBench([("a", "1"), ("tab 1", "1"), ("c", "1")])
        if let layout { workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .shaped(layout)]) }
        let tab = bench.windows[1]
        bench.click(tab)
        try await bench.settle()
        let place = tab.frame
        let next = bench.selectTab("tab 2", insteadOf: tab)
        bench.close(tab)
        let views = await views(bench)
        #expect(views.count == 1, "\(views)")
        #expect(next.frame.topLeftCorner == place.topLeftCorner && next.frame.size == place.size && next.isBound && !tab.isBound, "\(bench.log.text)")
        try await bench.finish()
    }

    /// A shortcut moves a free window or a tile, and its tab changes at any moment after that, also before the app has said what is
    /// in front. The next shortcut can come before it has said that there is a new one.
    @Test(arguments: BenchTabs.allCases, [
        ["floating", "layout tiling"], ["floating", "layout tiling", "workspace 2"], ["floating", "workspace 2"], ["floating", "workspace 2", "workspace 1"],
        ["tiling", "layout floating"], ["tiling", "move left", "workspace 2"], ["tiling", "workspace 2"], ["tiling", "workspace 2", "workspace 1"],
    ])
    func aTabThatChangesWhileItsWindowMovesTakesItsPlace(tabs: BenchTabs, commands: [String]) async throws {
        /// How it ends, on workspace 1 and with the name of the first tab.
        func play(answersAfter: Int, changeAfter delay: Int?) async throws -> [String: String] {
            let bench = try await makeBench([("a", "1"), ("tab", "1"), ("b", "2")])
            bench.tabs = tabs
            let tab = bench.windows[1]
            bench.click(tab)
            bench.command("layout \(commands[0])")
            try await bench.settle()
            if tab.isFloating { tab.movesItself(to: Point(x: 300, y: 200)) }
            try await bench.settle()
            tab.benchApp.answers = .after(answersAfter)
            bench.command(commands[1])
            if let delay {
                await bench.pass(delay)
                bench.selectTab("new", insteadOf: tab)
            }
            for command in commands.dropFirst(2) {
                await bench.pass(5)
                bench.command(command)
            }
            try await bench.settle()
            bench.command("workspace 1")
            try await bench.settle()
            var view = view(bench)
            #expect(view["new"] != nil || delay == nil, "\(delay ?? 0) ms: \(view)")
            view["tab"] = view["tab"] ?? view.removeValue(forKey: "new")
            try await bench.finish()
            return view
        }
        for (answersAfter, delays) in [(15, [0, 10, 16, 24, 32, 44, 60]), (100, [50, 110, 150, 210, 260, 320, 400])] {
            let end = try await play(answersAfter: answersAfter, changeAfter: nil)
            #expect(end.keys.sorted() == ["a", "tab"])
            for delay in delays {
                let view = try await play(answersAfter: answersAfter, changeAfter: delay)
                #expect(view == end, "\(delay) ms, answers after \(answersAfter) ms")
            }
        }
    }

    /// Another tab, and a shortcut before a pass has seen that the two are one window. It acts on that window, and not only until
    /// the next pass. The app is quick enough to say what the tab is before the shortcut runs, or it isn't.
    @Test(arguments: [(false, 10), (true, 10), (false, 40), (true, 40)], ["move-node-to-workspace 2", "layout floating", "move left", "fullscreen on"])
    func aShortcutRightAfterATabChangeCounts(tab: (isKnown: Bool, answersAfter: Int), command: String) async throws {
        /// How it ends on both workspaces.
        func play(after delay: Int?) async throws -> [[String: String]] {
            let bench = try await makeBench([("a", "1"), ("old", "1"), ("b", "2")])
            let old = bench.windows[1]
            bench.click(old)
            try await bench.settle()
            if tab.isKnown {
                let new = bench.selectTab("new", insteadOf: old)
                try await bench.settle()
                bench.selectTab("old", insteadOf: new)
                try await bench.settle()
            }
            old.benchApp.answers = .after(tab.answersAfter)
            bench.selectTab("new", insteadOf: old)
            if let delay { await bench.pass(delay) } else { try await bench.settle() }
            bench.command(command)
            try await bench.settle()
            var ends: [[String: String]] = []
            for name in ["1", "2"] {
                try await bench.show(name)
                ends.append(view(bench))
            }
            try await bench.finish()
            return ends
        }
        let end = try await play(after: nil)
        #expect(end.map { $0["new"] != nil } == (command.hasSuffix("2") ? [false, true] : [true, false]))
        for delay in [0, 1, 2, 3, 4, 6, 8, 12].map({ $0 * tab.answersAfter / 2 }) {
            let ends = try await play(after: delay)
            #expect(ends == end, "\(delay) ms")
        }
    }

    /// An app closes a free window and opens another one, where the first one was some time ago. That is no tab of it.
    @Test func aNewWindowWhereAClosedOneOnceWasIsNew() async throws {
        let bench = try await makeBench([("old", "1"), ("b", "1")])
        let old = bench.windows[0], once = Point(x: 300, y: 200)
        bench.click(old)
        bench.command("layout floating")
        for place in [once, Point(x: 900, y: 500)] {
            try await bench.settle()
            old.movesItself(to: place)
        }
        try await bench.settle()
        let size = old.frame.size
        bench.close(old)
        let new = bench.open("new", app: "old", at: Rect(topLeftX: once.x, topLeftY: once.y, width: size.width, height: size.height))
        try await bench.settle()
        #expect(old.frame.minX == 900 && new.parent is TilingContainer, "\(view(bench))")
        try await bench.finish()
    }

    /// What ran in the tab has ended while its workspace was away. The next tab of the window stays on it.
    @Test(arguments: BenchTabs.allCases) func aTabThatClosesOutOfSightStaysOnItsWorkspace(tabs: BenchTabs) async throws {
        let bench = try await makeBench([("a", "1"), ("tab", "2"), ("b", "2")])
        bench.tabs = tabs
        try await bench.show("2")
        let place = view(bench)["tab"]
        try await bench.show("1")
        let next = bench.selectTab("next", insteadOf: bench.windows[1])
        bench.close(bench.windows[1])
        let views = await views(bench)
        #expect(views.map { $0.keys.sorted() } == [["a"]] && next.nodeWorkspace?.name == "2")
        try await bench.show("2")
        #expect(view(bench)["next"] == place)
        try await bench.finish()
    }

    /// It hangs, and can be read again after ten seconds. Or every call fails at once, as without the permission.
    @Test(arguments: [false, true]) func anAppThatSaysNothingKeepsItsWindows(fails: Bool) async throws {
        let bench = try await fifteenApps()
        let tree = bench.windows.map { $0.nodeWorkspace?.name }, view = view(bench)
        for app in bench.apps.dropFirst() { if fails { app.failures = .max } else { app.answers = .held } }
        for step in 0 ..< 100 {
            if step % 10 == 0 { bench.refresh() } else if step % 25 == 0 { bench.wake() }
            await bench.pass(100)
        }
        #expect(bench.windows.map { $0.nodeWorkspace?.name } == tree && self.view(bench) == view)
        let new = bench.open("new", app: "b", inFront: false) // Nobody hears of it before the app can be read
        for app in bench.apps { app.failures = 0; app.answers = .after(0) }
        try await bench.settle()
        #expect(new.isBound && Array(bench.windows.map { $0.nodeWorkspace?.name }.dropLast()) == tree)
        try await bench.finish()
    }

    /// Locked, asleep, or someone else is using the Mac: apps list no windows then.
    @Test func nothingIsMissingWhileNobodyIsThere() async throws {
        let bench = try await fifteenApps()
        let tree = bench.windows.map { $0.nodeWorkspace?.name }, view = view(bench)
        bench.isAway = true
        for window in bench.windows { window.isLeftOut = 1000 }
        for _ in 0 ..< 10 { bench.refresh(); bench.changeTitle(of: bench.windows[1]); await bench.pass(200) }
        #expect(bench.windows.map { $0.nodeWorkspace?.name } == tree && self.view(bench) == view)
        // Back again. The first answers are still wrong
        bench.isAway = false
        for window in bench.windows { window.isLeftOut = 1 }
        bench.wake()
        try await bench.settle()
        #expect(bench.windows.map { $0.nodeWorkspace?.name } == tree && self.view(bench) == view)
        try await bench.finish()
    }

    /// For a moment after the screen was unlocked, an app can name no window at all, and more often than a closed one needs to be
    /// gone. The window server has them all the time.
    @Test func anAppThatNamesNoWindowAfterUnlockingKeepsThem() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1"), ("d", "2")])
        let b = bench.windows[1], before = view(bench)
        bench.isAway = true
        for window in bench.windows { window.isLeftOut = .max }
        bench.wake()
        await bench.pass(5000)
        bench.isAway = false
        for window in bench.windows { window.isLeftOut = window === b ? 6 : 0 }
        bench.wake()
        let views = await views(bench, 8000) // The seventh answer is right
        #expect(views == [before] && b.isLeftOut == 0 && b.isBound)

        // It never answers better. Nobody asks for ever, and once the window has closed it goes
        b.isLeftOut = .max
        bench.log.clear()
        bench.refresh()
        try await bench.settle()
        #expect(b.isBound && view(bench) == before && (5 ... 10).contains(reads(bench).count { $0 == "b" }), "\(reads(bench))")
        bench.close(b)
        try await bench.settle()
        #expect(!b.isBound && bench.windows[0].frame.width == 960)
        try await bench.finish()
    }

    /// On a locked screen no app says that a window is minimized or in native fullscreen. Only the displays wake up, so all
    /// apps are asked, and again and again. The tiles make no room for such a window.
    @Test func minimizedAndFullscreenWindowsStayAwayWhileNobodyIsThere() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("fullscreen", "1"), ("minimized", "1")])
        bench.windows[2].nativeState = .nativeFullscreen
        bench.changeTitle(of: bench.windows[2])
        bench.minimize(bench.windows[3])
        try await bench.settle()
        func areAway() -> Bool { bench.windows[2].inNativeSpace && bench.windows[2].nodeWorkspace?.name == "1" && bench.windows[3].parent is MacosMinimizedWindowsContainer }
        let before = view(bench)
        #expect(areAway() && bench.windows[0].frame.width == 960)

        bench.isAway = true
        for window in bench.windows { window.isLeftOut = .max }
        bench.log.clear()
        bench.wake()
        var stay = true
        await bench.pass(30_000) { stay = stay && areAway() }
        #expect(stay && reads(bench).count > 8)
        bench.isAway = false
        for window in bench.windows { window.isLeftOut = 0 }
        bench.wake()
        let views = await views(bench)
        #expect(views == [before] && areAway())
        try await bench.finish()
    }

    /// The engine keeps them today, and they still answer when their app is asked.
    @Test func minimizedWindowsAndHiddenAppsStayInTheTree() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        config.automaticallyUnhideMacosHiddenApps = false
        bench.windows[1].nativeState = .nativeMinimized
        bench.changeTitle(of: bench.windows[1])
        bench.hide(bench.app("c"))
        try await bench.settle()
        #expect(bench.windows[1].parent is MacosMinimizedWindowsContainer && bench.windows[2].parent is MacosHiddenAppsWindowsContainer)
        for window in bench.windows { window.isLeftOut = 1 }
        bench.refresh()
        try await bench.settle()
        #expect(bench.windows.filter { !$0.isBound }.isEmpty)
        bench.windows[1].nativeState = .normal
        bench.changeTitle(of: bench.windows[1])
        bench.hide(bench.app("c"), false)
        try await bench.settle()
        #expect(bench.windows.filter { !($0.parent is TilingContainer) }.isEmpty && view(bench).count == 3)
        try await bench.finish()
    }

    // MARK: Closing by command

    @Test func aWindowClosedByCommandLeavesNoHole() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1")])
        let b = bench.windows[1]
        bench.click(b)
        try await bench.settle()
        b.benchApp.answers = .after(150) // It takes its time, and still lists the window meanwhile
        bench.command("close")
        await bench.pass(0)
        try await bench.until("the others have its space") { bench.windows[0].frame.width == 960 && bench.windows[2].frame.minX == 960 }
        var views = await views(bench, 2000)
        views.removeAll { $0["b"] != nil } // Until the app has closed it, it is still behind the others
        #expect(Set(views.map { $0["a"] }).count == 1 && Set(views.map { $0["c"] }).count == 1)
        #expect(b.isClosed && !b.isBound)
        try await bench.finish()
    }

    /// "Save changes?" The window is back and everything beside it is as before, whatever the user has looked at meanwhile, or
    /// changed on another workspace. Its rules don't run again. The second time there is one more window.
    @Test(arguments: [(nil, []), (nil, ["workspace 3"]), (nil, ["workspace 3", "workspace 1"]), (nil, ["focus left"]),
                      (nil, ["workspace 3", "resize width +100"]), (.columns, ["workspace 3"])] as [(LayoutRecipe?, [String])])
    func aWindowThatDoesNotCloseIsBackInItsPlace(layout: LayoutRecipe?, meanwhile commands: [String]) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1"), ("d", "3"), ("e", "3")])
        let a = bench.windows[0], b = bench.windows[1]
        if let layout { workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .shaped(layout)]) }
        bench.click(a)
        try await bench.settle()
        b.refusesToClose = true
        for isAgain in [false, true] {
            if isAgain { bench.open("f") }
            try await bench.settle()
            bench.click(a)
            try await bench.settle()
            bench.command("resize width +100")
            try await bench.settle()
            bench.click(b)
            try await bench.settle()
            let before = view(bench)
            #expect(a.frame.width > b.frame.width + 100)
            bench.log.clear()
            bench.command("close")
            await bench.pass(50)
            #expect(view(bench) != before)
            for command in commands { bench.command(command) }
            try await bench.settle()
            #expect(globalFocus.workspace.name == (commands.last { $0.hasPrefix("workspace") }.map { String($0.suffix(1)) } ?? "1"))
            bench.command("workspace 1")
            try await bench.settle()
            #expect(view(bench) == before && b.nodeWorkspace?.name == "1" && !bench.log.has(.joined("b")))
        }
        try await bench.finish()
    }

    /// The same, but the user has changed something about the others by then, or another window has closed. That stays.
    @Test(arguments: ["resize width +200", "move right", "balance-sizes", "close"], [50, 200, 280])
    func aWindowThatDoesNotCloseUndoesNothing(meanwhile command: String, after time: Int) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "1"), ("d", "1")])
        let b = bench.windows[1]
        /// From left to right, and how much wider each is than the last one.
        func others() -> [String] {
            let row = bench.windows.filter { $0 !== b && !$0.isClosed }.sorted { $0.frame.minX < $1.frame.minX }
            return row.map { "\($0.label) \(Int(($0.frame.width - row.last!.frame.width).rounded()))" }
        }
        bench.click(bench.windows[0])
        try await bench.settle()
        bench.command("resize width +100")
        try await bench.settle()
        bench.click(b)
        try await bench.settle()
        let before = others(), width = b.frame.width
        b.refusesToClose = true
        bench.command("close")
        await bench.pass(time)
        if command == "close" { bench.click(bench.windows[3]) } // The one that got the keys wouldn't close: nobody has chosen it
        bench.command(command)
        await bench.pass(1)
        let changed = others()
        try await bench.settle()
        #expect(changed != before && others() == changed && abs(b.frame.width - width) <= 1, "\(before), then \(changed), then \(others())")
        try await bench.finish()
    }

    /// One shortcut for `close` and another workspace. The app asks whether to save, so the window has to go out of sight with
    /// the others, although nobody could ask it at first.
    @Test func aWindowThatDoesNotCloseHidesWithItsWorkspace() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "2")])
        let b = bench.windows[1]
        bench.click(b)
        try await bench.settle()
        let tiles = view(bench)
        b.refusesToClose = true
        bench.command("close")
        bench.command("workspace 2")
        await bench.pass(1000)
        #expect(b.isInCorner && b.nodeWorkspace?.name == "1" && b.lifeStatus == .alive && view(bench).keys.sorted() == ["c"])
        bench.command("workspace 1")
        try await bench.settle()
        #expect(view(bench) == tiles)
        try await bench.finish()
    }

    // MARK: What is a window

    /// The quick entry of Claude opens for a moment while the user goes from 1 to 2 to 3, because Option went down twice. It lies
    /// above everything, covers the display, takes the keyboard, and its app calls it an ordinary window. `openedBefore`: it has
    /// the same number each time. `hasMain`: on another workspace its app has a window that gets the keyboard when it closes.
    /// `pressesLater`: Option goes down after the last key too. WM_BENCH_STEP=1 tries every millisecond.
    @Test(arguments: [
        (0, false, false, false), (15, true, false, false), (130, true, false, true),
        (0, false, true, false), (0, true, true, true), (15, false, true, true), (15, true, true, false),
        (60, false, true, false), (130, false, true, true), (130, true, true, true), // It answers when the overlay has closed
    ]) func anOverlayInTheMiddleOfABurstLeavesNothingBehind(answersAfter: Int, openedBefore: Bool, hasMain: Bool, pressesLater: Bool) async throws {
        func burst(overlayAt moment: Int?) async throws -> [String] {
            let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2"), ("d", "3")] + (hasMain ? [("claude", "5")] : []))
            try await bench.show("4")
            bench.app("claude").answers = .after(answersAfter)
            var overlay: BenchWindow?
            func open() {
                overlay = overlay.map(bench.reopen) ?? bench.openOverlay("overlay", app: "claude")
                bench.clock.after(100) { bench.closeOverlay(overlay!) }
            }
            if openedBefore, moment != nil {
                FocusOwner.shared.pressed(isCommand: false)
                open()
                await bench.pass(2000)
            }
            for (index, workspace) in ["1", "2", "3"].enumerated() {
                bench.clock.after(index * 60) { FocusOwner.shared.pressed(isCommand: false) }
                bench.clock.after(index * 60 + 20) { bench.command("workspace \(workspace)") }
            }
            if let moment {
                bench.clock.after(moment, open)
                if pressesLater, moment > 180 { bench.clock.after(moment - 30) { FocusOwner.shared.pressed(isCommand: false) } }
            }
            var shown: [String] = []
            await bench.pass(1000) {
                let workspace = mainMonitorInfo.visibleWorkspace.name
                if shown.last != workspace { shown.append(workspace) }
            }
            try await bench.settle()
            #expect(!bench.log.has(.joined("overlay")) && !bench.log.has(.ask("overlay")), "It opened after \(moment ?? 0) ms\n\(bench.log.text)")
            let sizes = bench.log.all("sized").map(\.mark.who)
            let trees = Workspace.all.map { "\($0.name): \($0.rootTilingContainer.layoutDescription)" }
            let frames = bench.windows.filter { $0 !== overlay }.map { "\($0.label) \($0.frame)" }
            let focus = [globalFocus.windowOrNil, bench.mac.front].map { ($0 as? BenchWindow)?.label ?? "nobody" }
            try await bench.finish()
            return shown + sizes + trees + frames + focus
        }
        let alone = try await burst(overlayAt: nil)
        #expect(alone.starts(with: ["4", "1", "2", "3"]))
        for moment in stride(from: 0, through: 260, by: RandomSequencesTest.setting("WM_BENCH_STEP") ?? 7) {
            let with = try await burst(overlayAt: moment)
            #expect(with == alone, "It opened after \(moment) ms")
        }
    }

    /// Its app says each time that it is an ordinary window.
    @Test(arguments: [(-1, true), (0, true), (3, true), (4, false), (8, true), (25, false), (101, true), (103, false), (1000, false)])
    func aWindowAboveEverythingGetsNoPlace(layer: Int, getsPlace: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        let new = bench.open("new", app: "a", layer: layer)
        try await bench.settle()
        #expect((new.parent is TilingContainer) == getsPlace && (new.parent is MacosPopupWindowsContainer) == !getsPlace)
        #expect(bench["b"].frame.width == (getsPlace ? 640 : 960) && (globalFocus.windowOrNil === new) == getsPlace)
        try await bench.finish()
    }

    /// The layer counts as it is now, not as it was when somebody first asked for it.
    @Test func aWindowCanChangeItsLayer() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        let new = bench.open("new", app: "a", showsAfter: 25) // It goes up before it shows
        await bench.pass(5)
        new.layer = 1000
        await bench.pass(500)
        #expect(new.parent is MacosPopupWindowsContainer && !bench.log.has(.joined("new")) && !bench.log.has(.sized("b")))
        new.layer = 0
        bench.changeTitle(of: new)
        try await bench.settle()
        #expect(new.parent is TilingContainer && bench["b"].frame.width == 640 && globalFocus.windowOrNil === new, "\(bench.log.text)")
        try await bench.finish()
    }

    /// Its app tells of it before it can be seen. Until then the others keep their space.
    @Test(arguments: [0, 1, 25, 100, 280, 5000]) func aNewWindowGetsItsPlaceWhenItShows(after time: Int) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        let new = bench.open("new", app: "a", showsAfter: time), opened = bench.clock.now
        try await bench.until("it has a place") { new.nodeWorkspace != nil }
        let waited = bench.clock.now - opened
        #expect(time == 0 ? waited <= 1 : (min(time, 300) ... min(time, 300) + 10).contains(waited), "\(waited) ms")
        try await bench.settle()
        #expect(bench["b"].frame.width == 640 && globalFocus.windowOrNil === new)
        #expect(bench.log.inOrder(.joined("new"), .sized("b")) && bench.log.count(.sized("b")) == 1 && bench.log.count(.joined("new")) == 1)
        try await bench.finish()
    }

    /// Nobody will see it, so there is nothing to wait for.
    @Test func aWindowOfAHiddenAppIsTakenInAtOnce() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        config.automaticallyUnhideMacosHiddenApps = false
        bench.hide(bench.app("b"))
        try await bench.settle()
        let new = bench.open("new", app: "b", inFront: false), opened = bench.clock.now
        try await bench.until("it is known") { new.isBound && new.isNewSince == nil }
        #expect(bench.clock.now - opened <= 1)
        try await bench.settle()
        #expect(new.parent is MacosHiddenAppsWindowsContainer && bench["a"].frame.width == 1920)
        try await bench.finish()
    }

    /// It never shows, or only on a Space of its own, and the others keep their space.
    @Test(arguments: [MacosWindowNativeState.nativeMinimized, .nativeFullscreen], [0, 5000])
    func aWindowThatOpensMinimizedOrInFullscreenTakesNoPlace(state: MacosWindowNativeState, showsAfter: Int) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        let new = bench.open("new", app: "a", showsAfter: showsAfter, inFront: false)
        new.nativeState = state
        await bench.pass(1000)
        #expect(state == .nativeMinimized ? new.parent is MacosMinimizedWindowsContainer : new.inNativeSpace)
        #expect(!bench.log.has(.ask("new")) && !bench.log.has(.ask("b")))
        new.nativeState = .normal
        bench.changeTitle(of: new)
        try await bench.settle()
        #expect(new.parent is TilingContainer && bench["b"].frame.width == 640)
        try await bench.finish()
    }

    /// It closes while the engine still finds out what it is. An answer from before that must not bring it in, and neither must
    /// the end of the time in which it could have shown up.
    @Test(arguments: [(0, 0, 0 ... 60), (0, 10, 0 ... 110), (5000, 0, 200 ... 420)])
    func aWindowThatIsGoneAgainGetsNoPlace(showsAfter: Int, answersTravel: Int, moments: ClosedRange<Int>) async throws {
        for moment in moments where showsAfter == 0 || moment % 10 == 0 {
            let bench = try await makeBench([("a", "1"), ("b", "1")])
            bench.app("a").answers = .after(12)
            bench.app("a").answersTravel = answersTravel
            let new = bench.open("new", app: "a", showsAfter: showsAfter)
            await bench.pass(moment)
            let hadPlace = new.nodeWorkspace != nil
            bench.close(new)
            await bench.pass(1000)
            #expect(bench.log.has(.joined("new")) == hadPlace, "It closed after \(moment) ms\n\(bench.log.text)")
            #expect(hadPlace || !bench.log.has(.sized("b")), "It closed after \(moment) ms\n\(bench.log.text)")
            try await bench.settle()
            #expect(!new.isBound)
            try await bench.finish()
        }
    }

    /// The screen was locked, and the apps have their windows again. The first one brings back the tree of all, but not a window
    /// that lies above everything by now, or that doesn't show yet.
    @Test func theMemoryOfClosedWindowsTurnsNoPopupIntoATile() async throws {
        let bench = try await PassBench()
        for label in ["a", "b", "c"] { bench.window(label, on: "1") }
        try await bench.show("1")
        try await bench.lock()
        bench["b"].layer = 1000
        try await bench.unlock(["a", "b", "c"])
        #expect(bench["b"].parent is MacosPopupWindowsContainer && !bench.log.has(.joined("b")))
        #expect(bench["a"].frame.width == 960 && bench["c"].frame.minX == 960)
        try await bench.finish()
    }

    /// Overlays and menus close all the time. That is no moment to remember the others: until the screen is locked, the user goes
    /// on to other windows.
    @Test func aPopupThatClosesIsNoReasonToRememberTheOthers() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "2")])
        bench.click(bench["a"])
        try await bench.settle()
        let overlay = bench.openOverlay("overlay", app: "claude")
        await bench.pass(100)
        bench.closeOverlay(overlay)
        try await bench.settle()
        bench.click(bench["b"])
        try await bench.settle()
        try await bench.show("2")
        try await bench.lock()
        try await bench.unlock(["a", "b", "c"])
        #expect(Workspace.get(byName: "1").mostRecentWindowRecursive === bench["b"])
        try await bench.finish()
    }

    /// Many apps only hide the window that `close` closes, and show the same one again. It opens where the user is then, its
    /// rules run, and no display goes back to what it showed.
    @Test func aWindowClosedByCommandIsNewWhenItOpensAgain() async throws {
        let bench = try await PassBench(.sideBySide)
        for (label, name) in [("a", "1"), ("chat", "1"), ("b", "2"), ("c", "3"), ("d", "5")] { bench.window(label, on: name) }
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "5")) && bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        bench.refreshesFollow = true
        try await bench.show("1")
        func shown() -> [String] { globalSortedMonitorInfos.map(\.visibleWorkspace.name) }
        #expect(shown() == ["1", "2"])
        let chat = bench["chat"]
        chat.isKept = true
        bench.click(chat)
        try await bench.settle()
        bench.command("close")
        try await bench.settle()
        #expect(chat.isClosed && !chat.isBound)
        try await bench.show("5"); try await bench.show("3")
        #expect(shown() == ["3", "5"])
        config.onWindowDetected = [WindowDetectedCallback(rawRun: parseCommand("layout floating").cmdOrDie)]
        _ = bench.reopen(chat)
        try await bench.settle()
        #expect(shown() == ["3", "5"] && bench["chat"].nodeWorkspace?.name == "3" && bench["chat"].isFloating, "\(bench.log.text)")
        try await bench.finish()
    }

    // MARK: Windows that can't be read yet

    /// Its first read takes too long, or the mouse button is down, and nothing else happens afterwards.
    @Test func aWindowThatCanNotBeReadYetIsNotForgotten() async throws {
        let bench = try await makeBench([("a", "1")])
        let new = bench.open("new", app: "a", inFront: false)
        new.isUnread = true
        await bench.pass(2000)
        #expect(!new.isBound)
        new.isUnread = false
        try await bench.settle()
        #expect(new.isBound && RefreshOwner.shared.isAtRest)

        let dragged = bench.open("dragged", app: "a", inFront: false)
        dragged.isUnread = true
        await bench.pass(20)
        dragged.isUnread = false
        bench.refresh() // The mouse button goes up
        await bench.pass(0)
        #expect(dragged.isBound)
        try await bench.finish()
    }
}

// MARK: - Helpers

extension RefreshOwnerTest {
    /// Every window has been shown once, the first workspace shows, and nothing is under way.
    private func makeBench(_ windows: [(label: String, workspace: String)]) async throws -> PassBench {
        let bench = try await PassBench()
        for (label, workspace) in windows { bench.window(label, on: workspace) }
        bench.refreshesFollow = true
        for name in Set(windows.map(\.workspace)).sorted().reversed() { try await bench.show(name) }
        return bench
    }

    /// a, b and c are tiles on workspace 1. Twelve more apps have a window each on the others.
    private func fifteenApps() async throws -> PassBench {
        try await makeBench([("a", "1"), ("b", "1"), ("c", "1")] + (4 ... 15).map { ("w\($0)", "\($0 % 4 + 2)") })
    }

    /// The apps that were asked for their windows.
    private func reads(_ bench: PassBench) -> [String] { bench.log.all("read windows").map(\.mark.who) }

    /// Where the windows are that can be seen.
    private func view(_ bench: PassBench) -> [String: String] {
        let seen = bench.windows.filter { !$0.isClosed && !$0.isBackgroundTab && !$0.isInCorner }
        return Dictionary(uniqueKeysWithValues: seen.map { ($0.label, benchText($0.frame.topLeftCorner, $0.frame.size)) })
    }

    /// Everything the user gets to see from now on, each arrangement once.
    private func views(_ bench: PassBench, _ time: Int = 1000) async -> [[String: String]] {
        var views = [view(bench)]
        for _ in 0 ..< time {
            await bench.pass(1)
            let now = view(bench)
            if now != views.last { views.append(now) }
        }
        return views
    }
}
