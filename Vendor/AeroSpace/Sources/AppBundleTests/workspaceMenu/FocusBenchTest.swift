@testable import AppBundle
import AppKit
import Common
import Testing

/// Who has the focus after quick keys, late apps, clicks and Cmd-Tab, on the bench. The rules without the engine around
/// them are in `FocusRequestsTest`.
@MainActor
@Suite(.serializedGlobally)
struct FocusBenchTest {
    /// One window on each workspace, all visited once, the last one showing. What macOS reports starts refreshes.
    private func bench(_ names: [String], _ displays: [BenchDisplay] = .one) async throws -> PassBench {
        let bench = try await PassBench(displays)
        for name in names { bench.window("w\(name)", on: name) }
        for name in names { try await bench.show(name) }
        bench.refreshesFollow = true
        return bench
    }

    private func press(_ names: [String], every gap: Int, _ bench: PassBench) async {
        for name in names { bench.command("workspace \(name)"); await bench.pass(gap) }
    }

    private func expectEnd(_ name: String, _ bench: PassBench, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let model = globalFocus.workspace.name, front = bench.mac.front?.label
        #expect(model == name && front == "w\(name)", "\(what): the model is on \(model), \(front ?? "nothing") is in front\n\(bench.log.text)", sourceLocation: sourceLocation)
    }

    private static let bursts: [(keys: [String], gap: Int)] = [
        (["4", "3", "2", "1", "9"], 40), (["1", "2", "3"], 40), (["1", "2", "1"], 40), (["1", "2", "3"], 120), (["1", "2", "1"], 60),
    ]
    private static let delays = [0, 5, 20, 39, 40, 41, 60, 100, 160, 250, 400, 499, 500, 501, 700, 959, 1000]

    // MARK: - The last key wins

    @Test func anyAppOfABurstComesLate() async throws {
        for (keys, gap) in Self.bursts {
            let others = Set(keys).union(["5"]).sorted()
            for late in Set(keys).sorted() {
                for delay in Self.delays {
                    let bench = try await bench(others)
                    bench.app("w\(late)").comesToFrontAfter = delay
                    await press(keys, every: gap, bench)
                    try await bench.settle()
                    expectEnd(keys.last!, bench, "\(keys) every \(gap) ms, the app of \(late) comes \(delay) ms late")
                    try await bench.finish()
                }
            }
        }
    }

    @Test func allAppsOfABurstComeLateInAnyOrder() async throws {
        var random = BenchRandom(seed: 1)
        for _ in 0 ..< 60 {
            let (keys, gap) = random.pick(Self.bursts)
            let bench = try await bench(Set(keys).union(["5"]).sorted())
            var text = "\(keys) every \(gap) ms"
            for key in Set(keys).sorted() {
                let app = bench.app("w\(key)")
                app.comesToFrontAfter = random.number(0 ... 1000)
                app.answers = .after(random.pick([0, 0, 15, 80, 150]))
                text += ", w\(key) comes after \(app.comesToFrontAfter) and answers in \(app.answers)"
            }
            await press(keys, every: gap, bench)
            try await bench.settle()
            expectEnd(keys.last!, bench, text)
            try await bench.finish()
        }
    }

    /// Bench seeds 4, 24, 28 …: an older command still waits for a slow app when a newer one is through.
    @Test(arguments: ["focus-monitor --wrap-around next", "move-node-to-workspace --focus-follows-window 2", "focus left"])
    func anOlderCommandThatWaitsLongerDoesNotDecide(_ older: String) async throws {
        let bench = try await bench(["4", "2", "1"], .sideBySide)
        bench.window("beside", on: "1")
        try await bench.show("1")
        let front = bench.mac.front!
        front.benchApp.answers = .held
        bench.command(older)
        await bench.pass(5)
        bench.command("workspace 4")
        try await bench.until("the newer one is through") { globalFocus.workspace.name == "4" }
        #expect(!bench.log.has(.runs(older)))
        front.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(bench.log.inOrder(.runs("workspace 4"), .runs(older)))
        expectEnd("4", bench, older)
        // What it does apart from that, it does to the window it was meant for
        if older.hasPrefix("move") { #expect(front.nodeWorkspace?.name == "2") }
        #expect(bench.windows[0].nodeWorkspace?.name == "4")
        try await bench.finish()
    }

    @Test func aCommandForTheWorkspaceInFrontAlsoDecides() async throws {
        let bench = try await bench(["2", "1"], .sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.show("1")
        bench.app("w1").answers = .held
        bench.command("focus-monitor --wrap-around next")
        await bench.pass(5)
        bench.command("workspace 1") // Changes its mind
        await bench.pass(100)
        bench.app("w1").answers = .after(0)
        try await bench.settle()
        expectEnd("1", bench, "stayed")
        try await bench.finish()
    }

    // MARK: - A silent app in front

    @Test func aSilentAppInFrontDoesNotHoldUpASwitch() async throws {
        let bench = try await bench(["2", "3", "1"])
        bench.app("w1").answers = .held
        for name in ["2", "3"] {
            let key = bench.clock.now
            bench.command("workspace \(name)")
            try await bench.until("the command runs") { bench.log.has(.runs("workspace \(name)")) }
            #expect(bench.clock.now - key <= 20)
        }
        try await bench.until("the new window has the focus") { bench.mac.front?.label == "w3" }
        #expect(bench.windows[1].frame.minX == 0)
        bench.app("w1").answers = .after(0) // The answers to all the questions come only now
        try await bench.settle()
        expectEnd("3", bench, "w1 was silent")
        try await bench.finish()
    }

    /// The engine has never heard of the window in front, because its app didn't answer.
    @Test func whatWasInFrontUnheardOfDoesNotPullBack() async throws {
        let bench = try await bench(["2", "3", "1"])
        let two = bench.windows[0]
        two.benchApp.answers = .held
        bench.chooseApp(of: two)
        await bench.pass(30)
        #expect(globalFocus.workspace.name == "1")
        bench.app("w3").comesToFrontAfter = 200
        bench.command("workspace 3")
        await bench.pass(60)
        two.benchApp.answers = .after(0)
        try await bench.settle()
        expectEnd("3", bench, "w2 was in front")
        try await bench.finish()
    }

    // MARK: - Lost requests

    @Test func anAppThatDoesNotComeIsAskedOnceMore() async throws {
        let bench = try await bench(["2", "1"])
        bench.app("w2").ignoresFocus = 1
        bench.command("workspace 2")
        try await bench.settle()
        #expect(bench.log.count(.askFocus("w2")) == 2)
        expectEnd("2", bench, "the first request was lost")
        try await bench.finish()
    }

    /// What the user sees is what the user asked for. Going back would be one more change that nobody wants.
    @Test func anAppThatNeverComesDoesNotChangeTheWorkspaceAgain() async throws {
        let bench = try await bench(["2", "1"])
        bench.app("w2").ignoresFocus = 10
        bench.command("workspace 2")
        try await bench.settle()
        #expect(bench.log.count(.askFocus("w2")) == 2 && globalFocus.workspace.name == "2")
        bench.chooseApp(of: bench.windows[0]) // The user helps it
        try await bench.settle()
        expectEnd("2", bench, "w2 came after all")
        try await bench.finish()
    }

    @Test func theTargetClosesBeforeItIsAsked() async throws {
        let bench = try await bench(["2", "1"])
        let next = bench.window("next", on: "2"), target = bench.windows[0]
        #expect(target.focusWindow())
        try await bench.show("1")
        #expect(Workspace.get(byName: "2").toLiveFocus().windowOrNil === target)
        target.benchApp.answers = .held
        bench.command("workspace 2")
        await bench.pass(30)
        #expect(!bench.log.has(.askFocus("w2")))
        target.benchApp.answers = .after(0) // As long as it hangs, it closes nothing
        bench.close(target)
        try await bench.until("the next window has it") { bench.mac.front === next }
        try await bench.settle()
        #expect(globalFocus.windowOrNil === next && bench.mac.front === next, "\(bench.log.text)")
        try await bench.finish()
    }

    // MARK: - What an overtaken command does besides

    /// It was meant for the window that had the focus when its key was pressed.
    @Test(arguments: ["close", "move-node-to-workspace 5"])
    func anOvertakenCommandWorksOnItsOwnWindow(_ command: String) async throws {
        let bench = try await bench(["2", "1"])
        let one = bench.windows[1], two = bench.windows[0]
        one.benchApp.answers = .held
        bench.command(command)
        await bench.pass(5)
        bench.command("workspace 2")
        try await bench.until("the newer one is through") { globalFocus.workspace.name == "2" }
        one.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(!two.isClosed && two.nodeWorkspace?.name == "2" && (one.isClosed || one.nodeWorkspace?.name == "5"), "\(bench.log.text)")
        expectEnd("2", bench, command)
        try await bench.finish()
    }

    @Test func everyStepToTheNextWorkspaceCounts() async throws {
        let bench = try await bench(["2", "3", "4", "1"])
        bench.app("w1").answers = .held
        bench.app("w2").comesToFrontAfter = 300
        for _ in 0 ..< 3 { bench.command("workspace next"); await bench.pass(40) }
        bench.app("w1").answers = .after(0)
        try await bench.settle()
        expectEnd("4", bench, "three steps")
        try await bench.finish()
    }

    /// `close` with its app silent, and a click before it gets there.
    @Test func aClickAfterACloseIsNotUndone() async throws {
        let bench = try await bench(["2", "1"], .sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.onePass()
        let one = bench.windows[1], two = bench.windows[0]
        one.benchApp.answers = .held
        bench.command("close")
        await bench.pass(5)
        bench.click(two)
        await bench.pass(5)
        one.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(one.isClosed && !two.isClosed, "\(bench.log.text)")
        expectEnd("2", bench, "clicked")
        try await bench.finish()
    }

    // MARK: - Windows that end

    /// Cmd-Q on the only window of a workspace: macOS goes to an app on another one.
    @Test func macOSDoesNotPickTheWorkspaceAfterAQuit() async throws {
        let bench = try await bench(["7", "3"])
        bench.log.clear()
        bench.close(bench.windows[1], quits: true)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "3" && bench.mac.isDesktop, "\(bench.log.text)")
        #expect(!bench.log.has(.ask("w7"))) // Never shown
        try await bench.finish()
    }

    /// Cmd-M: macOS goes to an app on another workspace. The next window here gets the keyboard, or the empty desktop does.
    @Test func theNextWindowHasTheKeyboardAfterOneIsMinimized() async throws {
        for isAlone in [true, false] {
            let bench = try await bench(["7", "3"])
            if !isAlone { bench.window("beside", on: "3") }
            bench.minimize(bench.windows[1])
            try await bench.settle()
            #expect(globalFocus.workspace.name == "3" && bench.mac.front?.label == (isAlone ? nil : "beside") && bench.mac.isDesktop == isAlone, "\(bench.log.text)")
            bench.close(bench.windows[1])
            try await bench.settle()
            try await bench.finish()
        }
    }

    /// Cmd-W, and the key for another workspace while the window is still closing.
    @Test func aWindowThatClosesAfterASwitchDoesNotPullBack() async throws {
        for delay in [0, 100, 600, 1200] {
            let bench = try await bench(["3", "1"])
            bench.window("beside", on: "1")
            bench.command("workspace 3")
            await bench.pass(delay)
            bench.close(bench.windows[1])
            try await bench.settle()
            expectEnd("3", bench, "closed after \(delay) ms")
            try await bench.finish()
        }
    }

    /// The same app has a window on another workspace, and macOS gives it the keyboard.
    @Test func theOtherWindowOfTheClosedOnesAppIsNotFollowed() async throws {
        let bench = try await PassBench()
        let three = bench.window("three", on: "3", app: "a"), seven = bench.window("seven", on: "7", app: "a")
        try await bench.show("3"); try await bench.show("7")
        bench.refreshesFollow = true
        bench.close(seven)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "7" && bench.mac.isDesktop, "\(bench.log.text)")
        bench.chooseApp(of: three) // The user means it
        try await bench.settle()
        #expect(globalFocus.windowOrNil === three && bench.mac.front === three, "\(bench.log.text)")
        try await bench.finish()
    }

    // MARK: - Slow and doubtful apps

    @Test func aHeldAppComesToTheFrontWithoutItsWindow() async throws {
        let bench = try await bench(["2", "1"], .sideBySide)
        try await bench.show("1")
        bench.app("w2").answers = .held
        bench.command("workspace 2")
        try await bench.until("it is asked") { bench.log.has(.askFocus("w2")) }
        let asked = bench.clock.now
        try await bench.until("it is in front") { bench.mac.front?.label == "w2" }
        #expect(bench.clock.now - asked <= 100)
        bench.app("w2").answers = .after(0)
        try await bench.settle()
        expectEnd("2", bench, "held")
        try await bench.finish()
    }

    /// One app with windows on two workspaces, 80 ms for each answer.
    @Test func theRightWindowOfAnAppWithTwo() async throws {
        let bench = try await PassBench()
        bench.window("w1", on: "1")
        let two = bench.window("x2", on: "2", app: "x"), three = bench.window("x3", on: "3", app: "x")
        for name in ["2", "3", "1"] { try await bench.show(name) }
        bench.refreshesFollow = true
        bench.app("x").answers = .after(80)
        await press(["2", "1", "3"], every: 40, bench)
        try await bench.settle()
        #expect(globalFocus.windowOrNil === three && bench.mac.front === three && two.nodeWorkspace?.name == "2", "\(bench.log.text)")
        try await bench.finish()
    }

    // MARK: - Panels, callbacks, the mouse

    @Test func theKeyForTheCurrentWorkspaceBringsItsWindowBack() async throws {
        let bench = try await bench(["2", "1"])
        bench.mac.openPanel()
        bench.refresh()
        try await bench.settle()
        bench.log.clear()
        bench.command("list-windows --all")
        try await bench.settle()
        #expect(!bench.log.has(.askFocus("w1")))
        bench.command("workspace 1")
        try await bench.settle()
        expectEnd("1", bench, "a panel was open")
        try await bench.finish()
    }

    /// The callback waits for a slow window, and the user goes on.
    @Test func whatACallbackDoesIsOlderThanTheNextKey() async throws {
        let bench = try await bench(["2", "3", "1"])
        bench.app("w2").answers = .after(300)
        config.onFocusChanged = parseCommand("layout floating tiling && focus --window-id 1").cmdOrDie
        bench.command("workspace 2")
        await bench.pass(50)
        config.onFocusChanged = .empty
        bench.command("workspace 3")
        try await bench.settle()
        expectEnd("3", bench, "the callback came later")
        try await bench.finish()
    }

    @Test func aHoverThatStartedBeforeAKeyIsOlder() async throws {
        let bench = try await bench(["2", "3", "1"], .sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.onePass()
        let number = FocusOwner.shared.nextRead() // The mouse moves
        bench.command("workspace 3")
        await bench.pass(50)
        FocusTurn.$cause.withValue(number) { _ = bench.session("mouse", .focusFollowsMouse) { _ = bench.windows[0].focusWindow() } }
        try await bench.settle()
        expectEnd("3", bench, "the mouse was over 2")
        try await bench.finish()
    }

    @Test func aCanceledPassSendsItsFocusOnce() async throws {
        let bench = try await bench(["2", "1"])
        bench.app("w2").answers = .held
        let session = bench.command("workspace 2")
        await bench.pass(30)
        #expect(!bench.log.has(.askFocus("w2")))
        session.cancel()
        await bench.pass(70)
        #expect(bench.log.count(.askFocus("w2")) == 1)
        bench.app("w2").answers = .after(0)
        try await bench.settle()
        #expect(bench.log.count(.askFocus("w2")) == 1)
        expectEnd("2", bench, "canceled")
        try await bench.finish()
    }

    @Test func aLateAppDoesNotPullBackFromAnEmptyDesktop() async throws {
        for delay in [0, 100, 1000] {
            let bench = try await bench(["2", "1"])
            bench.app("w2").comesToFrontAfter = delay
            await press(["2", "8"], every: 40, bench)
            try await bench.settle()
            #expect(globalFocus.workspace.name == "8" && globalFocus.windowOrNil == nil && bench.mac.isDesktop, "\(delay)")
            bench.command("workspace 1")
            try await bench.settle()
            expectEnd("1", bench, "back from the empty desktop")
            try await bench.finish()
        }
    }

    // MARK: - An empty workspace

    @Test func theLastKeyWinsOnAnEmptyWorkspace() async throws {
        for late in ["w4", "w3", "w2", "w1", "desktop"] {
            for delay in Self.delays {
                let bench = try await bench(["2", "3", "4", "1"])
                if late == "desktop" { bench.mac.desktopComesAfter = delay } else { bench.app(late).comesToFrontAfter = delay }
                await press(["4", "3", "2", "1", "9"], every: 40, bench)
                try await bench.settle()
                #expect(globalFocus.workspace.name == "9" && bench.mac.isDesktop, "\(late) comes \(delay) ms late\n\(bench.log.text)")
                await press(["9", "2"], every: 40, bench)
                try await bench.settle()
                expectEnd("2", bench, "\(late) comes \(delay) ms late, on to 2")
                try await bench.finish()
            }
        }
    }

    /// From the command line, a rule or a script: the user has done nothing in our app, and macOS refuses to activate it.
    @Test(arguments: ["workspace 8", "closes", "move-node-to-workspace 2", "workspace --fail-if-noop 8"])
    func theEmptyDesktopHasTheKeyboardAlsoIfMacOSRefuses(_ how: String) async throws {
        let bench = try await bench(["2", "1"])
        bench.mac.refusesActivation = true
        if how == "closes" { bench.close(bench.windows[1]) } else { bench.command(how) }
        try await bench.settle()
        #expect(globalFocus.windowOrNil == nil && bench.mac.isDesktop, "\(bench.log.text)")
        try await bench.finish()
    }

    @Test func anAppThatMacOSRefusesToActivateComesWithTheSecondTry() async throws {
        let bench = try await bench(["2", "1"])
        bench.mac.refusesActivation = true
        bench.command("workspace 2")
        await bench.pass(400)
        #expect(bench.mac.front?.label == "w1")
        try await bench.settle()
        expectEnd("2", bench, "refused at first")
        try await bench.finish()
    }

    @Test(arguments: ["closes", "quits", "moves away"])
    func noWindowHasTheKeyboardAfterTheLastOneHasGone(_ how: String) async throws {
        let bench = try await bench(["2", "1"])
        switch how {
            case "closes": bench.close(bench.windows[1])
            case "quits": bench.close(bench.windows[1], quits: true)
            default: bench.command("move-node-to-workspace 2")
        }
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1" && globalFocus.windowOrNil == nil && bench.mac.isDesktop, "\(bench.log.text)")
        try await bench.finish()
    }

    @Test func theAppThatWasJustLeftIsFollowedBack() async throws {
        for pause in [50, 300, 2000] {
            let bench = try await bench(["2", "1"])
            bench.command("workspace 8")
            await bench.pass(pause)
            #expect(bench.mac.isDesktop)
            bench.chooseApp(of: bench.windows[1])
            try await bench.settle()
            expectEnd("1", bench, "\(pause) ms on the empty workspace")
            try await bench.finish()
        }
    }

    @Test func aWindowThatOpensOnAnEmptyWorkspaceHasTheKeyboard() async throws {
        let bench = try await bench(["2", "1"])
        bench.command("workspace 8")
        await bench.pass(100)
        let new = bench.open("new")
        try await bench.settle()
        #expect(new.nodeWorkspace?.name == "8" && globalFocus.windowOrNil === new && bench.mac.front === new, "\(bench.log.text)")
        try await bench.finish()
    }

    /// A workspace that is dropped while a command that began there still waits for an app.
    @Test func aCommandKeepsItsWorkspaceWhileItWaits() async throws {
        let bench = try await bench(["2", "1"])
        config.persistentWorkspaces = []
        let float = bench.window("float", on: "8", floating: true)
        try await bench.show("8")
        #expect(float.focusWindow())
        try await bench.settle()
        let eight = Workspace.get(byName: "8")
        bench.command("focus --boundaries-action wrap-around-the-workspace up")
        try await bench.until("it runs") { bench.log.has(.runs("focus --boundaries-action wrap-around-the-workspace up")) }
        float.benchApp.answers = .held
        bench.command("focus --boundaries-action wrap-around-the-workspace up")
        await bench.pass(5)
        bench.command("workspace 2")
        await bench.pass(30)
        bench.close(float)
        bench.refresh()
        await bench.pass(30)
        float.benchApp.answers = .after(0)
        try await bench.settle()
        expectEnd("2", bench, "left")
        #expect(!Workspace.all.contains(eight)) // Later it goes
        try await bench.finish()
    }

    // MARK: - The user

    @Test func aClickAfterARequestWins() async throws {
        for delay in [0, 30, 100, 300, 1000] {
            let bench = try await bench(["2", "3", "1"], .sideBySide)
            #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "3")))
            try await bench.onePass()
            bench.app("w2").comesToFrontAfter = delay
            bench.command("workspace 2")
            await bench.pass(10)
            let click = bench.clock.now
            bench.click(bench.windows[1])
            try await bench.until("it is followed") { globalFocus.workspace.name == "3" }
            #expect(bench.clock.now == click)
            try await bench.settle()
            expectEnd("3", bench, "clicked, w2 comes \(delay) ms late")
            try await bench.finish()
        }
    }

    @Test func cmdTabAndTheDockAreFollowed() async throws {
        for pause in [0, 20, 100, 300, 600, 1500] {
            for back in [true, false] {
                let bench = try await bench(["2", "3", "1"])
                bench.command("workspace 2")
                await bench.pass(5)
                await bench.pass(pause)
                let time = bench.clock.now
                let window = bench.windows[back ? 2 : 1]
                bench.chooseApp(of: window)
                try await bench.until("it is followed") { globalFocus.windowOrNil === window }
                #expect(bench.clock.now - time <= 500)
                try await bench.settle()
                expectEnd(back ? "1" : "3", bench, "Cmd-Tab \(pause) ms after the switch")
                try await bench.finish()
            }
        }
    }

    @Test func theFocusFollowsTheMouse() async throws {
        let bench = try await bench(["2", "1"], .sideBySide)
        let one = bench.windows[1], two = bench.windows[0]
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.onePass()
        one.benchApp.comesToFrontAfter = 100
        for window in [two, one, two] {
            bench.session("mouse", .focusFollowsMouse) { _ = window.focusWindow() }
            await bench.pass(20)
        }
        try await bench.settle()
        expectEnd("2", bench, "the mouse went back")
        try await bench.finish()
    }
}
