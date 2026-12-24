import DefiCore
import DefiModel

/// Saved as plain fields of our own, not as Defi's types, so an update of Defi cannot change the file.
///
/// Reading never fails: a field that is missing or broken gets its default, a broken column is left out, and
/// fields of a later version are ignored. The worst case is an empty strip, which `sync` fills again. Window ids
/// are saved as they are, and smallest sizes not at all; whoever saves across runs turns them into lasting ones with `renumber`.
extension ColumnStrip: Codable {
    private enum Key: String, CodingKey { case columns, focusedColumn, offset, view, ownWidthAlone }
    /// Why the view is where it is, when not just as far as it had to move.
    private enum View: String, Codable { case centered, held }

    public init(from decoder: any Decoder) throws {
        self.init()
        guard let values = try? decoder.container(keyedBy: Key.self) else { return }
        let columns = (try? values.decode([Lenient<SavedColumn>].self, forKey: .columns)) ?? []
        let focusedColumn = (try? values.decode(Int.self, forKey: .focusedColumn)) ?? 0

        var focused: UInt64?
        var seen: Set<UInt64> = []
        for (index, column) in columns.enumerated() {
            guard let column = column.value else { continue }
            let rows = column.windows.indices.filter { seen.insert(column.windows[$0]).inserted }
            guard !rows.isEmpty else { continue }
            let windows = rows.map { column.windows[$0] }
            let row = column.focused.flatMap(rows.firstIndex(of:)) ?? 0
            var restored = Column(
                windows: windows.map(WindowID.init), focusedWindow: row,
                width: .fraction(Self.validWidth(column.width) ?? Self.newColumnWidth(portrait: false)),
            )
            if restored.share == 1 { restored.preMaximizedWidth = Self.validWidth(column.widthBefore).map { .fraction($0) } }
            if let heights = column.heights, heights.count == column.windows.count {
                let valid = zip(restored.windows, rows.map { heights[$0] }).filter { $1 > 0 && $1.isFinite }
                restored.windowHeights = Dictionary(uniqueKeysWithValues: valid)
            }
            workspace.columns.append(restored)
            if index == focusedColumn { focused = windows[row] }
        }
        select(focused)
        ownWidthAlone = (try? values.decode(Bool.self, forKey: .ownWidthAlone)) ?? false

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
        try values.encode(workspace.columns.map(SavedColumn.init), forKey: .columns)
        try values.encode(workspace.focusedColumn, forKey: .focusedColumn)
        try values.encode(workspace.scrollOffset, forKey: .offset)
        let view: View? = workspace.scrollFocus.map { $0.pinned == true ? .centered : .held }
        try values.encodeIfPresent(view, forKey: .view)
        if ownWidthAlone { try values.encode(true, forKey: .ownWidthAlone) }
    }
}

private struct SavedColumn: Codable {
    private enum Key: String, CodingKey { case windows, focused, width, widthBefore, heights }

    let windows: [UInt64]
    let focused: Int?
    let width: Double?
    let widthBefore: Double?
    /// One share per window; 0 for a window that never got one.
    let heights: [Double]?

    init(_ column: Column) {
        windows = column.windows.map(\.rawValue)
        focused = column.focusedWindow
        width = column.share
        widthBefore = switch column.preMaximizedWidth {
            case .fraction(let share): share
            case .pixels, nil: nil
        }
        heights = column.windowHeights.map { heights in column.windows.map { heights[$0] ?? 0 } }
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        windows = try values.decode([Lenient<UInt64>].self, forKey: .windows).compactMap(\.value)
        focused = try? values.decode(Int.self, forKey: .focused)
        width = try? values.decode(Double.self, forKey: .width)
        widthBefore = try? values.decode(Double.self, forKey: .widthBefore)
        heights = try? values.decode([Double].self, forKey: .heights)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(windows, forKey: .windows)
        try values.encodeIfPresent(focused, forKey: .focused)
        try values.encodeIfPresent(width, forKey: .width)
        try values.encodeIfPresent(widthBefore, forKey: .widthBefore)
        try values.encodeIfPresent(heights, forKey: .heights)
    }
}

/// An array element that may be broken without breaking the array.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}
