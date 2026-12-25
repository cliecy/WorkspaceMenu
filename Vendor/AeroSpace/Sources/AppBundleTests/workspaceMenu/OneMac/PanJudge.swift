import AppKit
import Common
@testable import AppBundle

/// What a person sees of a scrolling row that they move with their fingers. It must be where the fingers have it, and the keys stay where they
/// are until the fingers are lifted. Then the row goes to a place where all of a column can be seen, and a quick swipe goes at least one on.
final class PanJudge: @unchecked Sendable {
    /// How far behind the fingers a window may be: one step waits for the apps' answers to the last one, and for the next picture.
    static let lag = 100.ms + 2 * 17.ms + 60.ms

    struct Row {
        let workspace: String
        let display: UInt32
        /// Where each window stood when it began, in and out of view.
        let frames: [UInt32: CGRect]
        let area: CGRect
        /// What the row had in the middle of its columns then, and which of them has the focus.
        let columns: [UInt32]
        let focus: UInt32?
        let keys: UInt32?
        let since: Micro
        /// The fingers since then.
        var way: [(at: Micro, x: CGFloat)]
        var end: (at: Micro, x: CGFloat, speed: CGFloat)?
        /// The engine has let go of it.
        var isLost = false
        /// Something else has happened since it began: a key, a click, a window that came or went. That may end it.
        var isMixed = false
        /// The farthest that a window was from where the fingers had it.
        var worst: (by: CGFloat, window: UInt32, at: Micro)?

        /// The row follows as far as it has something to show, and beyond that at a third.
        func shift(_ x: CGFloat) -> CGFloat {
            guard let left = frames.values.map(\.minX).min(), let right = frames.values.map(\.maxX).max() else { return 0 }
            let room = x > 0 ? max(0, area.minX - left) : max(0, right - area.maxX), wanted = abs(x)
            return (wanted <= room ? wanted : room + (wanted - room) / 3) * (x < 0 ? -1 : 1)
        }
    }

    private let mac: FakeMac
    private(set) var row: Row?

    init(_ mac: FakeMac) { self.mac = mac }

    @MainActor static func strip(on display: UInt32) -> (workspace: Workspace, frames: [UInt32: CGRect])? {
        guard let shown = FramePlan.make([:], held: nil, paused: false).displays.first(where: { $0.id == display }), let workspace = shown.workspace, let frames = shown.strip, !frames.isEmpty else { return nil }
        return (workspace, frames)
    }

    @MainActor func begins(on display: UInt32, keys: UInt32?) {
        guard let (workspace, frames) = Self.strip(on: display), let area = mac.displays.first(where: { $0.id == display })?.area else { return row = nil }
        row = Row(workspace: workspace.name, display: display, frames: frames, area: area,
                  columns: frames.sorted { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }.map(\.key),
                  focus: workspace.rootTilingContainer.mostRecentWindowRecursive?.number, keys: keys, since: mac.clock.now, way: [(mac.clock.now, 0)])
    }

    func moves(to x: CGFloat) { row?.way.append((mac.clock.now, x)) }
    func isTaken() { row?.isLost = true }
    func isMixed() { row?.isMixed = true }

    func ends(x: CGFloat, speed: CGFloat) {
        moves(to: x)
        row?.end = (mac.clock.now, x, speed)
    }

    func isOver() { row = nil }

    /// The screen has changed, or the fingers have.
    func looks(_ need: (UInt32) -> Micro) {
        guard let row, row.end == nil, !row.isLost, !row.isMixed else { return }
        let now = mac.clock.now
        for window in mac.order where window.isOnScreen && window.place == .desktop {
            guard let start = row.frames[window.id], !mac.isOutOfSight(window.shown) else { continue }
            let from = now - Self.lag - need(window.id)
            // Where the fingers were in that time, and just before it
            let before = row.way.last { $0.at <= from }?.x ?? 0, places = ([before] + row.way.filter { $0.at > from }.map(\.x)).map(row.shift)
            let shift = window.shown.minX - start.minX, by = max(places.min()! - shift, shift - places.max()!, 0)
            if by > self.row!.worst?.by ?? 3 { self.row!.worst = (by, window.id, now) }
        }
    }
}
