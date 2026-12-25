import CoreGraphics
import CryptoKit
import Foundation

// WorkspaceMenu: everything a restart needs to look like nothing happened, as it is saved in a file.
//
// The file is JSON with one window, workspace or display per line. Versions before 3.0 read `boot` and the plain
// fields of `windows` in it, and it reads theirs. Reading never fails as a whole: a broken line, element or field
// costs only itself, fields of a later version are ignored, and what is missing gets a sensible default.
//
// Which layout a workspace keeps is decided by the settings. What is saved here only says whether the saved sizes
// still fit.

public struct SavedArrangement: Equatable, Sendable {
    /// When the Mac started (seconds since 1970). Window numbers start over after that. Nil when that part is broken.
    public var boot: TimeInterval?
    /// Which login it was. Window numbers and processes in here mean the same as long as it lasts. Nil in files of earlier versions.
    public var session: String?
    public var saved: Date
    /// Mixed into the titles' hashes. Each file has its own.
    public var salt: UInt64
    public var focus: SavedFocus?
    public var displays: [SavedDisplay]
    public var workspaces: [SavedWorkspace]
    public var windows: [SavedWindow]

    public init(boot: TimeInterval? = nil, session: String? = nil, saved: Date = Date(), salt: UInt64 = .random(in: 1 ... .max), focus: SavedFocus? = nil,
                displays: [SavedDisplay] = [], workspaces: [SavedWorkspace] = [], windows: [SavedWindow] = []) {
        self.boot = boot
        self.session = session
        self.saved = saved
        self.salt = salt
        self.focus = focus
        self.displays = displays
        self.workspaces = workspaces
        self.windows = windows
    }

    /// What has to be saved soon when it changes. Titles, the order windows and workspaces were used in, how far a
    /// workspace is scrolled and where floating windows are go along with the next change: they change all the time, and are only hints after an app was started anew.
    public var lasting: SavedArrangement {
        var result = self
        result.saved = Date(timeIntervalSince1970: 0)
        result.salt = 0
        result.focus?.window = nil
        for index in result.displays.indices { result.displays[index].workspaces.sort() }
        for index in result.workspaces.indices {
            result.workspaces[index].recent = []
            result.workspaces[index].scroll = result.workspaces[index].scroll?.lasting
        }
        for index in result.windows.indices {
            result.windows[index].title = nil
            result.windows[index].frame = nil
        }
        return result
    }

    /// A title as it is saved: enough to tell an app's windows apart, too little to say what was in one.
    public static func hash(title: String, salt: UInt64) -> UInt32? {
        guard !title.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data("\(salt) \(title)".utf8))
        return digest.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }
}

public struct SavedFocus: Codable, Equatable, Sendable {
    public var workspace: String
    public var window: UInt64?

    public init(workspace: String, window: UInt64? = nil) {
        self.workspace = workspace
        self.window = window
    }
}

public struct SavedDisplay: Equatable, Sendable {
    /// What macOS tells displays apart by, also two of the same model. Nil when it isn't known.
    public var uuid: String?
    public var name: String
    public var frame: CGRect
    /// The workspace it shows.
    public var shows: String
    /// Every workspace on it, the one used last first.
    public var workspaces: [String]
    /// It is not connected. The rest is what it gets back when it is.
    public var isAway: Bool

    public init(uuid: String? = nil, name: String, frame: CGRect, shows: String, workspaces: [String] = [], isAway: Bool = false) {
        self.uuid = uuid
        self.name = name
        self.frame = frame
        self.shows = shows
        self.workspaces = workspaces
        self.isAway = isAway
    }

    /// A workspace has moved to another display.
    public mutating func lose(_ workspace: String) {
        workspaces.removeAll { $0 == workspace }
        if shows == workspace { shows = workspaces.first ?? "" }
    }

    public var isPortrait: Bool { frame.height > frame.width }
}

/// One window. The first six fields are those of versions before 3.0.
public struct SavedWindow: Equatable, Sendable {
    /// Why a window floats in a workspace that keeps its layout.
    public enum Float: String, Codable, Sendable { case dialog, hand, rule }

    public var id: UInt64
    public var pid: Int32
    public var bundleId: String?
    public var workspace: String
    /// Where it was, or where it will be once its workspace is shown. Never the corner it is parked in.
    public var frame: CGRect?
    /// Floats, on purpose or because its workspace doesn't keep a layout. Versions before 3.0 leave dialogs out.
    public var floating: Bool
    public var float: Float?
    public var title: UInt32?
    /// Fills its workspace (`fullscreen`), or the whole display without the outer gaps (`--no-outer-gaps`).
    public var maximized: Bool
    public var overGaps: Bool
    /// Where a floating window was before it was maximized.
    public var before: CGRect?
    /// In the Dock. It comes back on the workspace in front then, and `workspace` says where it was before.
    public var minimized: Bool

    public init(id: UInt64, pid: Int32, bundleId: String? = nil, workspace: String, frame: CGRect? = nil, floating: Bool = false,
                float: Float? = nil, title: UInt32? = nil, maximized: Bool = false, overGaps: Bool = false, before: CGRect? = nil,
                minimized: Bool = false) {
        self.id = id
        self.pid = pid
        self.bundleId = bundleId
        self.workspace = workspace
        self.frame = frame
        self.floating = floating
        self.float = float
        self.title = title
        self.maximized = maximized
        self.overGaps = overGaps
        self.before = before
        self.minimized = minimized
    }

    public var isDialog: Bool { float == .dialog }
}

public struct SavedWorkspace: Equatable, Sendable {
    public var name: String
    /// Whether it keeps its layout.
    public var keeps: Bool
    /// The layout it keeps. Nil for a free tree.
    public var layout: LayoutRecipe?
    /// The outermost container, and whether it follows the display's shape.
    public var root: LayoutRoot
    public var followsDisplay: Bool
    /// The tiled windows with their shares of the space. Slots are window numbers.
    public var tree: LayoutShape?
    /// The tree with those in their places that are away for now: in native fullscreen, in the Dock or hidden with their
    /// app. Nil when there are none.
    public var whole: LayoutShape?
    /// The order of the windows of a kept layout, also of those that are away or float for now.
    public var order: [UInt64]
    /// Its windows, the one used last first.
    public var recent: [UInt64]
    /// The columns of a workspace that scrolls, with those of its windows that are away.
    public var scroll: SavedScroll?

    public init(name: String, keeps: Bool = true, layout: LayoutRecipe? = nil, root: LayoutRoot = LayoutRoot(), followsDisplay: Bool = false,
                tree: LayoutShape? = nil, whole: LayoutShape? = nil, order: [UInt64] = [], recent: [UInt64] = [], scroll: SavedScroll? = nil) {
        self.name = name
        self.keeps = keeps
        self.layout = layout
        self.root = root
        self.followsDisplay = followsDisplay
        self.tree = tree
        self.whole = whole
        self.order = order
        self.recent = recent
        self.scroll = scroll
    }
}

/// The columns of a scrolling workspace: the file format of `ColumnStrip` (Sources/Strip/StripCoding.swift), field by field.
public struct SavedScroll: Codable, Equatable, Sendable {
    public struct Column: Codable, Equatable, Sendable {
        public var windows: [UInt64]
        public var focused: Int?
        /// The one that has the focus of the column while `focused` is away.
        public var focusedHere: Int?
        /// A share of the display's width. Nil when nobody has chosen one.
        public var width: Double?
        public var widthBefore: Double?
        public var ownWidthAlone: Bool?
        public var heights: [Double]?

        public init(windows: [UInt64], focused: Int? = nil, focusedHere: Int? = nil, width: Double? = nil, widthBefore: Double? = nil,
                    ownWidthAlone: Bool? = nil, heights: [Double]? = nil) {
            self.windows = windows
            self.focused = focused
            self.focusedHere = focusedHere
            self.width = width
            self.widthBefore = widthBefore
            self.ownWidthAlone = ownWidthAlone
            self.heights = heights
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            windows = values.numbers(.windows)
            focused = values.lenient(.focused)
            focusedHere = values.lenient(.focusedHere)
            width = values.lenient(.width)
            widthBefore = values.lenient(.widthBefore)
            ownWidthAlone = values.lenient(.ownWidthAlone)
            heights = values.lenient(.heights)
        }
    }

    public var columns: [Column]
    public var focusedColumn: Int?
    /// How far it is scrolled, in display widths.
    public var offset: Double?
    public var view: String?
    public var portrait: Bool?
    /// Those of the windows in `columns` that take no room for now: floating, in the Dock, or not back yet.
    public var away: [UInt64]?

    public init(columns: [Column], focusedColumn: Int? = nil, offset: Double? = nil, view: String? = nil, portrait: Bool? = nil, away: [UInt64]? = nil) {
        self.columns = columns
        self.focusedColumn = focusedColumn
        self.offset = offset
        self.view = view
        self.portrait = portrait
        self.away = away
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // A broken one stays as an empty column, or `focusedColumn` would mean another
        columns = ((values.lenient(.columns) as [Lenient<Column>]?) ?? []).map { $0.value ?? Column(windows: []) }
        focusedColumn = values.lenient(.focusedColumn)
        offset = values.lenient(.offset)
        view = values.lenient(.view)
        portrait = values.lenient(.portrait)
        away = values.contains(.away) ? values.numbers(.away) : nil
    }

    /// Without what changes with every step of the focus: where it is scrolled, and the focus itself.
    var lasting: SavedScroll {
        SavedScroll(columns: columns.map {
            Column(windows: $0.windows, width: $0.width, widthBefore: $0.widthBefore, ownWidthAlone: $0.ownWidthAlone, heights: $0.heights)
        }, portrait: portrait, away: away)
    }

    func renumbered(_ number: (UInt64) -> UInt64) -> SavedScroll {
        var result = self
        for index in columns.indices { result.columns[index].windows = columns[index].windows.map(number) }
        result.away = away.map { $0.map(number) }
        return result
    }
}

// MARK: - The file

extension SavedArrangement {
    static let version = 1

    private struct Head: Codable {
        var version: Int
        var boot: TimeInterval?
        var session: String?
        var saved: Date?
        var salt: UInt64?
        var focus: SavedFocus?

        init(_ arrangement: SavedArrangement) {
            (version, boot, session) = (SavedArrangement.version, arrangement.boot, arrangement.session)
            (saved, salt, focus) = (arrangement.saved, arrangement.salt, arrangement.focus)
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            version = try values.decode(Int.self, forKey: .version)
            boot = values.lenient(.boot)
            session = values.lenient(.session)
            saved = values.lenient(.saved)
            salt = values.lenient(.salt)
            focus = values.lenient(.focus)
        }
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func line(_ value: some Encodable) -> String? { (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } }
        func list(_ name: String, _ values: [some Encodable]) -> String { "\"\(name)\":[\n" + values.compactMap(line).joined(separator: ",\n") + "\n]" }
        let head = line(Head(self))?.dropLast() ?? "{\"version\":\(Self.version)"
        return Data(([String(head), list("displays", displays), list("workspaces", workspaces), list("windows", windows)]
                .joined(separator: ",\n") + "\n}\n").utf8)
    }

    /// Reads a file line by line, so what is broken in it costs only its own line. Files of earlier versions are one
    /// long line. Nil when nothing can be made of it, or when it says it is of a later, different format.
    public static func decode(_ data: Data) -> SavedArrangement? {
        struct Whole: Decodable {
            let head: Head
            let displays: [Lenient<SavedDisplay>]?, workspaces: [Lenient<SavedWorkspace>]?, windows: [Lenient<SavedWindow>]?
            enum CodingKeys: CodingKey { case displays, workspaces, windows }
            init(from decoder: any Decoder) throws {
                head = try Head(from: decoder)
                let values = try decoder.container(keyedBy: CodingKeys.self)
                displays = values.lenient(.displays)
                workspaces = values.lenient(.workspaces)
                windows = values.lenient(.windows)
            }
        }
        let decoder = JSONDecoder()
        var head: Head?
        var result = SavedArrangement()
        if let whole = try? decoder.decode(Whole.self, from: data) {
            head = whole.head
            result.displays = whole.displays?.compactMap(\.value) ?? []
            result.workspaces = whole.workspaces?.compactMap(\.value) ?? []
            result.windows = whole.windows?.compactMap(\.value) ?? []
        } else {
            for line in data.split(separator: UInt8(ascii: "\n")) {
                let element = line.last == UInt8(ascii: ",") ? line.dropLast() : line
                if let window = try? decoder.decode(SavedWindow.self, from: element) {
                    result.windows.append(window)
                } else if let display = try? decoder.decode(SavedDisplay.self, from: element) {
                    result.displays.append(display)
                } else if let workspace = try? decoder.decode(SavedWorkspace.self, from: element) {
                    result.workspaces.append(workspace)
                } else if head == nil {
                    head = try? decoder.decode(Head.self, from: element + [UInt8(ascii: "}")])
                }
            }
            if head == nil, result.windows.isEmpty, result.workspaces.isEmpty, result.displays.isEmpty { return nil }
        }
        if let head {
            guard head.version == version else { return nil }
            (result.boot, result.session, result.focus) = (head.boot, head.session, head.focus)
            (result.saved, result.salt) = (head.saved ?? result.saved, head.salt ?? 0)
        }
        return result.withoutRepeats
    }

    /// Two entries for one window or workspace can only come from a broken file.
    private var withoutRepeats: SavedArrangement {
        func unique<T, Key: Hashable>(_ values: [T], _ key: (T) -> Key) -> [T] {
            var seen: Set<Key> = []
            return values.filter { seen.insert(key($0)).inserted }
        }
        var result = self
        result.windows = unique(windows, \.id)
        result.workspaces = unique(workspaces, \.name)
        return result
    }
}

extension UInt64 {
    fileprivate var isWindowNumber: Bool { self > 0 && self < 1 << 53 }
}

private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

extension KeyedDecodingContainer {
    /// The value, or nil when it is missing or broken.
    fileprivate func lenient<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }

    fileprivate func name(_ key: Key) throws -> String {
        let name = try decode(String.self, forKey: key)
        guard !name.isEmpty else { throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "empty") }
        return name
    }

    /// Window numbers, without what can't be one.
    fileprivate func numbers(_ key: Key) -> [UInt64] {
        var seen: Set<UInt64> = []
        return ((lenient(key) as [Lenient<UInt64>]?) ?? []).compactMap(\.value).filter { $0.isWindowNumber && seen.insert($0).inserted }
    }

    fileprivate func frame(_ key: Key) -> CGRect? {
        lenient(key).flatMap { (rect: CGRect) in
            // Not `width`, which is never negative
            [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height].allSatisfy { $0.isFinite && abs($0) < 1e6 }
                && rect.size.width > 0 && rect.size.height > 0 ? rect : nil
        }
    }
}

extension SavedDisplay: Codable {
    private enum CodingKeys: CodingKey { case uuid, name, frame, shows, workspaces, away }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        shows = try values.name(.shows)
        uuid = values.lenient(.uuid)
        name = values.lenient(.name) ?? ""
        frame = values.frame(.frame) ?? .zero
        workspaces = (values.lenient(.workspaces) ?? []).filter { !$0.isEmpty }
        isAway = values.lenient(.away) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(uuid, forKey: .uuid)
        try values.encode(name, forKey: .name)
        try values.encode(frame, forKey: .frame)
        try values.encode(shows, forKey: .shows)
        try values.encode(workspaces, forKey: .workspaces)
        if isAway { try values.encode(true, forKey: .away) }
    }
}

extension SavedWindow: Codable {
    private enum CodingKeys: CodingKey { case id, pid, bundleId, workspace, frame, floating, float, title, maximized, overGaps, before, minimized }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UInt64.self, forKey: .id)
        guard id.isWindowNumber else { throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "not a number of a window") }
        pid = try values.decode(Int32.self, forKey: .pid)
        workspace = try values.name(.workspace)
        bundleId = values.lenient(.bundleId)
        frame = values.frame(.frame)
        float = values.lenient(.float)
        floating = values.lenient(.floating) ?? false || float == .dialog
        title = values.lenient(.title)
        maximized = values.lenient(.maximized) ?? false
        overGaps = values.lenient(.overGaps) ?? false
        before = values.frame(.before)
        minimized = values.lenient(.minimized) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(pid, forKey: .pid)
        try values.encodeIfPresent(bundleId, forKey: .bundleId)
        try values.encode(workspace, forKey: .workspace)
        try values.encodeIfPresent(frame, forKey: .frame)
        // Versions before 3.0 would keep a dialog floating by hand
        if floating, !isDialog { try values.encode(true, forKey: .floating) }
        try values.encodeIfPresent(float, forKey: .float)
        try values.encodeIfPresent(title, forKey: .title)
        if maximized { try values.encode(true, forKey: .maximized) }
        if overGaps { try values.encode(true, forKey: .overGaps) }
        try values.encodeIfPresent(before, forKey: .before)
        if minimized { try values.encode(true, forKey: .minimized) }
    }
}

extension SavedWorkspace: Codable {
    private enum CodingKeys: CodingKey { case name, keeps, layout, root, follows, tree, whole, order, recent, scroll }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.name(.name)
        // Tells a workspace from a broken display when a broken file is read line by line
        guard values.contains(.keeps) else { throw DecodingError.dataCorruptedError(forKey: .keeps, in: values, debugDescription: "missing") }
        keeps = values.lenient(.keeps) ?? true
        layout = (values.lenient(.layout) as SavedLayout?)?.recipe
        root = (values.lenient(.root) as String?).flatMap(LayoutRoot.init) ?? LayoutRoot()
        followsDisplay = values.lenient(.follows) ?? false
        tree = (values.lenient(.tree) as SavedNode?)?.shape.withoutRepeats
        whole = (values.lenient(.whole) as SavedNode?)?.shape.withoutRepeats
        order = values.numbers(.order)
        recent = values.numbers(.recent)
        scroll = values.lenient(.scroll)
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(keeps, forKey: .keeps)
        try values.encodeIfPresent(layout.map(SavedLayout.init), forKey: .layout)
        if keeps, layout == nil {
            try values.encode(root.name, forKey: .root)
            if followsDisplay { try values.encode(true, forKey: .follows) }
        }
        try values.encodeIfPresent(tree.map(SavedNode.init), forKey: .tree)
        try values.encodeIfPresent(whole.map(SavedNode.init), forKey: .whole)
        if !order.isEmpty { try values.encode(order, forKey: .order) }
        if !recent.isEmpty { try values.encode(recent, forKey: .recent) }
        try values.encodeIfPresent(scroll, forKey: .scroll)
    }
}

extension LayoutRoot {
    /// As the engine names root layouts: `h_tiles`, `v_accordion`.
    public var name: String { (vertical ? "v_" : "h_") + (accordion ? "accordion" : "tiles") }

    init?(_ name: String) {
        guard let root = [false, true].flatMap({ vertical in [false, true].map { LayoutRoot(vertical: vertical, accordion: $0) } })
            .first(where: { $0.name == name }) else { return nil }
        self = root
    }
}

/// A layout with plain names. An unknown one, from a later version, reads as none.
private struct SavedLayout: Codable {
    var kind: String
    var stacked: Bool?
    var columns: [Double]?
    var slots: [CGRect]?

    init(_ recipe: LayoutRecipe) {
        switch recipe {
            case .columns: kind = "columns"
            case .rows: kind = "rows"
            case .grid(let stacked): (kind, self.stacked) = ("grid", stacked)
            case .main: kind = "main"
            case .mainTop: kind = "mainTop"
            case .centered(let stacked): (kind, self.stacked) = ("centered", stacked)
            case .maximize: kind = "maximize"
            case .followScreen: kind = "followScreen"
            case .evenSplit: kind = "evenSplit"
            case .customColumns(let weights): (kind, columns) = ("customColumns", weights)
            case .customSlots(let rects): (kind, slots) = ("customSlots", rects)
        }
    }

    var recipe: LayoutRecipe? {
        switch kind {
            case "columns": .columns
            case "rows": .rows
            case "grid": .grid(stacked: stacked)
            case "main": .main
            case "mainTop": .mainTop
            case "centered": .centered(stacked: stacked)
            case "maximize": .maximize
            case "followScreen": .followScreen
            case "evenSplit": .evenSplit
            case "customColumns": columns.map(LayoutRecipe.customColumns)
            case "customSlots": slots.map(LayoutRecipe.customSlots)
            default: nil
        }
    }
}

/// A tiling tree: a window's number, or a container with its direction and its children. In a row of tiles each child
/// has its size in points; what counts is how the sizes compare.
///
///     {"tiles":"h","of":[{"size":1152,"window":12},{"size":768,"tiles":"v","of":[…]}]}
private struct SavedNode: Codable {
    let shape: LayoutShape
    let size: Double?

    private enum CodingKeys: CodingKey { case window, size, tiles, accordion, of }

    init(_ shape: LayoutShape) { self.init(shape, size: nil) }

    private init(_ shape: LayoutShape, size: Double?) {
        self.shape = shape
        self.size = size
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        size = values.lenient(.size).flatMap { $0 > 0 && $0 < 1e6 ? $0 : nil }
        if let window: UInt64 = values.lenient(.window), window.isWindowNumber {
            shape = .slot(Int(window))
            return
        }
        let direction: String? = values.lenient(.tiles) ?? values.lenient(.accordion)
        let children = (values.lenient(.of) as [Lenient<SavedNode>]?)?.compactMap(\.value) ?? []
        guard let direction, !children.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "neither a window nor a container"))
        }
        if values.contains(.accordion) {
            shape = children.count == 1 ? children[0].shape : .accordion(vertical: direction == "v", children.map(\.shape))
        } else {
            // A broken size only makes its window as large as the others
            let known = children.compactMap(\.size)
            let average = known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
            shape = .tiles(vertical: direction == "v", weighted: children.map { LayoutShapePart(weight: $0.size ?? average, shape: $0.shape) })
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(size.map { ($0 * 1e7).rounded() / 1e7 }, forKey: .size)
        switch shape {
            case .slot(let window): try values.encode(window, forKey: .window)
            case .tiles(let vertical, let parts):
                try values.encode(vertical ? "v" : "h", forKey: .tiles)
                try values.encode(parts.map { SavedNode($0.shape, size: $0.weight) }, forKey: .of)
            case .accordion(let vertical, let children):
                try values.encode(vertical ? "v" : "h", forKey: .accordion)
                try values.encode(children.map(SavedNode.init), forKey: .of)
        }
    }
}

extension LayoutShape {
    /// A window can be in a tree once. A broken file may say otherwise.
    fileprivate var withoutRepeats: LayoutShape? {
        var seen: Set<Int> = []
        return renamed { seen.insert($0).inserted ? $0 : nil }
    }
}
