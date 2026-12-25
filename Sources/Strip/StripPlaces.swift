import DefiCore
import DefiModel

/// The places of windows that are away: floating or in native fullscreen for now, or not back yet after a restart.
///
/// `ColumnStrip.places` is the whole arrangement with those windows in it. Without them it is always exactly the
/// strip that shows, and every change of the strip is carried over to it. So a window that comes back only has to
/// be looked up, and it follows the windows that were beside it wherever they went meanwhile.
enum StripKey: Hashable, Sendable {
    case window(UInt64)
    /// A window of a saved strip that no window has been matched with yet, by the id it was saved under. Kept
    /// apart from windows, because a new window may have got the same number.
    case awaited(UInt64)

    var isAwaited: Bool { if case .awaited = self { true } else { false } }
}

struct PlaceColumn: Equatable, Sendable {
    struct Slot: Equatable, Sendable {
        var key: StripKey
        /// As in Defi's `Column.windowHeights`, nil for one that never got a height.
        var height: Double?
    }

    var slots: [Slot]
    var width: ColumnWidth
    var widthBefore: ColumnWidth?
    /// The window that gets focus when the column does, also if it is away.
    var focused: StripKey?
    /// `ColumnStrip.ownWidthAlone`, for when this column is alone again after it was away.
    var ownWidthAlone: Bool

    init(slots: [Slot], width: ColumnWidth, widthBefore: ColumnWidth? = nil, focused: StripKey? = nil, ownWidthAlone: Bool = false) {
        self.slots = slots
        self.width = width
        self.widthBefore = widthBefore
        self.focused = focused
        self.ownWidthAlone = ownWidthAlone
    }

    init(_ column: Column, ownWidthAlone: Bool) {
        self.init(slots: column.windows.map { Slot(key: .window($0.rawValue), height: column.windowHeights?[$0]) },
                  width: column.width, widthBefore: column.preMaximizedWidth,
                  focused: .window(column.windows[column.focusedWindow].rawValue), ownWidthAlone: ownWidthAlone)
    }

    /// The column with only these windows of it.
    func column(_ windows: [WindowID]) -> Column {
        var column = Column(windows: windows, focusedWindow: 0, width: width, preMaximizedWidth: widthBefore)
        column.windowHeights = heights(windows)
        return column
    }

    func heights(_ windows: [WindowID]) -> [WindowID: Double]? {
        guard windows.count > 1 else { return nil }
        let heights = windows.compactMap { window in
            slots.first { $0.key == .window(window.rawValue) }?.height.map { (window, $0) }
        }
        return heights.isEmpty ? nil : Dictionary(uniqueKeysWithValues: heights)
    }
}

extension [PlaceColumn] {
    var keys: [StripKey] { flatMap { $0.slots.map(\.key) } }

    func position(of key: StripKey) -> (column: Int, row: Int)? {
        for (index, column) in enumerated() {
            if let row = column.slots.firstIndex(where: { $0.key == key }) { return (index, row) }
        }
        return nil
    }

    func filter(_ keep: (StripKey) -> Bool) -> [PlaceColumn] { mapKeys { keep($0) ? $0 : nil } }

    func mapKeys(_ newKey: (StripKey) -> StripKey?) -> [PlaceColumn] {
        compactMap { column in
            var column = column
            column.slots = column.slots.compactMap { slot in newKey(slot.key).map { PlaceColumn.Slot(key: $0, height: slot.height) } }
            column.focused = column.focused.flatMap(newKey)
            return column.slots.isEmpty ? nil : column
        }
    }

    /// Puts the keys that are missing here where they were in `old`: into the stack they shared with a window that
    /// is here, else as a column beside the nearest column of which something is here.
    func adding(_ keys: Set<StripKey>, from old: [PlaceColumn]) -> [PlaceColumn] {
        var result = self
        for (index, column) in old.enumerated() {
            for (row, slot) in column.slots.enumerated() where keys.contains(slot.key) {
                let above = column.slots[..<row].reversed().firstNonNil { result.position(of: $0.key) }
                if let mate = above ?? column.slots[(row + 1)...].firstNonNil({ result.position(of: $0.key) }) {
                    // A window that was left alone has no height of its own until it shares the column again.
                    if result[mate.column].slots.count == 1, result[mate.column].slots[0].height == nil {
                        let alone = result[mate.column].slots[0].key
                        result[mate.column].slots[0].height = column.slots.first { $0.key == alone }?.height
                    }
                    result[mate.column].slots.insert(slot, at: above == nil ? mate.row : mate.row + 1)
                    if column.focused == slot.key { result[mate.column].focused = slot.key }
                } else {
                    let left = old[..<index].reversed().firstNonNil { $0.slots.reversed().firstNonNil { result.position(of: $0.key) } }
                    let right = left == nil ? old[(index + 1)...].firstNonNil { $0.slots.firstNonNil { result.position(of: $0.key) } } : nil
                    let new = PlaceColumn(slots: [slot], width: column.width, widthBefore: column.widthBefore, focused: slot.key,
                                          ownWidthAlone: column.ownWidthAlone)
                    result.insert(new, at: left.map { $0.column + 1 } ?? right?.column ?? result.count)
                }
            }
        }
        return result
    }
}

extension Sequence {
    fileprivate func firstNonNil<T>(_ transform: (Element) -> T?) -> T? {
        for element in self { if let value = transform(element) { return value } }
        return nil
    }
}

extension ColumnWidth {
    /// The width of a column nobody has chosen one for. Our strips hold shares of the screen, so Defi's widths in
    /// points are free for this mark. It moves with the column through all of Defi's edits.
    static let ofNewColumn = ColumnWidth.pixels(0)

    func share(portrait: Bool) -> Double {
        switch self {
            case .fraction(let share): share
            case .pixels: ColumnStrip.newColumnWidth(portrait: portrait)
        }
    }
}
