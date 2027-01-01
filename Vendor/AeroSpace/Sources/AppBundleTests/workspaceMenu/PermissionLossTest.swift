@testable import AppBundle
import AppKit
import Common
import Testing

/// macOS takes the permission away while the engine runs, and gives it back: what becomes of the keys, the windows and the
/// tree, on the bench. When a session may begin is in WindowPermissionTest.
@MainActor
@Suite(.serializedGlobally)
struct PermissionLossTest {
    /// macOS can say so itself, or go on saying yes while every app refuses us.
    enum Loss: CaseIterable { case macOSSaysNo, everyAppRefuses }

    private func takeAway(_ bench: PassBench, _ loss: Loss = .macOSSaysNo) {
        if loss == .macOSSaysNo { bench.isAllowed = false }
        for app in bench.apps { app.isRefused = true }
    }

    private func giveBack(_ bench: PassBench) {
        bench.isAllowed = true
        for app in bench.apps { app.isRefused = false }
    }

    /// The host asks every two seconds as long as the answer is no.
    private func hostAsks(_ bench: PassBench, for seconds: Int = 10) async {
        for _ in 0 ... seconds / 2 {
            if WindowPermission.shared.mayRunForHost() { return }
            await bench.pass(2000)
        }
    }

    private func makeBench(_ windows: [(label: String, workspace: String)], floating: Set<String> = []) async throws -> PassBench {
        let bench = try await PassBench()
        for (label, workspace) in windows { bench.window(label, on: workspace, floating: floating.contains(label)) }
        bench.refreshesFollow = true
        for name in Set(windows.map(\.workspace)).sorted().reversed() { try await bench.show(name) }
        return bench
    }

    /// Visits every workspace, 1 at last, and returns where its windows are then.
    private func visit(_ bench: PassBench) async throws -> [String: CGRect] {
        var places: [String: CGRect] = [:]
        for name in Set(bench.windows.compactMap { $0.nodeWorkspace?.name }).sorted().reversed() {
            try await bench.show(name)
            for window in bench.windows where window.nodeWorkspace?.name == name { places[window.label] = window.frame.cgRect }
        }
        return places
    }

    // MARK: - Keys

    /// As the shipped ones. There, Esc also loads the config file again, which no test must do.
    private static let keys = """
        [mode.main.binding]
        alt-1 = 'workspace 1'
        alt-2 = 'workspace 2'
        alt-m = 'mode main'
        alt-shift-semicolon = 'mode service'
        [mode.service.binding]
        esc = 'mode main'
        r = ['flatten-workspace-tree', 'mode main']
        f = ['layout floating tiling', 'mode main']
        """
    private static let mainKeys: Set = ["alt-1", "alt-2", "alt-m", "alt-shift-semicolon"]

    private func load(_ text: String) async {
        let parsed = parseConfig(text)
        #expect(parsed.errors.isEmpty)
        config.modes = parsed.config.modes
        resetHotKeys()
        await activateMode_nonCancellable(activeMode)
    }

    enum Notice: CaseIterable { case byAKey, byTheHost, byAnApp, byRefusals }

    /// Esc, `r` and `f` belong to the mode, and no app gets them. Nobody is to find that out while nothing works.
    @Test(arguments: Notice.allCases) func theKeysOfAModeGoBackToTheApps(noticed notice: Notice) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        await load(Self.keys)
        TestKey.press("alt-shift-semicolon")
        try await bench.settle()
        #expect(activeMode == "service" && TestKey.taken == ["esc", "r", "f"])

        takeAway(bench, notice == .byRefusals ? .everyAppRefuses : .macOSSaysNo)
        switch notice {
            case .byAKey: TestKey.press("f")
            case .byTheHost: _ = WindowPermission.shared.mayRunForHost()
            case .byAnApp: bench.changeTitle(of: bench["a"])
            case .byRefusals: bench.refresh()
        }
        await bench.pass(100)
        #expect(activeMode == mainModeId && TestKey.taken == Self.mainKeys)
        #expect(bench["a"].parent is TilingContainer) // `f` has not run

        giveBack(bench)
        await hostAsks(bench)
        TestKey.press("alt-2")
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2" && !bench["b"].isInCorner && bench["a"].isInCorner)
        TestKey.press("alt-shift-semicolon")
        try await bench.settle()
        #expect(activeMode == "service")
        try await bench.finish()
    }

    /// The key that leaves a mode does so itself, and there is nothing to explain.
    @Test(arguments: Loss.allCases) func leavingAModeAlwaysWorks(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        var explained = 0
        workspaceMenuShortcutRefused = { explained += 1 }
        WindowPermission.shared.leaveMode = {}
        await load(Self.keys)
        TestKey.press("alt-shift-semicolon")
        try await bench.settle()
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(100)
        #expect(activeMode == "service" && WindowPermission.shared.isAway)
        TestKey.press("esc")
        await bench.pass(0)
        #expect(activeMode == mainModeId && TestKey.taken == Self.mainKeys && explained == 0)
        giveBack(bench)
        try await bench.finish()
    }

    @Test(arguments: Loss.allCases) func nobodyGetsIntoAModeMeanwhile(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        var explained = 0
        workspaceMenuShortcutRefused = { explained += 1 }
        await load(Self.keys)
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(100)
        TestKey.press("alt-shift-semicolon")
        await bench.pass(0)
        #expect(activeMode == mainModeId && TestKey.taken == Self.mainKeys && explained == 1)
        await activateMode_nonCancellable("service") // The config file was loaded again, for example
        #expect(activeMode == mainModeId && TestKey.taken == Self.mainKeys)
        // Each press has its answer, and the host decides how often it shows
        TestKey.press("alt-2")
        await bench.pass(0)
        #expect(globalFocus.workspace.name == "1" && explained == 2)
        TestKey.press("alt-m")
        await bench.pass(0)
        #expect(explained == 2)
        giveBack(bench)
        try await bench.finish()
    }

    /// The command line gets the reason, and an exit code that says that nothing happened.
    @Test func theCommandLineGetsTheReason() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        var explained = 0
        workspaceMenuShortcutRefused = { explained += 1 }
        takeAway(bench)
        for (raw, works) in [("workspace 2", false), ("mode service", false), ("mode main", true), ("workspace 2 || mode main", true), ("mode main && workspace 2", false)] {
            let result = try await send(raw, bench)
            #expect((result.exitCode.rawValue == 0) == works, "\(raw)")
            #expect(result.stderr == (raw == "mode main" ? [] : [WindowPermissionMissing().localizedDescription]), "\(raw)")
        }
        #expect(globalFocus.workspace.name == "1" && explained == 0) // Nobody pressed a key
        giveBack(bench)
        #expect(try await send("workspace 2", bench).exitCode.rawValue == 0)
        #expect(globalFocus.workspace.name == "2")
        try await bench.finish()
    }

    /// As the server runs it.
    private func send(_ raw: String, _ bench: PassBench) async throws -> CmdResult {
        let commands = parseCommand(raw).cmdOrDie, done = Signal()
        let session = Task { @MainActor in
            defer { done.fire() }
            return try await runCommandSession(.socketServer(commands.flatten()[0].args), .forceRun) { await commands.run(.defaultEnv, .emptyStdin) }
        }
        try await bench.until("\(raw) has run") { done.isFired }
        return try await session.value
    }

    /// Settings and the config file can change at any time. The new keys must work as soon as the permission is back.
    @Test(arguments: Loss.allCases) func aConfigThatChangedMeanwhileCounts(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "3")])
        await load(Self.keys)
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(100)
        // As ConfigFileWatcher
        try await runCommandSession(.configAutoReload, .forceRun) { await load(Self.keys.replacingOccurrences(of: "alt-2 = 'workspace 2'", with: "alt-3 = 'workspace 3'")) }
        #expect(TestKey.taken == ["alt-1", "alt-3", "alt-m", "alt-shift-semicolon"])
        giveBack(bench)
        await hostAsks(bench)
        TestKey.press("alt-3")
        try await bench.settle()
        #expect(globalFocus.workspace.name == "3" && !bench["c"].isInCorner && bench["a"].isInCorner)
        try await bench.finish()
    }

    /// Every command is one or the other, and a new one has to say which.
    @Test func whichCommandsNeedAWindow() {
        let need = [
            "arrange cascade", "balance-sizes", "close", "close-all-windows-but-current", "debug-windows", "flatten-workspace-tree", "focus left",
            "focus-back-and-forth", "focus-monitor next", "fullscreen", "join-with left", "layout tiles", "macos-native-fullscreen",
            "macos-native-minimize", "mode service", "move left", "move-mouse window-lazy-center", "move-node-to-monitor next",
            "move-node-to-workspace 1", "move-workspace-to-monitor next", "resize smart +10", "run-callback on-focus-changed", "split horizontal",
            "summon-workspace 1", "swap left", "window-mode tiling", "workspace 1", "workspace-back-and-forth",
        ]
        let needNone = [
            "config --config-path", "echo -- a", "enable off", "enable on", "enable toggle", "eval 'workspace 1'", "exec-and-forget open -a Safari", "false",
            "list-apps", "list-exec-env-vars", "list-modes", "list-monitors", "list-windows --all", "list-workspaces --all", "mode main",
            "reload-config", "test '%{workspace}' = 1", "test-not '%{workspace}' = 1", "trigger-binding --mode main alt-1", "true", "volume up",
        ]
        for (commands, expected) in [(need, true), (needNone, false)] {
            for raw in commands {
                guard case .cmd(let command) = parseCommand(raw) else { Issue.record("Can't parse \(raw)"); continue }
                #expect(command.flatten().map(\.needsWindows) == [expected], "\(raw)")
            }
        }
        let known = Set((need + needNone).map { String($0.prefix { $0 != " " }) })
        #expect(known.union(["subscribe"]) == Set(CmdKind.allCases.map(\.rawValue))) // That one is no command for the engine
    }

    // MARK: - Pausing

    /// The windows of the other workspaces can't come out while no app lets us move them. They do as soon as one can.
    @Test(arguments: Loss.allCases) func pausingWorksMeanwhile(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2")], floating: ["c"])
        let places = try await visit(bench)
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(100)
        #expect(try await send("enable off", bench).exitCode.rawValue == 0)
        #expect(!TrayMenuModel.shared.isEnabled && TestKey.taken.isEmpty && bench["b"].isInCorner)
        await bench.pass(60_000)
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench["b"].frame.cgRect == places["b"] && bench["c"].frame.cgRect == places["c"])
        #expect(!TrayMenuModel.shared.isEnabled)
        try await bench.finish()
    }

    /// Also if the pause began before. Nothing moves before the permission is back, and then everything does.
    @Test(arguments: Loss.allCases) func resumingWorksMeanwhile(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        _ = bench.pause()
        try await bench.settle()
        #expect(!bench["b"].isInCorner)
        takeAway(bench, loss)
        #expect(try await send("enable on", bench).exitCode.rawValue == 0)
        await bench.pass(60_000)
        #expect(TrayMenuModel.shared.isEnabled && !bench["b"].isInCorner)
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench["b"].isInCorner && !bench["a"].isInCorner)
        try await bench.finish()
    }

    // MARK: - Nobody is asked

    /// With a permission for chosen apps, every request to another one can bring up a question by macOS.
    @Test func noAppIsAskedWhileMacOSSaysNo() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "2"), ("d", "3"), ("e", "3")], floating: ["e"])
        await load(Self.keys)
        for app in bench.apps { app.answers = .after(5) }
        bench.command("workspace 2") // It goes away in the middle of this
        await bench.pass(7)
        bench.isAllowed = false // Every app would answer, but macOS might ask the user first
        _ = WindowPermission.shared.mayRunForHost()
        bench.log.clear()
        let asked = bench.apps.map(\.timesAsked)

        await bench.pass(2000)
        for key in ["alt-1", "alt-2", "alt-m", "alt-shift-semicolon"] { TestKey.press(key) }
        bench.click(bench["b"])
        await bench.pass(2000)
        bench.chooseApp(of: bench["c"])
        bench.refresh()
        bench["a"].movesItself(to: Point(x: 300, y: 300))
        let new = bench.open("new", app: "b"), other = bench.open("other", app: "f")
        await bench.pass(2000)
        bench.close(bench["d"])
        bench.minimize(bench["b"])
        bench.setDisplays(.sideBySide)
        await bench.pass(2000)
        bench.setDisplays(.one)
        bench.wake()
        mouseMoved(to: bench["c"].frame.center) { _ in Issue.record("Asked which window the pointer is over"); return .unknown }
        _ = await workspaceMenuFocusedWindowState()
        _ = await WindowPermission.shared.isConfirmed()
        _ = try await send("enable off", bench)
        _ = try await send("enable on", bench)
        await hostAsks(bench, for: 60)
        #expect(bench.apps.map(\.timesAsked) == asked + [0], "\(bench.log.text)")
        #expect(bench.log.all("ask focus").isEmpty && bench.log.all("read focus").isEmpty)

        // Nothing of that is forgotten
        bench.isAllowed = true
        await hostAsks(bench)
        try await bench.settle()
        #expect(new.parent is TilingContainer && other.parent is TilingContainer && !bench["d"].isBound)
        #expect(bench["b"].parent is MacosMinimizedWindowsContainer)
        let findings = RandomSequence.check(bench).filter { $0.who != "b" } // Out of the Dock's windows it knows nothing
        #expect(findings.isEmpty, "\(findings)\n\(bench.log.text)")
        try await bench.finish()
    }

    /// A window has become smaller in proportion, as all do in Mission Control. A moment later its app would be asked whether it
    /// really is, and the permission goes in between.
    @Test func noAppIsAskedForASizeEither() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        let window = bench["a"], slot = window.frame.cgRect
        await bench.pass(1000)
        bench.refresh() // It is at rest now, and the engine knows its size
        try await bench.settle()
        window.resizesItself(to: CGSize(width: slot.width * 0.75, height: slot.height * 0.75))
        window.refusesSizes = false
        try await bench.until("the engine has seen it") { SwitchDriver.shared.frame(of: window) == nil }
        bench.isAllowed = false
        _ = WindowPermission.shared.mayRunForHost()
        let asked = window.benchApp.timesAsked
        await bench.pass(5000)
        #expect(window.benchApp.timesAsked == asked)
        bench.isAllowed = true
        await hostAsks(bench)
        try await bench.settle()
        #expect(window.frame.cgRect == slot)
        try await bench.finish()
    }

    /// `list-windows` and the panel read the tree at any time.
    @Test func readingTheTreeWorksMeanwhile() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        takeAway(bench)
        bench.refresh()
        await bench.pass(100)
        let result = await parseCommand("list-windows --all --format %{window-id}").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.stdout.sorted() == bench.windows.map(\.windowId.description).sorted())
        giveBack(bench)
        try await bench.finish()
    }

    /// An app that lets us move its windows gets them back when the engine quits. The others keep them where they are, and
    /// nobody waits for that.
    @Test(arguments: [true, false]) func quittingBringsBackWhatItCan(hostNamesPlaces: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "3")])
        bench.isAllowed = false
        bench["c"].benchApp.isRefused = true
        _ = WindowPermission.shared.mayRunForHost()
        bench.quit(namesPlaces: hostNamesPlaces)
        #expect(!bench["b"].isInCorner && bench["c"].isInCorner)
        try await bench.finish()
    }

    /// If none does, the windows of the other workspaces stay in the corner. The next start with the permission finds them
    /// there, as after a crash, and brings each to its place.
    @Test(arguments: Loss.allCases) func theNextStartBringsBackWhatQuittingCouldNot(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2"), ("d", "3")])
        bench.command("layout floating --window-id \(bench["c"].windowId.rawId)")
        try await bench.settle()
        let places = try await visit(bench)
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(1000)
        let saved = bench.save()
        bench.quit()
        #expect(["b", "c", "d"].allSatisfy { bench[$0].isInCorner })

        giveBack(bench)
        try await bench.start(from: saved)
        #expect(globalFocus.workspace.name == "1" && ["b", "c", "d"].allSatisfy { bench[$0].isInCorner })
        for (name, labels) in [("2", ["b", "c"]), ("3", ["d"]), ("1", ["a"])] {
            try await bench.show(name)
            for label in labels { #expect(bench[label].frame.cgRect == places[label], "\(label)") }
        }
        bench.quit()
        #expect(bench.windows.allSatisfy { !$0.isInCorner })
        try await bench.finish()
    }

    // MARK: - Windows

    /// Only its own app refuses the move, and the others answer. So nobody notices, and nothing else happens afterwards.
    @Test(arguments: [false, true]) func aWindowWhoseAppRefusedComesOnceItAnswers(isFloating: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2")], floating: isFloating ? ["c"] : [])
        try await bench.show("2")
        let place = bench["c"].frame.cgRect
        try await bench.show("1")
        bench["c"].benchApp.isRefused = true
        bench.command("workspace 2")
        await bench.pass(60_000) // It has long been given up
        #expect(!bench["b"].isInCorner && bench["c"].isInCorner && !WindowPermission.shared.isAway)
        bench["c"].benchApp.isRefused = false
        bench.changeTitle(of: bench["c"])
        try await bench.settle()
        #expect(bench["c"].frame.cgRect == place)
        // It isn't in the corner by itself either, when it is shown the next time
        try await bench.show("1")
        try await bench.show("2")
        #expect(bench["c"].frame.cgRect == place)
        try await bench.finish()
    }

    /// It takes its new size in the corner, where nobody sees it, and comes back in one step. At first its app refused.
    @Test func aHiddenTileTakesItsSizeOnceItsAppAnswers() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2")])
        bench["b"].benchApp.isRefused = true
        bench.command("move-node-to-workspace --window-id \(bench["c"].windowId.rawId) 3")
        await bench.pass(5000)
        #expect(bench["b"].isInCorner && bench["b"].frame.width == 960)
        bench["b"].benchApp.isRefused = false
        try await bench.settle()
        #expect(bench["b"].isInCorner && bench["b"].frame.width == 1920)
        try await bench.finish()
    }

    /// What was there stays until the new windows are in view, however long the permission was away in between.
    @Test(arguments: Loss.allCases) func theOldWindowsStayUntilTheNewOnesAreThere(loss: Loss) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 2")
        await bench.pass(1)
        if loss == .macOSSaysNo { bench.isAllowed = false }
        await hostAsks(bench, for: 60)
        #expect(globalFocus.workspace.name == "2" && !bench["a"].isInCorner && bench["b"].isInCorner)
        bench["b"].benchApp.answers = .after(200)
        bench.log.clear()
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.log.inOrder(.moved("b"), .hide("a")), "\(bench.log.text)")
        #expect(bench["a"].isInCorner && !bench["b"].isInCorner)
        try await bench.finish()
    }

    /// The user takes WorkspaceMenu from the list and presses the key for 2 before anybody notices. The tree shows 2, and all
    /// its windows are still in the corner. With the permission back, the first answer is that System Settings has the focus,
    /// which is on 1. So 2 is hidden before its windows have come out, and the corner must not become their place.
    @Test(arguments: Loss.allCases, [false, true]) func theCornerIsNotTheirPlace(loss: Loss, settingsComeFirst: Bool) async throws {
        let bench = try await makeBench([("settings", "1"), ("a", "1"), ("b", "2"), ("c", "2")], floating: ["b", "c"])
        let places = try await visit(bench)
        bench.click(bench["settings"])
        try await bench.settle()
        takeAway(bench, loss)
        if loss == .macOSSaysNo { // Someone else's no comes a moment later
            bench.isAllowed = true
            bench.command("workspace 2")
            await bench.pass(1)
            bench.isAllowed = false
        } else {
            bench.command("workspace 2")
        }
        await bench.pass(1000)
        #expect(globalFocus.workspace.name == "2" && bench["b"].isInCorner && bench["c"].isInCorner)
        await hostAsks(bench, for: 60)

        if settingsComeFirst { bench.click(bench["settings"]) }
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        if settingsComeFirst { #expect(globalFocus.workspace.name == "1" && bench["b"].isInCorner) }
        try await bench.show("1")
        try await bench.show("2")
        for label in ["b", "c"] { #expect(bench[label].frame.cgRect == places[label], "\(label)") }
        try await bench.finish()
    }

    /// The app doesn't bring the window to the front that it was asked for, and comes with the one it had. That one is on a hidden
    /// workspace, and the user would go on typing into it. The app is asked after 100 ms and after 600, and then no more. The
    /// permission can be back at any time.
    @Test(arguments: Loss.allCases, [50, 300, 800, 60_000]) func theKeyboardGoesWhereItBelongsToo(loss: Loss, later: Int) async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("hidden", on: "2", app: "app"); bench.window("b", on: "3", app: "app")
        bench.refreshesFollow = true
        for name in ["3", "2", "1"] { try await bench.show(name) }
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 3")
        await bench.pass(1)
        if loss == .macOSSaysNo { bench.isAllowed = false }
        if later < 2000 { await bench.pass(later) } else { await hostAsks(bench, for: later / 1000) }
        #expect(globalFocus.windowOrNil === bench["b"] && bench.mac.front !== bench["b"])
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(globalFocus.windowOrNil === bench["b"] && bench.mac.front === bench["b"])
        try await bench.finish()
    }

    /// Only for its own app. Another one that answers again has nothing to do with it. `isBusy`: the user has pressed keys since, so
    /// macOS is asked first.
    @Test(arguments: [false, true]) func theKeyboardIsAskedForByItsOwnApp(isBusy: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "1")])
        bench["b"].benchApp.isRefused = true
        bench["c"].benchApp.isRefused = true
        bench["b"].benchApp.ignoresFocus = 2
        bench.command("workspace 2")
        await bench.pass(5000)
        #expect(bench.mac.front !== bench["b"] && FocusOwner.shared.requests.newest?.state == .missed)
        if isBusy { FocusOwner.shared.pressed(isCommand: true) }
        for (label, comes) in [("c", false), ("b", true)] {
            bench[label].benchApp.isRefused = false
            bench.changeTitle(of: bench[label])
            await bench.pass(5000)
            #expect((bench.mac.front === bench["b"]) == comes, "\(label)")
        }
        try await bench.finish()
    }

    /// The user has pressed keys since. macOS is asked first, also if the pass that the app's answer led to is already over.
    @Test func macOSIsAskedBeforeTheApp() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        bench["b"].benchApp.ignoresFocus = 2
        bench.command("workspace 2")
        await bench.pass(5000)
        #expect(FocusOwner.shared.requests.newest?.state == .missed)
        FocusOwner.shared.pressed(isCommand: true)
        FocusOwner.shared.tryAgain([bench["b"].app.pid])
        try await bench.settle()
        #expect(bench.mac.front === bench["b"])
        try await bench.finish()
    }

    /// It is asked for once more, unless the user has gone elsewhere since. Nobody hears of a click in our own panel, which opens
    /// System Settings.
    @Test(arguments: [true, false]) func theKeyboardStaysWhereTheUserWent(isHeard: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("settings", "1")], floating: ["settings"])
        bench.click(bench["a"])
        try await bench.settle()
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 2")
        await bench.pass(5000)
        #expect(globalFocus.workspace.name == "2" && WindowPermission.shared.isAway)
        bench.chooseApp(of: bench["settings"], isHeard: isHeard)
        await hostAsks(bench, for: 60)
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.mac.front === bench["settings"] && globalFocus.windowOrNil === bench["settings"] && globalFocus.workspace.name == "1", "\(bench.log.text)")
        try await bench.finish()
    }

    /// They chose an app with Cmd-Tab, but nobody could ask it for its window any more. Then they went on to another one (seed
    /// 24304).
    @Test func anOldChoiceIsOver() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "3")])
        takeAway(bench)
        bench.chooseApp(of: bench["b"])
        await hostAsks(bench, for: 10)
        bench.chooseApp(of: bench["c"], isHeard: false)
        await hostAsks(bench, for: 60)
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.mac.front === bench["c"] && globalFocus.windowOrNil === bench["c"] && globalFocus.workspace.name == "3", "\(bench.log.text)")
        try await bench.finish()
    }

    enum NewWindow: CaseIterable { case byAKey, clicked, openedBeforeAndClicked }

    /// The key for 2 did nothing, and the user goes on in a window that the engine doesn't know: a new one of the app that is
    /// still in front, or one that they had opened right before the key. The engine hears only that they clicked or pressed
    /// something. That window has the keyboard, and it joins them on 2.
    @Test(arguments: NewWindow.allCases) func theKeyboardStaysInANewWindowToo(_ kind: NewWindow) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        for app in bench.apps { app.answers = .after(40) }
        bench.app("other").answers = .after(40)
        if kind == .openedBeforeAndClicked { bench.open("new", app: "other") }
        bench.command("workspace 2")
        try await bench.until("the workspace changes") { globalFocus.workspace.name == "2" }
        takeAway(bench)
        await hostAsks(bench, for: 10)
        if kind == .byAKey { FocusOwner.shared.pressed(isCommand: true) } // Cmd-N
        if kind != .openedBeforeAndClicked { bench.open("new", app: "a") }
        let new = bench["new"]
        #expect(!new.isBound)
        await hostAsks(bench, for: 10)
        if kind != .byAKey { bench.click(new) }
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.mac.front === new && globalFocus.windowOrNil === new && globalFocus.workspace.name == "2", "\(bench.log.text)")
        #expect(bench["a"].isInCorner && !bench["b"].isInCorner)
        try await bench.finish()
    }

    /// They only click our panel or copy something, and the keyboard is still where it was. Then it has to go to 2 like the rest.
    @Test(arguments: Loss.allCases, [true, false]) func theKeyboardComesAlongIfTheUserDidNothing(loss: Loss, isClicked: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 2")
        await bench.pass(1)
        if loss == .macOSSaysNo { bench.isAllowed = false }
        bench["b"].benchApp.ignoresFocus = 2
        await hostAsks(bench, for: 10)
        if isClicked { FocusOwner.shared.clicked(nil) } else { FocusOwner.shared.pressed(isCommand: true) }
        await hostAsks(bench, for: 10)
        #expect(bench.mac.front === bench["a"])
        bench["b"].benchApp.ignoresFocus = 0
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.mac.front === bench["b"] && globalFocus.windowOrNil === bench["b"] && bench["a"].isInCorner, "\(bench.log.text)")
        try await bench.finish()
    }

    /// The windows of 1 are still there right after the key for 2, and the user clicks one of them. For a second that counts as
    /// meant for 2, as always. So the keyboard has to get there too, and not stay in a window that goes (seeds 6084 and 8080).
    @Test(arguments: [200, 60_000]) func aClickThatDoesNotCountTakesNoKeyboardAlong(later: Int) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "1")])
        bench.command("workspace 2")
        try await bench.until("b has the keyboard") { bench.mac.front === bench["b"] }
        takeAway(bench)
        bench.click(bench["c"])
        #expect(bench.mac.front === bench["c"])
        if later < 2000 { await bench.pass(later) } else { await hostAsks(bench, for: later / 1000) }
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench.mac.front === bench["b"] && globalFocus.windowOrNil === bench["b"], "\(bench.log.text)")
        try await bench.finish()
    }

    /// The app came with its other window. Then the user opened one of another app, which has the keyboard now, and presses the
    /// key for 3 once more before the engine knows that one. The focus is there already, but the keyboard isn't (seed 3081).
    @Test func theSameKeyOnceMoreGetsTheKeyboard() async throws {
        let bench = try await PassBench()
        bench.window("a", on: "1"); bench.window("hidden", on: "2", app: "app"); bench.window("b", on: "3", app: "app")
        bench.refreshesFollow = true
        for name in ["3", "2", "1"] { try await bench.show(name) }
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 3")
        try await bench.until("the app is in front") { bench.mac.front === bench["hidden"] }
        bench.isAllowed = false
        await hostAsks(bench, for: 10)
        let new = bench.open("new")
        await hostAsks(bench, for: 10)
        for app in bench.apps { app.answers = .after(40) }
        giveBack(bench)
        await hostAsks(bench)
        #expect(!new.isBound && bench.mac.front === new)
        bench.command("workspace 3")
        try await bench.settle()
        #expect(globalFocus.windowOrNil === bench["b"] && bench.mac.front === bench["b"], "\(bench.log.text)")
        try await bench.finish()
    }

    /// It takes a long time, and the user goes on working: with the windows of the workspace that was visible. Perhaps their apps
    /// say nothing about that, not even afterwards.
    @Test(arguments: Loss.allCases, [false, true]) func windowsThatTheUserMovedMeanwhileStayThere(loss: Loss, areMute: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1"), ("c", "2")], floating: ["b", "c"])
        bench.refusingAppsAreMute = areMute
        let slot = bench["a"].frame.cgRect
        try await bench.show("2")
        let hidden = bench["c"].frame.cgRect
        try await bench.show("1")
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(1000)
        let place = Point(x: 700, y: 400)
        bench["b"].movesItself(to: place)
        bench["a"].movesItself(to: Point(x: 200, y: 200)) // A tile has its place
        bench["a"].resizesItself(to: CGSize(width: slot.width / 2, height: slot.height / 2)) // It might also be Mission Control
        bench["a"].refusesSizes = false
        await hostAsks(bench, for: 60)
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(bench["b"].frame.topLeftCorner == place && bench["a"].frame.cgRect == slot && bench["c"].isInCorner)
        try await bench.show("2")
        #expect(bench["c"].frame.cgRect == hidden)
        try await bench.show("1")
        #expect(bench["b"].frame.topLeftCorner == place)
        try await bench.finish()
    }

    /// The permission returns while the app is too slow to say so. Everything else is in order long before it answers.
    @Test func aSlowAppGetsItsWindowsBackToo() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("c", "2")], floating: ["c"])
        try await bench.show("2")
        let place = bench["c"].frame.cgRect
        try await bench.show("1")
        let slow = bench["c"].benchApp
        takeAway(bench, .everyAppRefuses)
        bench.command("workspace 2")
        await bench.pass(1)
        bench.isAllowed = false
        await bench.pass(1000)
        slow.answers = .held
        giveBack(bench)
        await hostAsks(bench)
        await bench.pass(5000)
        #expect(!bench["b"].isInCorner && bench["c"].isInCorner)
        slow.answers = .after(0)
        try await bench.settle()
        #expect(bench["c"].frame.cgRect == place)
        try await bench.finish()
    }

    /// The permission goes after the key and before the windows. What lies over the switch must not wait for them: neither
    /// the pictures nor the blur.
    @Test(arguments: [true, false]) func whatCoversASwitchGoesAllTheSame(withPictures: Bool) async throws {
        let host = FakeHost([1: CGRect(x: 0, y: 25, width: 1920, height: 1055)]), blur = FakeBlur()
        SwitchMotion.style = .slide
        let bench = try await PassBench(motion: { $0.makeMotion(host: host, blur: blur) })
        (host.liftsAtOnce, host.mood) = (true, withPictures ? .agrees : .refuses)
        bench.window("a", on: "1"); bench.window("b", on: "2")
        bench.refreshesFollow = true
        try await bench.show("1")
        await bench.pass(3000) // No slides right after the displays have changed
        for app in bench.apps { app.answers = .after(30) }
        func isCovered() -> Bool { host.isCovered(1) || blur.log.last == "press 1" }
        bench.command("workspace 2")
        try await bench.until("something lies over the switch") { isCovered() }
        #expect(host.isCovered(1) == withPictures)
        takeAway(bench)
        await bench.pass(SwitchOwner.Limit.hide + 100)
        #expect(!isCovered() && bench["b"].isInCorner)

        for app in bench.apps { app.answers = .after(0) }
        giveBack(bench)
        await hostAsks(bench)
        try await bench.settle()
        #expect(!isCovered() && bench["a"].isInCorner && !bench["b"].isInCorner)
        try await bench.finish()
    }

    // MARK: - Apps and windows that come meanwhile

    /// System Settings, for example, which the guide opens. It refused every request so far, for two minutes.
    @Test(arguments: Loss.allCases, [false, true]) func anAppOpenedMeanwhileGetsItsPlaceRightAfterwards(loss: Loss, areMute: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2")])
        bench.refusingAppsAreMute = areMute
        takeAway(bench, loss)
        bench.refresh()
        await bench.pass(1000)
        bench.app("new").isRefused = true
        let new = bench.open("new")
        await hostAsks(bench, for: 120)
        #expect(!new.isBound)
        giveBack(bench)
        await hostAsks(bench)
        #expect(!WindowPermission.shared.isAway)
        await bench.pass(200) // Nobody has clicked or changed the app
        #expect(new.parent is TilingContainer && bench["a"].frame.width == 960 && new.frame.width == 960, "\(bench.log.text)")
        try await bench.finish()
    }

    /// An app that has just been opened may not be ready for us. Nothing says when it is.
    @Test func anAppThatRefusedOnceIsAskedAgain() async throws {
        let bench = try await makeBench([("a", "1")])
        bench.app("new").isRefused = true
        let new = bench.open("new")
        await bench.pass(20)
        #expect(!new.isBound && RefusedApps.shared.all == [new.app.pid])
        new.benchApp.isRefused = false
        try await bench.settle()
        #expect(new.parent is TilingContainer && bench["a"].frame.width == 960 && RefusedApps.shared.all.isEmpty)
        try await bench.finish()
    }

    /// It comes back from the Dock, and its app is too slow to say so. Nothing else happens afterwards.
    @Test(arguments: [false, true]) func aWindowWithoutAnAnswerStaysAndIsAskedAboutAgain(isMinimized: Bool) async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        if isMinimized {
            bench.minimize(bench["b"])
        } else {
            bench["b"].nativeState = .nativeFullscreen
            bench.changeTitle(of: bench["b"])
        }
        try await bench.settle()
        func isAway() -> Bool { isMinimized ? bench["b"].parent is MacosMinimizedWindowsContainer : bench["b"].inNativeSpace }
        #expect(isAway() && bench["a"].frame.width == 1920)

        bench["b"].hidesNativeState = true
        bench.changeTitle(of: bench["b"])
        await bench.pass(300)
        #expect(isAway() && bench["a"].frame.width == 1920) // It says nothing, so nothing is known
        bench["b"].nativeState = .normal
        bench.changeTitle(of: bench["b"])
        await bench.pass(300)
        #expect(isAway())
        bench["b"].hidesNativeState = false
        try await bench.settle()
        #expect(bench["b"].parent is TilingContainer && bench["a"].frame.width == 960)
        try await bench.finish()
    }

    /// Whether an app is hidden, macOS says itself.
    @Test func anAppThatSaysNothingCanBeHiddenAllTheSame() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "1")])
        config.automaticallyUnhideMacosHiddenApps = false
        bench["b"].hidesNativeState = true
        bench.hide(bench["b"].benchApp)
        await bench.pass(300)
        #expect(bench["b"].parent is MacosHiddenAppsWindowsContainer && bench["a"].frame.width == 1920)
        bench.hide(bench["b"].benchApp, false)
        bench.changeTitle(of: bench["b"])
        await bench.pass(300)
        #expect(bench["b"].parent is TilingContainer && bench["a"].frame.width == 960)
        bench["b"].hidesNativeState = false
        try await bench.finish()
    }

    /// One app hangs while all others refuse. The tree must not go on without the screen.
    @Test func anAppThatHangsDoesNotKeepCommandsGoing() async throws {
        let bench = try await makeBench([("a", "1"), ("b", "2"), ("hangs", "2")])
        bench["hangs"].benchApp.answers = .held
        for label in ["a", "b"] { bench[label].benchApp.isRefused = true }
        bench.refresh()
        await bench.pass(1500)
        let session = bench.command("workspace 2")
        await bench.pass(100)
        #expect(session.error is WindowPermissionMissing && globalFocus.workspace.name == "1")
        for label in ["a", "b"] { bench[label].benchApp.isRefused = false }
        await hostAsks(bench)
        bench.command("workspace 2")
        await bench.pass(100)
        #expect(globalFocus.workspace.name == "2" && !bench["b"].isInCorner)
        try await bench.finish()
    }

    // MARK: - Any order

    /// It goes and returns at any moment, in both ways, for all apps or for one, while the user and the apps go on. In every second
    /// sequence, apps that refuse us tell nothing either. A moment after the last return everything is where it belongs, as if it
    /// had never been away. WM_LOSS_SEQUENCES sets how many run, and WM_LOSS_FIRST the first.
    @Test func theEngineCatchesUpWhateverHappensMeanwhile() async throws {
        let first = RandomSequencesTest.setting("WM_LOSS_FIRST") ?? 1
        for seed in first ..< first + (RandomSequencesTest.setting("WM_LOSS_SEQUENCES") ?? 40) {
            var random = BenchRandom(seed: UInt64(seed)), steps: [String] = []
            let bench = try await PassBench()
            bench.refusingAppsAreMute = seed % 2 == 0
            for index in 0 ..< 8 { bench.window("w\(index)", on: "\(index % 4 + 1)", app: "app\(index % 5)", floating: index % 4 == 1) }
            let places = bench.windows.filter(\.isFloating).map { ($0, $0.frame.cgRect) }
            bench.refreshesFollow = true
            for number in (1 ... 4).reversed() { try await bench.show("\(number)") }
            for app in bench.apps {
                app.comesToFrontAfter = random.pick([0, 10, 30])
                app.answers = .after(random.pick([0, 0, 5, 40]))
            }
            func step() {
                let windows = bench.windows.filter { !$0.isClosed && !$0.isInCorner }, app = random.pick(bench.apps)
                switch random.number(0 ... 19) {
                    case 0 ... 6:
                        let command = "workspace \(random.number(1 ... 4))"
                        steps.append(command)
                        bench.command(command)
                    case 7 ... 8: steps.append("macOS says no"); takeAway(bench)
                    case 9: steps.append("macOS says no, the apps would answer"); bench.isAllowed = false
                    case 10: steps.append("every app refuses"); takeAway(bench, .everyAppRefuses)
                    case 11: steps.append("\(app.name!) refuses"); app.isRefused = true
                    case 12: steps.append("\(app.name!) doesn't refuse"); app.isRefused = false
                    case 13 ... 14: steps.append("it is back"); giveBack(bench)
                    case 15: if let window = windows.randomElement(using: &random) { steps.append("click \(window)"); bench.click(window) }
                    case 16: steps.append("new window in \(app.name!)"); bench.open("n\(steps.count)", app: app.name)
                    case 17: if windows.count > 3, let window = windows.randomElement(using: &random), !window.isFloating { steps.append("close \(window)"); bench.close(window) }
                    case 18: steps.append("the host asks"); _ = WindowPermission.shared.mayRunForHost()
                    default: steps.append("refresh"); bench.refresh()
                }
            }
            for _ in 0 ..< 40 {
                step()
                let time = random.pick([0, 5, 20, 60, 200, 600, 3000])
                steps.append("\(time) ms")
                await bench.pass(time)
            }
            giveBack(bench)
            for app in bench.apps { app.answers = .after(0) }
            await hostAsks(bench)
            bench.refresh()
            do { try await bench.settle() } catch {
                Issue.record("Seed \(seed): \(steps.joined(separator: "; "))")
                throw error
            }
            let findings = RandomSequence.check(bench)
            #expect(findings.isEmpty, "Seed \(seed): \(findings)\n\(steps.joined(separator: "; "))\n\(bench.log.text)")
            for number in 1 ... 4 {
                try await bench.show("\(number)")
                for (window, place) in places where window.nodeWorkspace?.name == "\(number)" {
                    #expect(window.frame.cgRect == place, "Seed \(seed): \(window)\n\(steps.joined(separator: "; "))")
                }
            }
            try await bench.finish()
        }
    }
}
