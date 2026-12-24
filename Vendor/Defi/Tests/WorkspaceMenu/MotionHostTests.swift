import CoreGraphics
import DefiModel
import Dispatch
import Synchronization
import Testing

@testable import DefiMacOS

/// Stands in for Defi, the captures and the system. Nothing reaches the screen.
final class FakeStage: MotionStage {
    struct State: Sendable {
        var covering: Set<CGDirectDisplayID> = []
        var moving = false
        var refuses: [CGDirectDisplayID: String] = [:]
        var begun: [(CGDirectDisplayID, MotionPlanner.Run)] = []
        var cancelled: [String] = []
        var obstacle: String?
        var obstacleReads = 0
        var running: [Bool] = []
        var pictures = 0
        var overlays: Set<CGDirectDisplayID> = [1, 2]
        var refreshes = 0
    }
    let state = Box(State())

    var isMoving: Bool { state.value.moving }
    func isCovering(_ display: CGDirectDisplayID) -> Bool { state.value.covering.contains(display) }
    func hide(_ display: CGDirectDisplayID) { state.change { $0.covering.remove(display) } }
    func planner(for display: CGDirectDisplayID) -> MotionPlanner? {
        fakePlanner(display == 1 ? landscape : portrait)
    }
    @NavigationActor func begin(_ slide: MotionPlanner.Slide, rows: [MotionScene.Row], floating: Set<CGWindowID>,
        closed: Set<CGWindowID>, on display: CGDirectDisplayID) -> String? {
        let run = slide.run
        state.change {
            $0.begun.append((display, run))
            // Like Defi, a refusal takes the running motion away.
            if $0.refuses[display] == nil { $0.covering.insert(display); $0.moving = true } else { $0.covering.remove(display) }
        }
        return state.value.refuses[display]
    }
    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID, fading: Bool) {
        state.change {
            $0.covering.remove(display)
            $0.moving = false
            $0.cancelled.append("\(display) \(reason)\(fading ? " fading" : "")")
        }
    }
    @NavigationActor var lastRows: [MotionScene.Row] { [] }
    @MainActor func obstacle() -> String? { state.change { $0.obstacleReads += 1 }; return state.value.obstacle }
    @MainActor func setRunning(_ running: Bool) { state.change { $0.running.append(running); if !running { $0.pictures = 0 } } }
    @MainActor func refreshDisplays() { state.change { $0.refreshes += 1 } }
    @MainActor func findOverlay(_ display: CGDirectDisplayID) -> Bool { state.value.overlays.contains(display) }
    @MainActor func noteWindows(_ windows: [MotionWindow]) { let count = windows.count; state.change { $0.pictures = count } }
    @MainActor func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) {}
    @MainActor func observe(_ host: MotionHost) {}
    @MainActor var overlayWindows: Set<CGWindowID> { [] }
    @MainActor var pictureBytes: Int { state.value.pictures }
    func noteInput() {}
    var missingCalls: [String] { [] }
}

private func fakePlanner(_ area: CGRect) -> MotionPlanner { planner(area) }

/// One after the other: some of them hold up Defi's queue, which all share.
@MainActor @Suite(.serialized) struct MotionHostTests {
    private let stage = FakeStage()
    private let clock = FakeClock()
    private let host: MotionHost

    init() {
        host = MotionHost(stage: stage, clock: clock.motion, watchdogThread: false)
        host.enabled = true
    }

    private func begin(_ plans: MotionPlan..., within: Duration = .milliseconds(12)) async -> [CGDirectDisplayID: MotionAnswer] {
        await host.begin(plans, in: scene(), deadline: clock.now + within)
    }
    /// Until everything queued so far has run on Defi's queue and then on the main thread.
    private func settle() async {
        for _ in 0..<3 {
            await withCheckedContinuation { done in NavigationActor.enqueue { done.resume() } }
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
    }
    private var cancelled: [String] { stage.state.value.cancelled }

    @Test func coversAndCounts() async {
        #expect(await begin(switching([leaving(1), arriving(2)])) == [1: .covered])
        #expect(host.isCovered(1))
        #expect(host.isMoving)
        #expect(host.health().covered == 1)
        #expect(host.health().state == "ready")
    }

    @Test func eachDisplayGetsItsOwnAnswer() async {
        let still = MotionPlan(display: 2, kind: .layout, windows: [moving(3, portrait, portrait, role: .still)], focused: nil)
        let answers = await begin(switching([leaving(1), arriving(2)]), still)
        #expect(answers == [1: .covered, 2: .plain(MotionReason.nothingMoves)])
        #expect(stage.state.value.begun.map(\.0) == [1])
        #expect(!host.isCovered(2))
    }

    @Test func defisReasonComesThrough() async {
        stage.state.change { $0.refuses[1] = "background" }
        #expect(await begin(switching([leaving(1)])) == [1: .plain("background")])
        #expect(host.health().plain == ["background": 1])
    }

    // MARK: Reasons for plain

    @Test(arguments: [MotionReason.reduceMotion, MotionReason.lowPower, MotionReason.permission, MotionReason.captureCall])
    func anObstacleIsPlainAndDropsThePictures(_ reason: String) async {
        host.noteWindows([leaving(1)])
        #expect(stage.state.value.pictures == 1)
        stage.state.change { $0.obstacle = reason }
        host.system(.settings)
        #expect(stage.state.value.pictures == 0)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(reason)])
        #expect(host.health().state == reason)
        #expect(stage.state.value.begun.isEmpty)
        // Gone again: read after 5 s at the latest, but not at each call, which is slow without the permission.
        stage.state.change { $0.obstacle = nil }
        let reads = stage.state.value.obstacleReads
        #expect(await begin(switching([leaving(1)])) == [1: .plain(reason)])
        #expect(stage.state.value.obstacleReads == reads)
        clock.advance(.seconds(5))
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    @Test func offIsPlainAndDropsThePictures() async {
        host.noteWindows([leaving(1)])
        host.enabled = false
        #expect(stage.state.value.pictures == 0)
        #expect(stage.state.value.running == [true, false])
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.off)])
        host.noteWindows([leaving(1)])
        #expect(stage.state.value.pictures == 0)
    }

    @Test func aFullscreenDisplayIsPlainAndTheOtherMoves() async {
        host.setFullscreenDisplays([2])
        let answers = await begin(switching([leaving(1)]), switching([leaving(3, portrait)], on: 2))
        #expect(answers == [1: .covered, 2: .plain(MotionReason.fullscreen)])
    }

    @Test func aDisplayWithoutAnOverlayIsPlainAndGetsOne() async {
        stage.state.change { $0.overlays = [] }
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.display)])
        #expect(stage.state.value.refreshes == 1)
    }

    // MARK: Deadline

    /// Holds up Defi's queue until the returned closure is called.
    private func stall() -> @Sendable () -> Void {
        let gate = DispatchSemaphore(value: 0)
        NavigationActor.enqueue { gate.wait() }
        return { gate.signal() }
    }

    @Test func theDeadlineWinsWhileDefiIsBusy() async {
        let release = stall()
        let clock = clock
        // After begin has asked for its timer.
        DispatchQueue.main.async { clock.advance(.milliseconds(12)) }
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.late)])
        release()
        await settle()
        // The start that comes too late covers nothing.
        #expect(stage.state.value.begun.isEmpty)
        #expect(!host.isCovered(1))
    }

    @Test func aStartPastTheDeadlineGivesUpWithoutTheTimer() async {
        #expect(await begin(switching([leaving(1)]), within: .zero) == [1: .plain(MotionReason.late)])
        #expect(stage.state.value.begun.isEmpty)
    }

    @Test func aLateStartTakesTheRunningCoverAway() async {
        _ = await begin(switching([leaving(1), arriving(2)]))
        #expect(await begin(switching([leaving(2), arriving(3)]), within: .zero) == [1: .plain(MotionReason.late)])
        await settle()
        #expect(cancelled == ["1 late fading"])
    }

    @Test func onlyOneSideWinsEachRace() async {
        for _ in 0..<300 {
            let start = MotionStart(deadline: .now + .seconds(60))
            async let claimed = Task.detached { if case .won = start.claim(now: .now) { true } else { false } }.value
            async let expired = Task.detached { start.expire() }.value
            let results = await (claimed, expired)
            #expect(results.0 != results.1)
        }
    }

    @Test func aCancelBeforeTheStartWins() async {
        let release = stall()
        let host = host
        DispatchQueue.main.async { host.cancel("pause", on: 1, fading: false); release() }
        let answers = await begin(switching([leaving(1)]), switching([leaving(3, portrait)], on: 2))
        #expect(answers == [1: .plain("pause"), 2: .covered])
        #expect(stage.state.value.begun.map(\.0) == [2])
    }

    // MARK: Interrupted

    @Test func aRunningMotionBends() async {
        _ = await begin(switching([leaving(1), arriving(2)]))
        // 1-2-3: window 2 leaves from the place its picture was going to.
        #expect(await begin(switching([leaving(2, CGRect(origin: parked, size: leftHalf.size)), arriving(3)])) == [1: .covered])
        #expect(stage.state.value.begun.count == 2)
        #expect(stage.state.value.begun[1].1.ends[2] == leftHalf.offsetBy(dx: 0, dy: -960))
        #expect(cancelled.isEmpty)
        // A target that changes only in y bends it once more.
        _ = await begin(switching([moving(3, leftHalf, leftHalf.offsetBy(dx: 0, dy: 50))]))
        #expect(stage.state.value.begun.count == 3)
        // The same target again does not.
        #expect(await begin(switching([moving(3, leftHalf, leftHalf.offsetBy(dx: 0, dy: 50))])) == [1: .covered])
        #expect(stage.state.value.begun.count == 3)
    }

    @Test func aPlainAnswerNeverLeavesTheOldCoverUp() async {
        _ = await begin(switching([leaving(1), arriving(2)]))
        host.setFullscreenDisplays([1])
        #expect(await begin(switching([leaving(2)])) == [1: .plain(MotionReason.fullscreen)])
        #expect(!host.isCovered(1))
    }

    // MARK: End

    @Test func tellsStillAndLiftedOnce() async {
        let told = Box<[String]>([])
        host.onStill = { told.change { $0.append("still") } }
        host.onLifted = { display in told.change { $0.append("lifted \(display)") } }
        _ = await begin(switching([leaving(1)]))
        await settle()
        #expect(told.value.isEmpty)
        stage.state.change { $0.moving = false }
        host.motionStopped()
        host.motionStopped()
        await settle()
        #expect(told.value == ["still"])
        #expect(host.isCovered(1))
        stage.hide(1)
        host.lookAtOverlays()
        host.lookAtOverlays()
        await settle()
        #expect(told.value == ["still", "lifted 1"])
    }

    @Test func theWatchdogEndsAForgottenCover() async {
        let lifted = Box(0)
        host.onLifted = { _ in lifted.change { $0 += 1 } }
        _ = await begin(switching([leaving(1)]))
        clock.advance(.milliseconds(4500))
        host.lookAtOverlays()
        #expect(!host.isCovered(1))
        await settle()
        #expect(lifted.value == 1)
        #expect(host.health().watchdog == 1)
        #expect(cancelled == ["1 watchdog"])
    }

    @Test func aClickFades() async {
        _ = await begin(switching([leaving(1)]))
        host.noteInput(click: false)
        await settle()
        #expect(host.isCovered(1))
        host.noteInput(click: true)
        await settle()
        #expect(cancelled == ["1 click fading"])
    }

    @Test func cancelsOneDisplayOrAll() async {
        _ = await begin(switching([leaving(1)]), switching([leaving(3, portrait)], on: 2))
        host.cancel("drag", on: 2, fading: false)
        await settle()
        #expect(cancelled == ["2 drag"])
        host.cancel("pause", on: nil, fading: true)
        await settle()
        #expect(cancelled == ["2 drag", "1 pause fading"])
    }

    @Test(arguments: [
        (MotionHost.SystemEvent.lock, MotionHost.SystemEvent.unlock, MotionReason.locked, 0),
        (.sessionLeft, .sessionBack, MotionReason.locked, 0),
        // Asleep the pictures stay: they are still good afterwards.
        (.sleep, .wake, MotionReason.asleep, 1),
    ])
    func endsWhileAway(_ away: MotionHost.SystemEvent, _ back: MotionHost.SystemEvent, _ reason: String, _ pictures: Int) async {
        host.noteWindows([leaving(1)])
        _ = await begin(switching([leaving(1)]))
        host.system(away)
        await settle()
        #expect(!host.isCovered(1))
        #expect(stage.state.value.pictures == pictures)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(reason)])
        host.system(back)
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    @Test func displayChangesEndTheMotion() async {
        _ = await begin(switching([leaving(1)]))
        host.system(.displays)
        await settle()
        #expect(cancelled == ["1 displays changed"])
        #expect(stage.state.value.refreshes == 1)
    }

    @Test func quittingHidesTheCoverAtOnce() async {
        _ = await begin(switching([leaving(1)]))
        let release = stall()
        host.system(.quit)
        // Not after a turn of any queue: there may be none.
        #expect(!host.isCovered(1))
        release()
        await settle()
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.quitting)])
    }
}
