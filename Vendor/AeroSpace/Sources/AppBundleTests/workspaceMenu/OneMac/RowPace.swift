import AppKit
import Common
import Foundation
@testable import AppBundle

// How evenly a row follows the fingers: a pan played back without a hand, and what the display shows of it at every refresh.
//
// The text of a track is the same for the app on a real Mac: one line for each word of the trackpad, `milliseconds points`, and the last
// line is the lift.

/// Where the fingers were, since they took hold.
struct FingerTrack {
    struct Point { var at: Micro, x: CGFloat }
    var points: [Point]

    init(_ points: [Point]) { self.points = points }

    init?(_ text: String) {
        points = []
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ").compactMap { Double($0) }
            guard parts.count == 2, parts.allSatisfy(\.isFinite), parts[0].ms >= points.last?.at ?? 0 else { return nil }
            points.append(Point(at: parts[0].ms, x: parts[1]))
        }
        if points.isEmpty { return nil }
    }

    var text: String { points.map { String(format: "%.1f %.1f", Double($0.at) / 1000, $0.x) }.joined(separator: "\n") }

    /// A hand that starts slowly, is fastest in the middle and slows down, heard as often as a trackpad speaks: every 8 ms or so.
    static func hand(_ distance: CGFloat, for time: Int, seed: UInt64 = 1) -> FingerTrack {
        var random = BenchRandom(seed: seed), points: [Point] = [], at = 0
        while at < time.ms {
            let part = CGFloat(at) / CGFloat(time.ms)
            points.append(Point(at: at, x: distance * part * part * part * (10 - 15 * part + 6 * part * part)))
            at += 8000 + random.number(-1200 ... 1200)
        }
        return FingerTrack(points + [Point(at: time.ms, x: distance)])
    }
}

/// What the display showed at each refresh.
struct RowPace {
    struct Refresh {
        var at: Micro
        /// Where the fingers are, in points since the row was taken.
        var fingers: CGFloat
        var isHeld: Bool
        /// How far each window in view is from where it stood, by column.
        var windows: [Int: CGFloat]
    }

    var frame: Micro
    var refreshes: [Refresh] = []

    struct Summary: CustomStringConvertible {
        /// Refreshes for which the row should have moved by a point or more.
        var due = 0
        /// Of those, the ones at which a window stood still.
        var missed = 0
        /// The longest that a window stood still meanwhile, in refreshes.
        var longest = 0
        var behind: (mean: CGFloat, most: CGFloat) = (0, 0)
        /// By how much the gaps between columns differed from what they are.
        var tremble: (mean: CGFloat, most: CGFloat) = (0, 0)
        /// How much the way of a window from one refresh to the next differs from the way it should have gone, by the square.
        var unevenness: CGFloat = 0

        var description: String {
            String(format: "%3d due, %3d missed (%3.0f%%), still for %2d, behind %5.1f / %5.1f, gaps %4.1f / %5.1f, uneven %5.1f",
                   due, missed, due == 0 ? 0 : 100 * Double(missed) / Double(due), longest, behind.mean, behind.most, tremble.mean, tremble.most, unevenness)
        }
    }

    func only(_ columns: Set<Int>) -> RowPace {
        var pace = self
        for index in refreshes.indices { pace.refreshes[index].windows = refreshes[index].windows.filter { columns.contains($0.key) } }
        return pace
    }

    /// While the fingers have it.
    var held: Summary {
        var sum = Summary(), late: [CGFloat] = [], gaps: [CGFloat] = [], uneven: [CGFloat] = [], still: [Int: Int] = [:]
        for (last, now) in zip(refreshes, refreshes.dropFirst()) where last.isHeld && now.isHeld {
            let way = now.fingers - last.fingers
            var isStill = false
            for (window, shift) in now.windows {
                late.append(abs(now.fingers - shift))
                guard let before = last.windows[window] else { continue }
                uneven.append((shift - before - way) * (shift - before - way))
                if abs(way) >= 1, shift == before { isStill = true; still[window, default: 0] += 1 } else { still[window] = 0 }
                sum.longest = max(sum.longest, still[window]!)
            }
            if abs(way) >= 1 { sum.due += 1; if isStill { sum.missed += 1 } }
            if let least = now.windows.values.min(), let most = now.windows.values.max(), now.windows.count > 1 { gaps.append(most - least) }
        }
        func mean(_ all: [CGFloat]) -> CGFloat { all.isEmpty ? 0 : all.reduce(0, +) / CGFloat(all.count) }
        sum.behind = (mean(late), late.max() ?? 0)
        sum.tremble = (mean(gaps), gaps.max() ?? 0)
        sum.unevenness = mean(uneven).squareRoot()
        return sum
    }

    /// The refreshes at which a window isn't where the fingers were a refresh before, to a point. A step can't be seen sooner than that:
    /// it is asked for right after one refresh and shown by the next. The first two points of the way may be missing, while the row is taken.
    var astray: Int {
        zip(refreshes, refreshes.dropFirst()).count { last, now in
            last.isHeld && now.isHeld && abs(last.fingers) >= 2 && !now.windows.values.allSatisfy { abs($0 - last.fingers) <= 1 }
        }
    }

    /// Every refresh, for reading.
    var table: String {
        refreshes.map { now in
            String(format: "%8.1f %@ %7.1f", Double(now.at) / 1000, now.isHeld ? "held" : "free", now.fingers)
                + now.windows.sorted { $0.key < $1.key }.map { String(format: "   %d: %7.1f", $0.key, $0.value) }.joined()
        }.joined(separator: "\n")
    }
}

extension MacRun {
    /// Plays the track on the row of the display with the pointer. All its columns are as wide as the first, and the row stands at its beginning.
    func plays(_ track: FingerTrack, perSecond rate: Int, cancel: Bool = false, replaceAt: Micro? = nil) -> RowPace {
        let own = fingers, start = mac.clock.now, pointer = mac.hand.at, display = mac.displays.first { $0.frame.contains(pointer) }!
        let screen = Workspace.get(byName: "1").stripScreen, strip = strips["1"]!.strip
        let places = Dictionary(uniqueKeysWithValues: strip.placements(on: screen).map { (UInt32($0.window), $0.stripFrame.minX) })
        var pace = RowPace(frame: 1_000_000 / rate), path = FingerPath(), isHeld = true
        for point in track.points {
            mac.clock.at(start + point.at) { [mac, judge] in
                MainActor.assumeIsolated {
                    path.goes(to: point.x, at: mac.clock.now)
                    let speed = path.speed(at: mac.clock.now), isFirst = point.at == track.points[0].at, isLast = point.at == track.points.last!.at
                    if isFirst { judge!.touches(display.id) } else { judge!.fingersMove(to: point.x) }
                    if isLast && !cancel { judge!.lifts(x: point.x, speed: speed) }
                    mac.main.post("fingers") {
                        if isFirst { own.hear(.began, x: point.x, speed: 0, at: pointer) } else { own.hear(.moved, x: point.x, speed: speed, at: pointer) }
                        if point.at == replaceAt { own.hear(.began, x: point.x, speed: 0, at: pointer) }
                        if isLast { own.hear(cancel ? .cancelled : .lifted, x: point.x, speed: speed, at: pointer) }
                    }
                    if isLast { isHeld = false }
                }
            }
        }
        let end = start + track.points.last!.at + 700.ms
        // Before anybody else hears of a refresh: this is what it shows
        for time in stride(from: mac.nextRefresh(perSecond: rate), to: end, by: pace.frame) {
            mac.clock.at(time) { [mac] in
                MainActor.assumeIsolated {
                    var windows: [Int: CGFloat] = [:]
                    for (index, id) in places.keys.sorted().enumerated() {
                        guard let window = mac.windows[id], window.place == .desktop else { continue }
                        let seen = window.shown.intersection(display.area)
                        if !seen.isNull, seen.width > 2, seen.height > 100 { windows[index + 1] = window.shown.minX - places[id]! }
                    }
                    pace.refreshes.append(.init(at: mac.clock.now - start, fingers: path.x, isHeld: isHeld, windows: windows))
                }
            }
        }
        mac.pass(end - start)
        return pace
    }
}
