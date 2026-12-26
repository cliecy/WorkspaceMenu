import CoreGraphics
import DefiModel
import Dispatch
import QuartzCore
import Foundation
import Synchronization
import Testing

@testable import DefiMacOS

/// Stands in for Defi, the captures and the system. Nothing reaches the screen.
final class FakeStage: MotionStage {
    struct State: Sendable {
        var covering: Set<CGDirectDisplayID> = []
        var moving = false
        /// Displays whose pictures stand still while others move.
        var still: Set<CGDirectDisplayID> = []
        var refuses: [CGDirectDisplayID: String] = [:]
        var begun: [(CGDirectDisplayID, MotionPlanner.Run)] = []
        /// What Defi was told about windows that are gone, with each start.
        var listed: [CGDirectDisplayID: [CGWindowID]] = [:]
        var closed: [CGDirectDisplayID: Set<CGWindowID>] = [:]
        var lastRows: [MotionScene.Row] = []
        var cancelled: [String] = []
        var order: [CGWindowID] = []
        var shift: CGFloat? = 0
        /// Displays whose row is in the hand, and what was asked of it.
        var held: [CGDirectDisplayID: UInt64] = [:]
        var rows: [Set<CGWindowID>] = []
        var travels: [CGFloat] = []
        var throwing: [CGFloat] = []
        var captured: [CGWindowID] = []
        var takenAt: [CGWindowID: TimeInterval] = [:]
        var sinceInput: TimeInterval = 100
        var obstacle: String?
        var obstacleReads = 0
        var running: [Bool] = []
        var pictures = 0
        var overlays: Set<CGDirectDisplayID> = [1, 2]
        var refreshes = 0
        var displays = [display(1, landscape), display(2, portrait)]
        var renewals = 0
        var granted = true
        var questions = 0
        /// Keeps the questions about the permission unanswered.
        var slow = false
    }
    @MainActor private var unanswered: [@MainActor @Sendable (Bool) -> Void] = []
    let state = Box(State())

    var isMoving: Bool { state.value.moving }
    func isMoving(_ display: CGDirectDisplayID) -> Bool { let now = state.value; return now.moving && !now.still.contains(display) }
    func isCovering(_ display: CGDirectDisplayID) -> Bool { state.value.covering.contains(display) }
    func hide(_ display: CGDirectDisplayID) { state.change { $0.covering.remove(display) } }
    func planner(for display: CGDirectDisplayID) -> MotionPlanner? {
        fakePlanner(display == 1 ? landscape : portrait)
    }
    @NavigationActor func begin(_ slide: MotionPlanner.Slide, rows: [MotionScene.Row], floating: Set<CGWindowID>,
        closed: Set<CGWindowID>, on display: CGDirectDisplayID) -> String? {
        let run = slide.run
        #expect(state.value.held[display] == nil, "The fingers still have it: nothing would ever land")
        state.change {
            $0.begun.append((display, run))
            $0.listed[display] = rows.map(\.id)
            $0.closed[display] = closed
            $0.lastRows = rows
            $0.order = slide.order
            // Like Defi, a refusal takes the running motion away.
            if $0.refuses[display] == nil { $0.covering.insert(display); $0.moving = true } else { $0.covering.remove(display) }
        }
        return state.value.refuses[display]
    }
    @NavigationActor func hold(_ slide: MotionPlanner.Slide, row: Set<CGWindowID>, rows: [MotionScene.Row], floating: Set<CGWindowID>,
        number: UInt64, on display: CGDirectDisplayID) -> Result<CGFloat, MotionPlain> {
        #expect(state.value.held[display] == nil)
        if let reason = state.value.refuses[display] {
            state.change { _ = $0.covering.remove(display) }
            return .failure(MotionPlain(reason: reason))
        }
        let run = slide.run
        state.change {
            $0.begun.append((display, run))
            $0.rows.append(row)
            $0.held[display] = number
            $0.covering.insert(display)
            $0.moving = true
        }
        return .success(state.value.shift ?? 0)
    }
    @NavigationActor func letGo(_ display: CGDirectDisplayID, velocity: CGFloat) {
        state.change { $0.held[display] = nil; $0.throwing.append(velocity) }
    }
    func travel(_ points: CGFloat, number: UInt64, at time: TimeInterval) {
        state.change { if $0.held.values.contains(number) { $0.travels.append(points) } }
    }
    @MainActor func capture(_ windows: [MotionWindow]) { let ids = windows.map(\.id); state.change { $0.captured += ids } }
    func pictureTakenAt(_ id: CGWindowID) -> TimeInterval? { state.value.takenAt[id] }
    var secondsSinceInput: TimeInterval { state.value.sinceInput }
    @NavigationActor func restack(_ order: [CGWindowID]) { state.change { $0.order = order } }
    @NavigationActor func cancel(_ reason: String, on display: CGDirectDisplayID, fading: Bool) {
        #expect(state.value.held[display] == nil, "The fingers still have it")
        state.change {
            $0.covering.remove(display)
            $0.moving = false
            $0.cancelled.append("\(display) \(reason)\(fading ? " fading" : "")")
        }
    }
    @NavigationActor func shift(on display: CGDirectDisplayID) -> CGFloat? { state.value.shift }
    @NavigationActor var lastRows: [MotionScene.Row] { state.value.lastRows }
    @MainActor func obstacle() -> String? { state.change { $0.obstacleReads += 1 }; return state.value.obstacle }
    @MainActor func askPermission(_ answer: @escaping @MainActor @Sendable (Bool) -> Void) {
        state.change { $0.questions += 1 }
        if state.value.slow { unanswered.append(answer) } else { answer(state.value.granted) }
    }
    /// The answer to the oldest open question.
    @MainActor func answer(_ granted: Bool) { unanswered.removeFirst()(granted) }
    @MainActor var displays: [MotionDisplay] { state.value.displays }
    @MainActor func renewWallpapers() {
        state.change { $0.renewals += 1; $0.refuses = [1: "background", 2: "background"] }
    }
    @MainActor func setRunning(_ running: Bool) { state.change { $0.running.append(running); if !running { $0.pictures = 0 } } }
    @MainActor func refreshDisplays() { state.change { $0.refreshes += 1 } }
    @MainActor func findOverlay(_ display: CGDirectDisplayID) -> Bool { state.value.overlays.contains(display) }
    @MainActor func noteWindows(_ windows: [MotionWindow], isAll: Bool) { let count = windows.count; state.change { $0.pictures = count } }
    @MainActor func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>) {}
    @MainActor func observe(_ host: MotionHost) {}
    @MainActor var overlayWindows: Set<CGWindowID> { [] }
    @MainActor var pictureBytes: Int { state.value.pictures }
    var missingCalls: [String] { [] }
}

/// Like the owner's desk: a plain screen at 60 Hz next to a built-in one with twice the pixels at 120 Hz.
private func display(_ id: CGDirectDisplayID, _ frame: CGRect) -> MotionDisplay {
    MotionDisplay(id: id, frame: frame, visibleFrame: frame, scale: id == 1 ? 1 : 2, refreshRate: id == 1 ? 60 : 120)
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

    @Test func thePicturesFollowTheOrderAlsoWithoutANewMotion() async {
        func scene(_ ids: CGWindowID..., raised: CGWindowID? = nil) -> MotionScene {
            MotionScene(onScreen: ids.map { .init(id: $0, pid: 1, layer: 0, frame: leftHalf) }, managed: [], raised: raised)
        }
        let plan = switching([leaving(1), arriving(2), arriving(3)])
        _ = await host.begin([plan], in: scene(1, 2, 3), deadline: clock.now + .milliseconds(12))
        #expect(stage.state.value.order == [1, 2, 3])
        _ = await host.begin([plan], in: scene(1, 2, 3, raised: 3), deadline: clock.now + .milliseconds(12))
        #expect(stage.state.value.begun.count == 1 && stage.state.value.order == [3, 1, 2])
        host.restack(scene(2, 3, 1))
        await settle()
        #expect(stage.state.value.begun.count == 1 && stage.state.value.order == [2, 3, 1])
    }

    @Test func howFarThePicturesAreFromTheirPlaces() async {
        #expect(await host.shift(on: 1) == nil) // Without a cover
        #expect(await begin(switching([leaving(1), arriving(2)])) == [1: .covered])
        stage.state.change { $0.shift = -320 }
        #expect(await host.shift(on: 1) == -320)
        #expect(await host.shift(on: 2) == nil)
        // Read from the layers: a picture has its last place at once, and an animation takes it there
        let root = CALayer()
        root.sublayers = [CALayer(), CALayer()]
        root.sublayers![1].position.x = 500
        #expect(DefiStage.shift(under: root) == 0)
        root.isHidden = true
        #expect(DefiStage.shift(under: root) == nil)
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

    // MARK: In the hand

    /// Two columns in view and one out of it.
    private let row = MotionPlan(display: 1, kind: .strip(travel: .zero), windows: [
        moving(1, leftHalf, leftHalf), moving(2, rightHalf, rightHalf), moving(3, rightHalf.offsetBy(dx: 800, dy: 0), rightHalf.offsetBy(dx: 800, dy: 0)),
        moving(4, CGRect(x: 200, y: 200, width: 300, height: 300), CGRect(x: 200, y: 200, width: 300, height: 300), role: .still),
    ], focused: 1)
    private func hold(_ plan: MotionPlan? = nil) async -> CGFloat? {
        await host.hold(plan ?? row, in: scene(), deadline: clock.now + .milliseconds(50))
    }
    /// One column further.
    private var next: MotionPlan {
        MotionPlan(display: 1, kind: .strip(travel: CGVector(dx: -800, dy: 0)), windows: [
            moving(1, leftHalf, leftHalf.offsetBy(dx: -800, dy: 0), role: .leaves), moving(2, rightHalf, leftHalf),
            moving(3, CGRect(origin: parked, size: rightHalf.size), rightHalf, role: .arrives),
        ], focused: 2)
    }

    @Test func theRowFollowsAndGoesOnFromTheHand() async {
        stage.state.change { $0.shift = 40 }
        #expect(await hold() == 40)
        #expect(stage.state.value.rows == [[1, 2, 3]])
        host.travel(-120, on: 1, at: 5)
        host.travel(-130, on: 2, at: 5)
        #expect(stage.state.value.travels == [-120])
        host.letGo(1, velocity: -900)
        #expect(await begin(next) == [1: .covered])
        #expect(stage.state.value.throwing == [-900])
        host.travel(-140, on: 1, at: 6) // Too late
        #expect(stage.state.value.travels == [-120])
        #expect(stage.state.value.begun.last?.1.ends[3] == rightHalf)
    }

    /// Nothing changes, and yet it has to get back.
    @Test func goingHomeIsAMotion() async {
        _ = await hold()
        let home = MotionPlan(display: 1, kind: .strip(travel: .zero), windows: Array(row.windows.prefix(2)), focused: 1)
        #expect(await begin(home) == [1: .covered])
        #expect(stage.state.value.begun.count == 2)
        // The same once more is on its way already
        #expect(await begin(home) == [1: .covered])
        #expect(stage.state.value.begun.count == 2)
    }

    /// Without the pictures it would jump from the hand to where the windows still are.
    @Test func whatIsUpIsNotRefusedWhenItIsLetGo() async {
        _ = await hold()
        host.system(.space)
        #expect(await begin(next, within: .zero) == [1: .covered])
        // From then on it is a motion like any other
        #expect(await begin(next) == [1: .plain(MotionReason.wallpaper)])
    }

    @Test func aHoldIsRefusedLikeAMotion() async {
        host.system(.space)
        #expect(await hold() == nil)
        #expect(stage.state.value.begun.isEmpty)
        clock.advance(.seconds(1))
        await settle()
        stage.state.change { $0.refuses = [1: "background"] }
        #expect(await hold() == nil)
        stage.state.change { $0.refuses = [:] }
        #expect(await host.hold(row, in: scene(), deadline: clock.now) == nil) // Too late
        #expect(await hold() != nil)
        #expect(await hold() == nil) // There is only one hand
        host.setFullscreenDisplays([1])
        await settle()
        #expect(cancelled.last == "1 \(MotionReason.fullscreen)")
        #expect(await hold() == nil)
    }

    @Test(arguments: [MotionHost.SystemEvent.lock, .sleep, .displays, .sessionLeft])
    func anEndTakesItOutOfTheHand(_ event: MotionHost.SystemEvent) async {
        _ = await hold()
        stage.state.change { $0.displays.removeLast() }
        host.system(event)
        await settle()
        #expect(!host.isCovered(1) && stage.state.value.held.isEmpty)
        host.travel(5, on: 1, at: 1)
        #expect(stage.state.value.travels.isEmpty)
    }

    @Test func aHangingMainThreadHidesNothing() async {
        _ = await hold()
        for _ in 1...20 {
            clock.advance(.milliseconds(400))
            host.beat()
            host.lookAtOverlays()
        }
        #expect(host.isCovered(1)) // For as long as somebody holds it
        clock.advance(.milliseconds(500))
        host.lookAtOverlays()
        #expect(!host.isCovered(1))
        await settle()
        #expect(stage.state.value.held.isEmpty)
        #expect(host.health().watchdog == 1)
        #expect(await hold() != nil)
        // Let go it has the usual time
        #expect(await begin(next) == [1: .covered])
        clock.advance(.seconds(4))
        host.lookAtOverlays()
        #expect(host.isCovered(1))
    }

    @Test func aWindowInViewWithoutAPicture() {
        #expect(planner(pictures: [2, 3, 4]).hold(row, in: scene(), running: nil) == nil)
        #expect(planner(pictures: [1, 2]).hold(row, in: scene(), running: nil)?.row == [1, 2, 3]) // Out of view, with the icon of its app
    }

    /// After a swipe the real windows are still on their way, some here and some there.
    @Test func theNextSwipeStartsFromWhereThePicturesGo() async throws {
        _ = await hold()
        _ = await begin(next)
        var again = row
        again.windows = [moving(1, leftHalf, leftHalf.offsetBy(dx: -800, dy: 0)), moving(2, rightHalf, leftHalf), moving(3, rightHalf, rightHalf)]
        #expect(await hold(again) != nil)
        let run = try #require(stage.state.value.begun.last?.1)
        #expect(run.ends[1] == leftHalf.offsetBy(dx: -800, dy: 0) && run.ends[2] == leftHalf && run.ends[3] == rightHalf)
    }

    /// Any order of everything that can happen to a row in the hand. The stage complains when the fingers are not asked first.
    @Test(arguments: 1...20 as ClosedRange<UInt64>) func nothingStaysInTheHand(_ seed: UInt64) async {
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        func roll(_ sides: UInt64) -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state % sides
        }
        for _ in 1...40 {
            switch roll(9) {
            case 0, 1: _ = await hold()
            case 2: host.travel(CGFloat(roll(400)), on: 1, at: 1)
            case 3: host.letGo(1, velocity: CGFloat(roll(1000)))
            case 4: _ = await begin(next)
            case 5: _ = await begin(switching([leaving(1), arriving(5)]))
            case 6: host.cancel("test", on: roll(2) == 0 ? nil : 1, fading: roll(2) == 0)
            case 7: host.land(1)
            default: clock.advance(.milliseconds(Int(roll(700)))); host.lookAtOverlays()
            }
        }
        host.cancel("end", on: nil, fading: false)
        await settle()
        #expect(stage.state.value.held.isEmpty && !host.isCovered(1))
    }

    @Test func onlyOldPicturesAreTakenAgain() {
        let now = CACurrentMediaTime()
        stage.state.change { $0.sinceInput = 2; $0.takenAt = [1: now - 1, 2: now - 3, 3: now - 9, 4: now - 9, 5: now - 9] }
        host.freshen([1, 2, 3, 4, 5].map { moving($0, leftHalf, leftHalf) })
        #expect(stage.state.value.captured == [2, 3, 4])
        stage.state.change { $0.moving = true; $0.captured = [] }
        host.freshen([moving(2, leftHalf, leftHalf)])
        #expect(stage.state.value.captured.isEmpty)
    }

    // MARK: Reasons for plain

    @Test(arguments: [MotionReason.reduceMotion, MotionReason.lowPower, MotionReason.captureCall])
    func anObstacleIsPlainAndDropsThePictures(_ reason: String) async {
        host.noteWindows([leaving(1)])
        #expect(stage.state.value.pictures == 1)
        stage.state.change { $0.obstacle = reason }
        host.system(.settings)
        #expect(stage.state.value.pictures == 0)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(reason)])
        #expect(host.health().state == reason)
        #expect(stage.state.value.begun.isEmpty)
        stage.state.change { $0.obstacle = nil }
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    // MARK: The permission

    @Test func withoutThePermissionItIsPlainAndDropsThePictures() async {
        host.noteWindows([leaving(1)])
        stage.state.change { $0.granted = false }
        host.system(.settings)
        #expect(stage.state.value.pictures == 0)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.permission)])
        #expect(host.health().state == MotionReason.permission)
        // Granted: noticed after 5 s at the latest, but the system is not asked at each call.
        stage.state.change { $0.granted = true }
        let questions = stage.state.value.questions
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.permission)])
        #expect(stage.state.value.questions == questions)
        clock.advance(.seconds(5))
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    @Test func nobodyWaitsForASlowQuestion() async {
        // Last known: granted. The next question hangs, and motions go on.
        clock.advance(.seconds(1))
        stage.state.change { $0.slow = true }
        #expect(await begin(switching([leaving(1), arriving(2)])) == [1: .covered])
        host.noteWindows([leaving(1)])
        #expect(stage.state.value.questions == 2)
        #expect(stage.state.value.pictures == 1)
        // Taken away meanwhile: counts once the answer is there, and ends the running motion.
        stage.answer(false)
        await settle()
        #expect(cancelled == ["1 \(MotionReason.permission)"])
        #expect(stage.state.value.pictures == 0)
    }

    @Test func anAnswerOlderThanAWakeDoesNotCount() async {
        stage.state.change { $0.slow = true }
        clock.advance(.seconds(1))
        host.noteWindows([])
        // Asked before the wake: only the question after it may turn motion off.
        host.system(.wake)
        host.system(.settings)
        stage.answer(false)
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
        #expect(stage.state.value.questions == 3)
        stage.answer(true)
        #expect(host.health().state == "ready")
    }

    @Test func windowsToldBeforeTheAnswerGetTheirPictures() async {
        host.enabled = false
        stage.state.change { $0.granted = false }
        host.enabled = true
        host.noteWindows([leaving(1), arriving(2)])
        await settle()
        #expect(stage.state.value.pictures == 0)
        stage.state.change { $0.granted = true }
        host.system(.settings)
        await settle()
        #expect(stage.state.value.pictures == 2)
    }

    @Test func anUnlockBringsThePicturesBack() async {
        host.noteWindows([leaving(1)])
        host.system(.lock)
        #expect(stage.state.value.pictures == 0)
        host.system(.unlock)
        // Locked again before Defi was ready: no picture of a locked screen.
        host.system(.lock)
        await settle()
        #expect(stage.state.value.pictures == 0)
        host.system(.unlock)
        await settle()
        #expect(stage.state.value.pictures == 1)
        // Switched off, nothing is remembered.
        host.enabled = false
        host.enabled = true
        await settle()
        #expect(stage.state.value.pictures == 0)
    }

    @Test func turnedOffWhileAskingStaysOff() async {
        host.enabled = false
        stage.state.change { $0.slow = true }
        host.enabled = true
        host.enabled = false
        let running = stage.state.value.running
        stage.answer(true)
        #expect(running.last == false)
        #expect(stage.state.value.running == running)
        #expect(host.health().state == MotionReason.off)
    }

    // MARK: The wallpaper

    @Test func afterASpaceChangeItIsPlainUntilTheNewWallpaperIsThere() async {
        host.system(.space)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.wallpaper)])
        #expect(stage.state.value.renewals == 0)
        clock.advance(.seconds(1))
        await settle()
        #expect(stage.state.value.renewals == 1)
        #expect(await begin(switching([leaving(1)])) == [1: .plain("background")])
        stage.state.change { $0.refuses = [:] }
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    @Test func aSecondSpaceChangeStartsTheWaitAgain() async {
        host.system(.space)
        clock.advance(.milliseconds(600))
        host.system(.space)
        clock.advance(.milliseconds(600))
        await settle()
        #expect(stage.state.value.renewals == 0)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.wallpaper)])
        clock.advance(.milliseconds(400))
        await settle()
        #expect(stage.state.value.renewals == 1)
        // And one that comes after the new pictures were asked for: they no longer count, even if they arrive.
        stage.state.change { $0.refuses = [:] }
        host.system(.space)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.wallpaper)])
    }

    @Test func aSleepingDisplayIsNotPictured() async {
        host.system(.space)
        host.system(.sleep)
        clock.advance(.seconds(1))
        await settle()
        #expect(stage.state.value.renewals == 0)
        host.system(.wake)
        #expect(await begin(switching([leaving(1)])) == [1: .plain(MotionReason.wallpaper)])
        clock.advance(.seconds(1))
        await settle()
        #expect(stage.state.value.renewals == 1)
    }

    @Test func aSpaceChangeWhileOffTakesNoPictures() async {
        host.system(.space)
        host.enabled = false
        clock.advance(.seconds(1))
        await settle()
        #expect(stage.state.value.renewals == 0)
        host.enabled = true
        #expect(await begin(switching([leaving(1)])) == [1: .covered])
    }

    // MARK: A closed window

    private func row(_ id: CGWindowID, _ frame: CGRect = leftHalf) -> MotionScene.Row {
        .init(id: id, pid: 1, layer: 0, frame: frame)
    }
    private func start(_ plans: MotionPlan..., rows: [MotionScene.Row], managed: Set<CGWindowID>) async {
        let scene = MotionScene(onScreen: rows, managed: managed)
        let answers = await host.begin(plans, in: scene, deadline: clock.now + .milliseconds(12))
        #expect(answers.values.allSatisfy { $0 == .covered })
    }

    @Test(arguments: [false, true])
    func aClosedWindowDoesNotFlashUpInASwitch(_ stillListed: Bool) async {
        await start(switching([leaving(1), arriving(2)]), rows: [row(1), row(5)], managed: [1, 2, 5])
        // 5 is closed. macOS lists it a little longer, or not.
        await start(switching([leaving(2), arriving(3)]), rows: [row(2)] + (stillListed ? [row(5)] : []), managed: [1, 2, 3])
        #expect(stage.state.value.listed[1] == (stillListed ? [2, 5] : [2]))
        #expect(stage.state.value.closed[1] == (stillListed ? [5] : []))
        // Still listed at the switch after that: as before.
        await start(switching([leaving(3), arriving(1)]), rows: [row(3)] + (stillListed ? [row(5)] : []), managed: [1, 2, 3])
        #expect(stage.state.value.closed[1] == (stillListed ? [5] : []))
    }

    @Test func aLayoutBesideASwitchKeepsItsClosingPicture() async {
        let old = portrait.divided(atDistance: 800, from: .minYEdge)
        await start(switching([leaving(1), arriving(2)]), rows: [row(1), row(5, old.slice), row(6, old.remainder)],
            managed: [1, 2, 5, 6])
        let layout = MotionPlan(display: 2, kind: .layout, windows: [moving(6, old.remainder, portrait)], focused: nil)
        await start(switching([leaving(2), arriving(1)]), layout, rows: [row(2), row(6, old.remainder)], managed: [1, 2, 6])
        #expect(stage.state.value.listed == [1: [2, 6], 2: [2, 6, 5]])
        #expect(stage.state.value.closed == [1: [], 2: []])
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

    /// In steps of the clock, each with whatever it sets off.
    private func pass(_ milliseconds: Int) async {
        for _ in 0..<(milliseconds / 15) { clock.advance(.milliseconds(15)); await settle() }
    }

    @Test func aLandingWaitsForItsOwnPicturesOnly() async {
        _ = await begin(switching([leaving(1)]), switching([leaving(3, portrait)], on: 2))
        host.land(1)
        host.land(2)
        await settle()
        await pass(300)
        // Pictures that travel are never cut.
        #expect(cancelled.isEmpty)
        stage.state.change { $0.still = [1] }
        await pass(45)
        // Defi has its chance to end it as it always does.
        #expect(cancelled.isEmpty)
        await pass(60)
        #expect(cancelled == ["1 \(MotionReason.landed) fading"])
        #expect(host.isCovered(2))
    }

    @Test func aMotionThatDefiEndedIsNotEndedAgain() async {
        _ = await begin(switching([leaving(1)]))
        host.land(1)
        stage.state.change { $0.moving = false }
        stage.hide(1)
        await pass(150)
        #expect(cancelled.isEmpty)
    }

    @Test func aNewStartTakesTheLandingBack() async {
        _ = await begin(switching([leaving(1), arriving(2)]))
        host.land(1)
        await pass(30)
        _ = await begin(switching([leaving(2), arriving(3)]))
        // Also with the pictures already still: the engine is not done under the new one.
        stage.state.change { $0.still = [1] }
        await pass(150)
        #expect(cancelled.isEmpty)
        host.land(1)
        await pass(90)
        #expect(cancelled == ["1 \(MotionReason.landed) fading"])
    }

    @Test func itSaysWhetherMotionCanRun() async {
        #expect(host.standstill == nil)
        stage.state.change { $0.granted = false }
        host.system(.settings)
        #expect(host.standstill == MotionReason.permission)
        host.enabled = false
        #expect(host.standstill == MotionReason.off)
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
        stage.state.change { $0.displays.removeLast() }
        host.system(.displays)
        await settle()
        #expect(cancelled == ["1 displays changed"])
        #expect(stage.state.value.refreshes == 1)
        // Back again: compared with the last change, not with the start.
        _ = await begin(switching([leaving(1)]))
        stage.state.change { $0.displays.append(display(2, portrait)) }
        host.displaysChanged()
        await settle()
        #expect(cancelled == ["1 displays changed", "1 displays changed"])
    }

    @Test func aNoticeWithoutAChangeLeavesTheCoverUp() async {
        _ = await begin(switching([leaving(1)]))
        for _ in 0..<5 { host.system(.displays) }
        host.displaysChanged()
        await settle()
        #expect(host.isCovered(1))
        #expect(cancelled.isEmpty)
        #expect(stage.state.value.refreshes == 0)
        // What the notice may also mean is still looked at.
        stage.state.change { $0.obstacle = MotionReason.lowPower }
        host.system(.displays)
        await settle()
        #expect(!host.isCovered(1))
    }

    @Test(arguments: [
        display(2, portrait.offsetBy(dx: 0, dy: 10)), MotionDisplay(id: 3, frame: portrait, visibleFrame: portrait, scale: 2, refreshRate: 120),
        MotionDisplay(id: 2, frame: portrait, visibleFrame: portrait.insetBy(dx: 0, dy: 20), scale: 2, refreshRate: 120),
        MotionDisplay(id: 2, frame: portrait, visibleFrame: portrait, scale: 1, refreshRate: 120),
        MotionDisplay(id: 2, frame: portrait, visibleFrame: portrait, scale: 2, refreshRate: 60),
    ])
    func everyRealChangeOfADisplayCounts(_ changed: MotionDisplay) async {
        _ = await begin(switching([leaving(1)]))
        stage.state.change { $0.displays[1] = changed }
        host.system(.displays)
        await settle()
        #expect(!host.isCovered(1))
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

    /// Another app is nearly always the active one, and macOS holds other processes' notices back then. The names are
    /// made up: the real ones would tell every app on this Mac that the screen is locked.
    @Test func aLockIsHeardWhileAnotherAppIsActive() async {
        let center = DistributedNotificationCenter.default(), names = (lock: "test.lock.\(UUID())", unlock: "test.unlock.\(UUID())")
        let wasSuspended = center.suspended
        center.suspended = true
        defer { center.suspended = wasSuspended }
        let observers = DefiStage.observeLock(host, lock: names.lock, unlock: names.unlock)
        func post(_ name: String, until isDone: () -> Bool) async {
            center.postNotificationName(.init(name), object: nil, userInfo: nil, options: [])
            let end = Date(timeIntervalSinceNow: 5)
            while !isDone(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        }
        await post(names.lock) { host.standstill == MotionReason.locked }
        #expect(host.standstill == MotionReason.locked)
        await post(names.unlock) { host.standstill != MotionReason.locked }
        #expect(host.standstill != MotionReason.locked && observers.count == 2)
    }
}
