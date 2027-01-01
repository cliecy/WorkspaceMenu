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
        let workspace: String
        var from: StripLag
        let since: ContinuousClock.Instant
    }

    private var drawn: [CGDirectDisplayID: Drawn] = [:]
    private var glides: [CGDirectDisplayID: Glide] = [:]
    private var ticks: [CGDirectDisplayID: RowTicks] = [:]
    /// The refresh that the step under way is for.
    private var tickedAt: ContinuousClock.Instant?

    static let duration: Duration = .milliseconds(220)

    var displays: Set<CGDirectDisplayID> { Set(glides.keys) }

    /// A row passes there, in the hand or by itself.
    func isMoving(_ display: CGDirectDisplayID) -> Bool { glides[display] != nil || pannedDisplay() == display }

    private var movedAt: [String: ContinuousClock.Instant] = [:]

    /// The row of this workspace passes, or did a moment ago. A window can still be where it was some steps before.
    /// `movedAt` is from the last layout, and the fingers may have taken the row since.
    func hasJustMoved(_ workspace: Workspace) -> Bool {
        workspace.isVisible && isMoving(workspace.workspaceMonitorInfo.displayID)
            || movedAt[workspace.name].map { EngineTime.current.now() - $0 <= .milliseconds(600) } ?? false
    }

    func lag(of workspace: String) -> StripLag { drawn.values.first { $0.workspace == workspace }?.lag ?? StripLag() }

    /// Everything stands at its place with the next layout, and that one does not count as scrolling.
    func end() {
        (drawn, glides, movedAt) = ([:], [:], [:])
        for (_, it) in ticks { it.stop() }
        ticks = [:]
    }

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
        let driver = SwitchDriver.shared, now = tickedAt ?? EngineTime.current.now(), all = globalUnsortedMonitorInfos.map(\.rect)
        var next: [CGDirectDisplayID: Drawn] = [:]
        for monitor in globalUnsortedMonitorInfos {
            let id = monitor.displayID, workspace = monitor.visibleWorkspace
            guard workspace.scrolls, let kept = strips[workspace.name], kept.isCurrent, !kept.isWaiting else { continue }
            let screen = StripScreen(monitor, all: all), strip = kept.strip
            if let last = drawn[id], last.workspace == workspace.name, last.screen == screen, !strip.isPanned,
                driver.glidesRows && !driver.goesOnPictures(id) || driver.slidesPictures && !driver.hasRowPictures(id) && (glides[id] != nil || strip.order.contains { !last.strip.contains($0) && !driver.hasHad($0) }),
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
        for (id, it) in ticks where !globalUnsortedMonitorInfos.contains(where: { $0.displayID == id }) {
            it.stop()
            ticks[id] = nil
        }
    }

    private func begin(_ workspace: String, _ from: StripLag, _ now: ContinuousClock.Instant, _ display: CGDirectDisplayID) -> Glide {
        if ticks[display] == nil {
            ticks[display] = RowTicks(display) { [unowned self] time in
                if glides[display] == nil { return false }
                if FocusTurn.isAnyInBody { return true } // The next step goes to where the row is to be by then
                tickedAt = time
                SwitchDriver.shared.wish(isCommand: false)
                tickedAt = nil
                return true
            }
        }
        ticks[display]!.run()
        return Glide(workspace: workspace, from: from, since: now)
    }
}
