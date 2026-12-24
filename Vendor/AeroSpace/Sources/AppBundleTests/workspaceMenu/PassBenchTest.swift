@testable import AppBundle
import AppKit
import Common
import Testing

/// The bench itself, on today's layout pass. The orders here are today's, not what they should be.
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
        try await bench.settle()
        #expect(bench.log.inOrder(.ask("new"), .moved("new"), .askFocus("new"), .read("old"), .hide("old"), .ended("workspace 2")))
        #expect(!new.isInCorner && old.isInCorner && bench.mac.front === new)
        try await bench.finish()
    }

    @Test func aSlowAppHoldsTheFocusAndTheOldWindowsOnlySoLong() async throws {
        let bench = try await PassBench()
        let old = bench.window("old", on: "1"), new = bench.window("new", on: "2")
        try await bench.show("2"); try await bench.show("1")
        new.benchApp.answers = .held
        bench.command("workspace 2")
        try await bench.until("old is hidden") { bench.log.has(.hide("old")) }
        #expect(bench.log.inOrder(.ask("new"), .askFocus("new"), .hide("old")) && !bench.log.has(.moved("new")))
        new.benchApp.answers = .after(0)
        try await bench.settle()
        #expect(!new.isInCorner && old.isInCorner)
        try await bench.finish()
    }

    @Test func theLogIsTheSameEveryTime() async throws {
        var logs: [String] = []
        for _ in 0 ..< 3 {
            let bench = try await PassBench(.sideBySide)
            for i in 0 ..< 6 {
                bench.window("w\(i)", on: "\(i % 3 + 1)", app: "app\(i % 4)").benchApp.answers = .after(i * 7)
            }
            bench.refreshesFollow = true
            for number in [2, 3, 1, 2] { bench.command("workspace \(number)"); await bench.pass(9) }
            try await bench.settle()
            logs.append(bench.log.text)
            try await bench.finish()
        }
        #expect(!logs[0].isEmpty && logs[0] == logs[1] && logs[1] == logs[2])
    }

    @Test func appsAnswerLateFailAndRefuse() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1"), b = bench.window("b", on: "1"), c = bench.window("c", on: "1")
        a.benchApp.answers = .after(70)
        b.benchApp.failures = 1
        c.smallest = CGSize(width: 900, height: 200)
        let before = b.frame
        try await bench.onePass()
        #expect(bench.log.events.first { $0.mark == .moved("a") }?.at == 70)
        #expect(bench.log.has(.failed("b")) && b.frame.topLeftCorner == before.topLeftCorner)
        #expect(bench.log.has(.refused("c")) && c.frame.width == 900)
        c.refusesPositions = true
        let place = c.frame
        c.setAxFrame(Point(x: 5, y: 5), nil)
        try await bench.settle()
        #expect(c.frame.topLeftCorner == place.topLeftCorner)
        try await bench.finish()
    }

    @Test func aHeldAppAnswersOneByOneAndANewerFrameReplacesAnOldOne() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1")
        a.benchApp.answers = .held
        a.setAxFrame(Point(x: 10, y: 40), nil)
        a.setAxFrame(Point(x: 20, y: 40), nil)
        #expect(a.benchApp.openRequests == 2)
        a.benchApp.answerOne()
        #expect(bench.log.has(.dropped("a")) && !bench.log.has(.moved("a")))
        a.benchApp.answerOne()
        #expect(a.frame.minX == 20 && bench.waiting.isEmpty)
        try await bench.finish()
    }

    @Test func anAnimatingAppSlidesAndTheListShowsWhereItIs() async throws {
        let bench = try await PassBench()
        let a = bench.window("a", on: "1", at: Rect(topLeftX: 0, topLeftY: 100, width: 400, height: 300))
        bench.server.lag = 30
        // Today's writer switches the flag off. Another program switches it on again right before the position.
        a.benchApp.animates = true
        a.benchApp.beforeCall = { [app = a.benchApp] call, _ in if call == "position" { app.animates = true } }
        a.setAxFrame(Point(x: 230, y: 100), nil)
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
