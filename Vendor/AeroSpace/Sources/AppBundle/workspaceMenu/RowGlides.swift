import AppKit
import Common
import Strip

// WorkspaceMenu extension: a scrolling row that scrolls because of a key, or of a window that opens or closes, glides there. Its own
// windows move, as after a pan, and no pictures are taken.
//
// With the style Slide pictures do that. But there is none of a window that has just opened, and its place would be bare until they are gone.
// So then the windows themselves move, too.
//
// The strip has its new place at once, and so has everything that asks it: commands, the focus, what is saved. Only the frames of
// the layouts come after. The next change begins where the row is seen by then, so nothing waits in a line.

@MainActor
final class RowGlides {
    static let shared = RowGlides()

    /// A row as the last layout has drawn it.
    private struct Drawn {
        let workspace: String
        let screen: StripScreen
        var strip: ColumnStrip
        var lag: StripLag
    }

    private struct Glide {
        let number: Int
        let workspace: String
        var from: StripLag
        let since: ContinuousClock.Instant
    }

    private var drawn: [CGDirectDisplayID: Drawn] = [:]
    private var glides: [CGDirectDisplayID: Glide] = [:]
    private var lastNumber = 0

    static let duration: Duration = .milliseconds(220)
    /// Apps get this long to answer a step.
    private static let answer: Duration = .milliseconds(100)

    var displays: Set<CGDirectDisplayID> { Set(glides.keys) }

    /// A row passes there, in the hand or by itself.
    func isMoving(_ display: CGDirectDisplayID) -> Bool { glides[display] != nil || pannedDisplay() == display }

    private var movedAt: [String: ContinuousClock.Instant] = [:]

    /// The row of this workspace passes, or did a moment ago. A window can still be where it was some steps before.
    func hasJustMoved(_ workspace: String) -> Bool { movedAt[workspace].map { EngineTime.current.now() - $0 <= .milliseconds(600) } ?? false }

    func lag(of workspace: String) -> StripLag { drawn.values.first { $0.workspace == workspace }?.lag ?? StripLag() }

    /// Everything stands at its place with the next layout, and that one does not count as scrolling.
    func end() { (drawn, glides, movedAt) = ([:], [:], [:]) }

    /// The fingers take the row: how far right of its place it is seen.
    func take(_ display: CGDirectDisplayID) -> Double? {
        glides[display] = nil
        return drawn[display]?.lag.row
    }

    /// A native tab takes over the place of another one of its window.
    func rename(_ old: UInt64, _ new: UInt64) {
        for id in drawn.keys where drawn[id]!.strip.contains(old) {
            drawn[id]!.strip.replace(old, by: new)
            drawn[id]!.lag.rename(old, new)
            glides[id]?.from.rename(old, new)
        }
    }

    /// Once in every layout, after the strips have changed and before the frames are worked out.
    func prepare() {
        let driver = SwitchDriver.shared, now = EngineTime.current.now(), all = globalUnsortedMonitorInfos.map(\.rect)
        var next: [CGDirectDisplayID: Drawn] = [:]
        for monitor in globalUnsortedMonitorInfos {
            let id = monitor.displayID, workspace = monitor.visibleWorkspace
            guard workspace.scrolls, let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { continue }
            let screen = StripScreen(monitor, all: all), strip = kept.strip
            if let last = drawn[id], last.workspace == workspace.name, last.screen == screen, !strip.isPanned,
               driver.glidesRows || driver.slidesPictures && !driver.hasRowPictures(id) && (glides[id] != nil || strip.order.contains { !last.strip.contains($0) }),
               currentlyManipulatedWithMouseWindowId == nil, driver.mayPan(id)
            {
                if !strip.standsLike(last.strip) {
                    let from = strip.lag(behind: last.strip, last.lag)
                    let isSeen = from.shifts.values.contains { abs($0) * (screen.area.width + screen.columnGap) >= 1 }
                    glides[id] = isSeen ? begin(workspace.name, from, now, id) : nil
                }
            } else {
                glides[id] = nil
            }
            if isMoving(id) { movedAt[workspace.name] = now }
            var lag = StripLag()
            if let glide = glides[id] {
                let left = 1 - min(max((now - glide.since) / Self.duration, 0), 1)
                if left > 0 { lag = glide.from.scaled(left * left * left, points: screen.area.width + screen.columnGap) } else { glides[id] = nil }
            }
            next[id] = Drawn(workspace: workspace.name, screen: screen, strip: strip, lag: lag)
        }
        drawn = next
        glides = glides.filter { next[$0.key] != nil }
    }

    private func begin(_ workspace: String, _ from: StripLag, _ now: ContinuousClock.Instant, _ display: CGDirectDisplayID) -> Glide {
        lastNumber += 1
        let number = lastNumber, frame: Duration = .seconds(1) / max(picturesPerSecond(display), 30)
        Task.startUnstructured { @MainActor [self] in
            var steppedAt = now
            while glides[display]?.number == number {
                await EngineTime.current.sleep(EngineTime.current.now() + frame)
                guard glides[display]?.number == number else { return }
                // Nothing waits in a line: the next step goes to where the row is to be by then
                let time = EngineTime.current.now()
                if FocusTurn.isAnyInBody || SwitchDriver.shared.isPlacing(on: display) && time < steppedAt + Self.answer { continue }
                steppedAt = time
                SwitchDriver.shared.wish(isCommand: false)
            }
        }
        return Glide(number: number, workspace: workspace, from: from, since: now)
    }
}
