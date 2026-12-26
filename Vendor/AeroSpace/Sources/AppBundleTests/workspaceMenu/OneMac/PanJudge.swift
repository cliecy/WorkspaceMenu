import AppKit
import Common
import Strip
@testable import AppBundle

/// A scrolling row as it is once nothing moves any more. The plan has its windows where they are drawn on the way there.
struct RestingRow {
    let workspace: Workspace
    /// All of its windows, in and out of view.
    let frames: [UInt32: CGRect]
    let isAway: Set<UInt32>

    @MainActor init?(on display: UInt32) {
        // The engine remembers the row of a workspace that keeps no layout any more
        guard let monitor = globalUnsortedMonitorInfos.first(where: { $0.displayID == display }), monitor.visibleWorkspace.scrolls,
              let strip = scrollingStrip(of: monitor.visibleWorkspace.name) else { return nil }
        let places = strip.placements(on: StripScreen(monitor, all: globalUnsortedMonitorInfos.map(\.rect)))
        if places.isEmpty { return nil }
        workspace = monitor.visibleWorkspace
        frames = Dictionary(places.map { (UInt32(truncatingIfNeeded: $0.window), $0.stripFrame) }) { $1 }
        isAway = Set(places.filter(\.isParked).map { UInt32(truncatingIfNeeded: $0.window) })
    }
}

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
        /// Where it was seen then.
        let seen: [UInt32: CGRect]
        /// What it had been asked for before may still be on its way: from there, or from where the fingers before these had the row.
        let late: [UInt32: ClosedRange<CGFloat>]
        let area: CGRect
        /// What the row had in the middle of its columns then, and which of them has the focus.
        let columns: [UInt32]
        let focus: UInt32?
        let keys: UInt32?
        let since: Micro
        /// Where the fingers were when the row was free for them.
        let start: CGFloat
        /// The fingers since then.
        var way: [(at: Micro, x: CGFloat)]
        var end: (at: Micro, x: CGFloat, speed: CGFloat)?
        /// Since when the fingers have pictures of it, and where they were at that time. What they had gone before that isn't made up for.
        var pictures: (since: Micro, from: ClosedRange<CGFloat>)?
        /// So much of their way may be missing.
        var slack: CGFloat { pictures.map { $0.from.upperBound - $0.from.lowerBound } ?? 0 }
        /// The person has done something else since then, and that is for what is there, not for a picture of it.
        var actedAt: Micro?
        /// The engine has let go of it.
        var isLost = false
        /// It has let go of the pictures because the fingers didn't say a word for long, and that counts as their end.
        var isQuiet = false
        /// Something else has happened since it began: a key, a click, a window that came or went. That may end it.
        var isMixed = false
        /// The farthest that a window was from where the fingers had it.
        var worst: (by: CGFloat, window: UInt32, at: Micro)?
        /// Since when the display is all but empty, and for how long that was at most.
        var emptySince: Micro?
        var empty: (time: Micro, at: Micro)?

        /// How far it can go to the left (below zero) and to the right until its last or first column is in line with the side of the display.
        /// Turned round if all of it is in view. Without zero in it, the fingers have caught the row on its way back from beyond its end.
        var ends: (CGFloat, CGFloat) {
            guard let left = frames.values.map(\.minX).min(), let right = frames.values.map(\.maxX).max() else { return (0, 0) }
            return (area.maxX - right, area.minX - left)
        }

        /// The row follows as far as it has something to show, and beyond that at a third. If the fingers have caught it beyond its end, the way
        /// that it was pulled before can count or not.
        func shift(_ x: CGFloat) -> ClosedRange<CGFloat> {
            let (least, most) = ends, room = max(0, x > 0 ? most : -least), wanted = abs(x)
            let plain = (wanted <= room ? wanted : room + (wanted - room) / 3) * (x < 0 ? -1 : 1)
            guard least <= most, least > 0 || most < 0 else { return plain ... plain }
            let pulled = x - 2 * (least > 0 ? least : most), other = pulled > most ? most + (pulled - most) / 3 : pulled < least ? least + (pulled - least) / 3 : pulled
            return min(plain, other) ... max(plain, other)
        }
    }

    private let mac: FakeMac
    private(set) var row: Row? { didSet { if let oldValue, row == nil || row!.since != oldValue.since { last = oldValue } } }
    /// The one before.
    private var last: Row?

    init(_ mac: FakeMac) { self.mac = mac }

    @MainActor static func strip(on display: UInt32) -> (workspace: Workspace, frames: [UInt32: CGRect])? {
        RestingRow(on: display).map { ($0.workspace, $0.frames) }
    }

    @MainActor func begins(on display: UInt32, keys: UInt32?, at start: CGFloat = 0) {
        guard let (workspace, frames) = Self.strip(on: display), let area = mac.displays.first(where: { $0.id == display })?.area else { return row = nil }
        let last = last.flatMap { $0.workspace == workspace.name && mac.clock.now - ($0.end?.at ?? $0.way.last?.at ?? $0.since) < 1000.ms ? $0 : nil }
        let seen = frames.keys.reduce(into: [:]) { $0[$1] = mac.windows[$1]?.shown }
        let late: [UInt32: ClosedRange<CGFloat>] = frames.reduce(into: [:]) { result, column in
            var places = [column.value.minX] + (seen[column.key].map { [$0.minX] } ?? [])
            if let last, let from = last.frames[column.key]?.minX { places += last.way.map { last.shift($0.x) }.flatMap { [from + $0.lowerBound, from + $0.upperBound] } }
            result[column.key] = places.min()! ... places.max()!
        }
        self.last = nil
        row = Row(workspace: workspace.name, display: display, frames: frames, seen: seen, late: late, area: area,
                  columns: frames.sorted { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }.map(\.key),
                  focus: workspace.rootTilingContainer.mostRecentWindowRecursive?.number, keys: keys, since: mac.clock.now, start: start, way: [(mac.clock.now, 0)])
    }

    func moves(to x: CGFloat) { if let row { self.row!.way.append((mac.clock.now, x - row.start)) } }
    func isTaken() { row?.isLost = true }
    func isQuiet() { row?.isQuiet = true }
    func isMixed() { row?.isMixed = true }
    func acts() { if row?.end == nil, row?.actedAt == nil { row?.actedAt = mac.clock.now } }

    func ends(x: CGFloat, speed: CGFloat) {
        moves(to: x)
        if let row { self.row!.end = (mac.clock.now, x - row.start - (row.pictures.map { ($0.from.lowerBound + $0.from.upperBound) / 2 } ?? 0), speed) }
    }

    func isOver() { row = nil }

    /// The screen has changed, or the fingers have. `isAway`: it is in its corner.
    func looks(_ need: (UInt32) -> Micro, isAway: (CGRect, UInt32) -> Bool) {
        guard let row, row.end == nil, !row.isLost, !row.isMixed else { return }
        let now = mac.clock.now
        if let shift = mac.rowShifts[row.display] { return looksAtPictures(shift) }
        // Nobody sees the windows below pictures. Or those have gone before the fingers have: `SwitchJudge` knows whether they may
        if mac.covers[row.display] != nil || row.pictures != nil { return }
        looksForEmptiness(row, need, isAway)
        for window in mac.order where window.isOnScreen && window.place == .desktop {
            guard let start = row.frames[window.id] else { continue }
            // An assistive program that switches its flag on again and again makes it slide for a quarter of a second
            let slide = window.app.traits.flagAgainAfter != nil || window.app.traits.flagInFront != nil ? 300.ms : 0
            // One that insists on its size is asked for the place, the size, the size once more and the place again. And between two steps an
            // app can be asked to raise the window, and what it has
            let time = need(window.id) * (window.app.traits.refusesSizes ? 2 : 1) + window.app.need(3)
            let isOut = isAway(window.shown, window.id), from = now - Self.lag - time - slide - (isOut ? 100.ms : 0)
            // Until then it may also be where it was at first, or on the way from there
            let isEarly = row.since > from
            if isOut, isEarly, let first = row.seen[window.id], isAway(first, window.id) { continue }
            // Where the fingers were in that time, and just before it
            let before = row.way.last { $0.at <= from }?.x ?? 0, places = ([before] + row.way.filter { $0.at > from }.map(\.x)).map(row.shift)
            if places.contains(where: { isOpen(row, at: $0) }) { continue }
            if isOut, !places.allSatisfy({ mustShow(start.offsetBy(dx: $0.lowerBound, dy: 0), row) && mustShow(start.offsetBy(dx: $0.upperBound, dy: 0), row) }) { continue }
            let lag = isEarly ? row.late[window.id].map { [$0.lowerBound - start.minX, $0.upperBound - start.minX] } ?? [] : [], least = (places.map(\.lowerBound) + lag).min()!, most = (places.map(\.upperBound) + lag).max()!
            let shift = window.shown.minX - start.minX
            // macOS keeps a part of it in view, and one that is narrower than its column can be all but gone
            let ends = [least, most].map { mac.keptInSight(start.offsetBy(dx: $0, dy: 0).origin, window.shown.size).x - start.minX }
            let by = max(min(least, ends.min()!) - shift, shift - max(most, ends.max()!), 0)
            if by > self.row!.worst?.by ?? 3 { self.row!.worst = (by, window.id, now) }
        }
    }

    /// The windows stand still meanwhile, and the pictures of them go with the fingers.
    private func looksAtPictures(_ shift: CGFloat) {
        let now = mac.clock.now, x = row!.way.last!.x
        var pictures = row!.pictures ?? (since: now, from: x ... x)
        // The engine takes them with the next picture of the display, or the one after that
        if now - pictures.since <= Self.pace { pictures.from = min(pictures.from.lowerBound, x) ... max(pictures.from.upperBound, x) }
        row!.pictures = pictures
        let from = now - Self.pace, before = row!.way.last { $0.at <= from }?.x ?? 0
        let places = ([before] + row!.way.filter { $0.at > from }.map(\.x)).flatMap { [$0 - pictures.from.lowerBound, $0 - pictures.from.upperBound] }.map(row!.shift)
        if places.contains(where: { isOpen(row!, at: $0) }) { return }
        let least = min(places.map(\.lowerBound).min()!, now - pictures.since <= 2 * Self.pace ? 0 : .infinity), most = max(places.map(\.upperBound).max()!, now - pictures.since <= 2 * Self.pace ? 0 : -.infinity)
        let by = max(least - shift, shift - most, 0)
        if by > row!.worst?.by ?? 3 { row!.worst = (by, 0, now) }
    }
    /// Two pictures of the display, and the main thread that has to hear of the fingers in between.
    static let pace = 2 * 17.ms + 10.ms

    /// So much of the display the columns cover when the row has gone that far. Beside another display macOS would show a column there as well,
    /// so it counts only while most of it is here, and without separate Spaces not at all.
    private func filled(_ row: Row, by shift: CGFloat) -> CGFloat {
        var columns: [CGFloat: CGFloat] = [:]
        for frame in row.frames.values {
            let place = frame.offsetBy(dx: shift, dy: 0), part = row.area.intersection(place)
            if part.isNull { continue }
            let isOver = mac.displays.contains { $0.id != row.display && $0.frame.insetBy(dx: 1, dy: 1).intersects(place) }
            if isOver, mac.habits.hasSeparateSpaces == false || part.width < place.width * 0.55 { continue }
            columns[frame.minX] = max(columns[frame.minX] ?? 0, part.width)
        }
        return columns.values.reduce(0, +)
    }

    /// Half of the display, or what the row had covered before it was taken.
    private func least(_ row: Row) -> CGFloat { min(filled(row, by: 0), row.area.width / 2) }

    /// The row doesn't follow the fingers where that would leave the display with less.
    private func isOpen(_ row: Row, at shift: ClosedRange<CGFloat>) -> Bool {
        let least = least(row) - 4
        return [shift.lowerBound - 10, shift.lowerBound, shift.upperBound, shift.upperBound + 10].contains { filled(row, by: $0) < least }
    }

    private func looksForEmptiness(_ row: Row, _ need: (UInt32) -> Micro, _ isAway: (CGRect, UInt32) -> Bool) {
        let now = mac.clock.now, windows = row.frames.keys.compactMap { mac.windows[$0] }.filter { $0.isOnScreen && $0.place == .desktop }
        var end = row.area.minX, seen: CGFloat = 0
        for frame in windows.filter({ !isAway($0.shown, $0.id) }).map(\.shown).sorted(by: { $0.minX < $1.minX }) {
            seen += max(0, min(frame.maxX, row.area.maxX) - max(frame.minX, end))
            end = max(end, min(frame.maxX, row.area.maxX))
        }
        if seen < least(row) * 0.85 - 10 { return self.row!.emptySince = row.emptySince ?? now }
        guard let since = row.emptySince else { return }
        self.row!.emptySince = nil
        let limit = Self.lag + 100.ms + 2 * (windows.map { need($0.id) + $0.app.need(3) }.max() ?? 0)
        if now - since > max(limit, row.empty?.time ?? 0) { self.row!.empty = (now - since, since) }
    }

    /// A column that reaches onto another display may be left out, because macOS would show a part of it there.
    private func mustShow(_ frame: CGRect, _ row: Row) -> Bool {
        let part = row.area.intersection(frame)
        if part.isNull || part.width < 60 { return false }
        return !mac.displays.contains { $0.id != row.display && $0.frame.intersects(frame) }
    }
}
