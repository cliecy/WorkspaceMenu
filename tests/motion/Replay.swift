// Compile together with the PanResampler.swift under test. No windows or display link.
import Foundation

@main enum Replay {
    static func main() {
        for hz in [60, 120] {
            let frame = 1.0 / Double(hz)
            var first = [Double](), reverse = [Double](), settled = [Double]()
            var stale = 0, still = 0
            for phase in 0..<100 {
                var pan = PanResampler()
                let report = 1.0 / 60
                var next = 0, previous = 0.0, lastMoving = 0.0
                func delay(_ i: Int) -> Double { i < 19 ? 0.009 : 0.002 }
                for tick in 0...hz {
                    let now = (Double(tick) + Double(phase) / 100) * frame
                    while next <= 36 && Double(next) * report + delay(next) <= now {
                        let t = Double(next) * report
                        pan.add(Double(min(next, 36 - next)) * 32, time: t, now: t + delay(next))
                        next += 1
                    }
                    let x = pan.travel(at: now)
                    if first.count == phase && x > 0 { first.append(now - report - delay(1)) }
                    let turn = 19 * report + delay(19)
                    if now >= turn && reverse.count == phase {
                        if x < previous { reverse.append(now - turn) } else { stale += 1 }
                    }
                    if now >= turn && now < turn + 0.08 && x == previous { still += 1 }
                    if x != 0 { lastMoving = now }
                    previous = x
                }
                precondition(previous == 0)
                settled.append(lastMoving + frame - 36 * report - delay(36))
            }
            func stats(_ values: [Double]) -> [Double] {
                precondition(values.count == 100)
                let sorted = values.sorted()
                return [49, 94, 98].map { (sorted[$0] * 100000).rounded() / 100 }
            }
            print(hz, "Hz first", stats(first), "reverse", stats(reverse), "stale", stale, "rest", stats(settled), "still", still)
        }
    }
}
