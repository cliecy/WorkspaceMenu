@testable import AppBundle
import AppKit
import Common
import Testing

/// The bench itself, and the order of a switch on it.
@MainActor
@Suite(.serializedGlobally)
struct PassBenchTest {
    @Test func aSwitchAsksThenFocusesThenHides() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1")
        let new = bench.window("new", on: "2")
        try await bench.show("2"); try await bench.show("1")
        #expect(new.isInCorner)

        new.benchApp.answers = .after(40)
        bench.command("workspace 2")
        await bench.pass(39)
        // Neither the focus nor the old window moves before the new one is out
        #expect(!old.isInCorner && !bench.log.has(.askFocus("new")) && bench.mac.front === old)
        try await bench.settle()
        #expect(bench.log.inOrder(.ask("new"), .moved("new"), .askFocus("new"), .hide("old")))
        #expect(!bench.log.has(.read("old")), "Nobody is asked where it is")
        #expect(!new.isInCorner && old.isInCorner && bench.mac.front === new)
        try await bench.finish()
    }

    /// `aerospace workspace 2 && <type>`: the answer comes when the keys go to the new window.
    @Test(arguments: [60, 1000]) func theSocketAnswersWhenTheFocusIsSent(answersAfter: Int) async throws {
        let bench = try await PassBench()
        bench.window("old", on: "1")
        let new = bench.window("new", on: "2")
        try await bench.show("2"); try await bench.show("1")
        new.benchApp.answers = .after(answersAfter)
        let start = bench.clock.now
        bench.command("workspace 2")
        await bench.pass(1)
        var answeredAt: Int?
        let answer = Task { @MainActor in await SwitchDriver.shared.focusSent(); answeredAt = bench.clock.now }
        await bench.pass(200)
        await answer.value
        #expect(answeredAt.map { $0 - start } == min(answersAfter, 100))
        await SwitchDriver.shared.focusSent() // Nothing is owed: at once
        try await bench.settle()
        try await bench.finish()
    }

    /// The limits of `SwitchOwner` run on the bench's clock.
    @Test func aStuckAppHoldsTheFocusFor100MillisecondsAndTheOldWindowFor500() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1")
        let new = bench.window("new", on: "2")
        try await bench.show("2"); try await bench.show("1")

        new.benchApp.answers = .held
        let session = bench.command("workspace 2")
        await bench.pass(99)
        #expect(session.isDone && !bench.log.has(.askFocus("new")), "The command waits for nobody")
        await bench.pass(1)
        #expect(bench.log.has(.askFocus("new")) && !old.isInCorner)
        await bench.pass(399)
        #expect(!old.isInCorner)
        await bench.pass(2)
        #expect(old.isInCorner)

        // It answers in the end, and then its window comes out
        new.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(!new.isInCorner)
        try await bench.finish()
    }

    /// The limits count from when a window was first asked to come out, also when more passes ask for it.
    @Test func aSecondPassDoesNotStartTheLimitsAgain() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1"), front = bench.window("front", on: "1")
        let new = bench.window("new", on: "2")
        try await bench.show("2"); try await bench.show("1")
        bench.click(front)
        try await bench.onePass()

        new.benchApp.answers = .held
        bench.command("workspace 2")
        await bench.pass(300)
        #expect(!old.isInCorner)
        bench.refresh()
        await bench.pass(201)
        #expect(old.isInCorner)
        new.benchApp.answers = .after(0)
        try await bench.settle()
        try await bench.finish()
    }

    /// As in a real app: the size and the position are two calls. In between the window has the new size at the old place.
    @Test func aSizeAndAPositionAreTwoSteps() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1", at: Rect(topLeftX: 100, topLeftY: 100, width: 640, height: 480))
        a.benchApp.callTakes = 10
        bench.command("workspace 1")
        // The position comes first: a window that comes back is in sight at once
        try await bench.until("the position is taken") { bench.log.has(.moved("a")) }
        #expect(bench.server.row(a).frame == CGRect(x: 0, y: 25, width: 640, height: 480))
        try await bench.settle()
        #expect(bench.log.inOrder(.moved("a"), .sized("a")))
        #expect(bench.server.row(a).frame == CGRect(x: 0, y: 25, width: 1920, height: 1054))
        try await bench.finish()
    }

    /// `MacApp.nativeFocus` on one display: an app whose window already has the focus, or that has only one, is brought
    /// to the front without a question to it. Otherwise the app raises the window first.
    @Test func anAppComesToTheFrontWithoutBeingAsked() async throws {
        let bench = try await PassBench()
        bench.window("front", on: "1")
        let one = bench.window("one", on: "1")
        let a = bench.window("a", on: "1", app: "two"), b = bench.window("b", on: "1", app: "two")
        bench.click(b); try await bench.onePass()
        bench.click(bench.windows[0]); try await bench.onePass()
        one.benchApp.answers = .held; a.benchApp.answers = .held

        bench.session("focus one") { _ = one.focusWindow() }
        await bench.pass(1)
        #expect(bench.mac.front === one)
        one.benchApp.answers = .after(0)
        bench.session("focus a") { _ = a.focusWindow() }
        await bench.pass(1)
        #expect(bench.log.has(.askFocus("a")) && bench.mac.front === one)
        a.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(bench.mac.front === a)
        try await bench.finish()
    }

    // MARK: Hidden tiles

    /// They come back in one step, however long ago their slots changed.
    @Test func hiddenTilesTakeTheSizeOfTheirSlotInTheirCorner() async throws {
        let bench = try await PassBench()
        for (name, workspace) in [("here", "1"), ("a", "2"), ("b", "2"), ("stubborn", "3"), ("c", "3")] { bench.window(name, on: workspace) }
        let (a, b, stubborn) = (bench.windows[1], bench.windows[2], bench.windows[3])
        stubborn.refusesSizes = true
        for window in [a, b, stubborn] { window.movesItself(to: Point(x: 1919, y: 1079)) } // As after a start
        bench.refreshesFollow = true
        try await bench.show("1")
        #expect([a, b].allSatisfy { $0.isInCorner && $0.frame.width == 960 && $0.frame.height == 1054 })
        bench.command("move-node-to-workspace 2")
        try await bench.settle()
        #expect([a, b].allSatisfy { $0.isInCorner && $0.frame.width == 640 })
        bench.log.clear()
        bench.refresh()
        try await bench.settle()
        #expect(!bench.log.has(.hide("stubborn")) && !bench.log.has(.hide("a"))) // Once for each size
        bench.command("workspace 2")
        try await bench.settle()
        #expect(!bench.log.has(.sized("a")) && a.frame.width == 640 && !a.isInCorner)
        try await bench.finish()
    }

    // MARK: Pictures

    /// The pictures are up before any window moves, both ways are known, and they go only when the new windows are there.
    @Test func aSwitchSlidesAndThePicturesGoWhenTheWindowsAreThere() async throws {
        let host = FakeHost([1: CGRect(x: 0, y: 25, width: 1920, height: 1055)]), blur = FakeBlur()
        SwitchMotion.style = .slide
        let bench = try await PassBench(motion: { $0.makeMotion(host: host, blur: blur) })
        host.liftsAtOnce = true
        let old = bench.window("old", on: "1"), new = bench.window("new", on: "2")
        try await bench.show("1")
        await bench.pass(3000) // Not right after the displays have changed
        bench.command("workspace 2")
        try await bench.until("the pictures are up") { host.isCovered(1) }
        let shown = try #require(host.scenes.last).onScreen // As the pictures were taken
        #expect(shown.first { $0.id == old.number }?.frame.minX == 0 && shown.first { $0.id == new.number }?.frame.minX == 1919)
        let plan = try #require(host.begun.last?.first)
        #expect(plan.windows.first { $0.id == new.number }?.role == .arrives && plan.windows.first { $0.id == old.number }?.role == .leaves)
        #expect(plan.focused == new.number)
        try await bench.settle()
        #expect(host.landed == [1] && !host.isCovered(1) && old.isInCorner && !new.isInCorner)
        #expect(!blur.log.contains("press 1"))

        host.mood = .refuses // The blur lies over the plain order
        bench.command("workspace 1")
        try await bench.settle()
        #expect(blur.log.contains("press 1") && blur.log.last == "lift 1" && !old.isInCorner && new.isInCorner)
        try await bench.finish()
    }

    /// Bringing in the window of the blur holds the main thread, and the answer that the new window has moved waits behind that.
    /// So it comes after the request for the keys. With two windows, the app raises one first.
    @Test(arguments: [1, 2]) func theBlurComesInAfterTheKeysHaveBeenAskedFor(windows: Int) async throws {
        let host = FakeHost([1: CGRect(x: 0, y: 25, width: 1920, height: 1055)]), blur = FakeBlur()
        SwitchMotion.style = .soft
        let bench = try await PassBench(motion: { $0.makeMotion(host: host, blur: blur) })
        bench.window("old", on: "1")
        for number in 1 ... windows { bench.window("new\(number)", on: "2", app: "new") }
        try await bench.show("1")
        await bench.pass(3000)
        var askedFirst: [Bool] = []
        blur.onShow = { askedFirst.append(bench.log.has(.askFocus("new\(windows)"))) }
        bench.app("new").answers = .after(4)
        bench.log.clear()
        bench.command("workspace 2")
        try await bench.until("the blur begins") { blur.log.last == "press 1" }
        #expect(!blur.isShown)
        try await bench.settle()
        #expect(blur.isShown && askedFirst == [true] && blur.log.last == "lift 1", "\(blur.log)")
        try await bench.finish()
    }

    /// The app in front answers slowly, as many do. The command names its workspace, so it goes there without that.
    @Test(arguments: [15, 60, 400]) func aSlowAppInFrontHoldsNoKeyUp(cost: Int) async throws {
        let bench = try await PassBench()
        bench.window("slow", on: "1"); bench.window("new", on: "2")
        try await bench.show("1")
        await bench.pass(3000)
        bench.app("slow").answers = .after(cost)
        let start = bench.clock.now
        bench.command("workspace 2")
        try await bench.until("the new window is there") { !bench["new"].isInCorner }
        #expect(bench.clock.now - start <= 10, "\(bench.clock.now - start) ms")
        try await bench.settle()
        #expect(globalFocus.windowOrNil == bench["new"])
        // Its answer counts all the same: that window was the last one there
        bench.command("workspace 1")
        try await bench.settle()
        #expect(globalFocus.windowOrNil == bench["slow"])
        try await bench.finish()
    }

    @Test func quittingTakesThePicturesAwayFirst() async throws {
        let host = FakeHost([1: CGRect(x: 0, y: 25, width: 1920, height: 1055)])
        SwitchMotion.style = .slide
        let bench = try await PassBench(motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        let old = bench.window("old", on: "1"), new = bench.window("new", on: "2")
        try await bench.show("1")
        await bench.pass(3000) // Not right after the displays have changed
        bench.command("workspace 2")
        try await bench.until("the pictures are up") { host.isCovered(1) }
        bench.quit()
        #expect(!host.isCovered(1) && !old.isInCorner && !new.isInCorner)
        try await bench.finish()
    }

    /// One of the five may differ: in about 1 of 1,000 plays, two sessions of the same millisecond change places (see
    /// `RandomSequencesTest`).
    @Test func theLogIsTheSameEveryTime() async throws {
        var logs: [String: Int] = [:]
        for _ in 0 ..< 5 {
            let bench = try await PassBench(.sideBySide)
            for i in 0 ..< 6 {
                bench.window("w\(i)", on: "\(i % 3 + 1)", app: "app\(i % 4)").benchApp.answers = .after(i * 7)
            }
            bench.refreshesFollow = true
            for number in [2, 3, 1, 2] { bench.command("workspace \(number)"); await bench.pass(9) }
            try await bench.settle()
            logs[bench.log.text, default: 0] += 1
            try await bench.finish()
        }
        #expect(logs[""] == nil && logs.values.contains { $0 >= 4 }, "\(logs.count) different logs")
    }

    @Test func appsAnswerLateFailAndRefuse() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), b = bench.window("b", on: "1"), c = bench.window("c", on: "1")
        a.benchApp.answers = .after(70)
        b.benchApp.failures = 1
        c.smallest = CGSize(width: 900, height: 200)
        let start = bench.clock.now
        try await bench.onePass()
        try await bench.settle()
        #expect(bench.log.events.first { $0.mark == .moved("a") }.map { $0.at - start >= 70 } == true)
        #expect(bench.log.inOrder(.failed("b"), .moved("b")), "It is asked again")
        #expect(bench.log.has(.refused("c")) && c.frame.width == 900)
        c.refusesPositions = true
        let place = c.frame
        c.benchApp.writer.ask(c.number, WantedFrame(topLeft: Point(x: 5, y: 5)))
        try await bench.settle()
        #expect(c.frame.topLeftCorner == place.topLeftCorner)
        try await bench.finish()
    }

    @Test func aHeldAppAnswersOneByOneAndANewerFrameReplacesAnOldOne() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1")
        a.benchApp.answers = .held
        a.benchApp.writer.ask(a.number, WantedFrame(topLeft: Point(x: 10, y: 40)))
        a.benchApp.writer.ask(a.number, WantedFrame(topLeft: Point(x: 20, y: 40)))
        #expect(a.benchApp.openRequests > 0 && !bench.log.has(.moved("a")))
        while a.benchApp.openRequests > 0 { a.benchApp.answerOne() }
        #expect(a.frame.minX == 20 && bench.log.count(.moved("a")) == 1)
        a.benchApp.answers = .after(0)
        try await bench.settle()
        try await bench.finish()
    }

    @Test func anAnimatingAppSlidesAndTheListShowsWhereItIs() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1", at: Rect(topLeftX: 0, topLeftY: 100, width: 400, height: 300))
        bench.server.lag = 30
        // The writer switches the flag off. Another program switches it on again right before the position.
        a.benchApp.animates = true
        a.benchApp.beforeCall = { [app = a.benchApp] call, _ in if call == "position" { app.animates = true } }
        a.benchApp.writer.ask(a.number, WantedFrame(topLeft: Point(x: 230, y: 100)))
        await bench.pass(115)
        #expect(a.frame.minX == 115 && bench.server.row(a).frame.minX == 85)
        let answer = try await a.getAxRect(.nonCancellableOnBench(bench))
        #expect(answer?.minX == 230) // The app already says where it will be
        try await bench.settle()
        #expect(bench.log.inOrder(.slides("a"), .moved("a"), .landed("a")) && a.frame.minX == 230)
        try await bench.finish()
    }

    @Test func anotherProgramSwitchesTheFlagOnWhenTheAppComesToTheFront() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), b = bench.window("b", on: "1")
        b.benchApp.getsAnimatesInFront = true
        bench.click(b)
        #expect(b.benchApp.animates && !a.benchApp.animates && bench.log.inOrder(.focused("b"), .animates("b")))
        try await bench.finish()
    }

    /// Measured on a Mac: 4, 3, 2, 1, 9 with 40 ms between the keys sometimes ended on 1 or 2, because the app of a
    /// workspace that was only passed through came to the front last, and the model followed it back.
    @Test(arguments: [false, true]) func aLateAppOfAWorkspacePassedThrough(comesLate: Bool) async throws {
        let bench = try await PassBench()
        for name in ["5", "4", "3", "2", "1", "9"] { bench.window("w\(name)", on: name) }
        for name in ["4", "3", "2", "1", "9", "5"] { try await bench.show(name) }
        bench.refreshesFollow = true
        if comesLate { bench.app("w1").comesToFrontAfter = 100 }
        for name in ["4", "3", "2", "1", "9"] { bench.command("workspace \(name)"); await bench.pass(40) }
        try await bench.settle()
        if comesLate {
            #expect(bench.log.inOrder(.askFocus("w1"), .askFocus("w9"), .focused("w9"), .focused("w1"), .askFocus("w9"), .focused("w9")))
        }
        #expect(globalFocus.workspace.name == "9" && bench.mac.front?.label == "w9")
        try await bench.finish()
    }

    @Test func theListIsFrontToBackAndCanFail() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), b = bench.window("b", on: "1")
        bench.click(a); bench.click(b)
        #expect(bench.server.onScreen()?.map(\.id) == [b, a].map(\.windowId.rawId))
        a.movesItself(to: Point(x: 5000, y: 5000))
        #expect(bench.server.onScreen()?.count == 1)
        bench.server.fails = true
        #expect(bench.server.onScreen() == nil)
        try await bench.finish()
    }

    @Test func aTabTakesThePlaceOfAnother() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), tab = bench.window("tab 1", on: "1", app: "tabs")
        bench.click(tab)
        try await bench.onePass()
        let place = tab.frame
        let other = bench.selectTab("tab 2", insteadOf: tab)
        try await bench.onePass()
        #expect(other.nodeWorkspace?.name == "1" && other.frame.topLeftCorner == place.topLeftCorner && other.frame.size == place.size)
        #expect(tab.lifeStatus == .invisible && a.frame.maxX <= other.frame.minX)
        #expect(globalFocus.windowOrNil === other)
        try await bench.finish()
    }

    @Test func pictureCallsAreInTheSameLog() async throws {
        let bench = try await PassBench()
        bench.pictures.answers = .held
        let task = Task { @MainActor in await bench.pictures.call("begin"); bench.window("a", on: "1").setAxFrame(Point(x: 1, y: 30), nil) }
        await bench.pass(50)
        #expect(bench.log.has(.picture("begin")) && !bench.log.has(.ask("a")))
        bench.pictures.answer("begin")
        await task.value
        try await bench.settle()
        #expect(bench.log.inOrder(.picture("begin"), .pictured("begin"), .ask("a"), .moved("a")))
        try await bench.finish()
    }

    @Test func aRemovedDisplayGivesItsWindowsToTheOther() async throws {
        let bench = try await PassBench(.sideBySide)
        let left = bench.window("left", on: "1"), right = bench.window("right", on: "2")
        #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
        try await bench.onePass()
        #expect(right.frame.minX >= 1920 && left.frame.maxX <= 1920)
        bench.setDisplays(.one)
        #expect(right.frame.minX < 1920)
        try await bench.onePass()
        #expect(right.isInCorner != left.isInCorner) // One of the two workspaces is hidden now
        try await bench.finish()
    }

    @Test func quittingBringsParkedWindowsBack() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), b = bench.window("b", on: "2"), hung = bench.window("hung", on: "2")
        try await bench.show("2"); try await bench.show("1")
        #expect(!a.isInCorner && b.isInCorner && hung.isInCorner)
        hung.benchApp.answers = .held
        bench.quit()
        #expect(!b.isInCorner && hung.isInCorner)
        try await bench.finish()
    }
}

extension CancellationMode {
    /// Lets the bench's clock run while the test itself waits for an app.
    @MainActor fileprivate static func nonCancellableOnBench(_ bench: PassBench) -> CancellationMode {
        Task { @MainActor in await bench.pass(0) }
        return .nonCancellable
    }
}
