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

    /// Bench seeds 4, 24, 28 …: an older command waits for an app that hangs. It goes on without it, and the newer one decides.
    @Test(arguments: ["focus-monitor --wrap-around next", "move-node-to-workspace --focus-follows-window 2", "focus left"])
    func anOlderCommandThatWaitsRunsBeforeTheNewerOne(_ older: String) async throws {
        let bench = try await bench(["4", "2", "1"], .sideBySide)
        bench.window("beside", on: "1")
        try await bench.show("1")
        let front = bench.mac.front!
        front.benchApp.answers = .held
        bench.command(older)
        await bench.pass(5)
        bench.command("workspace 4")
        try await bench.until("the newer one is through") { globalFocus.workspace.name == "4" }
        front.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(bench.log.inOrder(.runs(older), .runs("workspace 4")))
        expectEnd("4", bench, older)
        // What it does apart from that, it does to the window it was meant for
        if older.hasPrefix("move") { #expect(front.nodeWorkspace?.name == "2") }
        #expect(bench.windows[0].nodeWorkspace?.name == "4")
        try await bench.finish()
    }

    /// The switch to 2 is done in the model, but its app hasn't come yet. The old one is still in front and answers slowly, and
    /// by then the user has done the next thing. The command is meant for the window of 2 (judge 1, seeds 238 and 290).
    @Test(arguments: ["a click", "Cmd-Tab", "another key"]) func anOvertakenCommandDoesNotTakeTheWindowThatIsStillInFront(_ next: String) async throws {
        let bench = try await bench(["4", "2", "1"])
        bench.window("beside", on: "2")
        for name in ["2", "1"] { try await bench.show(name) }
        let one = bench.mac.front!, two = Workspace.get(byName: "2").mostRecentWindowRecursive as! BenchWindow
        let beside = bench.windows.first { $0 !== two && $0.nodeWorkspace?.name == "2" }!
        #expect(one.label == "w1")
        two.benchApp.comesToFrontAfter = 400
        bench.command("workspace 2")
        await bench.pass(100)
        one.benchApp.answers = .held
        bench.command("move-node-to-workspace 3")
        await bench.pass(50)
        switch next {
            case "a click": bench.click(beside)
            case "Cmd-Tab": bench.chooseApp(of: bench.windows[0])
            default: bench.command("workspace 4")
        }
        await bench.pass(50)
        one.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(two.nodeWorkspace?.name == "3" && one.nodeWorkspace?.name == "1" && beside.nodeWorkspace?.name == "2", "\(bench.log.text)")
        let end = next == "a click" ? beside : bench.windows[0]
        #expect(globalFocus.windowOrNil === end && bench.mac.front === end)
        try await bench.finish()
    }

    /// It goes back from where the command before it goes, so it has to wait for that one (judge 9, seed 332).
    @Test(arguments: ["workspace-back-and-forth", "workspace prev", "workspace --auto-back-and-forth 3"])
    func aCommandThatNeedsTheOneBeforeItDoesNotOvertake(_ back: String) async throws {
        let bench = try await bench(["4", "3", "2"])
        bench.window("beside", on: "2") // Otherwise 2 is gone once its window has left
        try await bench.show("2")
        let front = bench.mac.front!
        front.benchApp.answers = .after(60)
        bench.command("move-node-to-workspace --focus-follows-window 3")
        await bench.pass(5)
        bench.command(back)
        try await bench.settle()
        #expect(bench.log.inOrder(.ended("move-node-to-workspace --focus-follows-window 3"), .runs(back)), "\(bench.log.text)")
        #expect(front.nodeWorkspace?.name == "3" && globalFocus.workspace.name == "2")
        try await bench.finish()
    }

    /// An app that says nothing doesn't hold them up for longer than before.
    @Test func goingBackDoesNotWaitForASilentApp() async throws {
        let bench = try await bench(["2", "1"])
        bench.app("w1").answers = .held
        let time = bench.clock.now
        bench.command("workspace-back-and-forth")
        try await bench.until("it has switched") { globalFocus.workspace.name == "2" }
        #expect(bench.clock.now - time <= 20)
        bench.app("w1").answers = .after(0)
        try await bench.settle()
        expectEnd("2", bench, "back")
        try await bench.finish()
    }

    /// Both are overtaken. The second one still goes on from where the first one has gone (judge 10, seed 61).
    @Test func theSecondOfTwoOvertakenCommandsGoesOnFromTheFirst() async throws {
        let bench = try await bench(["2", "4", "1"], .sideBySide)
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.show("1")
        let one = bench.mac.front!, two = bench.windows[0]
        one.benchApp.answers = .held
        for command in ["focus-monitor --wrap-around next", "move-node-to-workspace --focus-follows-window 3", "workspace 4"] {
            bench.command(command)
            await bench.pass(5)
        }
        await bench.pass(50)
        one.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(two.nodeWorkspace?.name == "3" && one.nodeWorkspace?.name == "1", "\(bench.log.text)")
        #expect(globalFocus.workspace.name == "4")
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

    // MARK: - In the order in which they were heard

    enum Way: String, CaseIterable { case key, button, gesture, swipe, terminal }

    /// 1 and 3 are on the left display, 2 and 4 on the right one, and 1 has the keyboard.
    private func twoDisplays() async throws -> PassBench {
        let bench = try await PassBench(.sideBySide)
        config.workspaceToMonitorForceAssignment = ["1": [.main], "3": [.main], "2": [.secondary], "4": [.secondary]]
        for name in ["1", "2", "3", "4"] { bench.window("w\(name)", on: name) }
        bench.refreshesFollow = true
        for name in ["3", "4", "2", "1"] { try await bench.show(name) }
        let parsed = parseConfig("[mode.main.binding]\n" + (1 ... 4).map { "alt-\($0) = 'workspace \($0)'" }.joined(separator: "\n") + "\nalt-tab = 'workspace-back-and-forth'")
        #expect(parsed.errors.isEmpty)
        config.modes = parsed.config.modes
        config.keyMapping = parsed.config.keyMapping
        resetHotKeys()
        await activateMode_nonCancellable(activeMode)
        return bench
    }

    private func order(_ raw: String, _ way: Way, _ bench: PassBench) {
        let key = raw == "workspace-back-and-forth" ? "alt-tab" : "alt-" + raw.suffix(1)
        switch way {
            case .key: TestKey.press(key)
            case .button: #expect(workspaceMenuRunBinding(key, mode: "main"))
            case .gesture: #expect(workspaceMenuRunCommand(raw))
            case .swipe: workspaceMenuSwitch(raw.split(separator: " ").map(String.init)) { #expect($0) }
            case .terminal:
                let command = parseCommand(raw).cmdOrDie
                bench.session(raw, .socketServer(command.flatten()[0].args), picksWorkspace: command.picksWorkspace) { _ = await command.run(.defaultEnv, .emptyStdin) }
        }
    }

    /// Two orders in a row for two displays, with a slow app in front (order-x29): both are done, and the later one has the keyboard.
    @Test(arguments: Way.allCases, Way.allCases) func theLaterOfTwoOrdersHasTheKeyboard(_ first: Way, _ second: Way) async throws {
        // In the same moment, a key is heard first: see below
        for gap in (first == .terminal ? [] : [0]) + [1, 4, 6, 10, 30, 60, 100] {
            for cost in [0, 15, 60, 400] {
                let bench = try await twoDisplays()
                bench.app("w1").answers = .after(cost)
                order("workspace 4", first, bench)
                if gap > 0 { await bench.pass(gap) }
                order("workspace 3", second, bench)
                try await bench.settle()
                expectEnd("3", bench, "\(first), \(gap) ms later \(second), the app takes \(cost) ms")
                #expect(Workspace.get(byName: "4").isVisible, "\(first), \(gap) ms later \(second), the app takes \(cost) ms")
                try await bench.finish()
            }
        }
    }

    /// The main thread was busy: a command from a terminal was in its queue already when the key was heard, but it hadn't begun.
    @Test(arguments: [Way.key, .button, .gesture, .swipe]) func whatIsHeardFirstComesFirst(_ way: Way) async throws {
        let bench = try await twoDisplays()
        order("workspace 3", .terminal, bench)
        order("workspace 4", way, bench)
        try await bench.settle()
        expectEnd("3", bench, "\(way)")
        #expect(Workspace.get(byName: "4").isVisible)
        try await bench.finish()
    }

    /// The one before goes back, or acts on the window in front, and waits longer for a slow app than one that names its workspace.
    @Test(arguments: ["workspace-back-and-forth", "workspace --wrap-around next", "focus-monitor right", "move-node-to-workspace --focus-follows-window 4", "summon-workspace 4"],
          [1, 4, 6, 10, 30, 60, 100]) func nobodyIsPassed(_ older: String, _ gap: Int) async throws {
        for cost in [15, 60, 400] {
            let bench = try await twoDisplays()
            let front = bench.mac.front!
            front.benchApp.answers = .after(cost)
            let start = bench.clock.now
            bench.command(older)
            await bench.pass(gap)
            bench.command("workspace 3")
            try await bench.until("the later one is through") { bench.log.has(.runs("workspace 3")) && globalFocus.workspace.name == "3" }
            #expect(bench.clock.now - start <= gap + 10, "\(older), \(cost) ms: \(bench.clock.now - start) ms")
            #expect(bench.log.inOrder(.runs(older), .runs("workspace 3")), "\(older), \(cost) ms\n\(bench.log.text)")
            try await bench.settle()
            expectEnd("3", bench, "\(older), \(gap) ms, \(cost) ms")
            if older.hasPrefix("move-node") { #expect(front.nodeWorkspace?.name == "4") }
            try await bench.finish()
        }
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
        #expect(!one.isClosed && !two.isClosed, "\(bench.log.text)") // Its window is no longer in front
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

    /// Its window closes first, and macOS goes to the other app only when it has quit.
    @Test(arguments: [1, 30, 90]) func macOSDoesNotPickTheWorkspaceIfTheAppQuitsLater(_ later: Int) async throws {
        for isAlone in [true, false] {
            let bench = try await bench(["7", "3"])
            if !isAlone { bench.window("beside", on: "3") }
            FocusOwner.shared.pressed(isCommand: true) // Cmd-Q
            bench.close(bench.windows[1], quits: true, later: later)
            try await bench.settle()
            #expect(globalFocus.workspace.name == "3" && bench.mac.front?.label == (isAlone ? nil : "beside") && bench.mac.isDesktop == isAlone, "\(bench.log.text)")
            try await bench.finish()
        }
    }

    /// The look that waits whether the app quits is cut short by a command (seed 237). It once went round in circles there
    /// without any time passing.
    @Test func aCommandWhileTheEngineWaitsWhetherTheAppQuits() async throws {
        for (gap, later) in [(0, 0), (1, 0), (5, 0), (1, 30), (5, 90)] {
            let bench = try await bench(["7", "1", "3"])
            bench.refresh()
            try await bench.settle()
            FocusOwner.shared.pressed(isCommand: true) // Held from Cmd-W on
            bench.close(bench.windows[2], quits: later > 0, later: later)
            await bench.pass(1)
            bench.chooseApp(of: bench.windows[0], isHeard: false)
            await bench.pass(gap)
            bench.command("workspace 1")
            try await bench.settle()
            expectEnd("1", bench, "\(gap) ms after Cmd-Tab, it quits after \(later) ms")
            try await bench.finish()
        }
    }

    @Test func aChainOfRequestsEnds() async throws {
        let bench = try await bench(["2", "1"])
        for _ in 0 ..< 300 {
            for window in bench.windows { FocusOwner.shared.askAtOnce(window, raises: true) }
        }
        let count = bench.log.events.count { $0.mark.what == "ask focus" }
        #expect(count > 100 && count <= FocusOwner.mostInASecond)
        try await bench.settle()
        await bench.pass(1000)
        try await bench.show("2") // A second later it goes on
        try await bench.show("1")
        #expect(globalFocus.workspace.name == "1" && bench.mac.front?.label == "w1")
        try await bench.finish()
    }

    /// Cmd-M: the next window here gets the keyboard, or the empty desktop does.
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

    /// keys-3: macOS goes on with an app of another workspace. The hidden one must stay hidden.
    @Test func cmdHHidesTheApp() async throws {
        for isAlone in [true, false] {
            let bench = try await bench(["7", "3"])
            config.automaticallyUnhideMacosHiddenApps = false
            if !isAlone { bench.window("beside", on: "3") }
            let app = bench.app("w3")
            bench.pressCmdH()
            try await bench.settle()
            #expect(app.isHidden && !bench.log.has(.askFocus("w3")), "\(bench.log.text)")
            #expect(globalFocus.workspace.name == "3" && bench.mac.front?.label == (isAlone ? nil : "beside") && bench.mac.isDesktop == isAlone, "\(bench.log.text)")
            bench.refresh()
            try await bench.settle()
            #expect(app.isHidden)
            bench.chooseApp(of: bench.windows[1]) // It comes back when the user wants it
            try await bench.settle()
            #expect(!app.isHidden)
            expectEnd("3", bench, "shown again")
            try await bench.finish()
        }
    }

    /// On a real Mac the windows are gone first, macOS brings the next app, and says only then that this one is hidden. Soon after a
    /// command the engine asked for the hidden window again, and later it followed the next app to its workspace.
    @Test(arguments: [40, 100, 200], [600, 3000]) func cmdHHidesTheAppAlsoIfMacOSSaysSoLater(_ delay: Int, _ pause: Int) async throws {
        for isAlone in [true, false] {
            let bench = try await bench(["7", "3"])
            config.automaticallyUnhideMacosHiddenApps = false
            if !isAlone { bench.window("beside", on: "3") }
            bench.command("workspace 7")
            try await bench.settle()
            bench.command("workspace 3")
            await bench.pass(pause)
            let app = bench.mac.front!.benchApp, hidden = bench.mac.front!
            bench.mac.bringLastForTests(bench.windows[0]) // The next app is the one on 7
            bench.log.clear()
            bench.pressCmdH(saysSoAfter: delay)
            try await bench.settle()
            #expect(app.isHidden && !bench.log.has(.askFocus(hidden.label)) && globalFocus.workspace.name == "3", "\(bench.log.text)")
            #expect(bench.mac.isDesktop == isAlone && (isAlone || bench.mac.front?.nodeWorkspace?.name == "3"), "\(bench.log.text)")
            #expect(!bench.log.has(.hide(hidden.label)))
            try await bench.finish()
        }
    }

    /// `automatically-unhide-macos-hidden-apps`: ⌘H is undone. The window comes back to its place with the keys, and the others stay
    /// where they are.
    @Test(arguments: [0, 100, 200], [600, 3000]) func cmdHIsUndoneWithoutMovingAnything(_ delay: Int, _ pause: Int) async throws {
        let bench = try await bench(["7", "3"])
        config.automaticallyUnhideMacosHiddenApps = true
        bench.window("beside", on: "3")
        let hidden = bench.windows[1]
        bench.click(hidden)
        try await bench.settle()
        bench.command("workspace 7")
        try await bench.settle()
        bench.command("workspace 3")
        await bench.pass(pause)
        #expect(bench.mac.front === hidden, "\(bench.log.text)")
        bench.mac.bringLastForTests(bench.windows[0])
        let places = bench.windows.map(\.frame.cgRect)
        bench.log.clear()
        bench.pressCmdH(saysSoAfter: delay)
        await bench.pass(delay)
        // As `GlobalObserver.onHideApp`
        bench.session("hidden", .globalObserver("didHideApplication")) { _ = hidden.focusWindow() }
        bench.hide(hidden.benchApp, false)
        try await bench.settle()
        #expect(bench.windows.map(\.frame.cgRect) == places, "\(bench.log.text)")
        #expect(bench.mac.front === hidden && globalFocus.windowOrNil === hidden, "\(bench.log.text)")
        #expect(bench.windows.allSatisfy { $0 === hidden || !bench.log.has(.moved($0.label)) }, "\(bench.log.text)")
        try await bench.finish()
    }

    /// The window left the screen for another reason, and the user has chosen the next app.
    @Test func anAppChosenOnAnotherDesktopIsFollowed() async throws {
        let bench = try await bench(["7", "3"])
        await bench.pass(3000)
        bench.windows[1].isElsewhere = true
        bench.chooseApp(of: bench.windows[0])
        try await bench.settle()
        expectEnd("7", bench, "another desktop")
        try await bench.finish()
    }

    /// Hidden from outside while the user is elsewhere: nobody loses the keyboard.
    @Test func anAppThatHidesBehindAPanelTakesNoKeys() async throws {
        let bench = try await bench(["7", "3"])
        config.automaticallyUnhideMacosHiddenApps = false
        bench.window("beside", on: "3")
        bench.refresh()
        try await bench.settle()
        bench.mac.openPanel()
        bench.refresh()
        try await bench.settle()
        await bench.pass(3000)
        bench.log.clear()
        bench.hide(bench.app("w3"))
        try await bench.settle()
        #expect(bench.log.count(.askFocus("beside")) == 0 && bench.app("w3").isHidden && globalFocus.windowOrNil !== bench.windows[1], "\(bench.log.text)")
        try await bench.finish()
    }

    /// keys-4
    @Test func cmdWThenTabIsFollowed() async throws {
        for (gap, isAlone) in [(120, true), (200, true), (120, false), (200, false), (700, false)] {
            let bench = try await bench(["7", "1"])
            if !isAlone { bench.window("beside", on: "1") }
            bench.pressCommand(held: gap + 30)
            bench.close(bench.windows[1])
            await bench.pass(gap + 31) // Nobody hears of the Tab. Command is let go
            bench.mac.bringToFrontForTests(bench.windows[0])
            try await bench.settle()
            expectEnd("7", bench, "Tab after \(gap) ms")
            try await bench.finish()
        }
    }

    /// keys-6: the window goes when its app is no longer in front. If the app hides, that looks the same as a quick ⌘H, and then
    /// nobody has chosen the next one. Only a launcher hides like that.
    @Test(arguments: ["closes", "hides", "launcher hides"]) func leavingAWindowThatEndsByItselfIsFollowed(_ how: String) async throws {
        let bench = try await bench(["7", "1"])
        config.automaticallyUnhideMacosHiddenApps = false
        bench.window("beside", on: "1")
        bench.app("w7").answers = .after(20)
        bench.app("w1").isAccessory = how == "launcher hides"
        bench.chooseApp(of: bench.windows[0])
        if how == "closes" { bench.close(bench.windows[1]) } else { bench.hide(bench.app("w1")) }
        try await bench.settle()
        if how == "hides" {
            #expect(globalFocus.workspace.name == "1" && globalFocus.windowOrNil === bench.windows[2] && bench.mac.front === bench.windows[2], "\(bench.log.text)")
        } else {
            expectEnd("7", bench, how)
        }
        try await bench.finish()
    }

    /// keys-8: a password dialog or our settings have the keyboard.
    @Test func aWindowThatClosesBehindAPanelTakesNoKeys() async throws {
        let bench = try await bench(["2", "1"])
        bench.window("beside", on: "1")
        bench.refresh()
        try await bench.settle()
        bench.mac.openPanel()
        bench.refresh()
        try await bench.settle()
        await bench.pass(3000)
        bench.log.clear()
        bench.close(bench.windows[1])
        try await bench.settle()
        #expect(bench.mac.front == nil && !bench.mac.isDesktop && !bench.log.has(.askFocus("beside")), "\(bench.log.text)")
        #expect(globalFocus.windowOrNil?.app.name == "beside")
        try await bench.finish()
    }

    /// keys-7
    @Test func theKeyboardComesBackWhenOurSettingsClose() async throws {
        let bench = try await bench(["2", "1"])
        bench.refresh()
        try await bench.settle()
        bench.mac.openPanel()
        bench.refresh()
        try await bench.settle()
        bench.mac.closeSettings()
        workspaceMenuDesktopGotKeyboard()
        try await bench.settle()
        expectEnd("1", bench, "our settings closed")
        try await bench.finish()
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

    /// The app is busy with the questions of the refresh, and says too late that its window has closed (judge 16).
    @Test(arguments: [1, 40, 70, 100, 300]) func theOtherWindowOfASlowAppIsNotFollowed(_ takes: Int) async throws {
        let bench = try await PassBench()
        let three = bench.window("three", on: "3", app: "a"), seven = bench.window("seven", on: "7", app: "a")
        try await bench.show("3"); try await bench.show("7")
        await bench.pass(1500)
        bench.refreshesFollow = true
        bench.app("a").answers = .after(takes)
        bench.close(seven)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "7" && bench.mac.isDesktop && three.isInCorner, "\(bench.log.text)")
        try await bench.finish()
    }

    /// Dragged to the other display, a window keeps the keys (judge 15).
    @Test(arguments: [true, false]) func aWindowDraggedToTheOtherDisplayKeepsTheKeys(isTile: Bool) async throws {
        let bench = try await PassBench(.sideBySide)
        let beside = bench.window("beside", on: "1"), dragged = bench.window("dragged", on: "1")
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        #expect(beside.focusWindow() && dragged.focusWindow())
        if !isTile { dragged.bindAsFloatingWindow(to: Workspace.get(byName: "1")) }
        try await bench.show("1")
        await bench.pass(1500)
        bench.refreshesFollow = true
        let place = Point(x: 2400, y: 300)
        unsafe mouseForTests = (true, place)
        defer { unsafe mouseForTests = mouseAtRest }
        dragged.movesItself(to: Point(x: 2300, y: 290))
        Task.startUnstructured { @MainActor in try await windowMoved(dragged, of: dragged.app.pid, kAXMovedNotification) } // It asks the app
        await bench.pass(200)
        unsafe mouseForTests = (false, place)
        bench.refresh()
        try await bench.settle()
        #expect(dragged.nodeWorkspace?.name == "2" && globalFocus.windowOrNil === dragged && bench.mac.front === dragged, "\(bench.log.text)")
        try await bench.finish()
    }

    /// Cmd-Tab shows another workspace, and one of its windows is under the pointer now (focus-5).
    @Test func aWindowThatCommandTabPutsUnderThePointerDoesNotTakeTheFocus() async throws {
        let bench = try await bench(["2", "1"])
        let two = bench.windows[0], beside = bench.window("beside", on: "2")
        #expect(two.focusWindow())
        try await bench.show("2")
        let pointer = middle(beside)
        try await bench.show("1")
        bench.refresh()
        try await bench.settle()
        await bench.pass(1500)
        #expect(beside.isInCorner)
        unsafe mouseForTests = (false, pointer)
        defer { unsafe mouseForTests = mouseAtRest }
        mouseMoved(to: pointer) { _ in .unknown } // Over the window that is there now
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1")
        bench.chooseApp(of: two)
        try await bench.settle()
        #expect(globalFocus.windowOrNil === two)
        mouseMoved(to: Point(x: pointer.x + 1, y: pointer.y)) { _ in .unknown }
        try await bench.settle()
        #expect(globalFocus.windowOrNil === two && bench.mac.front === two, "\(bench.log.text)")
        try await bench.finish()
    }

    /// Our own app has the keyboard on an empty workspace, and nobody hears of the pointer (focus-7).
    @Test(arguments: [true, false]) func thePointerIsFollowedFromAnEmptyWorkspace(isInSettings: Bool) async throws {
        let bench = try await PassBench(.sideBySide)
        let there = bench.window("there", on: "2")
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        config.focusFollowsMouse = FocusFollowsMouse(enabled: true)
        try await bench.show("1")
        bench.refreshesFollow = true
        PointerLookup.shared.look = { _, tell in tell(.unknown) }
        let start = Point(x: 100, y: 300), end = there.frame.center
        unsafe mouseForTests = (false, start)
        defer { unsafe mouseForTests = mouseAtRest }
        bench.command("workspace 5")
        try await bench.settle()
        await bench.pass(300)
        #expect(globalFocus.workspace.name == "5" && bench.mac.isDesktop, "\(bench.log.text)")
        if isInSettings { bench.mac.openSettings() }
        // The answer takes real time, as on a busy Mac, and none of the bench's
        PointerLookup.shared.look = { _, tell in DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(30)) { tell(.unknown) } }
        unsafe mouseForTests = (false, end)
        if !isInSettings { try await bench.until("the window has the keyboard") { bench.mac.front === there } }
        await bench.pass(200)
        try await bench.settle()
        #expect((bench.mac.front === there) == !isInSettings, "\(bench.log.text)")
        config.focusFollowsMouse = FocusFollowsMouse(enabled: false)
        try await bench.finish()
    }

    /// The question what is under the pointer blocks its thread while the app there hangs (focus-6, threads-4).
    @Test func theQuestionsAboutThePointerDoNotPileUp() async {
        let lookup = PointerLookup()
        var asked: [(place: Point, tell: @Sendable (PointerSight) -> Void)] = [], answers: [Int: PointerSight] = [:]
        lookup.look = { place, tell in MainActor.assumeIsolated { asked.append((place, tell)) } }
        for step in 0 ..< 50 {
            Task { answers[step] = await lookup.whatIsAt(Point(x: CGFloat(step), y: 0)) }
            await Task.yield()
        }
        // Every wait has an end, so that a fault makes this fail and not hang
        func wait(_ isDone: () -> Bool) async { for _ in 0 ..< 100_000 where !isDone() { await Task.yield() } }
        var told = 0
        for places in [[0], [0, 49]] as [[CGFloat]] {
            await wait { asked.count >= places.count && answers.count >= 47 + places.count }
            #expect(asked.map(\.place.x) == places)
            while told < asked.count { asked[told].tell(.unknown); told += 1 }
        }
        await wait { answers.count == 50 }
        #expect(answers.filter { $0.value == .unknown }.keys.sorted() == [0, 49])
    }

    // MARK: - Slow and doubtful apps

    /// "Do you want to save?" The person has to answer that. One that closes, or an app that hangs, keeps no keys.
    @Test(arguments: ["asks", "closes", "closes slowly", "hangs"]) func aWindowKeepsTheKeysUntilItIsClosed(_ how: String) async throws {
        let bench = try await bench(["1"])
        let closing = bench.window("closing", on: "1")
        bench.click(closing)
        bench.refresh()
        try await bench.settle()
        await bench.pass(1500)
        closing.refusesToClose = how == "asks"
        if how == "closes slowly" { closing.benchApp.answers = .after(200) }
        if how == "hangs" { closing.benchApp.answers = .held }
        bench.log.clear()
        bench.command("close")
        await bench.pass(150)
        #expect((bench.mac.front === closing) == (how != "closes"), "\(bench.log.text)")
        await bench.pass(1200)
        #expect((bench.mac.front === closing) == (how == "asks"), "\(bench.log.text)")
        if how == "asks" {
            #expect(!bench.log.has(.askFocus("w1")) && globalFocus.windowOrNil === closing, "\(bench.log.text)")
        } else {
            #expect(bench.mac.front?.label == "w1" && globalFocus.windowOrNil === bench.windows[0], "\(bench.log.text)")
        }
        closing.benchApp.answers = .after(1)
        try await bench.settle()
        try await bench.finish()
    }

    /// tabs-1: something without a workspace has the keyboard, for example Quick Look, a quick terminal, or our own settings. That is what the
    /// person sees in front, so it closes, or nothing does.
    @Test(arguments: ["popup", "stubborn popup", "settings", "our question", "another app"]) func closeTakesNothingThatIsBehind(_ what: String) async throws {
        let bench = try await bench(["1"])
        let beside = bench.window("beside", on: "1")
        bench.click(beside)
        try await bench.settle()
        await bench.pass(1500)
        var popup: BenchWindow?, closed = 0
        switch what {
            case "settings": FocusOwner.shared.ownWindow = { .init { closed += 1 } }
            case "our question": FocusOwner.shared.ownWindow = { .init() }
            case "another app": FocusOwner.shared.appInFront = { 4711 }
            default:
                popup = bench.open("popup", popup: true)
                popup!.refusesToClose = what != "popup"
                try await bench.settle()
                #expect(popup!.parent is MacosPopupWindowsContainer && bench.mac.front === popup)
        }
        for _ in 1 ... 2 {
            bench.command("close")
            await bench.pass(300)
            #expect(!beside.isClosed && !bench.windows[0].isClosed, "\(bench.log.text)")
            if what == "popup" { break } // The next one is meant for the window behind it
        }
        #expect(closed == (what == "settings" ? 2 : 0) && (popup?.isClosed ?? false) == (what == "popup"))
        if what == "popup" {
            bench.click(beside)
            await bench.pass(1500)
            bench.command("close")
            await bench.pass(300)
            #expect(beside.isClosed && !bench.windows[0].isClosed)
        }
    }

    /// The window that a command has just asked for hasn't come yet. It is the one that is meant.
    @Test func closeRightAfterTheSwitchTakesTheNewWindow() async throws {
        let bench = try await bench(["2", "1"])
        bench.windows[0].benchApp.answers = .after(30)
        bench.command("workspace 2")
        await bench.pass(5)
        bench.command("close")
        await bench.pass(1500)
        #expect(bench.windows[0].isClosed && !bench.windows[1].isClosed, "\(bench.log.text)")
    }

    /// The question stays open, and the user goes on without an answer.
    @Test func aCommandAfterCloseDoesNotWait() async throws {
        let bench = try await bench(["2", "1"])
        bench.windows[1].refusesToClose = true
        bench.command("close")
        await bench.pass(30)
        bench.command("workspace 2")
        try await bench.settle()
        expectEnd("2", bench, "close, then 2")
        #expect(!bench.log.has(.focused("desktop")), "\(bench.log.text)")
        try await bench.finish()
    }

    /// The app in front hangs, and the user wants to get away from it (threads-2).
    @Test(arguments: ["focus left", "move-node-to-workspace 5"]) func anAppThatHangsKeepsNoCommandWaiting(_ command: String) async throws {
        let bench = try await bench(["1"])
        bench.window("beside", on: "1")
        try await bench.show("1")
        #expect(bench.windows[1].focusWindow())
        bench.refresh()
        try await bench.settle()
        await bench.pass(1500)
        bench.app("beside").answers = .held
        bench.command(command)
        await bench.pass(250)
        #expect(bench.mac.front?.label == "w1" && globalFocus.windowOrNil === bench.windows[0], "\(bench.log.text)")
        #expect((bench.windows[1].nodeWorkspace?.name == "5") == command.hasPrefix("move"), "\(bench.log.text)")
        bench.app("beside").answers = .after(1)
        try await bench.settle()
        expectEnd("1", bench, command)
        try await bench.finish()
    }

    /// ⌘` went to the other window of the app, and nobody has heard of it yet: the app is asked, however long it takes.
    @Test func aCommandForTheWindowThatWasJustChosenWaitsForItsApp() async throws {
        let bench = try await bench(["1"])
        let second = bench.window("second", on: "1", app: "w1")
        try await bench.show("1")
        #expect(bench.windows[0].focusWindow())
        bench.refresh()
        try await bench.settle()
        await bench.pass(1500)
        bench.app("w1").answers = .after(180)
        bench.pressCommand()
        bench.mac.bringToFrontForTests(second)
        FocusOwner.shared.usedShortcut()
        bench.command("move-node-to-workspace 5")
        try await bench.settle()
        #expect(second.nodeWorkspace?.name == "5" && bench.windows[0].nodeWorkspace?.name == "1", "\(bench.log.text)")
        try await bench.finish()
    }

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

    /// Seen on a real Mac, 1 of 5: the app that was left stayed in front, and a key 0.4 s after the switch went to its hidden window.
    @Test(arguments: [1, 2]) func theEmptyDesktopHasTheKeyboardAlsoIfARequestIsLost(_ count: Int) async throws {
        let bench = try await bench(["2", "1"])
        bench.mac.ignoresDesktop = count
        bench.command("workspace 8")
        await bench.pass(390)
        #expect(globalFocus.windowOrNil == nil && bench.mac.isDesktop, "\(bench.log.text)")
        try await bench.settle()
        #expect(bench.mac.isDesktop && globalFocus.workspace.name == "8", "\(bench.log.text)")
        try await bench.finish()
    }

    /// The next keys would go to a window that is hidden.
    @Test(arguments: ["workspace 2", "quits", "a window beside it"]) func anAppThatMacOSRefusesToActivateComesAtOnce(_ how: String) async throws {
        let bench = try await bench(["2", "1"])
        if how != "workspace 2" { bench.window("beside", on: "1") }
        if how == "a window beside it" { bench.window("other", on: "2", app: "w2") }
        bench.refresh()
        try await bench.settle()
        bench.mac.refusesActivation = true
        if how == "quits" { bench.close(bench.windows[1], quits: true) } else { bench.command("workspace 2") }
        await bench.pass(150)
        let wanted = how == "quits" ? "beside" : (globalFocus.windowOrNil as? BenchWindow)?.label
        #expect(bench.mac.front?.label == wanted, "\(bench.log.text)")
        try await bench.settle()
        #expect(bench.mac.front?.label == wanted && bench.log.count(.focused(wanted!)) == 1, "\(bench.log.text)")
        try await bench.finish()
    }

    /// ⌘V right after a switch, while an app from before still comes (focus-3). With ⌘Tab macOS brings the app when Command is let go.
    @Test(arguments: ["held", "let go", "Command and Tab"]) func aLateAppAfterAShortcutOfTheAppInFront(_ how: String) async throws {
        let bench = try await bench(["2", "1"])
        bench.app("w2").comesToFrontAfter = 120
        bench.command("workspace 2")
        await bench.pass(40)
        bench.command("workspace 1")
        await bench.pass(30)
        bench.pressCommand(held: how == "held" ? 200 : 30)
        if how == "Command and Tab" {
            await bench.pass(200) // The late one has come and gone
            bench.pressCommand(held: 30)
            await bench.pass(31)
            bench.mac.bringToFrontForTests(bench.windows[0])
        }
        try await bench.settle()
        let end = how == "Command and Tab" ? "2" : "1"
        // Command is up when the late app comes, as after ⌘Tab, and macOS doesn't say which key it was
        withKnownIssue("⌘V that is over before the late app comes looks like ⌘Tab") { expectEnd(end, bench, how) } when: { how == "let go" }
        try await bench.finish()
    }

    /// It must not come after the user has gone on.
    @Test(arguments: [5, 30, 49]) func nobodyInsistsOnAnAppThatWasLeftAgain(_ pause: Int) async throws {
        let bench = try await bench(["2", "1"])
        bench.mac.refusesActivation = true
        bench.command("workspace 2")
        await bench.pass(pause)
        bench.command("workspace 1")
        try await bench.settle()
        #expect(!bench.log.has(.focused("w2")), "\(bench.log.text)")
        expectEnd("1", bench, "back after \(pause) ms")
        try await bench.finish()
    }

    /// It was asked twice, so it comes twice (judge 29).
    @Test(arguments: [55, 80, 110]) func anAppThatIsAskedTwiceIsLateTwice(_ pause: Int) async throws {
        let bench = try await bench(["2", "1"])
        let first = bench.windows[1], beside = bench.window("beside", on: "1") // On one workspace: only a request tells them apart
        #expect(first.focusWindow())
        bench.refresh()
        try await bench.settle()
        await bench.pass(1500)
        bench.app("beside").comesToFrontAfter = 120
        bench.app("w1").comesToFrontAfter = 30 // The first time, the late app has said which window it has before this one is back
        bench.command("focus right")
        await bench.pass(pause)
        #expect(globalFocus.windowOrNil === beside)
        bench.command("focus left")
        try await bench.settle()
        #expect(bench.log.count(.focused("beside")) == 2, "\(bench.log.text)")
        #expect(globalFocus.windowOrNil === first && bench.mac.front === first, "\(bench.log.text)")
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

    /// macOS goes on with an app of another workspace only if the first one has ended. One that still runs would stay in front.
    @Test(arguments: [(5, true), (5, false), (80, false)]) func anotherAppAfterTheLastWindow(_ gap: Int, ends: Bool) async throws {
        let bench = try await bench(["2", "1"])
        bench.refresh()
        try await bench.settle()
        bench.pressCommand()
        bench.close(bench.windows[1], quits: ends)
        await bench.pass(gap)
        bench.mac.bringToFrontForTests(bench.windows[0])
        try await bench.settle()
        #expect(globalFocus.workspace.name == (ends ? "1" : "2") && bench.mac.isDesktop == ends, "\(bench.log.text)")
        try await bench.finish()
    }

    /// Nothing is left there, and macOS goes on with an app of another workspace.
    @Test(arguments: [300, 5000]) func quittingAnAppWithoutAWindowChangesNoWorkspace(_ pause: Int) async throws {
        let bench = try await bench(["2", "1"])
        let app = bench.app("w1")
        bench.close(bench.windows[1])
        await bench.pass(pause)
        FocusOwner.shared.pressed(isCommand: true)
        bench.end(app)
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1" && bench.mac.isDesktop, "\(bench.log.text)")
        try await bench.finish()
    }

    /// ⌘W on the last window, then ⌘N or ⌘⇧T: the app has to hear it (focus-2). Not if it has a window that is out of sight.
    @Test(arguments: [nil, "3", "minimized"]) func anAppWithoutAWindowKeepsTheKeys(_ other: String?) async throws {
        let bench = try await bench(["2", "1"])
        let another = other.map { _ in bench.window("another", on: "3", app: "w1") }
        if other == "minimized", let another { try await bench.away(another, .minimized) }
        bench.refresh()
        try await bench.settle()
        bench.log.clear()
        bench.close(bench.windows[1])
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1" && globalFocus.windowOrNil == nil && bench.mac.isDesktop == (other == "3"), "\(bench.log.text)")
        bench.command("workspace 1") // The empty workspace is still one that can be asked for
        try await bench.settle()
        #expect(bench.mac.isDesktop, "\(bench.log.text)")
        try await bench.finish()
    }

    @Test func theAppThatWasJustLeftIsFollowedBack() async throws {
        for pause in [50, 300, 2000] {
            let bench = try await bench(["2", "1"])
            bench.command("workspace 8")
            await bench.pass(pause)
            #expect(bench.mac.isDesktop)
            bench.chooseApp(of: bench.windows[1]) // keys-5: our own app has the keyboard, and hears the key itself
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

    // MARK: - Popups and fullscreen

    /// keys-2: a video in a window of its own, a remote desktop, a reminder. The engine puts them on no workspace.
    @Test(arguments: [100, 3000]) func aClickInAPopupIsLeftAlone(_ pause: Int) async throws {
        let bench = try await bench(["2", "1"])
        let popup = bench.open("popup", popup: true, inFront: false)
        try await bench.settle()
        #expect(popup.parent is MacosPopupWindowsContainer)
        bench.command("workspace 2")
        await bench.pass(pause)
        bench.log.clear()
        bench.click(popup)
        try await bench.settle()
        bench.refresh()
        try await bench.settle()
        #expect(bench.mac.front === popup && !bench.log.has(.askFocus("w2")) && globalFocus.workspace.name == "2", "\(bench.log.text)")
        bench.click(bench.windows[0])
        try await bench.settle()
        expectEnd("2", bench, "back from the popup")
        try await bench.finish()
    }

    /// Claude's quick entry: Option twice, and a popup takes the keys for a moment. The app has a window on another workspace.
    @Test(arguments: [100, 1500]) func aPopupThatClosesDoesNotMoveAnyDisplay(_ time: Int) async throws {
        let bench = try await bench(["7", "1"])
        for _ in 0 ..< 2 { FocusOwner.shared.pressed(isCommand: false) }
        let popup = bench.open("entry", app: "w7", popup: true)
        await bench.pass(time)
        #expect(globalFocus.workspace.name == "1", "\(bench.log.text)")
        bench.close(popup)
        #expect(bench.mac.front?.label == "w7")
        try await bench.settle()
        expectEnd("1", bench, "after \(time) ms")
        #expect(!bench.log.has(.runs("w7")))
        try await bench.finish()
    }

    /// Until it shows it is among the popups, but nobody knows yet what it is. A rule then sends it to another workspace.
    @Test(arguments: [0, 25, 100, 5000]) func aNewWindowIsNoPopupThatCloses(showsAfter time: Int) async throws {
        let bench = try await bench(["7", "1"])
        config.onWindowDetected = [WindowDetectedCallback(rawRun: parseCommand("move-node-to-workspace 5").cmdOrDie)]
        await bench.pass(1500)
        let new = bench.open("new", app: "w7", showsAfter: time)
        try await bench.settle()
        #expect(new.nodeWorkspace?.name == "5" && globalFocus.windowOrNil === new && bench.mac.front === new, "\(bench.log.text)")
        try await bench.finish()
    }

    /// The rule asks for the title and waits. Until it has run, the window is only passing through the workspace in front, and
    /// somebody else who asks what is in front must not take it for its place.
    @Test(arguments: [0, 10, 40]) func aWindowIsNotFollowedToWhereItsRuleTakesItFrom(_ pause: Int) async throws {
        let bench = try await bench(["7", "1"])
        var matcher = LegacyWindowDetectedCallbackMatcher()
        matcher.windowTitleRegexSubstring = try CaseInsensitiveRegex.new("new").get()
        config.onWindowDetected = [WindowDetectedCallback(matcher: .legacy(matcher), rawRun: parseCommand("move-node-to-workspace 5").cmdOrDie)]
        await bench.pass(1500)
        let new = bench.open("new", app: "w7")
        new.titleTakes = 50
        await bench.pass(pause)
        bench.command("balance-sizes")
        try await bench.settle()
        #expect(new.nodeWorkspace?.name == "5" && globalFocus.windowOrNil === new && bench.mac.front === new, "\(bench.log.text)")
        try await bench.finish()
    }

    /// The app answers late, and the user has opened a window in it by then. Until then nobody knows that the first one came.
    @Test(arguments: [0, 100, 400, 700]) func aWindowOpenedRightAfterAKeyKeepsTheKeys(_ pause: Int) async throws {
        let bench = try await bench(["2", "1"])
        let app = bench.app("w2")
        app.answers = .held
        bench.command("workspace 2")
        await bench.pass(pause + 5)
        let new = bench.open("new", app: "w2")
        await bench.pass(50)
        app.answers = .after(0)
        try await bench.settle()
        await bench.pass(1500)
        #expect(globalFocus.windowOrNil === new && bench.mac.front === new && new.nodeWorkspace?.name == "2", "\(bench.log.text)")
        try await bench.finish()
    }

    /// keys-1: chosen in our panel, outside of any command.
    @Test func aWindowChosenInOurPanelKeepsTheKeys() async throws {
        for delay in [0, 100, 400] {
            let bench = try await bench(["2", "1"])
            let window = bench.windows[0]
            bench.app("w2").comesToFrontAfter = delay
            FocusOwner.shared.choose(window)
            RefreshOwner.shared.request(.layout, .menuBarButton)
            await bench.pass(50)
            bench.refresh()
            try await bench.settle()
            expectEnd("2", bench, "chosen, it comes \(delay) ms late")
            #expect(!bench.log.has(.askFocus("w1")), "\(bench.log.text)")
            try await bench.finish()
        }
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

    /// Both workspaces are visible, and the app on the other display comes right after a key.
    /// By itself it changes nothing for a second. What the user does there counts at once.
    @Test(arguments: ["by itself", "a click", "Cmd-Tab"], [100, 300, 900, 1200]) func anAppOnTheOtherDisplayRightAfterAKey(_ how: String, _ pause: Int) async throws {
        for isVisible in how == "a click" ? [true] : [true, false] {
            let bench = try await bench(["8", "5"], .sideBySide)
            if isVisible { #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "8"))) }
            let chat = bench.windows[0]
            bench.command("workspace 8")
            try await bench.settle()
            await bench.pass(1500)
            bench.command("workspace 5")
            await bench.pass(pause)
            #expect(bench.mac.front?.label == "w5")
            switch how {
                case "a click": bench.click(chat)
                case "Cmd-Tab": bench.chooseApp(of: chat)
                default: bench.comesByItself(chat)
            }
            await bench.pass(400)
            try await bench.settle()
            expectEnd(how == "by itself" && pause < 1000 ? "5" : "8", bench, "\(how), \(pause) ms after the key, visible: \(isVisible)")
            try await bench.finish()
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

    /// Where the window is on the screen, as the pointer sees it.
    private func middle(_ window: BenchWindow) -> Point { window.frame.center }

    /// gone-1: the pointer moves on before the app in front has answered, and rests in the window in the end.
    @Test func aWindowThatThePointerCrossesIntoGetsTheFocus() async throws {
        let bench = try await bench(["1"])
        let one = bench.windows[0], beside = bench.window("beside", on: "1")
        #expect(one.focusWindow())
        try await bench.show("1")
        mouseMoved(to: middle(one)) { _ in .unknown }
        try await bench.settle()
        one.benchApp.answers = .after(50)
        for step in 0 ..< 5 {
            mouseMoved(to: Point(x: middle(beside).x + CGFloat(step), y: middle(beside).y)) { _ in .unknown }
            await bench.pass(10)
        }
        try await bench.settle()
        #expect(globalFocus.windowOrNil === beside && bench.mac.front === beside, "\(bench.log.text)")
        try await bench.finish()
    }

    /// keys-9: only the window that the command has put under the pointer is held back.
    @Test(arguments: [true, false]) func theFirstWindowAfterACommandGetsTheFocus(isOverGap: Bool) async throws {
        let bench = try await bench(["2", "1"])
        let two = bench.windows[0], beside = bench.window("beside", on: "2")
        #expect(two.focusWindow())
        try await bench.show("2")
        let start = isOverGap ? Point(x: -50, y: -50) : middle(beside)
        cancelFocusFollowsMouse(.hotkeyBinding, pointer: start)
        mouseMoved(to: Point(x: middle(beside).x + 1, y: middle(beside).y)) { _ in .unknown }
        try await bench.settle()
        #expect(globalFocus.windowOrNil === (isOverGap ? beside : two), "\(bench.log.text)")
        mouseMoved(to: middle(two)) { _ in .unknown }
        try await bench.settle()
        mouseMoved(to: middle(beside)) { _ in .unknown }
        try await bench.settle()
        #expect(globalFocus.windowOrNil === beside && bench.mac.front === beside, "\(bench.log.text)")
        try await bench.finish()
    }

    /// mouse-3: keys that a button presses, such as the global shortcut of an app. What they call is followed.
    @Test func anAppThatAButtonsKeysCallIsFollowed() async throws {
        for (isTold, isCommand, end) in [(true, false, "5"), (true, true, "5"), (false, false, "3")] {
            for pause in [0, 30, 300] {
                let bench = try await bench(["5", "3", "1"])
                bench.app("w3").comesToFrontAfter = 60
                bench.command("workspace 3")
                await bench.pass(pause)
                if isTold { workspaceMenuPressesKeys(isCommand: isCommand) }
                bench.mac.bringToFrontForTests(bench.windows[0])
                try await bench.settle()
                expectEnd(end, bench, "told \(isTold), ⌘ \(isCommand), \(pause) ms after the switch")
                try await bench.finish()
            }
        }
    }

    /// But after ⌘Q and ⌘H macOS picks the next app, and the user has not.
    @Test(arguments: ["q", "h"], [5, 80]) func whatFollowsAButtonsCloseOrHideIsNotChosen(_ key: String, _ gap: Int) async throws {
        let bench = try await bench(["2", "1"])
        bench.refresh()
        try await bench.settle()
        workspaceMenuPressesKeys(isCommand: true)
        if key == "q" { bench.close(bench.windows[1], quits: true) } else { bench.hide(bench.app("w1")) }
        await bench.pass(gap)
        bench.mac.bringToFrontForTests(bench.windows[0])
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1", "\(bench.log.text)")
        try await bench.finish()
    }

    /// gone-4: a shortcut that starts a program, with Option still held from the switch.
    @Test func aProgramThatAShortcutStartsIsFollowed() async throws {
        for pause in [0, 30, 300] {
            let bench = try await bench(["5", "3", "1"])
            bench.app("w3").comesToFrontAfter = 60
            bench.command("workspace 3")
            await bench.pass(pause)
            FocusOwner.shared.pressed(isCommand: false) // As `HotkeyBinding` does for exec-and-forget
            bench.mac.bringToFrontForTests(bench.windows[0])
            try await bench.settle()
            expectEnd("5", bench, "started \(pause) ms after the switch")
            try await bench.finish()
        }
    }
}
