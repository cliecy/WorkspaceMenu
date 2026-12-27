import Common
import CoreGraphics
import Foundation
import Testing
@testable import AppBundle

@MainActor
@Suite(.serializedGlobally)
struct RowPaceTest {
    /// The thread that hears the refreshes doesn't wait for the main one, and the apps get no order for each that was missed.
    @Test func ofTheTicksDuringABusyMomentOnlyTheNewestCounts() async {
        var told: [Double] = []
        let hop = NewestTick { told.append($0) }
        func hears(_ times: [Double]) {
            let over = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                for time in times { hop.heard(time) }
                over.signal()
            }
            over.wait() // The main thread is busy until then
        }
        func rests() async { await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } } }
        hears([1, 2, 3, 4])
        #expect(told.isEmpty)
        await rests()
        #expect(told == [4])
        hears([5])
        await rests()
        #expect(told == [4, 5])
    }

    @Test(arguments: [60, 120]) func aReversalReturnsToTheFirstColumn(_ rate: Int) {
        let out = FingerTrack.hand(-720, for: 300)
        let back = out.points.reversed().dropFirst().map { FingerTrack.Point(at: 600.ms - $0.at, x: $0.x) }
        let pace = pace([1, 1, 1, 1], perSecond: rate, FingerTrack(out.points + back))
        #expect(pace.astray == 0, "\(pace.table)")
        let final = pace.refreshes.suffix(rate / 5)
        #expect(final.allSatisfy { abs($0.windows[1] ?? 1000) <= 1 }, "\(pace.table)")
    }

    @Test func aLateRefreshCannotRewindTheGlide() {
        final class Link: RowDisplayLink {
            var isPaused = true
            func stop() {}
        }
        let make = makeRowDisplayLink
        defer { makeRowDisplayLink = make }
        var refresh: (@MainActor (ContinuousClock.Instant) -> Void)?
        makeRowDisplayLink = { _, told in refresh = told; return Link() }
        var steps: [ContinuousClock.Instant] = []
        let ticks = RowTicks(1) { steps.append($0); return true }
        ticks.run()
        let now = EngineTime.current.now()
        for ms in [16, 16, 8, 24] { refresh?(now + .milliseconds(ms)) }
        ticks.stop()
        refresh?(now + .milliseconds(32))
        #expect(steps == [now + .milliseconds(16), now + .milliseconds(24)])
    }

    @Test func slowWindowsStartBeforeTheNextRefresh() {
        let track = FingerTrack.hand(-900, for: 300)
        let run = pace([5, 5, 5, 5], perSecond: 120, track)
        // With a flag read and a move each taking 5 ms, waiting for the
        // refresh first left both columns about 50 points behind.
        for id in [1, 2] {
            let held = run.only([id]).held
            #expect(held.behind.mean < 45 && held.missed <= 8, "\(held)\n\(run.table)")
        }
    }

    @Test(arguments: [false, true])
    func aRefusedCaptureFallsBackToPacedMoves(replace: Bool) {
        let apps = [5, 5, 5, 5].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) },
            windows: apps.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        world.habits.covers = .saysPlain
        let run = MacRun(world)
        swipesPictures = true
        picturesPerSecond = { _ in 120 }
        run.mac.pass(1500.ms)
        let track = FingerTrack.hand(-900, for: 300)
        let pace = run.plays(track, perSecond: 120, replaceAt: replace ? track.points[18].at : nil)
        if !replace {
            #expect(pace.only([2]).held.behind.mean < 44, "\(pace.table)")
        }
        #expect(run.mac.covers.isEmpty && run.mac.keyWindow?.id == 2)
        #expect(pace.refreshes.last?.windows[2] == -960)
        #expect(run.end().faults.isEmpty)
    }

    @Test func highRateInputUsesTheNextStepOnlyOnce() {
        let track = FingerTrack((0...60).map { i in
            FingerTrack.Point(at: (i * 8).ms, x: -CGFloat(min(i, 60 - i)) * 24)
        })
        let apps = [1, 15, 1, 1].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) },
            windows: apps.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        let run = MacRun(world)
        picturesPerSecond = { _ in 60 }
        run.mac.pass(1500.ms)
        let before = run.mac.windows[1]!.positions
        var writesAtLift: Int?
        run.mac.clock.at(run.mac.clock.now + 480.ms) {
            MainActor.assumeIsolated { writesAtLift = run.mac.windows[1]!.positions - before }
        }
        let pace = run.plays(track, perSecond: 60)
        // 60 input reports, 29 display periods. Count only the held part.
        #expect(writesAtLift == 29)
        #expect(pace.only([2]).held.behind.mean < 110, "\(pace.table)")
        #expect(pace.only([1]).held.behind.mean < 35, "\(pace.table)")
        #expect(pace.refreshes.last?.windows[2] == 0 && run.mac.keyWindow?.id == 1)
        #expect(run.end().faults.isEmpty)
    }

    @Test func aTurnCanReplaceARepeatedPositionWhileTheFlagIsBeingRead() {
        let track = FingerTrack((0...60).map { i in
            FingerTrack.Point(at: (i * 8).ms, x: -CGFloat(min(i, 60 - i)) * 24)
        })
        let apps = [1, 40, 1, 1].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) },
            windows: apps.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        world.seed = 7
        let run = MacRun(world)
        picturesPerSecond = { _ in 60 }
        // The reports at 200 and 280 ms have the same position. The report
        // at 288 ms arrives before the second flag read has returned.
        run.mac.pass(1500.ms + 9 * (1_000_000 / 60) / 16)
        let before = run.mac.windows[2]!.positions
        let pace = run.plays(track, perSecond: 60)
        let shifts = pace.refreshes.filter { $0.isHeld }.compactMap { $0.windows[2] }
        let returned = zip(shifts, shifts.dropFirst()).first { $0 < $1 }
        #expect(returned?.0 == -600 && returned?.1 == -576, "\(pace.table)")
        #expect(run.mac.windows[2]!.positions - before == 7)
        #expect(pace.refreshes.last?.windows[2] == 0 && run.mac.keyWindow?.id == 1)
        #expect(run.end().faults.isEmpty)
    }

    @Test(arguments: [60, 120])
    func aSlowTargetDoesNotNeedAnotherRoundTripForTheLastPoints(_ rate: Int) {
        let apps = [1, 40, 1, 1].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) },
            windows: apps.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        world.seed = 41 // The slow app finishes reading its flag just before the target's last step.
        let run = MacRun(world)
        picturesPerSecond = { _ in rate }
        run.mac.pass(1500.ms)
        let before = run.mac.windows[2]!.positions
        let pace = run.plays(.hand(-900, for: 300), perSecond: rate)
        // A sixth move would leave this window short of its goal for another 80 ms.
        #expect(run.mac.windows[2]!.positions - before == 5, "\(pace.table)")
        #expect(pace.refreshes.filter { $0.at >= 460.ms }.allSatisfy { $0.windows[2] == -960 }, "\(pace.table)")
        #expect(run.mac.keyWindow?.id == 2)
        #expect(run.end().faults.isEmpty)
    }

    @Test(arguments: [60, 120], [false, true])
    func aCancelledSlowRowReturnsWithItsFocus(_ rate: Int, _ sameApp: Bool) {
        let apps = [5, 5, 5, 5].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) },
            windows: apps.indices.map { MacWorld.Window(app: sameApp ? 1 : $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        let run = MacRun(world)
        picturesPerSecond = { _ in rate }
        run.mac.pass(1500.ms)
        let pace = run.plays(.hand(-900, for: 300), perSecond: rate, cancel: true)
        #expect(pace.refreshes.contains { ($0.windows[1] ?? 0) < -100 })
        #expect(pace.refreshes.last?.windows[1] == 0 && pace.refreshes.last?.windows[2] == 0)
        #expect(run.mac.keyWindow?.id == 1 && strips["1"]?.strip.offset == 0)
        #expect(run.end().faults.isEmpty)
    }

    /// Four columns of half the display. The apps take this long for each answer.
    private func pace(_ costs: [Double], perSecond rate: Int, _ track: FingerTrack) -> RowPace {
        let apps = costs.map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) }, windows: costs.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        world.layouts = [1: .scrolling]
        let run = MacRun(world)
        picturesPerSecond = { _ in rate }
        defer { _ = run.end() }
        run.mac.pass(1500.ms)
        return run.plays(track, perSecond: rate)
    }

    /// The numbers, for reading: WM_ROW_PACE=1, or 2 for every refresh.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WM_ROW_PACE"] != nil)) func theNumbers() {
        let isLong = ProcessInfo.processInfo.environment["WM_ROW_PACE"] == "2"
        for (name, costs) in [("fast", [1, 1, 1, 1]), ("5 ms", [5, 5, 5, 5]), ("one of 15 ms", [1, 15, 1, 1]), ("one of 40 ms", [1, 40, 1, 1]), ("one of 100 ms", [1, 100, 1, 1])] as [(String, [Double])] {
            for rate in [60, 120] {
                for (way, track) in [("slow", FingerTrack.hand(-900, for: 900)), ("quick", .hand(-900, for: 300))] {
                    let pace = pace(costs, perSecond: rate, track)
                    print("PACE \(name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(rate) Hz \(way.padding(toLength: 5, withPad: " ", startingAt: 0)): \(pace.held)")
                    if isLong { print(pace.table) }
                }
            }
        }
    }

    /// Apps that answer within a refresh: every refresh shows a step, and every step is the way of the fingers.
    @Test(arguments: [60, 120], [900, 300]) func everyRefreshShowsAStep(_ rate: Int, _ time: Int) {
        for seed in 1 ... 5 as ClosedRange<UInt64> {
            let pace = pace([1, 1, 1, 1], perSecond: rate, .hand(-900, for: time, seed: seed)), held = pace.held
            #expect(pace.astray == 0 && held.tremble.most <= 1, "\(held)\n\(pace.table)")
        }
    }

    /// One slow app doesn't hold up the others.
    @Test(arguments: [40.0, 100]) func theOthersDontWait(_ cost: Double) {
        let pace = pace([1, 1, cost, 1], perSecond: 60, .hand(-900, for: 900)).only([1, 2, 4]), held = pace.held
        #expect(pace.astray == 0 && held.due > 40, "\(held)\n\(pace.table)")
    }

    /// With pictures no app is asked for a place while the fingers are there, so none can hold the row up. After that each window is
    /// asked as for any other scroll, and the pictures go.
    @Test(arguments: [1.0, 20, 50, 100], [900, 120]) func onPicturesNoWindowIsWritten(_ cost: Double, _ time: Int) {
        let apps = [1, cost, 1, cost].map { FakeApp.Traits(cost: .steady($0.ms), showsAfter: 2.ms ... 2.ms, comesAfter: 15.ms ... 15.ms) }
        var world = MacWorld(apps: apps.map { MacWorld.App(traits: $0) }, windows: apps.indices.map { MacWorld.Window(app: $0, workspace: 1) })
        (world.layouts, world.habits.covers) = ([1: .scrolling], .works)
        let run = MacRun(world, Sabotage(), isTraced: true)
        swipesPictures = true
        run.mac.pass(2500.ms)
        func asked() -> [Int] { run.mac.windows.sorted { $0.key < $1.key }.map(\.value.positions) }
        let before = asked(), offset = strips["1"]!.strip.offset
        var held: [[Int]] = []
        for at in stride(from: 40, to: time, by: 20) { run.mac.clock.at(run.mac.clock.now + at.ms) { MainActor.assumeIsolated { held.append(asked()) } } }
        _ = run.plays(.hand(-900, for: time), perSecond: 60)
        #expect(!held.isEmpty && held.allSatisfy { $0 == before }, "\(before): \(held)")
        #expect(strips["1"]!.strip.offset > offset && asked() != before, "\(offset) \(strips["1"]!.strip.offset) \(before) \(asked()) \(run.mac.trace.text.suffix(16000))")
        let outcome = run.end()
        #expect(run.mac.covers.isEmpty && zip(asked(), before).allSatisfy { $0 - $1 <= 3 }, "\(before), \(asked())")
        #expect(outcome.faults.isEmpty, "\(outcome.faults)\n\(outcome.log.suffix(3000))")
    }

    @Test func aTrackIsTheSameAfterItWasWritten() {
        let track = FingerTrack.hand(-900, for: 400)
        #expect(FingerTrack(track.text)?.text == track.text)
        #expect(FingerTrack("5 1\n4 2") == nil && FingerTrack("") == nil && FingerTrack("1 nan") == nil)
    }
}
