import CoreGraphics
import DefiCore
import DefiModel

/// How far right of its place each window of a strip is drawn, in screens. The strip itself always stands where it belongs, and
/// only the picture of it comes after. Windows that aren't in here are at their places.
public struct StripLag: Equatable, Sendable {
    public var shifts: [UInt64: Double] = [:]
    /// What the row as a whole has.
    public var row = 0.0

    public init() {}
    public var isEmpty: Bool { shifts.isEmpty }

    public mutating func rename(_ old: UInt64, _ new: UInt64) {
        if let shift = shifts.removeValue(forKey: old) { shifts[new] = shift }
    }

    /// In whole points, of which a screen has so many, or the gaps would tremble.
    public func scaled(_ factor: Double, points: Double) -> StripLag {
        var lag = StripLag()
        lag.shifts = shifts.compactMapValues { shift in
            let whole = (shift * factor * points).rounded() / points
            return whole == 0 ? nil : whole
        }
        lag.row = (row * factor * points).rounded() / points
        return lag
    }
}

extension ColumnStrip {
    /// Whether every window stands where it did, seen on the screen.
    public func standsLike(_ last: ColumnStrip) -> Bool {
        let (old, new) = (last.leftEnds, leftEnds)
        return old.count == new.count && new.allSatisfy { window, end in old[window].map { abs($0 - last.offset - end + offset) < 1e-9 } ?? false }
    }

    /// The row has scrolled since `last` was drawn with `lag`: how far its windows are from their places now, so that each is still
    /// where it was seen. Empty if it hasn't scrolled.
    ///
    /// Only what moves with the row counts. A window that is new, has changed its place in the row, or was pushed on by one of
    /// these goes straight there.
    public func lag(behind last: ColumnStrip, _ lag: StripLag) -> StripLag {
        let (old, new) = (last.leftEnds, leftEnds)
        func seen(_ window: UInt64) -> Double { old[window]! - last.offset + (lag.shifts[window] ?? 0) }
        // What the places of the windows in view have in common
        var counts: [Int: Int] = [:]
        func moved(_ window: UInt64) -> Int { Int(((new[window]! - old[window]!) * 1e6).rounded()) }
        for column in last.shownWorkspace.columns {
            let width = column.width.share(portrait: last.portrait)
            for window in column.windows.map(\.rawValue) where new[window] != nil && seen(window) < 1 - 1e-6 && seen(window) > 1e-6 - width { counts[moved(window), default: 0] += 1 }
        }
        guard let most = counts.values.max() else { return StripLag() }
        let ways = counts.filter { $0.value == most }.keys
        let common = ways.count == 1 ? ways.first! : 0 // Two that trade places are no row that scrolls
        var next = StripLag()
        next.row = lag.row + offset - last.offset - Double(common) / 1e6
        for window in new.keys where old[window] != nil && moved(window) == common {
            let shift = seen(window) - (new[window]! - offset)
            if abs(shift) > 1e-9 { next.shifts[window] = shift }
        }
        return next
    }

    /// Where the column of each window begins, from the left end of the first one.
    private var leftEnds: [UInt64: Double] {
        var ends: [UInt64: Double] = [:], end = 0.0
        for column in shownWorkspace.columns {
            for window in column.windows { ends[window.rawValue] = end }
            end += column.width.share(portrait: portrait)
        }
        return ends
    }
}
