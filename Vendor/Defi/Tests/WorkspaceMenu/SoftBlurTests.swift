import Foundation
import Synchronization
import Testing

@testable import DefiMacOS

/// Puts nothing on screen; the test moves the clock.
private final class FakeSurface: SoftSurface {
    private let state = Mutex<(level: Double, isHidden: Bool, rescues: Int, isStuck: Bool)>((0, true, 0, false))
    func set(_ level: Double) { state.withLock { if !$0.isStuck { $0.level = level } } }
    @MainActor func show() { state.withLock { $0.isHidden = false } }
    @MainActor func hide() { state.withLock { $0.isHidden = true } }
    func hideNow() { state.withLock { $0.rescues += 1; $0.isHidden = true; $0.level = 0 } }
    var isClear: Bool { level == 0 }
    var level: Double { state.withLock { $0.level } }
    var isHidden: Bool { state.withLock { $0.isHidden } }
    var rescues: Int { state.withLock { $0.rescues } }
    func stick() { state.withLock { $0.isStuck = true } }
}

private final class Hand: Sendable {
    private let time = Mutex(1000.0)
    var now: Double { time.withLock { $0 } }
    func move(_ milliseconds: Double) { time.withLock { $0 += milliseconds / 1000 } }
}

@MainActor struct SoftBlurTests {
    private let hand = Hand()
    private let surface = FakeSurface()
    private let driver: SoftDriver

    init() { driver = SoftDriver(surface, now: { [hand] in hand.now }, runs: false) }

    @Test(arguments: [60, 120]) func removalInvalidatesOutstandingShows(_ hz: Int) {
        let cover = SoftDriver(surface, rate: hz, now: { [hand] in hand.now }, runs: false)
        #expect(cover.rate == hz)
        let press = cover.press(waits: true)
        hand.move(10)
        cover.dismantle()
        cover.showIfUp(press)
        #expect(surface.isHidden && cover.step() && surface.isClear)
    }

    @Test func aLateShowCannotBringInTheNextCoverEarly() {
        let old = driver.press(waits: true)
        hand.move(15)
        let newest = driver.press(waits: true)
        hand.move(5)
        driver.showIfUp(old)
        driver.lift(old)
        #expect(surface.isHidden)
        driver.showIfUp(newest)
        #expect(!surface.isHidden)
        driver.lift(newest)
        hand.move(121)
        #expect(driver.step() && surface.isClear)
    }

    @Test func itRisesAtOnceAndGoesOnSight() async {
        let press = driver.press()
        #expect(!surface.isHidden)
        hand.move(20); driver.step()
        #expect(surface.level > 0.65)
        hand.move(40); driver.step()
        #expect(surface.level > 0.999)
        driver.lift(press)
        hand.move(60); driver.step()
        #expect(surface.level > 0.4 && surface.level < 0.6)
        hand.move(61)
        #expect(driver.step() && !driver.isUp && surface.isClear)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(surface.isHidden)
    }

    /// Its clock runs from the press on, so it is as thick as ever when the window comes in.
    @Test func itsWindowCanComeInLater() {
        _ = driver.press(waits: true)
        hand.move(10); driver.step()
        #expect(surface.isHidden && surface.level > 0.4)
        driver.show()
        #expect(!surface.isHidden)
    }

    /// The real clock. The focus never goes out, for example because the app hangs. Then the window comes in by itself.
    @Test func aWindowThatWaitsLeavesNothingBehind() async throws {
        let driver = SoftDriver(surface)
        _ = driver.press(waits: true)
        #expect(surface.isHidden)
        // Another test may hold the main thread meanwhile, and then the window never comes in. It must not come after the blur is over either.
        // The window goes one turn of the main thread after the blur is over
        for _ in 0 ..< 20000 where driver.isUp || !surface.isHidden { try await Task.sleep(for: .milliseconds(1)) }
        #expect(!driver.isUp && surface.isHidden)
    }

    /// Nobody ever asks for the end, as when the main thread hangs.
    @Test func itGoesByItself() {
        _ = driver.press()
        hand.move(349); driver.step()
        #expect(surface.level > 0.999)
        // Also with one late step only.
        hand.move(122)
        #expect(driver.step() && surface.isClear)
    }

    @Test func aSecondKeyKeepsItUpAndOnlyTheLastOneLifts() {
        let first = driver.press()
        hand.move(60); driver.step()
        let second = driver.press()
        driver.lift(first)
        for _ in 0..<30 { hand.move(10); driver.step(); #expect(surface.level > 0.999) }
        driver.lift(second)
        hand.move(121)
        #expect(driver.step() && surface.isClear)
    }

    @Test func aKeyWhileItRisesOrClearsNeverMakesItThinner() {
        for clears in [true, false] {
            for wait in stride(from: 0.0, to: 119, by: 7) {
                let first = driver.press()
                if clears { hand.move(80); driver.step(); driver.lift(first) }
                hand.move(wait); driver.step()
                var before = surface.level
                _ = driver.press()
                for _ in 0..<11 {
                    driver.step()
                    #expect(surface.level >= before - 1e-9, "after \(wait) ms")
                    before = surface.level
                    hand.move(6)
                }
                #expect(surface.level > 0.999)
                hand.move(2000)
                #expect(driver.step() && surface.isClear)
            }
        }
    }

    @Test func aPressAfterTheEndStartsFromNothing() {
        _ = driver.press()
        // No step has run since: the time alone counts.
        hand.move(5000)
        _ = driver.press()
        driver.step()
        #expect(surface.level == 0)
        hand.move(60); driver.step()
        #expect(surface.level > 0.999)
    }

    @Test func whatStaysUpAnywayGoesByTheOtherPath() {
        let first = driver.press()
        hand.move(70); driver.step()
        surface.stick()
        hand.move(2000); driver.step()
        #expect(driver.isUp)
        let second = driver.press()
        driver.rescue(first) // A newer press has its own.
        #expect(surface.rescues == 0)
        driver.rescue(second)
        #expect(surface.rescues == 1 && surface.isClear)
    }

    /// The real clock, with the main thread blocked from the press on.
    @Test func itsOwnClockNeedsNoMainThread() {
        let driver = SoftDriver(surface)
        _ = driver.press()
        let deadline = Date().addingTimeInterval(20)
        var wasUp = false
        while Date() < deadline {
            if !surface.isClear { wasUp = true }
            if wasUp, !driver.isUp { break }
            Thread.sleep(forTimeInterval: 0.001)
        }
        #expect(wasUp && surface.isClear && !driver.isUp)
    }
}
