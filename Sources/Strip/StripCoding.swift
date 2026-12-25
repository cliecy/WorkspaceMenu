import DefiCore
import DefiModel

/// Saved as plain fields of our own, not as Defi's types, so an update of Defi cannot change the file.
///
/// Reading never fails: a field that is missing or broken gets its default, a broken column is left out, and
/// fields of a later version are ignored. The worst case is an empty strip, which `sync` fills again. Window ids
/// are saved as they are, and smallest sizes not at all; whoever saves across runs turns them into lasting ones with `renumber`.
///
/// The columns hold the windows that are away too, and `away` lists those. The file does not say why they are away:
/// the next run finds out which windows exist.
extension ColumnStrip: Codable {
    private enum Key: String, CodingKey { case columns, focusedColumn, offset, view, portrait, away }
    /// Why the view is where it is, when not just as far as it had to move.
    private enum View: String, Codable { case centered, held }

    public init(from decoder: any Decoder) throws {
        self.init()
        guard let values = try? decoder.container(keyedBy: Key.self) else { return }
        let columns = (try? values.decode([Lenient<SavedColumn>].self, forKey: .columns)) ?? []
        let focusedColumn = (try? values.decode(Int.self, forKey: .focusedColumn)) ?? 0

        let away = Set(((try? values.decode([Lenient<UInt64>].self, forKey: .away)) ?? []).compactMap(\.value))

        var focused: UInt64?
        var places: [PlaceColumn] = []
        var seen: Set<UInt64> = []
        for (index, column) in columns.enumerated() {
            guard let column = column.value else { continue }
            let rows = column.windows.indices.filter { seen.insert(column.windows[$0]).inserted }
            guard !rows.isEmpty else { continue }
            var place = PlaceColumn(slots: rows.map { .init(key: .window(column.windows[$0])) },
                                    width: Self.validWidth(column.width).map { .fraction($0) } ?? .ofNewColumn)
            if place.width == .fraction(1) {
                place.widthBefore = column.widthBefore == 0 ? .ofNewColumn : Self.validWidth(column.widthBefore).map { .fraction($0) }
            }
            place.ownWidthAlone = column.ownWidthAlone ?? false
            place.focused = column.focused.flatMap { rows.contains($0) ? .window(column.windows[$0]) : nil }
            if let heights = column.heights, heights.count == column.windows.count {
                for (slot, row) in rows.enumerated() where heights[row] > 0 && heights[row].isFinite { place.slots[slot].height = heights[row] }
            }
            places.append(place)
            let here = rows.map { column.windows[$0] }.filter { !away.contains($0) }
            guard !here.isEmpty else { continue }
            var restored = place.column(here.map(WindowID.init))
            let rowsHere = [column.focusedHere, column.focused].compactMap { row in
                row.flatMap { row in rows.contains(row) ? here.firstIndex(of: column.windows[row]) : nil }
            }
            restored.focusedWindow = rowsHere.first ?? 0
            workspace.columns.append(restored)
            ownWidthAlone = place.ownWidthAlone // Counts only if it stays the only one
            if index == focusedColumn { focused = here[restored.focusedWindow] }
        }
        self.places = places
        select(focused)
        portrait = (try? values.decode(Bool.self, forKey: .portrait)) ?? false

        let offset = (try? values.decode(Double.self, forKey: .offset)) ?? 0
        // Far outside is as broken as not a number: the view would lose all precision.
        workspace.scrollOffset = offset.isFinite && abs(offset) <= Double(workspace.columns.count + 1) ? offset : 0
        if let window = workspace.focusedTiledWindowID, let view = try? values.decode(View.self, forKey: .view) {
            workspace.scrollFocus = switch view {
                case .centered: ScrollFocus(windowID: window, centered: false, pinned: true)
                case .held: ScrollFocus(windowID: window, centered: false, heldOffset: workspace.scrollOffset)
            }
        }
        settle()
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        // An awaited window has the id it was saved under. If a window got the same since, that one wins.
        let taken = Set(order + away)
        let places = arrangement.filter { if case .awaited(let id) = $0 { !taken.contains(id) } else { true } }
        let focused = Set(columns.map { StripKey.window($0.focusedWindow) })
        try values.encode(places.map { SavedColumn($0, focusedHere: focused) }, forKey: .columns)
        try values.encode(focusedWindow.flatMap { places.position(of: .window($0))?.column } ?? 0, forKey: .focusedColumn)
        let away = away + awaited.filter { !taken.contains($0) }
        if !away.isEmpty { try values.encode(away, forKey: .away) }
        try values.encode(workspace.scrollOffset, forKey: .offset)
        let view: View? = workspace.scrollFocus.map { $0.pinned == true ? .centered : .held }
        try values.encodeIfPresent(view, forKey: .view)
        if portrait { try values.encode(true, forKey: .portrait) }
    }
}

private struct SavedColumn: Codable {
    private enum Key: String, CodingKey { case windows, focused, focusedHere, width, widthBefore, ownWidthAlone, heights }

    let windows: [UInt64]
    let focused: Int?
    /// The one that would get it now, if that window is away.
    let focusedHere: Int?
    /// Nil for a column nobody has chosen a width for, and `widthBefore` is 0 for that.
    let width: Double?
    let widthBefore: Double?
    let ownWidthAlone: Bool?
    /// One share per window; 0 for a window that never got one.
    let heights: [Double]?

    init(_ column: PlaceColumn, focusedHere: Set<StripKey>) {
        windows = column.slots.map {
            switch $0.key { case .window(let id), .awaited(let id): id }
        }
        focused = column.slots.firstIndex { $0.key == column.focused }
        let here = column.slots.firstIndex { focusedHere.contains($0.key) }
        self.focusedHere = here == focused ? nil : here
        func share(_ width: ColumnWidth) -> Double? { if case .fraction(let share) = width { share } else { nil } }
        width = share(column.width)
        widthBefore = column.widthBefore.map { share($0) ?? 0 }
        ownWidthAlone = column.ownWidthAlone ? true : nil
        heights = column.slots.contains { $0.height != nil } ? column.slots.map { $0.height ?? 0 } : nil
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        windows = try values.decode([Lenient<UInt64>].self, forKey: .windows).compactMap(\.value)
        focused = try? values.decode(Int.self, forKey: .focused)
        focusedHere = try? values.decode(Int.self, forKey: .focusedHere)
        width = try? values.decode(Double.self, forKey: .width)
        widthBefore = try? values.decode(Double.self, forKey: .widthBefore)
        ownWidthAlone = try? values.decode(Bool.self, forKey: .ownWidthAlone)
        heights = try? values.decode([Double].self, forKey: .heights)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(windows, forKey: .windows)
        try values.encodeIfPresent(focused, forKey: .focused)
        try values.encodeIfPresent(focusedHere, forKey: .focusedHere)
        try values.encodeIfPresent(width, forKey: .width)
        try values.encodeIfPresent(widthBefore, forKey: .widthBefore)
        try values.encodeIfPresent(ownWidthAlone, forKey: .ownWidthAlone)
        try values.encodeIfPresent(heights, forKey: .heights)
    }
}

/// An array element that may be broken without breaking the array.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}
