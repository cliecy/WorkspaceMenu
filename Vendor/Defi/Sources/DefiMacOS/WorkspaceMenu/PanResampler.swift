// Adapted from a newer Defi than the rest of this folder (commit 098934aa, `Sources/DefiMacOS/Motion/PanResampler.swift`,
// the same MIT license). Local changes discard stale reports and restart interpolation at a turn.

import Foundation

/// A pan's travel at any display refresh. A trackpad reports about 60 times a second, irregularly: drawn as they
/// came, its reports showed twice, then skipped, on a 120 Hz display. Reads half a report behind the fingers and
/// looks at most as far ahead, the average delay of a report held on screen.
struct PanResampler {
  /// Fingers silent for this long rest where they are.
  static let rest = 0.04
  private var turn: (arrival: Double, time: Double)?
  private var samples: [(time: TimeInterval, travel: Double)] = []
  /// Between two reports, and from a report to its arrival here.
  private var interval = 1.0 / 60, delay: TimeInterval?

  mutating func add(_ travel: Double, time: TimeInterval, now: TimeInterval) {
    if let last = samples.last {
      guard time >= last.time else { return }
      if time == last.time {
        samples[samples.count - 1].travel = travel
        return
      }
      if time - last.time < Self.rest {
        interval += (time - last.time - interval) * 0.15
        // When a reversal arrives early, the interpolation clock can still be on the
        // outward stroke. Bias it toward the returning report, then let the usual
        // clock catch up. Keeping the last segment lets the next refresh move too.
        if samples.count >= 2,
           (travel - last.travel) * (last.travel - samples[samples.count - 2].travel) < 0 {
          turn = (now, time)
        }
      } else {
        turn = nil
        samples.removeAll(keepingCapacity: true)
      }
    }
    let late = min(max(now - time, 0), Self.rest)
    delay = delay.map { $0 + (late - $0) * 0.15 } ?? late
    samples.append((time, travel))
    if samples.count > 6 { samples.removeFirst() }
  }

  func travel(at now: TimeInterval) -> Double {
    guard let last = samples.last else { return 0 }
    var time = now - (delay ?? 0) - interval / 2
    // In the next report interval use only a third of a report of the
    // half-report prediction budget. The normal clock soon takes over.
    if let turn { time = max(time, turn.time + max(0, now - turn.arrival) / 3) }
    guard samples.count > 1, now - last.time < Self.rest + (delay ?? 0) else { return last.travel }
    let next = samples.firstIndex { $0.time >= time } ?? samples.count - 1
    guard next > 0 else { return samples[0].travel }
    let from = samples[next - 1], to = samples[next]
    // Reports far apart say nothing of the speed now.
    guard to.time - from.time < Self.rest else { return time < to.time ? from.travel : to.travel }
    let end = Self.rest - interval / 2, idle = max(time - to.time, 0)
    // Eases back onto fingers that stopped before they count as resting, instead of jumping there.
    let ahead = min(idle, min(interval, to.time - from.time) / 2) * min(max((end - idle) * 2 / end, 0), 1)
    let reached = min(time, to.time) + ahead
    return from.travel + (to.travel - from.travel) * (reached - from.time) / (to.time - from.time)
  }
}
