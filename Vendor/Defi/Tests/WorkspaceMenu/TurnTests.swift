import AppKit
import Testing
@testable import DefiMacOS

struct TurnTests {
    @Test(arguments: [60.0, 120.0])
    func anEarlyTurnDoesNotReplayTheOutwardStroke(_ hz: Double) {
        for phase in 0..<100 {
            var samples = PanResampler()
            samples.add(0, time: 0, now: 0.009)
            samples.add(32, time: 1.0 / 60, now: 1.0 / 60 + 0.009)
            let turn = 2.0 / 60
            samples.add(0, time: turn, now: turn + 0.002)
            let first = turn + 0.002 + Double(phase) / (100 * hz)
            let position = samples.travel(at: first)
            #expect(position <= 0 && position >= -16)
            if hz == 120 { #expect(samples.travel(at: first + 1 / hz) < position) }
            samples.add(32, time: 1.0 / 60, now: first)
            #expect(samples.travel(at: first) == position)
            samples.add(-1, time: turn, now: first)
            #expect(samples.travel(at: first + 1) == -1)
        }
    }

    @Test func aSlideOnlyCarriesSpeedTowardsTheNewDestination() {
        let shown = CGRect(x: 80, y: 10, width: 400, height: 600)
        for delta in [CGPoint(x: 300, y: 0), CGPoint(x: 0, y: -300)] {
            let destination = shown.offsetBy(dx: delta.x, dy: delta.y)
            let reverse = CGPoint(x: -delta.x * 20, y: -delta.y * 20)
            #expect(ribbonProxyRetargetVelocity(reverse, from: shown, to: destination) == .zero)
            #expect(ribbonProxyRetargetVelocity(reverse, from: destination, to: shown) == reverse)
        }
    }
}
