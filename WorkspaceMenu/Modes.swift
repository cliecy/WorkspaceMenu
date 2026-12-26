import AppKit
#if INTEGRATED
import Common
#endif

// MARK: - Modes and settings

/// How the embedded engine treats a workspace's windows. Raw values match the engine and the CLI.
enum WindowMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case onDemand = "on-demand"
    case native

    static let progressiveOrder: [Self] = [.native, .onDemand, .automatic]

    var title: String {
        switch self {
        case .automatic: return tr("Auto-tile", "自动平铺")
        case .onDemand: return tr("Arrange by layout", "按布局排列")
        case .native: return tr("Manual", "手动摆放")
        }
    }

    /// The compact name for segmented controls and the menu bar tag.
    var shortTitle: String {
        switch self {
        case .automatic: return tr("Auto", "自动")
        case .onDemand: return tr("By layout", "按布局")
        case .native: return tr("Manual", "手动")
        }
    }

    var summary: String {
        switch self {
        case .automatic:
            return tr("New tiles automatically share the screen without overlapping.", "新窗口自动分配屏幕空间，平铺窗口互不遮挡。")
        case .onDemand:
            return tr("Drag to an edge or hold ⌥ to choose a slot. Optionally snap new windows and undo up to 20 steps.",
                      "拖到边缘吸附，按住 ⌥ 可选择任意槽位。可开启新窗口自动吸附，支持撤销 20 步。")
        case .native:
            return tr("Windows stay where you put them. Use shortcuts to switch workspaces, maximize or resize windows.",
                      "窗口留在你放的位置。用快捷键切换工作区、最大化窗口或调整大小。")
        }
    }

    var symbol: String {
        switch self {
        case .automatic: return "square.grid.2x2.fill"
        case .onDemand: return "rectangle.3.group"
        case .native: return "hand.point.up.left"
        }
    }

    var next: WindowMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

struct WorkspacePreference: Codable, Equatable, Sendable {
    /// nil follows the global default. A stored value is an explicit choice, even when it equals the default.
    var mode: WindowMode?
    /// Preferred on-demand layout id.
    var layout: String?
    /// Preferred automatic root layout, such as h_tiles.
    var tiling: String?
    /// nil follows the global autoSnap default for Arrange by layout workspaces.
    var autoSnap: Bool? = nil
    /// The direction of a layout that has no separate id for it (Grid, Centered main): true for the stacked
    /// version (Grid filled column by column, Centered main with the others above and below), false for the
    /// side-by-side one, nil to follow the display (side by side on landscape, stacked on portrait, like the
    /// Follow screen default). Its own key, so versions that don't know it ignore it.
    var layoutStacked: Bool? = nil
    /// Unified window mode (settings version 3): whether the engine keeps this workspace in its layout. nil until
    /// the workspace has a state of its own, when it starts like the last "all" action (`newWorkspaceKeepLayout`).
    /// Its own key, so 1.3.3 and older ignore it and keep reading `mode`.
    var keepLayout: Bool? = nil
    /// Unified window mode: true when the workspace keeps a free tiling tree (stock AeroSpace) instead of `layout`.
    /// Stored apart from `layout` so versions without it never see an unknown layout id.
    var freeTiling: Bool? = nil
    /// Unified window mode: proportions the user set in a kept layout (main window share, column widths).
    var ratios: [Double]? = nil
    /// Unified window mode: true when an Even split follows the display (`LayoutFamily.evenSplit`). `layout` then
    /// holds Columns or Rows, which versions without this key read instead.
    var followsDisplay: Bool? = nil
    /// Unified window mode: true when the workspace scrolls. `layout` and `freeTiling` then hold what it had before,
    /// which versions without this key read instead.
    var scrolling: Bool? = nil

    var isEmpty: Bool {
        mode == nil && layout == nil && tiling == nil && autoSnap == nil && layoutStacked == nil
            && keepLayout == nil && freeTiling == nil && ratios == nil && followsDisplay == nil && scrolling == nil
    }

    enum CodingKeys: String, CodingKey {
        case mode, layout, tiling, autoSnap, layoutStacked, keepLayout, freeTiling, ratios, followsDisplay, scrolling
    }
}

struct WindowModeSettings: Codable, Equatable, Sendable {
    var defaultMode: WindowMode = .automatic
    /// A layout id, or `LayoutSpec.followScreen` (the factory default) to follow each workspace's display shape.
    var defaultLayout: String = LayoutSpec.followScreen
    var workspaces: [String: WorkspacePreference] = [:]
    /// Moom-style edge / slot snap while dragging windows in Arrange by layout workspaces.
    var dragSnap: Bool = true
    /// Automatically arrange new windows into the workspace's chosen layout in Arrange by layout workspaces.
    var autoSnap: Bool = true
    /// Written for older versions only (1.3.4 and 1.3.5 read it, and its presence tells them the settings are
    /// version 3): the Keep layout state a workspace without its own takes. The unified mode reads it once, when it
    /// migrates (UnifiedMode.swift), and otherwise only writes it (`writeOlderVersionDefaults`).
    var defaultKeepLayout: Bool? = nil
    /// Written for older versions only, like `defaultKeepLayout`: true when such a workspace keeps a free tree.
    var defaultFreeTiling: Bool? = nil
    /// Unified window mode: how a workspace without a state of its own starts, which is the result of the last "all"
    /// action (or of the first launch or the upgrade). Not a setting: nothing shows or changes it on its own. nil
    /// until the settings have one state per workspace (`migrateToUnifiedMode()`).
    var newWorkspaceKeepLayout: Bool? = nil
    /// Unified window mode: the layout such a workspace starts with: a layout id, Follow screen or `freeLayout`.
    /// A following Even split is stored as Columns with `newWorkspaceFollowsDisplay`, like a workspace's
    /// (`newWorkspaceChoice` reads both).
    var newWorkspaceLayout: String? = nil
    var newWorkspaceFollowsDisplay: Bool? = nil
    var newWorkspaceScrolls: Bool? = nil
    /// Unified window mode: what "Restore previous" puts back, taken by the first of consecutive "all" actions.
    var restorePoint: RestorePoint? = nil

    static let key = "workspaceMenu.windowModes"
    /// Settings before version 2 always stored the factory default layout "columns", chosen or not. Version 3
    /// adds the unified window mode's keys next to the version 2 ones, which it keeps writing for older versions.
    static let version = 2
    static let unifiedVersion = 3
    /// The `layout` value a unified mode workspace uses for a free tiling tree. Never stored in `layout`.
    static let freeLayout = "free"
    /// The same for a scrolling workspace.
    static let scrollingLayout = "scrolling"
    /// The factory default layout before `LayoutSpec.followScreen`
    static let legacyFactoryLayout = "columns"

    private enum CodingKeys: String, CodingKey {
        case defaultMode, defaultLayout, workspaces, dragSnap, autoSnap, version, defaultKeepLayout, defaultFreeTiling
        case newWorkspaceKeepLayout, newWorkspaceLayout, newWorkspaceFollowsDisplay, newWorkspaceScrolls, restorePoint
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(defaultMode, forKey: .defaultMode)
        try values.encode(defaultLayout, forKey: .defaultLayout)
        try values.encode(workspaces, forKey: .workspaces)
        try values.encode(dragSnap, forKey: .dragSnap)
        try values.encode(autoSnap, forKey: .autoSnap)
        try values.encodeIfPresent(defaultKeepLayout, forKey: .defaultKeepLayout)
        try values.encodeIfPresent(defaultFreeTiling, forKey: .defaultFreeTiling)
        try values.encodeIfPresent(newWorkspaceKeepLayout, forKey: .newWorkspaceKeepLayout)
        try values.encodeIfPresent(newWorkspaceLayout, forKey: .newWorkspaceLayout)
        try values.encodeIfPresent(newWorkspaceFollowsDisplay, forKey: .newWorkspaceFollowsDisplay)
        try values.encodeIfPresent(newWorkspaceScrolls, forKey: .newWorkspaceScrolls)
        try values.encodeIfPresent(restorePoint, forKey: .restorePoint)
        let unified = defaultKeepLayout != nil || newWorkspaceKeepLayout != nil
        try values.encode(unified ? Self.unifiedVersion : Self.version, forKey: .version)
    }

    init() {}

    // Tolerate missing or unknown values so settings written by other versions are kept where possible.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        defaultMode = (try? values.decodeIfPresent(WindowMode.self, forKey: .defaultMode)) ?? .automatic
        let storedLayout = try? values.decodeIfPresent(String.self, forKey: .defaultLayout)
        let version = (try? values.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        // Version 1 wrote "columns" whether or not it was chosen, so it counts as the factory default. Any other
        // stored layout was picked in Settings and is kept.
        if let storedLayout, version >= 2 || storedLayout != Self.legacyFactoryLayout {
            defaultLayout = storedLayout
        } else {
            defaultLayout = LayoutSpec.followScreen
        }
        dragSnap = (try? values.decodeIfPresent(Bool.self, forKey: .dragSnap)) ?? true
        autoSnap = (try? values.decodeIfPresent(Bool.self, forKey: .autoSnap)) ?? true
        defaultKeepLayout = try? values.decodeIfPresent(Bool.self, forKey: .defaultKeepLayout)
        defaultFreeTiling = try? values.decodeIfPresent(Bool.self, forKey: .defaultFreeTiling)
        newWorkspaceKeepLayout = try? values.decodeIfPresent(Bool.self, forKey: .newWorkspaceKeepLayout)
        newWorkspaceLayout = try? values.decodeIfPresent(String.self, forKey: .newWorkspaceLayout)
        newWorkspaceFollowsDisplay = try? values.decodeIfPresent(Bool.self, forKey: .newWorkspaceFollowsDisplay)
        newWorkspaceScrolls = try? values.decodeIfPresent(Bool.self, forKey: .newWorkspaceScrolls)
        restorePoint = try? values.decodeIfPresent(RestorePoint.self, forKey: .restorePoint)
        let stored = (try? values.decodeIfPresent([String: LenientPreference].self, forKey: .workspaces)) ?? [:]
        workspaces = stored.compactMapValues { $0.value.isEmpty ? nil : $0.value }
    }

    private struct LenientPreference: Decodable {
        let value: WorkspacePreference

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: WorkspacePreference.CodingKeys.self)
            value = WorkspacePreference(
                mode: try? values.decodeIfPresent(WindowMode.self, forKey: .mode),
                layout: try? values.decodeIfPresent(String.self, forKey: .layout),
                tiling: try? values.decodeIfPresent(String.self, forKey: .tiling),
                autoSnap: try? values.decodeIfPresent(Bool.self, forKey: .autoSnap),
                layoutStacked: try? values.decodeIfPresent(Bool.self, forKey: .layoutStacked),
                keepLayout: try? values.decodeIfPresent(Bool.self, forKey: .keepLayout),
                freeTiling: try? values.decodeIfPresent(Bool.self, forKey: .freeTiling),
                ratios: (try? values.decodeIfPresent([Double].self, forKey: .ratios))?.flatMap { ratios in
                    ratios.allSatisfy { $0.isFinite && $0 > 0 } && !ratios.isEmpty ? ratios : nil
                },
                followsDisplay: try? values.decodeIfPresent(Bool.self, forKey: .followsDisplay),
                scrolling: try? values.decodeIfPresent(Bool.self, forKey: .scrolling))
        }
    }

    func mode(for workspace: String) -> WindowMode { workspaces[workspace]?.mode ?? defaultMode }
    func layout(for workspace: String) -> String { workspaces[workspace]?.layout ?? defaultLayout }
    func tiling(for workspace: String) -> String? { workspaces[workspace]?.tiling }
    func autoSnap(for workspace: String) -> Bool { workspaces[workspace]?.autoSnap ?? autoSnap }
    var overrides: [String: WindowMode] { workspaces.compactMapValues(\.mode) }

    mutating func update(_ workspace: String, _ change: (inout WorkspacePreference) -> Void) {
        var preference = workspaces[workspace] ?? WorkspacePreference()
        change(&preference)
        workspaces[workspace] = preference.isEmpty ? nil : preference
    }

    static func load(_ defaults: UserDefaults) -> WindowModeSettings {
        guard let data = defaults.data(forKey: key),
            var settings = try? JSONDecoder().decode(WindowModeSettings.self, from: data)
        else {
            // Nothing stored (or unreadable): with the unified mode, the factory settings migrated in memory, so an
            // upgrade that never saved window settings switches with everyone else (Auto-tile → Keep layout with a
            // free tree). Not saved, so a fresh install still gets its first-launch settings in Engine.begin.
            var settings = WindowModeSettings()
            if UnifiedMode.isEnabled(defaults) { settings.migrateToUnifiedMode() }
            return settings
        }
        // Only with the unified window mode switched on; the migration is saved so it runs once.
        if UnifiedMode.isEnabled(defaults), settings.migrateToUnifiedMode() { settings.save(defaults) }
        return settings
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Layouts

/// A layout is a set of slots in unit coordinates, top-left origin. Windows beyond the last slot share
/// the last slot, stacked vertically, so every window always gets a visible frame.
struct LayoutSpec: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case columns, rows, grid, main, mainTop, centered, maximize, cascade, custom }

    var id: String
    var name: String
    var kind: Kind
    /// Column weights for custom column layouts, such as [1, 2, 1].
    var columns: [Double]?
    /// Explicit slots [x, y, width, height] in 0...1 for custom layouts.
    var slots: [[Double]]?
    /// The stacked version of a layout whose direction is not its own id (Grid, Centered main): its slots
    /// mirrored across the diagonal. Comes from the workspace's `layoutStacked`; never encoded.
    var stacked = false

    private enum CodingKeys: String, CodingKey { case id, name, kind, columns, slots }

    init(id: String, name: String, kind: Kind, columns: [Double]? = nil, slots: [[Double]]? = nil, stacked: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.columns = columns
        self.slots = slots
        self.stacked = stacked
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        kind = try values.decode(Kind.self, forKey: .kind)
        columns = try values.decodeIfPresent([Double].self, forKey: .columns)
        slots = try values.decodeIfPresent([[Double]].self, forKey: .slots)
    }

    /// Layouts whose direction is stored apart from their id: the stacked version mirrors the slots.
    static let mirroredKinds: Set<Kind> = [.grid, .centered]

    /// Whether a choice keeps its direction in `layoutStacked`: the built-in Grid and Centered main.
    static func directionIsStoredApart(_ id: String) -> Bool { id == "grid" || id == "centered" }

    /// Whether this layout has a side-by-side and a stacked version, by id pair or by mirroring.
    var hasDirection: Bool { Self.counterpart(id) != nil || Self.mirroredKinds.contains(kind) }

    /// Whether this layout is the stacked version, or nil when it has no direction.
    var isStackedVersion: Bool? {
        if Self.counterpart(id) != nil { return Self.isStackedLayout(id) }
        return Self.mirroredKinds.contains(kind) ? stacked : nil
    }

    /// The same layout with its slots in the given direction (only for `mirroredKinds`).
    func with(stacked: Bool) -> LayoutSpec {
        var copy = self
        copy.stacked = Self.mirroredKinds.contains(kind) && stacked
        return copy
    }

    /// Distinguishes the two versions of a mirrored layout, for "already arranged" checks.
    var arrangementId: String { stacked ? id + "#stacked" : id }

    var title: String {
        switch id {
        case "columns": return tr("Columns", "等宽分列")
        case "rows": return tr("Rows", "等高分行")
        case "grid": return tr("Grid", "网格")
        case "main-left": return tr("Main and stack", "主窗口与堆叠")
        case "main-top": return tr("Main on top", "主窗口在上")
        case "centered": return tr("Centered main", "居中主窗口")
        case "maximize": return tr("Maximize all", "全部最大化")
        case "cascade": return tr("Cascade", "层叠")
        default: return name
        }
    }

    var symbol: String {
        switch kind {
        case .columns: return "rectangle.split.3x1"
        case .rows: return "rectangle.split.1x2"
        case .grid: return "rectangle.split.2x2"
        case .main: return "rectangle.leadinghalf.inset.filled"
        case .mainTop: return "rectangle.tophalf.inset.filled"
        case .centered: return "rectangle.center.inset.filled"
        case .maximize: return "rectangle.inset.filled"
        case .cascade: return "rectangle.stack"
        case .custom: return "rectangle.3.group"
        }
    }

    static let builtIn: [LayoutSpec] = [
        LayoutSpec(id: "columns", name: "Columns", kind: .columns),
        LayoutSpec(id: "rows", name: "Rows", kind: .rows),
        LayoutSpec(id: "grid", name: "Grid", kind: .grid),
        LayoutSpec(id: "main-left", name: "Main and stack", kind: .main),
        LayoutSpec(id: "main-top", name: "Main on top", kind: .mainTop),
        LayoutSpec(id: "centered", name: "Centered main", kind: .centered),
        LayoutSpec(id: "maximize", name: "Maximize all", kind: .maximize),
        LayoutSpec(id: "cascade", name: "Cascade", kind: .cascade),
    ]

    /// Ids that a custom layout cannot use: built-in layouts, tiling layouts and `arrange` keywords.
    static let reserved: Set<String> = Set(
        builtIn.map(\.id) + tiling + ["next", "prev", "previous", "undo", "apply",
                                      "move-left", "move-right", "move-up", "move-down", followScreen, "flip",
                                      "promote", WindowModeSettings.freeLayout, LayoutFamily.evenSplit,
                                      WindowModeSettings.scrollingLayout]
            + StripAction.allCases.map(\.rawValue))

    /// Root container layouts that automatic tiling cycles through.
    static let tiling = ["h_tiles", "v_tiles", "h_accordion", "v_accordion"]

    /// The same root layout in the other direction: side by side ⇄ stacked, keeping tiles or focus.
    static func flipped(_ layout: String) -> String {
        switch layout {
        case "h_tiles": return "v_tiles"
        case "v_tiles": return "h_tiles"
        case "h_accordion": return "v_accordion"
        case "v_accordion": return "h_accordion"
        default: return "v_tiles"
        }
    }

    /// Arrange-by-layout layouts whose side-by-side and stacked versions are separate ids. Grid and Centered
    /// main keep one id and store the direction apart (`mirroredKinds`); the rest have no other direction.
    static let directionPairs: [(sideBySide: String, stacked: String)] = [("columns", "rows"), ("main-left", "main-top")]

    /// The layout in the other direction, or nil when it has none.
    static func counterpart(_ id: String) -> String? {
        for pair in directionPairs {
            if pair.sideBySide == id { return pair.stacked }
            if pair.stacked == id { return pair.sideBySide }
        }
        return nil
    }

    /// Whether an Arrange-by-layout layout is the stacked one of its pair.
    static func isStackedLayout(_ id: String) -> Bool { directionPairs.contains { $0.stacked == id } }

    /// The default layout value that follows the display: main and stack side by side on a landscape display,
    /// stacked (its `counterpart`) on a portrait one. Not a layout itself, so it is never a workspace's choice.
    static let followScreen = "follow-screen"
    static let followScreenLandscape = "main-left"

    /// Whether a display with these bounds is portrait. Square and unknown displays count as landscape.
    static func isPortrait(_ bounds: CGRect?) -> Bool {
        guard let bounds else { return false }
        return bounds.height > bounds.width
    }

    /// What `followScreen` means on a display with these bounds. Square displays count as landscape, like
    /// `default-root-container-orientation = 'auto'`. Unknown bounds count as landscape.
    static func followScreenLayout(bounds: CGRect?) -> String {
        guard let bounds, bounds.height > bounds.width else { return followScreenLandscape }
        return counterpart(followScreenLandscape) ?? followScreenLandscape
    }

    /// The short name for chips, such as "Default (Follow screen)".
    static var followScreenShortTitle: String { tr("Follow screen", "跟随屏幕") }

    static var followScreenTitle: String {
        tr("Follow screen (main on the left on landscape, main on top on portrait)", "跟随屏幕（横屏主窗口在左，竖屏主窗口在上）")
    }

    /// Whether a root layout runs top to bottom.
    static func isStacked(_ layout: String) -> Bool { layout.hasPrefix("v_") }

    static func tilingTitle(_ layout: String) -> String {
        switch layout {
        case "h_tiles": return tr("Side by side", "左右并排")
        case "v_tiles": return tr("Stacked", "上下堆叠")
        case "h_accordion": return tr("Focus, side by side", "聚焦·左右")
        case "v_accordion": return tr("Focus, stacked", "聚焦·上下")
        default: return layout
        }
    }

    static func tilingSymbol(_ layout: String) -> String {
        switch layout {
        case "h_tiles": return "rectangle.split.2x1"
        case "v_tiles": return "rectangle.split.1x2"
        case "h_accordion": return "rectangle.stack"
        case "v_accordion": return "square.stack"
        default: return WindowMode.automatic.symbol
        }
    }

    /// Explains the two focus shapes, which show the focused window large and the others as edges.
    static var focusSummary: String {
        tr("The focused window gets most of the space; the others show as thin edges.",
           "当前窗口占据大部分空间，其他窗口只露出边缘。")
    }

    /// What the engine keeps for this layout. Nil for Cascade, which only arranges floating windows.
    var recipe: LayoutRecipe? {
        switch kind {
        case .columns: return .columns
        case .rows: return .rows
        case .grid: return .grid(stacked: stacked)
        case .main: return .main
        case .mainTop: return .mainTop
        case .centered: return .centered(stacked: stacked)
        case .maximize: return .maximize
        case .cascade: return nil
        case .custom:
            if let weights = columns { return .customColumns(weights) }
            return .customSlots((slots ?? [[0, 0, 1, 1]]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) })
        }
    }

    /// The layout's shape for `n` windows, as a tiling tree would hold it. Nil for no windows, for Cascade and for
    /// custom slots that no tiling tree can hold; those can only be arranged once.
    func shape(count n: Int) -> LayoutShape? { recipe?.shape(n) }

    /// Validates a custom layout. Returns a message for the first problem.
    func problem() -> String? {
        if id.isEmpty || id.contains(where: { $0.isWhitespace }) {
            return tr("The id must not be empty or contain spaces.", "id 不能为空，也不能包含空格。")
        }
        if LayoutSpec.reserved.contains(id) || id.hasPrefix("-") {
            return tr("The id “\(id)” is reserved.", "id“\(id)”是保留名称。")
        }
        switch (columns, slots) {
        case (let weights?, nil):
            if weights.isEmpty || weights.count > 12 || weights.contains(where: { !($0 > 0) || !$0.isFinite }) {
                return tr("columns needs 1 to 12 positive numbers.", "columns 需要 1–12 个正数。")
            }
        case (nil, let slots?):
            if slots.isEmpty || slots.count > 24 { return tr("slots needs 1 to 24 entries.", "slots 需要 1–24 项。") }
            for slot in slots {
                guard slot.count == 4, slot.allSatisfy({ $0.isFinite }), slot[0] >= 0, slot[1] >= 0,
                    slot[2] > 0, slot[3] > 0, slot[0] + slot[2] <= 1.0001, slot[1] + slot[3] <= 1.0001
                else {
                    return tr("Each slot is [x, y, width, height] inside 0…1.", "每个 slot 都是 0…1 范围内的 [x, y, 宽, 高]。")
                }
            }
        default:
            return tr("Give either columns or slots.", "请只提供 columns 或 slots 之一。")
        }
        return nil
    }
}

struct CustomLayoutFile: Codable {
    var layouts: [CustomLayout]

    struct CustomLayout: Codable {
        var id: String
        var name: String?
        var columns: [Double]?
        var slots: [[Double]]?
    }

    static let example = CustomLayoutFile(layouts: [
        CustomLayout(id: "three-columns", name: "Three columns 1:2:1", columns: [1, 2, 1], slots: nil),
        CustomLayout(id: "reading", name: "Reading", columns: nil,
                     slots: [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]]),
    ])

    /// Parses the file, keeping valid layouts and reporting the rest.
    static func parse(_ data: Data) -> (layouts: [LayoutSpec], errors: [String]) {
        guard let file = try? JSONDecoder().decode(CustomLayoutFile.self, from: data) else {
            return ([], [tr("layouts.json is not valid JSON in the form {\"layouts\": [...]}.",
                            "layouts.json 不是 {\"layouts\": [...]} 形式的有效 JSON。")])
        }
        var result: [LayoutSpec] = []
        var errors: [String] = []
        for entry in file.layouts {
            let spec = LayoutSpec(id: entry.id, name: entry.name ?? entry.id, kind: .custom,
                                  columns: entry.columns, slots: entry.slots)
            if let problem = spec.problem() {
                errors.append("\(entry.id): \(problem)")
            } else if result.contains(where: { $0.id == spec.id }) {
                errors.append("\(entry.id): " + tr("this id is used twice.", "此 id 重复。"))
            } else {
                result.append(spec)
            }
        }
        return (result, errors)
    }

    /// Parses "1:2:1" into column weights.
    static func ratios(_ text: String) -> [Double]? {
        let parts = text.split(whereSeparator: { ":/, ".contains($0) }).map { Double($0) }
        guard !parts.isEmpty, parts.count <= 12, parts.allSatisfy({ ($0 ?? 0) > 0 && ($0 ?? 0).isFinite }) else {
            return nil
        }
        return parts.map { $0! }
    }
}

/// A window as the layout math sees it. Frames use global top-left coordinates.
struct LayoutWindow: Equatable, Sendable {
    let id: UInt64
    let frame: CGRect
    let focused: Bool
}

enum LayoutMath {
    /// Assigns a frame to every window. Windows keep their reading order, except that main and centered
    /// layouts put the focused window in the main slot.
    static func frames(_ spec: LayoutSpec, windows: [LayoutWindow], bounds: CGRect,
                       gapX: CGFloat, gapY: CGFloat) -> [UInt64: CGRect] {
        // CGRect.width is never negative, so check the raw size: a negative size is as empty as zero.
        guard !windows.isEmpty, bounds.size.width > 0, bounds.size.height > 0 else { return [:] }
        var ordered = windows.sorted {
            spec.kind == .rows ? ($0.frame.minY, $0.frame.minX, $0.id) < ($1.frame.minY, $1.frame.minX, $1.id)
                : ($0.frame.minX, $0.frame.minY, $0.id) < ($1.frame.minX, $1.frame.minY, $1.id)
        }
        if spec.kind == .main || spec.kind == .mainTop || spec.kind == .centered, let index = ordered.firstIndex(where: \.focused) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        let targets = spec.kind == .cascade ? cascade(count: ordered.count, bounds)
            : slots(spec, count: ordered.count).map { place($0, in: bounds, gapX: gapX, gapY: gapY) }
        var result: [UInt64: CGRect] = [:]
        var windows = ordered
        var free = Array(targets.indices)
        if spec.kind == .main || spec.kind == .mainTop || spec.kind == .centered, let first = windows.first, first.focused {
            result[first.id] = targets[0]
            windows.removeFirst()
            free.removeFirst()
        }
        // Assign slots with the smallest total squared distance between window and slot top-left corners.
        // macOS always honours a window's position but may refuse a size below the app's minimum, so the
        // corner is where an arranged window really is. The cost is strictly convex, so windows in a row
        // keep their order, and a window already in a slot stays there: applying the current layout again
        // changes nothing. A small size term separates slots that share a corner; ties follow reading order.
        let cost = windows.enumerated().map { w, window in
            free.enumerated().map { s, slot -> Double in
                let dx = Double(window.frame.minX - targets[slot].minX)
                let dy = Double(window.frame.minY - targets[slot].minY)
                let dw = Double(window.frame.width - targets[slot].width)
                let dh = Double(window.frame.height - targets[slot].height)
                return dx * dx + dy * dy + 1e-2 * (dw * dw + dh * dh) + 1e-3 * Double((w - s) * (w - s))
            }
        }
        for (w, s) in assignment(cost).enumerated() { result[windows[w].id] = targets[free[s]] }
        return result
    }

    /// Minimum-cost assignment for a square cost matrix (Hungarian method). Returns the column for each row.
    static func assignment(_ cost: [[Double]]) -> [Int] { LayoutShapes.assignment(cost) }

    /// Window frames as unit slots relative to the bounds, clamped to 0...1, in reading order, at most 24.
    /// The result passes LayoutSpec.problem(), so it can be saved as a custom slot layout.
    static func unitSlots(_ windows: [LayoutWindow], bounds: CGRect) -> [[Double]] {
        guard bounds.size.width > 0, bounds.size.height > 0 else { return [] }
        let ordered = windows.sorted { ($0.frame.minX, $0.frame.minY, $0.id) < ($1.frame.minX, $1.frame.minY, $1.id) }
        func unit(_ value: CGFloat) -> Double { (Double(value) * 10_000).rounded() / 10_000 }
        let minimum = 0.01
        return ordered.prefix(24).map { window in
            let f = window.frame
            let x = min(max(unit((f.minX - bounds.minX) / bounds.width), 0), 1 - minimum)
            let y = min(max(unit((f.minY - bounds.minY) / bounds.height), 0), 1 - minimum)
            let right = min(max(unit((f.maxX - bounds.minX) / bounds.width), x + minimum), 1)
            let bottom = min(max(unit((f.maxY - bounds.minY) / bounds.height), y + minimum), 1)
            return [x, y, unit(CGFloat(right - x)), unit(CGFloat(bottom - y))]
        }
    }

    /// Unit slots for `count` windows, from the layout's shape (`LayoutSpec.shape`). The engine will tile the
    /// same shape, so a layout puts windows in the same place whether it is kept or arranged once.
    static func slots(_ spec: LayoutSpec, count n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        switch spec.kind {
        case .cascade: return Array(repeating: full, count: n) // Placed by cascade()
        case .custom where spec.columns == nil:
            if let shape = spec.shape(count: n) { return shape.unitRects }
            // Slots that no tiling tree can hold (gaps, overlaps, pinwheels): use them as given. Extra windows
            // share the last slot, top to bottom.
            var base = Array((spec.slots ?? [[0, 0, 1, 1]]).prefix(n).map {
                CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3])
            })
            if n > base.count, let last = base.popLast() {
                base += LayoutShape.split(last, weights: Array(repeating: 1, count: n - base.count), vertical: true)
            }
            return base
        default:
            return spec.shape(count: n)?.unitRects ?? []
        }
    }

    /// Converts a unit slot to points. Edges inside the workspace get half an inner gap on each side,
    /// so neighbours are separated by exactly one gap, as in automatic tiling.
    static func place(_ unit: CGRect, in bounds: CGRect, gapX: CGFloat, gapY: CGFloat) -> CGRect {
        let epsilon = 0.0001
        var minX = bounds.minX + unit.minX * bounds.width
        var maxX = bounds.minX + unit.maxX * bounds.width
        var minY = bounds.minY + unit.minY * bounds.height
        var maxY = bounds.minY + unit.maxY * bounds.height
        if unit.minX > epsilon { minX += gapX / 2 }
        if unit.maxX < 1 - epsilon { maxX -= gapX / 2 }
        if unit.minY > epsilon { minY += gapY / 2 }
        if unit.maxY < 1 - epsilon { maxY -= gapY / 2 }
        // Round edges, not sizes, so the gap between neighbours stays constant.
        minX = minX.rounded(); maxX = maxX.rounded(); minY = minY.rounded(); maxY = maxY.rounded()
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Diagonal offsets that start again at the top left when the workspace runs out of room.
    private static func cascade(count: Int, _ bounds: CGRect) -> [CGRect] {
        let step: CGFloat = 32
        let width = (bounds.width * 0.7).rounded()
        let height = (bounds.height * 0.7).rounded()
        let room = max(1, Int(min(bounds.width - width, bounds.height - height) / step) + 1)
        return (0..<count).map { i in
            let offset = CGFloat(i % room) * step
            return CGRect(x: bounds.minX + offset, y: bounds.minY + offset, width: width, height: height)
        }
    }
}

// MARK: - Actions

/// `arrange <word>` in a scrolling workspace. The raw values are the words.
enum StripAction: String, CaseIterable, Sendable {
    case nextWidth = "width-next"
    case centerColumn = "center-column"
    case firstColumn = "first-column"
    case lastColumn = "last-column"

    var title: String {
        switch self {
        case .nextWidth: return tr("Next column width", "下一种列宽")
        case .centerColumn: return tr("Center the column", "让这一列居中")
        case .firstColumn: return tr("Go to the first column", "到第一列")
        case .lastColumn: return tr("Go to the last column", "到最后一列")
        }
    }

    var symbol: String {
        switch self {
        case .nextWidth: return "arrow.left.and.right"
        case .centerColumn: return "arrow.right.and.line.vertical.and.arrow.left"
        case .firstColumn: return "arrow.left.to.line"
        case .lastColumn: return "arrow.right.to.line"
        }
    }
}

enum ModeAction: Equatable, Sendable {
    case toggleAutomaticOnDemand, cycleMode, setMode(WindowMode)
    case nextLayout, previousLayout, toggleFloating, undoLayout
    case applyLayout(String?) // nil applies the workspace's preferred layout
    case moveSlot(SnapMath.Direction)
    /// Unified window mode: Keep layout on, off, or toggled (nil).
    case keepLayout(Bool?)
    /// Unified window mode: the focused window takes the main slot of a kept layout.
    case promote
    /// Scrolling workspaces: the focused column's width, the view, or the first and last column.
    case strip(StripAction)
    /// Unified window mode: Keep layout on or off in every workspace; nil turns it off everywhere when any workspace
    /// keeps its layout, and on everywhere otherwise.
    case allKeepLayout(Bool?)
    /// Unified window mode: one layout (a layout id, Follow screen or Free tiling) in every workspace.
    /// One layout everywhere; `stacked` is the direction of Grid and Centered main (nil follows each display).
    case allLayout(String, stacked: Bool? = nil)
    /// Unified window mode: every workspace as it was before the last "all" action.
    case restorePrevious
    /// Auto-tile: flips the workspace's root between side by side and stacked, keeping tiles or focus. The
    /// engine treats the result like `layout horizontal vertical` (⌥\\): a chosen orientation that 'auto'
    /// never turns back when the workspace moves to a monitor of the other shape.
    case flipOrientation

    /// Actions offered for global shortcuts, in display order.
    static let bindable: [ModeAction] = [
        .toggleAutomaticOnDemand, .cycleMode, .setMode(.automatic), .setMode(.onDemand), .setMode(.native),
        .nextLayout, .previousLayout, .flipOrientation, .toggleFloating, .undoLayout, .applyLayout(nil),
        .promote, .strip(.nextWidth), .strip(.centerColumn), .strip(.firstColumn), .strip(.lastColumn),
        .allKeepLayout(nil), .allKeepLayout(true), .allKeepLayout(false), .restorePrevious,
    ]

    /// Under which a button or a gesture stores a layout to use, apart from the keys above.
    static func layoutKey(_ id: String) -> String { "layout.\(id)" }
    static func layout(_ key: String) -> String? { key.hasPrefix("layout.") && key.count > 7 ? String(key.dropFirst(7)) : nil }

    var key: String {
        switch self {
        case .toggleAutomaticOnDemand: return "toggle"
        case .cycleMode: return "cycle"
        case .setMode(let mode): return mode.rawValue
        case .nextLayout: return "next"
        case .previousLayout: return "prev"
        case .toggleFloating: return "toggle-floating"
        case .undoLayout: return "undo"
        case .applyLayout(let id): return id ?? "apply"
        case .moveSlot(let direction): return "move-\(direction.rawValue)"
        case .flipOrientation: return "flip"
        case .keepLayout(let on): return on.map { $0 ? "keep-layout-on" : "keep-layout-off" } ?? "keep-layout"
        case .promote: return "promote"
        case .strip(let action): return action.rawValue
        // "all.cycle" is also what an unreleased build stored for ⌃⌥⇧M, so that shortcut keeps working.
        case .allKeepLayout(let on): return on.map { $0 ? "all.keep-layout-on" : "all.keep-layout-off" } ?? "all.cycle"
        case .allLayout(let id, let stacked): return "all.layout.\(id)" + (stacked.map { $0 ? ".stacked" : ".side" } ?? "")
        case .restorePrevious: return "all.restore"
        }
    }

    /// The unified mode's actions that change every workspace at once.
    /// Whether a stored shortcut key belongs to an action for all workspaces.
    static func isAllWorkspacesKey(_ key: String) -> Bool { key.hasPrefix("all.") }

    var changesAllWorkspaces: Bool {
        switch self {
        case .allKeepLayout, .allLayout, .restorePrevious: return true
        default: return false
        }
    }

    /// The title with the unified window mode on, where the behaviour actions turn Keep layout on or off.
    func title(unified: Bool) -> String {
        guard unified else { return title }
        switch self {
        case .toggleAutomaticOnDemand, .cycleMode: return ModeAction.keepLayout(nil).title
        case .setMode(.automatic): return ModeAction.keepLayout(true).title
        case .setMode(.onDemand), .setMode(.native): return ModeAction.keepLayout(false).title
        default: return title
        }
    }

    var title: String {
        switch self {
        case .toggleAutomaticOnDemand:
            return tr("Switch between Auto-tile and Arrange by layout", "在自动平铺与按布局排列之间切换")
        case .cycleMode: return tr("Next window behaviour", "下一种窗口行为")
        case .setMode(.automatic): return tr("Use Auto-tile", "使用自动平铺")
        case .setMode(.onDemand): return tr("Use Arrange by layout", "使用按布局排列")
        case .setMode(.native): return tr("Use Manual", "使用手动摆放")
        case .nextLayout: return tr("Next layout", "下一个布局")
        case .previousLayout: return tr("Previous layout", "上一个布局")
        case .toggleFloating: return tr("Float / Return to layout", "浮动 / 放回布局")
        case .undoLayout: return tr("Undo last arrangement", "撤销上次排列")
        case .applyLayout: return tr("Arrange now", "立即排列")
        case .moveSlot(.left): return tr("Move to left slot", "移到左侧槽位")
        case .moveSlot(.right): return tr("Move to right slot", "移到右侧槽位")
        case .moveSlot(.up): return tr("Move to upper slot", "移到上方槽位")
        case .moveSlot(.down): return tr("Move to lower slot", "移到下方槽位")
        case .flipOrientation: return tr("Side by side ⇄ stacked", "左右排 ⇄ 上下排")
        case .keepLayout(true): return tr("Keep layout", "保持布局")
        case .keepLayout(false): return tr("Stop keeping the layout", "不再保持布局")
        case .keepLayout(nil): return tr("Keep layout on or off", "开关保持布局")
        case .promote: return tr("Make the focused window main", "把当前窗口设为主窗口")
        case .strip(let action): return action.title
        // The panel's names after "All workspaces:", so one action has one name everywhere.
        case .allKeepLayout(true): return tr("All workspaces: Keep layout in all", "所有工作区：都保持布局")
        case .allKeepLayout(false): return tr("All workspaces: Keep none", "所有工作区：都不保持")
        case .allKeepLayout(nil): return tr("All workspaces: Keep layout in all or none", "所有工作区：都保持布局 / 都不保持")
        case .allLayout: return tr("All workspaces: Use this layout", "所有工作区：都用这个布局")
        case .restorePrevious: return tr("Restore the workspaces as before the last change to all",
                                         "把各工作区恢复到上次改全部之前")
        }
    }

    var symbol: String {
        switch self {
        case .toggleAutomaticOnDemand: return "arrow.left.arrow.right"
        case .cycleMode: return "arrow.triangle.2.circlepath"
        case .setMode(let mode): return mode.symbol
        case .nextLayout: return "chevron.right"
        case .previousLayout: return "chevron.left"
        case .toggleFloating: return "pin"
        case .undoLayout: return "arrow.uturn.backward"
        case .applyLayout: return "wand.and.rays"
        case .moveSlot(.left): return "arrow.left"
        case .moveSlot(.right): return "arrow.right"
        case .moveSlot(.up): return "arrow.up"
        case .moveSlot(.down): return "arrow.down"
        case .flipOrientation: return "arrow.left.arrow.right"
        case .keepLayout: return "lock"
        case .promote: return "arrow.up.left"
        case .strip(let action): return action.symbol
        case .allKeepLayout(let on): return on == false ? "lock.open" : "lock"
        case .allLayout: return "rectangle.3.group"
        case .restorePrevious: return "arrow.uturn.backward"
        }
    }

    /// Parses `window-mode <action>` and `arrange <action>` from the CLI.
    static func parse(command: String, action: String) -> ModeAction? {
        switch (command, action) {
        case ("window-mode", "toggle"): return .toggleAutomaticOnDemand
        case ("window-mode", "cycle"): return .cycleMode
        case ("window-mode", "toggle-floating"): return .toggleFloating
        case ("window-mode", "keep-layout"): return .keepLayout(nil)
        case ("window-mode", "keep-layout-on"): return .keepLayout(true)
        case ("window-mode", "keep-layout-off"): return .keepLayout(false)
        case ("window-mode", "keep-layout-all"): return .allKeepLayout(true)
        case ("window-mode", "keep-layout-none"): return .allKeepLayout(false)
        case ("window-mode", "keep-layout-all-toggle"): return .allKeepLayout(nil)
        case ("window-mode", "restore-previous"): return .restorePrevious
        case ("arrange", let all) where all.hasPrefix("all:") && all.count > 4: return .allLayout(String(all.dropFirst(4)))
        case ("arrange", "promote"): return .promote
        case ("window-mode", let raw): return WindowMode(rawValue: raw).map(ModeAction.setMode)
        case ("arrange", "next"): return .nextLayout
        case ("arrange", "prev"), ("arrange", "previous"): return .previousLayout
        case ("arrange", "undo"): return .undoLayout
        case ("arrange", "apply"): return .applyLayout(nil)
        case ("arrange", "move-left"): return .moveSlot(.left)
        case ("arrange", "move-right"): return .moveSlot(.right)
        case ("arrange", "move-up"): return .moveSlot(.up)
        case ("arrange", "move-down"): return .moveSlot(.down)
        case ("arrange", "flip"): return .flipOrientation
        case ("arrange", let word) where StripAction(rawValue: word) != nil: return StripAction(rawValue: word).map(ModeAction.strip)
        case ("arrange", let id) where !id.isEmpty && !id.hasPrefix("-"): return .applyLayout(id)
        default: return nil
        }
    }
}

// MARK: - Engine boundary

struct EngineWorkspace: Sendable {
    var name: String
    var bounds: CGRect
    var gapX: CGFloat
    var gapY: CGFloat
    var windows: [LayoutWindow]
    var rootLayout: String
}

enum FloatingToggle: Sendable { case floated, tiled, excluded, included, noWindow, unsupported }

/// The name the UI 2.0 spec uses for the result of a floating toggle.
typealias WindowEngineFloatingToggle = FloatingToggle

/// How the engine treats the focused window right now. Read-only; mirrors the floating toggle's cases.
enum FocusedWindowState: Equatable, Sendable {
    /// No window is focused.
    case none
    /// Auto-tile: the window is in the tiling tree.
    case tiled
    /// Auto-tile: the window floats.
    case floating
    /// Arrange by layout: the window is left out of layouts.
    case excluded
    /// Arrange by layout: the window joins layouts.
    case arranged
    /// Manual workspaces, dialogs and windows the engine cannot toggle.
    case unsupported

    /// True when the window takes part in arrangement, so the toggle floats it.
    var isArranged: Bool { self == .tiled || self == .arranged }

    /// The state phrase after "<App> · ", or nil when there is no window to describe.
    var phrase: String? {
        switch self {
        case .tiled: return tr("this window is tiled", "此窗口正在平铺")
        case .floating: return tr("this window floats", "此窗口浮动")
        case .excluded: return tr("this window is left out of layouts", "此窗口不参与布局")
        case .arranged: return tr("this window joins layouts", "此窗口参与布局")
        case .none, .unsupported: return nil
        }
    }
}

struct FocusedWindowInfo: Equatable, Sendable {
    var state: FocusedWindowState
    var app: String?
    var bundleId: String?
    var title: String?

    init(state: FocusedWindowState, app: String? = nil, bundleId: String? = nil, title: String? = nil) {
        self.state = state
        self.app = app
        self.bundleId = bundleId
        self.title = title
    }

    static let none = FocusedWindowInfo(state: .none)
}

/// What the controller needs from the window manager. The embedded engine implements it. Tests use a fake.
@MainActor
protocol WindowEngine: AnyObject {
    /// tiling holds each workspace's preferred root layout for automatic tiling.
    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String])
    func focusedWorkspace() -> String
    func workspace(_ name: String) async -> EngineWorkspace?
    /// True when restoring these frames must wait for the original workspace to become visible.
    func framesHidden(_ ids: Set<UInt64>, workspace: String) -> Bool
    @discardableResult func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int
    @discardableResult func setTiling(_ layout: String, workspace: String) -> Bool
    func toggleFloating() async -> FloatingToggle
    /// Reads the focused window's state without changing anything.
    func focusedWindowState() async -> FocusedWindowInfo
    /// Runs body in one engine session. Returns nil while the engine is paused.
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)?
    /// Unified window mode: the layout each tiling workspace keeps.
    func installKeptLayouts(default layout: KeptLayout, workspaces: [String: KeptLayout])
    /// Unified window mode: the focused window takes the main slot. False when it can't.
    func promoteFocusedWindow() -> Bool
    /// Whether the workspace keeps its windows in columns on a strip.
    func scrolls(_ workspace: String) -> Bool
    /// Runs one on the focused column of a scrolling workspace. False when it has no windows.
    func runStripAction(_ action: StripAction, workspace: String) -> Bool
    /// Floating windows a person floated in workspaces that keep their layout (not rules, dialogs or modes).
    func handFloatedWindows() -> Set<UInt64>
    /// The windows of scrolling workspaces that wait out of view, by workspace name.
    func windowsAside() -> [String: WindowsAside]
    /// The maximized window that covers other tiled windows, by workspace name.
    func maximizedWindows() async -> [String: MaximizedWindow]
    /// What `list-workspaces` or `list-windows` prints, without running a layout pass as the command line does.
    func list(_ arguments: [String]) async -> Data?
    /// Whether the configuration in use has these keys, and doing exactly what they do.
    func hasBinding(_ chord: ConfigChord) -> Bool
    func runBinding(_ chord: ConfigChord)
    /// Does what a key with this command would do.
    func runCommand(_ command: String)
    /// Does what `aerospace <arguments>` does for another workspace, in the app and in its place among the other orders. `then` hears
    /// false if there was no switch.
    func switchWorkspace(_ arguments: [String], then: @escaping @MainActor (Bool) -> Void)
    /// A button is about to press keys, which the engine doesn't hear in time from macOS.
    func pressesKeys(isCommand: Bool)
    /// Takes Escape for the active key mode again, because a held button had it for a while.
    func renewEscape()
    /// Moves the scrolling row under the pointer with the fingers.
    /// `time`: when the fingers were there, in seconds since the Mac started.
    func panRow(_ phase: RowPan, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint, time: TimeInterval) -> RowPanAnswer
    /// Whether a gesture moves the row. Without one there is no need for pictures of it.
    func setRowGesture(_ isOn: Bool)
    /// They have come down there and may be about to move the row.
    func fingersDown(at pointer: CGPoint)
    /// Why a swipe over a row came to nothing, for the switch log of test builds.
    func noteSwipe(_ text: String)
    /// Returns when the windows are where `setFrames` sent them, or where they insist on staying.
    func atRest() async
    /// Some are still on their way.
    var isMovingWindows: Bool { get }
    /// The host applied an app rule that floats this open window: it floats by rule from now on.
    func noteRuleFloated(_ id: UInt64)
    /// Whether macOS lets the engine move windows now. No session runs while it doesn't. Asking then also makes the
    /// engine look again.
    func canMoveWindows() -> Bool
    /// The same, but it takes an app's word for it instead of macOS's.
    func confirmAccess() async -> Bool
    /// The apps whose windows macOS keeps from the engine, by name.
    func refusedApps() -> [String]
}

extension WindowEngine {
    func handFloatedWindows() -> Set<UInt64> { [] }
    func windowsAside() -> [String: WindowsAside] { [:] }
    func noteRuleFloated(_ id: UInt64) {}
    func atRest() async {}
    func hasBinding(_ chord: ConfigChord) -> Bool { false }
    func runBinding(_ chord: ConfigChord) {}
    func runCommand(_ command: String) {}
    func switchWorkspace(_ arguments: [String], then: @escaping @MainActor (Bool) -> Void) { then(false) }
    func pressesKeys(isCommand: Bool) {}
    func renewEscape() {}
    func panRow(_ phase: RowPan, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint, time: TimeInterval) -> RowPanAnswer { .noRow }
    func fingersDown(at pointer: CGPoint) {}
    func setRowGesture(_ isOn: Bool) {}
    func noteSwipe(_ text: String) {}
    var isMovingWindows: Bool { false }
    func maximizedWindows() async -> [String: MaximizedWindow] { [:] }
    func list(_ arguments: [String]) async -> Data? { nil }
    func canMoveWindows() -> Bool { true }
    func confirmAccess() async -> Bool { canMoveWindows() }
    func refusedApps() -> [String] { [] }

    /// Why a session didn't run.
    var notRunning: String {
        canMoveWindows() ? tr("Tiling is paused or still starting.", "平铺已暂停或仍在启动。") : L.accessSentence(.current)
    }
}

// MARK: - Controller

@MainActor
final class WindowModeController {
    struct Outcome: Equatable {
        var ok: Bool
        var message: String
        var symbol: String
        /// What a toggleFloating action did, so the UI can offer a rule after .floated or .excluded.
        var toggled: FloatingToggle? = nil
        /// The action added a step that undoLayout can revert.
        var recordedUndo = false
    }

    enum UndoEntry: Equatable {
        case frames([UInt64: CGRect], layout: String?, stacked: Bool? = nil, follows: Bool? = nil)
        case tiling(String, preference: String?)

        /// Frame snapshots undo On-Demand layouts; root layouts undo automatic tiling.
        func applies(to mode: WindowMode) -> Bool {
            switch self {
            case .frames: return mode == .onDemand
            case .tiling: return mode == .automatic
            }
        }
    }

    private(set) var settings: WindowModeSettings
    private(set) var customLayouts: [LayoutSpec] = []
    private(set) var layoutErrors: [String] = []
    let defaults: UserDefaults
    let layoutsFile: URL
    var engine: WindowEngine?
    /// Called after settings or the focused workspace's mode may have changed.
    var changed: () -> Void = {}
    /// Shows the result of an action that did not come from WorkspaceMenu's own UI, such as a CLI binding.
    var announce: (Outcome) -> Void = { _ in }
    /// Returns true while the user is actively drag-snapping a window, so auto-snap stays out of the way.
    var suppressAutoSnap: () -> Bool = { false }
    private var autoSnapWork: [String: DispatchWorkItem] = [:]
    /// The last display bounds read for each workspace
    private(set) var knownBounds: [String: CGRect] = [:]
    /// Whether the display a workspace is on is portrait, from the app's live workspaces and screens; nil
    /// when unknown. Unlike `knownBounds`, it is current before anything has been arranged and after a rotation.
    var displayPortrait: (String) -> Bool? = { _ in nil }
    /// The workspaces that exist now, for the unified mode's "all" actions (stored ones are added to them).
    var workspaceNames: () -> [String] = { [] }
    private var undo: [String: [UndoEntry]] = [:]
    /// Counts every undo step ever recorded, so a caller can tell whether an action added one.
    private(set) var undoSteps = 0
    static let undoDepth = 20

    init(defaults: UserDefaults = .standard, layoutsFile: URL? = nil) {
        self.defaults = defaults
        settings = WindowModeSettings.load(defaults)
        self.layoutsFile = layoutsFile ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WorkspaceMenu/layouts.json")
        reloadLayouts()
    }

    var layouts: [LayoutSpec] { LayoutSpec.builtIn + customLayouts }

    func layout(_ id: String) -> LayoutSpec? { layouts.first { $0.id == id } }

    func canUndo(_ workspace: String) -> Bool {
        let mode = effectiveMode(for: workspace)
        return (undo[workspace] ?? []).contains { $0.applies(to: mode) }
    }

    // MARK: Settings

    /// Changes the settings in place without saving or installing them; for the unified mode (UnifiedHost.swift).
    func editSettings(_ change: (inout WindowModeSettings) -> Void) { change(&settings) }

    func saveSettings() { settings.save(defaults) }

    /// Installs settings written outside the controller, such as first-launch settings, and saves them.
    func replaceSettings(_ new: WindowModeSettings) {
        settings = new
        commit()
    }

    func setDefault(_ mode: WindowMode) {
        settings.defaultMode = mode
        settings.followVersion2DefaultMode()
        commit()
    }

    func setDefaultLayout(_ id: String) {
        guard id == LayoutSpec.followScreen || layout(id) != nil else { return }
        settings.defaultLayout = id
        settings.followVersion2DefaultLayout()
        commit()
    }

    /// Stores the mode exactly as given, even when it equals the default. nil returns the workspace to
    /// following the default.
    func setOverride(_ mode: WindowMode?, for workspace: String) {
        settings.update(workspace) { $0.mode = mode }
        settings.followVersion2Mode(of: workspace)
        undo[workspace] = nil
        commit()
    }

    /// Stores the layout exactly as given. nil returns the workspace to the default layout.
    func setPreferredLayout(_ id: String?, for workspace: String) {
        settings.update(workspace) { $0.layout = id; $0.followsDisplay = nil }
        settings.followVersion2Layout(of: workspace)
        commit()
    }

    /// True when the workspace has no stored mode and so follows the default.
    func followsDefault(_ workspace: String) -> Bool { settings.workspaces[workspace]?.mode == nil }

    /// The explicitly stored mode, or nil when the workspace follows the default.
    func storedMode(_ workspace: String) -> WindowMode? { settings.workspaces[workspace]?.mode }

    /// The known workspaces that follow the default, in workspace order.
    func followingWorkspaces(known: [String]) -> [String] {
        var seen: Set<String> = []
        return known.filter { followsDefault($0) && seen.insert($0).inserted }.sorted(by: WorkspaceConfig.workspaceOrder)
    }

    func setPreferredTiling(_ layout: String?, for workspace: String) {
        settings.update(workspace) { $0.tiling = layout }
        commit()
    }

    func setDragSnap(_ on: Bool) {
        settings.dragSnap = on
        settings.save(defaults)
        changed()
    }

    func setDefaultAutoSnap(_ on: Bool) {
        settings.autoSnap = on
        settings.save(defaults)
        changed()
    }

    func setAutoSnap(_ on: Bool?, for workspace: String) {
        settings.update(workspace) { $0.autoSnap = on }
        settings.save(defaults)
        changed()
    }

    /// Snaps a single floating window to a target frame (used by drag-to-snap) and records Undo.
    func snapWindow(id: UInt64, to frame: CGRect, label: String, workspace: String, previousFrame: CGRect) async -> Outcome {
        guard let engine else {
            return Outcome(ok: false, message: Self.needsBuiltIn, symbol: "exclamationmark.triangle")
        }
        let steps = undoSteps
        var moved = 0
        let result = await engine.session(hotkey: false) {
            guard engine.focusedWorkspace() == workspace, self.effectiveMode(for: workspace) == .onDemand,
                  !engine.framesHidden([id], workspace: workspace) else {
                return (false, tr("Snap cancelled", "已取消吸附"))
            }
            moved = engine.setFrames([id: frame], workspace: workspace)
            if moved > 0 {
                self.push(.frames([id: previousFrame], layout: self.settings.workspaces[workspace]?.layout,
                                 stacked: self.settings.workspaces[workspace]?.layoutStacked,
                                 follows: self.settings.workspaces[workspace]?.followsDisplay), workspace)
                // Invalidate cached arrangement so a later Arrange now respects the newly snapped position.
                self.arranged.removeValue(forKey: workspace)
            }
            return (moved > 0, label)
        }
        guard let result else {
            return Outcome(ok: false, message: engine.notRunning, symbol: "pause.circle")
        }
        return Outcome(ok: result.ok, message: result.ok ? tr("Snapped · \(label)", "已吸附 · \(label)") : label,
                       symbol: "rectangle.3.group", recordedUndo: undoSteps != steps)
    }

    /// Schedules an automatic layout snap shortly after a new arrangeable window appears in an
    /// Arrange-by-layout workspace. Coalesced so multi-window app launches settle in one pass.
    func finishCollection(_ workspace: String, ids: Set<UInt64>, valid: () -> Bool) async -> Bool {
        autoSnapWork.removeValue(forKey: workspace)?.cancel()
        guard valid(), !ids.isEmpty, let engine else { return false }
        switch effectiveMode(for: workspace) {
        case .automatic:
            // The final engine session already enforced the workspace tiling policy.
            return true
        case .onDemand:
            return await arrange(workspace, layoutId: nil, store: false,
                                 valid: { valid() && effectiveMode(for: workspace) == .onDemand }).ok
        case .native:
            guard let space = await engine.workspace(workspace), valid(),
                  effectiveMode(for: workspace) == .native else { return false }
            var frames: [UInt64: CGRect] = [:]
            for window in space.windows where ids.contains(window.id) {
                var frame = window.frame
                let bounds = space.bounds
                frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
                frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
                if frame != window.frame { frames[window.id] = frame }
            }
            let complete = ids.isSubset(of: Set(space.windows.map(\.id)))
            let count = frames.isEmpty ? 0 : engine.setFrames(frames, workspace: workspace)
            return complete && count == frames.count
        }
    }

    func scheduleAutoSnap(workspace: String, delay: TimeInterval = 0.15) {
        // Unified window mode: Keep layout replaces auto-snap (decision D3).
        guard !unifiedActive, settings.mode(for: workspace) == .onDemand, settings.autoSnap(for: workspace),
              !suppressAutoSnap() else { return }
        autoSnapWork[workspace]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.autoSnapWork.removeValue(forKey: workspace)
                guard self.settings.mode(for: workspace) == .onDemand,
                      self.settings.autoSnap(for: workspace),
                      !self.suppressAutoSnap() else { return }
                let outcome = await self.trigger(.applyLayout(nil), workspace: workspace)
                if outcome.ok, outcome.recordedUndo {
                    self.announce(Outcome(ok: true,
                                          message: tr("Snapped to \(outcome.message)", "已按\(outcome.message)自动吸附"),
                                          symbol: outcome.symbol, recordedUndo: true))
                }
            }
        }
        autoSnapWork[workspace] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func forget(_ workspace: String) {
        settings.workspaces[workspace] = nil
        undo[workspace] = nil
        commit()
    }

    /// Installs the current table in the engine. Call before the engine starts.
    func installModes() {
        if unifiedActive { return installUnified() }
        engine?.install(default: settings.defaultMode, workspaces: settings.overrides,
                        tiling: settings.workspaces.compactMapValues(\.tiling))
    }

    func commit() {
        settings.save(defaults)
        installModes()
        changed()
        relayout()
    }

    /// Applies an installed table at once with one layout pass, instead of at the next window event.
    func relayout() {
        guard let engine else { return }
        Task { @MainActor in _ = await engine.session(hotkey: false) { (true, "") } }
    }

    func reloadLayouts() {
        guard let data = try? Data(contentsOf: layoutsFile) else {
            customLayouts = []
            layoutErrors = []
            pruneLayouts()
            return
        }
        (customLayouts, layoutErrors) = CustomLayoutFile.parse(data)
        if layoutErrors.isEmpty { pruneLayouts() } // Keep references while the file is being fixed
    }

    /// The workspace's layout, falling back to the default when it has none or its custom layout was removed.
    /// A default that follows the screen resolves against `bounds`, or the workspace's last known display.
    func preferredLayout(_ workspace: String, bounds: CGRect? = nil) -> LayoutSpec {
        let bounds = bounds ?? knownBounds[workspace]
        let stacked = layoutStacked(workspace, bounds: bounds)
        if unifiedActive {
            // The layout the unified list shows; Follow screen and Even split take the display's direction.
            let id = shownLayout(for: workspace)
            let stored = settings.layoutChoice(for: workspace)
            let choice = stored.id == id ? stored : LayoutChoice(id: id)
            return spec(for: choice, bounds: bounds)
                ?? (layout(LayoutSpec.followScreenLayout(bounds: bounds)) ?? LayoutSpec.builtIn[0]).with(stacked: stacked)
        }
        if let id = settings.workspaces[workspace]?.layout, let chosen = layout(id) { return chosen.with(stacked: stacked) }
        return defaultLayout(bounds: bounds).with(stacked: stacked)
    }

    /// The direction Grid and Centered main use on this workspace: the stored one, or without one the
    /// display's shape (stacked on portrait), like the Follow screen default.
    func layoutStacked(_ workspace: String, bounds: CGRect? = nil) -> Bool {
        settings.workspaces[workspace]?.layoutStacked ?? (bounds.map { LayoutSpec.isPortrait($0) } ?? isPortrait(workspace))
    }

    /// The shape of the workspace's display: the live one when known, else that of its last arrangement.
    func isPortrait(_ workspace: String) -> Bool {
        displayPortrait(workspace) ?? LayoutSpec.isPortrait(knownBounds[workspace])
    }

    /// True when the workspace uses Grid or Centered main without a stored direction, so the direction
    /// changes with the shape of its display.
    func directionFollowsScreen(_ workspace: String) -> Bool {
        settings.workspaces[workspace]?.layoutStacked == nil
            && LayoutSpec.mirroredKinds.contains(preferredLayout(workspace).kind)
    }

    /// The default layout on a display with these bounds
    func defaultLayout(bounds: CGRect?) -> LayoutSpec {
        let id = settings.defaultLayout == LayoutSpec.followScreen
            ? LayoutSpec.followScreenLayout(bounds: bounds) : settings.defaultLayout
        return layout(id) ?? layout(LayoutSpec.followScreenLayout(bounds: bounds)) ?? LayoutSpec.builtIn[0]
    }

    /// The short title of the default layout setting, such as "Main and stack" or "Follow screen".
    var defaultLayoutTitle: String {
        settings.defaultLayout == LayoutSpec.followScreen ? LayoutSpec.followScreenShortTitle
            : layout(settings.defaultLayout)?.title ?? settings.defaultLayout
    }

    /// True when the workspace has no layout of its own and the default follows the screen, so its layout
    /// changes with the shape of its display.
    func followsScreen(_ workspace: String) -> Bool {
        settings.defaultLayout == LayoutSpec.followScreen
            && settings.workspaces[workspace]?.layout.flatMap { layout($0) } == nil
    }

    /// The engine moved the workspace to a display of the other shape (landscape ⇄ portrait). A workspace that
    /// follows the screen gets the layout for the new shape; one with its own layout keeps it and stays put.
    func displayShapeChanged(_ workspace: String) {
        knownBounds[workspace] = nil
        let follows = unifiedActive ? shownChoice(for: workspace).followsDisplay == true
            : followsScreen(workspace) || directionFollowsScreen(workspace)
        guard follows else { return }
        scheduleAutoSnap(workspace: workspace)
    }

    /// Reads the workspace from the engine and remembers its display for `preferredLayout` callers without bounds.
    func readWorkspace(_ workspace: String) async -> EngineWorkspace? {
        let state = await engine?.workspace(workspace)
        if let state { knownBounds[workspace] = state.bounds }
        return state
    }

    /// Adds or replaces a column layout in layouts.json, keeping other entries.
    func saveColumnLayout(name: String, ratios: [Double]) throws -> String {
        var file = try readLayoutsForEditing()
        let id = Self.newLayoutId(name: name, taken: Set(file.layouts.map(\.id)))
        file.layouts.append(.init(id: id, name: name, columns: ratios, slots: nil))
        try writeLayouts(file)
        return id
    }

    /// An ASCII id derived from the name that avoids reserved words and ids already in the file.
    static func newLayoutId(name: String, taken: Set<String>) -> String {
        let base = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        var stem = String(base).split(separator: "-").joined(separator: "-")
        if stem.isEmpty || LayoutSpec.reserved.contains(stem) { stem = "custom-" + (stem.isEmpty ? "layout" : stem) }
        var id = stem
        var suffix = 2
        while taken.contains(id) {
            id = "\(stem)-\(suffix)"
            suffix += 1
        }
        return id
    }

    /// Saves the current window arrangement of a workspace as a slot layout. WorkspaceMenu's own windows
    /// never reach this list, because the engine does not manage them.
    func captureLayout(name: String, workspace: String) async throws -> String {
        guard let engine else { throw CaptureError(message: Self.needsBuiltIn) }
        guard let state = await engine.workspace(workspace) else {
            throw CaptureError(message: tr("Workspace \(workspace) is not available", "工作区 \(workspace) 不可用"))
        }
        let slots = LayoutMath.unitSlots(state.windows, bounds: state.bounds)
        guard !slots.isEmpty else {
            throw CaptureError(message: tr("Workspace \(workspace) has no windows to save.", "工作区 \(workspace) 中没有可保存的窗口。"))
        }
        var file = try readLayoutsForEditing()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? tr("Arrangement", "排列") : trimmed
        let id = Self.newLayoutId(name: title, taken: Set(file.layouts.map(\.id)))
        file.layouts.append(.init(id: id, name: title, columns: nil, slots: slots))
        try writeLayouts(file)
        return id
    }

    struct CaptureError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Renames a custom layout. The id, and so every workspace that uses it, stays the same.
    func renameCustomLayout(_ id: String, to name: String) throws {
        var file = try readLayoutsForEditing()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = file.layouts.firstIndex(where: { $0.id == id }) else { return }
        file.layouts[index].name = trimmed
        try writeLayouts(file)
    }

    /// The custom layout's entry as written in layouts.json, for example to undo a removal.
    func customEntry(_ id: String) -> CustomLayoutFile.CustomLayout? {
        (try? readLayoutsForEditing())?.layouts.first { $0.id == id }
    }

    /// Adds an entry, replacing one with the same id. Used to undo a removal.
    func addCustomLayout(_ entry: CustomLayoutFile.CustomLayout) throws {
        var file = try readLayoutsForEditing()
        if let index = file.layouts.firstIndex(where: { $0.id == entry.id }) {
            file.layouts[index] = entry
        } else {
            file.layouts.append(entry)
        }
        try writeLayouts(file)
    }

    /// Workspaces that store this layout as their own choice, in workspace order.
    func usage(of id: String) -> [String] {
        settings.workspaces.filter { $0.value.layout == id }.map(\.key).sorted(by: WorkspaceConfig.workspaceOrder)
    }

    func removeCustomLayout(_ id: String) throws {
        var file = try readLayoutsForEditing()
        file.layouts.removeAll { $0.id == id }
        try writeLayouts(file)
    }

    struct LayoutsFileError: LocalizedError {
        var errorDescription: String? {
            tr("Your layouts file has an error. Fix it to change layouts here.", "布局文件有错误，修复后才能在此修改。")
        }
    }

    /// A missing file starts empty. A file that does not decode is never overwritten.
    private func readLayoutsForEditing() throws -> CustomLayoutFile {
        guard FileManager.default.fileExists(atPath: layoutsFile.path) else { return CustomLayoutFile(layouts: []) }
        guard let file = try? JSONDecoder().decode(CustomLayoutFile.self, from: Data(contentsOf: layoutsFile)) else {
            throw LayoutsFileError()
        }
        return file
    }

    /// Creates layouts.json with examples if it does not exist yet.
    func ensureLayoutsFile() throws {
        if !FileManager.default.fileExists(atPath: layoutsFile.path) { try writeLayouts(.example) }
    }

    private func writeLayouts(_ file: CustomLayoutFile) throws {
        try FileManager.default.createDirectory(at: layoutsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(file).write(to: layoutsFile, options: .atomic)
        reloadLayouts()
        changed()
    }

    /// Clears references to layouts that no longer exist.
    func pruneLayouts() {
        let known = Set(layouts.map(\.id))
        var pruned = settings
        if pruned.defaultLayout != LayoutSpec.followScreen, !known.contains(pruned.defaultLayout) {
            pruned.defaultLayout = LayoutSpec.followScreen
        }
        // With one state per workspace there is no default to return to: a workspace whose layout is gone uses
        // Follow screen, and so do new workspaces and the states "Restore previous" puts back.
        // With the three behaviours back (flag off), a workspace returns to the version 2 default as before.
        let unified = unifiedActive
        let replacement: String? = unified ? LayoutSpec.followScreen : nil
        func isDead(_ id: String?) -> Bool {
            guard let id else { return false }
            return !LayoutFamily.virtualIds.contains(id) && !known.contains(id)
        }
        for name in pruned.workspaces.keys where isDead(pruned.workspaces[name]?.layout) {
            pruned.update(name) { $0.layout = replacement; $0.followsDisplay = nil }
        }
        if pruned.isUnified {
            let newWorkspaceLayoutGone = isDead(pruned.newWorkspaceLayout)
            if newWorkspaceLayoutGone { pruned.newWorkspaceLayout = LayoutSpec.followScreen }
            func prune(_ states: inout WorkspaceStates) {
                for name in states.workspaces.keys where isDead(states.workspaces[name]?.layout) {
                    states.workspaces[name]?.layout = LayoutSpec.followScreen
                }
                if isDead(states.newWorkspaceLayout) { states.newWorkspaceLayout = LayoutSpec.followScreen }
            }
            if var point = pruned.restorePoint {
                prune(&point.before)
                prune(&point.after)
                pruned.restorePoint = point
            }
            if unified, newWorkspaceLayoutGone { pruned.writeOlderVersionDefaults() }
        }
        if pruned != settings {
            settings = pruned
            settings.save(defaults)
        }
    }

    // MARK: Actions

    /// Runs an action from a shortcut or menu in its own engine session, on the focused workspace
    /// unless a workspace is given.
    func trigger(_ action: ModeAction, workspace: String? = nil, hotkey: Bool = false) async -> Outcome {
        guard let engine else {
            return Outcome(ok: false, message: Self.needsBuiltIn, symbol: "exclamationmark.triangle")
        }
        var symbol = action.symbol
        var toggled: FloatingToggle?
        let steps = undoSteps
        let result = await engine.session(hotkey: hotkey) {
            let outcome = await self.execute(action, workspace: workspace ?? engine.focusedWorkspace())
            symbol = outcome.symbol
            toggled = outcome.toggled
            return (outcome.ok, outcome.message)
        }
        guard let result else {
            return Outcome(ok: false, message: engine.notRunning, symbol: "pause.circle")
        }
        return Outcome(ok: result.ok, message: result.message, symbol: symbol, toggled: toggled,
                       recordedUndo: undoSteps != steps)
    }

    /// Entry point for the `window-mode` and `arrange` CLI commands, which already run in a session.
    func handle(command: String, action raw: String, workspace: String) async -> (ok: Bool, message: String) {
        guard let action = ModeAction.parse(command: command, action: raw) else {
            return (false, "Unknown action '\(raw)'")
        }
        let outcome = await execute(action, workspace: workspace)
        if !outcome.message.isEmpty { announce(outcome) }
        return (outcome.ok, outcome.message)
    }

    /// Performs an action. Must run inside an engine session. Actions from WorkspaceMenu shortcuts, the
    /// menu, configuration bindings and the CLI run one at a time, so fast repeats never read the same
    /// state across an await and never interleave undo steps.
    func execute(_ action: ModeAction, workspace: String) async -> Outcome {
        await exclusively { await self.perform(action, workspace: workspace) }
    }

    /// The `move` command that may go over the edge, for a window that isn't tiled: the same move between slots as `arrange
    /// move-<direction>`. False when there is no slot further that way, and then the engine takes the window to the next display. That
    /// is no problem to report, so only a move is announced.
    func moveBetweenSlots(_ direction: String, workspace: String) async -> Bool {
        guard let direction = SnapMath.Direction(rawValue: direction) else { return false }
        return await exclusively {
            guard case .moved(let outcome) = await self.moveSlot(direction, workspace: workspace) else { return false }
            self.announce(outcome)
            return true
        }
    }

    private func exclusively<Result>(_ body: @MainActor () async -> Result) async -> Result {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        }
        busy = true
        defer {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() } // Hand over, still busy
        }
        return await body()
    }

    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func perform(_ action: ModeAction, workspace: String) async -> Outcome {
        if unifiedActive, let outcome = await performUnified(action, workspace: workspace) { return outcome }
        // Unified window mode: a workspace that doesn't keep its layout is arranged once, like Arrange by layout.
        let mode = effectiveMode(for: workspace)
        switch action {
        case .keepLayout, .promote, .strip, .allKeepLayout, .allLayout, .restorePrevious:
            // Only with the unified window mode, which handled them above.
            return Outcome(ok: false, message: tr("Not available", "不可用"), symbol: "lock")
        case .setMode(let target):
            return switchMode(to: target, workspace: workspace)
        case .cycleMode:
            return switchMode(to: mode.next, workspace: workspace)
        case .toggleAutomaticOnDemand:
            return switchMode(to: mode == .automatic ? .onDemand : .automatic, workspace: workspace)
        case .toggleFloating:
            return await toggleFloating(mode)
        case .undoLayout:
            return await undoLast(workspace)
        case .nextLayout, .previousLayout:
            let step = action == .nextLayout ? 1 : -1
            switch mode {
            case .native: return nativeHasNoLayouts()
            case .automatic: return await cycleTiling(workspace, step: step)
            case .onDemand:
                let ids = layouts.map(\.id)
                let bounds = await readWorkspace(workspace)?.bounds
                let current = ids.firstIndex(of: preferredLayout(workspace, bounds: bounds).id) ?? (step > 0 ? -1 : 0)
                let id = ids[((current + step) % ids.count + ids.count) % ids.count]
                return await arrange(workspace, layoutId: id)
            }
        case .applyLayout(let id):
            switch mode {
            case .native: return nativeHasNoLayouts()
            case .automatic:
                if let id, LayoutSpec.tiling.contains(id) { return await setTiling(workspace, id) }
                if id == nil, let preferred = settings.tiling(for: workspace) { return await setTiling(workspace, preferred) }
                return Outcome(ok: false, message: tr("Auto-tile arranges windows already. Switch to Arrange by layout to use these layouts.",
                                                      "自动平铺已在排列窗口。切到按布局排列后才能使用这些布局。"),
                               symbol: WindowMode.automatic.symbol)
            case .onDemand:
                // A named layout is an explicit pick and is stored; "Arrange now" keeps the stored choice.
                return await arrange(workspace, layoutId: id, store: id != nil)
            }
        case .moveSlot(let direction):
            return await moveFocusedSlot(direction, workspace: workspace)
        case .flipOrientation:
            switch mode {
            case .native: return nativeHasNoLayouts()
            case .onDemand:
                // Stored as the workspace's layout, the same place Next and Previous layout store it. A
                // workspace that follows the screen flips from what it shows on this display.
                let bounds = await readWorkspace(workspace)?.bounds
                let current = preferredLayout(workspace, bounds: bounds)
                if let other = LayoutSpec.counterpart(current.id) { return await arrange(workspace, layoutId: other) }
                guard LayoutSpec.mirroredKinds.contains(current.kind) else {
                    // Maximize all, Cascade and custom layouts have no direction. Like the dimmed ⇆, ⌥\ does
                    // nothing there: no arrangement, no stored value, no undo step and no message (an empty
                    // message is never announced or posted).
                    return Outcome(ok: false, message: "", symbol: current.symbol)
                }
                // Grid and Centered main keep their id; the direction is stored next to it.
                return await arrange(workspace, layoutId: current.id, stacked: !current.stacked)
            case .automatic:
                guard let state = await engine?.workspace(workspace) else { return missing(workspace) }
                return await setTiling(workspace, LayoutSpec.flipped(state.rootLayout), from: state.rootLayout)
            }
        }
    }

    private func nativeHasNoLayouts() -> Outcome {
        Outcome(ok: false, message: tr("Manual workspaces are never arranged.", "手动摆放的工作区不会被排列。"),
                symbol: WindowMode.native.symbol)
    }

    /// Every explicit pick is stored as given, even when it equals the default, so a later default change
    /// leaves this workspace alone.
    private func switchMode(to target: WindowMode, workspace: String) -> Outcome {
        let previous = settings.mode(for: workspace)
        settings.update(workspace) { $0.mode = target }
        settings.followVersion2Mode(of: workspace)
        undo[workspace] = nil // Frames and tree snapshots from another mode cannot be restored meaningfully
        settings.save(defaults)
        installModes()
        if target == .automatic, previous != .automatic, let tiling = settings.tiling(for: workspace) {
            engine?.setTiling(tiling, workspace: workspace)
        }
        changed()
        return Outcome(ok: true, message: tr("Workspace \(workspace) now uses \(target.title)", "工作区 \(workspace) 已改为\(target.title)"),
                       symbol: target.symbol)
    }

    private func toggleFloating(_ mode: WindowMode) async -> Outcome {
        guard let engine else { return Outcome(ok: false, message: Self.needsBuiltIn, symbol: "pin") }
        let result = await engine.toggleFloating()
        var outcome: Outcome
        switch result {
        case .floated, .excluded:
            outcome = Outcome(ok: true, message: tr("Window is floating and stays out of the layout", "窗口已浮动，不参与布局"), symbol: "pin")
        case .tiled, .included:
            outcome = Outcome(ok: true, message: tr("Window is back in the layout", "窗口已放回布局"), symbol: "pin.slash")
        case .noWindow:
            outcome = Outcome(ok: false, message: tr("No window is focused", "没有聚焦的窗口"), symbol: "pin")
        case .unsupported:
            outcome = Outcome(ok: false, message: mode == .native
                              ? tr("Manual workspaces don't arrange any window.", "手动摆放的工作区不会排列任何窗口。")
                              : tr("This window can't be arranged", "无法排列此窗口"), symbol: "pin")
        }
        outcome.toggled = result
        return outcome
    }

    static var needsBuiltIn: String { tr("Window behaviour needs built-in tiling.", "窗口行为需要内置平铺。") }

    /// A workspace's root layout as the engine has it now.
    func rootLayout(_ workspace: String) async -> String? { await engine?.workspace(workspace)?.rootLayout }

    /// The focused window's state for the per-window action. No engine means no window to describe.
    func focusedWindowState() async -> FocusedWindowInfo {
        guard let engine else { return .none }
        return await engine.focusedWindowState()
    }

    private func cycleTiling(_ workspace: String, step: Int) async -> Outcome {
        guard let state = await engine?.workspace(workspace) else { return missing(workspace) }
        let all = LayoutSpec.tiling
        let index = all.firstIndex(of: state.rootLayout) ?? 0
        return await setTiling(workspace, all[((index + step) % all.count + all.count) % all.count], from: state.rootLayout)
    }

    private func setTiling(_ workspace: String, _ layout: String, from current: String? = nil) async -> Outcome {
        guard let engine else { return missing(workspace) }
        var old = current
        if old == nil { old = await engine.workspace(workspace)?.rootLayout }
        guard engine.setTiling(layout, workspace: workspace) else { return missing(workspace) }
        if let old, old != layout { push(.tiling(old, preference: settings.tiling(for: workspace)), workspace) }
        settings.update(workspace) { $0.tiling = layout }
        settings.save(defaults)
        installModes() // A recreated workspace gets this layout again
        changed()
        return Outcome(ok: true, message: LayoutSpec.tilingTitle(layout), symbol: WindowMode.automatic.symbol)
    }

    /// A nil layoutId arranges with the workspace's preferred layout for the display it is on now. `stacked`
    /// picks the direction of Grid or Centered main and stores it; nil keeps the workspace's stored direction
    /// (or, without one, follows the display).
    /// `storing` replaces what `store` writes, for a choice that isn't the arranged spec's id (Even split, Main
    /// window following the display); it is recorded for Undo the same way.
    func arrange(_ workspace: String, layoutId: String?, stacked: Bool? = nil, store: Bool = true,
                 storing: ((inout WorkspacePreference) -> Void)? = nil,
                 valid: () -> Bool = { true }) async -> Outcome {
        if let layoutId, layout(layoutId) == nil {
            return Outcome(ok: false, message: tr("Unknown layout \(layoutId)", "未知布局 \(layoutId)"), symbol: "questionmark")
        }
        guard let state = await readWorkspace(workspace) else { return missing(workspace) }
        let spec = layoutId.flatMap { layout($0) }.map { $0.with(stacked: stacked ?? layoutStacked(workspace, bounds: state.bounds)) }
            ?? preferredLayout(workspace, bounds: state.bounds)
        guard !state.windows.isEmpty else {
            return Outcome(ok: false, message: tr("No windows to arrange", "没有可排列的窗口"), symbol: spec.symbol)
        }
        guard valid() else { return missing(workspace) }
        let previous = settings.workspaces[workspace]?.layout
        let previousStacked = settings.workspaces[workspace]?.layoutStacked
        let previousFollows = settings.workspaces[workspace]?.followsDisplay
        if let storing {
            settings.update(workspace, storing)
            settings.save(defaults)
            changed()
        } else if store {
            settings.update(workspace) {
                $0.layout = spec.id // An explicit pick, even when it is the default
                $0.followsDisplay = nil
                if let stacked { $0.layoutStacked = stacked } // Explicit, so it no longer follows the display
            }
            settings.followVersion2Layout(of: workspace)
            settings.save(defaults)
            changed()
        }
        let before = Dictionary(uniqueKeysWithValues: state.windows.map { ($0.id, $0.frame) })
        let key = ArrangementKey(layout: spec.arrangementId, windows: Set(before.keys), bounds: state.bounds,
                                 gapX: state.gapX, gapY: state.gapY)
        // Applying the same layout to the same windows again keeps every window in its slot. Apps may refuse
        // a size or macOS may push a window back on screen, so the frames that actually resulted can differ
        // from the slots, and fresh matching would shuffle windows.
        let last = arranged[workspace].flatMap { $0.key == key ? $0 : nil }
        let now = settings.workspaces[workspace]
        let choiceChanged = previous != now?.layout || previousStacked != now?.layoutStacked
            || previousFollows != now?.followsDisplay
        if let last, Self.same(before, last.result), !choiceChanged {
            return Outcome(ok: true, message: spec.title, symbol: spec.symbol) // Already arranged; nothing moves
        }
        let frames = last?.targets
            ?? LayoutMath.frames(spec, windows: state.windows, bounds: state.bounds, gapX: state.gapX, gapY: state.gapY)
        // Undo restores the frames and the layout name; an arrangement that moves nothing adds no step.
        if !Self.same(before, frames) || choiceChanged {
            push(.frames(before, layout: previous, stacked: previousStacked, follows: previousFollows), workspace)
        }
        engine?.setFrames(frames, workspace: workspace)
        arranged[workspace] = Arrangement(key: key, targets: frames, result: frames)
        // What the apps made of it is known only when the windows are at rest
        Task { [weak self] in
            await self?.engine?.atRest()
            guard let self, let now = await self.engine?.workspace(workspace), let last = self.arranged[workspace], last.key == key else { return }
            let result = Dictionary(uniqueKeysWithValues: now.windows.map { ($0.id, $0.frame) })
            if Set(result.keys) == key.windows { self.arranged[workspace]?.result = result }
        }
        return Outcome(ok: true, message: spec.title, symbol: spec.symbol)
    }

    private enum SlotMove {
        case moved(Outcome)
        /// At the edge, or there are no slots to move between
        case stayed(Outcome)
    }

    private func moveFocusedSlot(_ direction: SnapMath.Direction, workspace: String) async -> Outcome {
        switch await moveSlot(direction, workspace: workspace) {
        case .moved(let outcome), .stayed(let outcome): return outcome
        }
    }

    /// A slot that a window didn't take, because its app has a smallest size for example, and where it lies instead. Such a window
    /// never looks as if it were in the slot, so the same key would send it there again and again.
    private var untaken: (window: UInt64, slot: CGRect, frame: CGRect)?

    private func moveSlot(_ direction: SnapMath.Direction, workspace: String) async -> SlotMove {
        let mode = effectiveMode(for: workspace)
        guard mode == .onDemand else {
            return .stayed(mode == .native
                ? nativeHasNoLayouts()
                : Outcome(ok: false, message: unifiedActive
                          ? tr("With Keep layout on, move windows with the move keys.", "保持布局开着时，用移动键移动窗口。")
                          : tr("Auto-tile already moves windows directly.", "自动平铺下已可直接移动窗口。"),
                          symbol: WindowMode.automatic.symbol))
        }
        guard let state = await readWorkspace(workspace) else { return .stayed(missing(workspace)) }
        guard !state.windows.isEmpty else {
            return .stayed(Outcome(ok: false, message: tr("No windows to arrange", "没有可排列的窗口"), symbol: "rectangle.3.group"))
        }
        // Already at the edge in this direction: succeed quietly without polluting Undo or spamming toasts.
        let atEdge = SlotMove.stayed(Outcome(ok: true, message: "", symbol: ModeAction.moveSlot(direction).symbol))
        let spec = preferredLayout(workspace, bounds: state.bounds)
        guard let focused = state.windows.first(where: \.focused), let result = SnapMath.moveSlot(
            direction: direction,
            windows: state.windows,
            bounds: state.bounds,
            spec: spec,
            gapX: state.gapX,
            gapY: state.gapY
        ), let slot = result.frames[focused.id] else { return atEdge }
        if let untaken, untaken.window == focused.id, SnapMath.approximatelySame(untaken.slot, slot),
           SnapMath.approximatelySame(untaken.frame, focused.frame) { return atEdge }
        var before: [UInt64: CGRect] = [:]
        for window in state.windows where result.frames[window.id] != nil {
            before[window.id] = window.frame
        }
        let moved = engine?.setFrames(result.frames, workspace: workspace) ?? 0
        guard moved > 0 else { return .stayed(Outcome(ok: false, message: "", symbol: ModeAction.moveSlot(direction).symbol)) }
        push(.frames(before, layout: settings.workspaces[workspace]?.layout,
                     stacked: settings.workspaces[workspace]?.layoutStacked,
                     follows: settings.workspaces[workspace]?.followsDisplay), workspace)
        arranged.removeValue(forKey: workspace)
        // What the app made of it is known only when the window is at rest
        Task { [weak self] in
            await self?.engine?.atRest()
            guard let now = await self?.engine?.workspace(workspace)?.windows.first(where: { $0.id == focused.id }) else { return }
            self?.untaken = SnapMath.approximatelySame(now.frame, slot) ? nil : (focused.id, slot, now.frame)
        }
        let message = result.swapped
            ? tr("Swapped · \(result.label)", "已交换 · \(result.label)")
            : tr("Moved · \(result.label)", "已移至 · \(result.label)")
        return .moved(Outcome(ok: true, message: message, symbol: ModeAction.moveSlot(direction).symbol))
    }

    private struct ArrangementKey: Equatable {
        var layout: String
        var windows: Set<UInt64>
        var bounds: CGRect
        var gapX: CGFloat
        var gapY: CGFloat
    }

    private struct Arrangement {
        var key: ArrangementKey
        var targets: [UInt64: CGRect]
        var result: [UInt64: CGRect]
    }

    /// The last arrangement per workspace, so the same layout reapplied keeps windows in their slots.
    private var arranged: [String: Arrangement] = [:]

    /// Same windows within a point of the same frames.
    private static func same(_ a: [UInt64: CGRect], _ b: [UInt64: CGRect]) -> Bool {
        a.count == b.count && a.allSatisfy { id, frame in
            guard let other = b[id] else { return false }
            return abs(frame.minX - other.minX) <= 1 && abs(frame.minY - other.minY) <= 1 &&
                abs(frame.width - other.width) <= 1 && abs(frame.height - other.height) <= 1
        }
    }

    private func undoLast(_ workspace: String) async -> Outcome {
        let mode = effectiveMode(for: workspace)
        var stack = undo[workspace] ?? []
        // Steps recorded in another mode cannot be replayed here; drop them.
        while let last = stack.last, !last.applies(to: mode) { stack.removeLast() }
        // Visibility and the frame write must be checked in the same synchronous engine turn.
        if case .frames(let frames, _, _, _) = stack.last,
           engine?.framesHidden(Set(frames.keys), workspace: workspace) == true {
            return Outcome(ok: false, message: tr("Switch to workspace \(workspace) to undo its layout",
                                                   "请先切回工作区 \(workspace) 再撤销布局"),
                           symbol: "arrow.uturn.backward")
        }
        guard let entry = stack.popLast() else {
            undo[workspace] = stack
            return nothingToUndo()
        }
        undo[workspace] = stack
        switch entry {
        case .frames(let frames, let layout, let stacked, let follows):
            let moved = engine?.setFrames(frames, workspace: workspace) ?? 0
            guard moved > 0 else {
                return Outcome(ok: false, message: tr("Those windows are gone", "相关窗口已关闭"),
                               symbol: "arrow.uturn.backward")
            }
            settings.update(workspace) {
                $0.layout = layout
                $0.layoutStacked = stacked
                $0.followsDisplay = follows
            }
            settings.save(defaults)
            changed()
            return Outcome(ok: true, message: tr("Layout undone", "已撤销布局"), symbol: "arrow.uturn.backward")
        case .tiling(let layout, let preference):
            guard engine?.setTiling(layout, workspace: workspace) == true else { return nothingToUndo() }
            settings.update(workspace) { $0.tiling = preference }
            settings.save(defaults)
            installModes()
            changed()
            return Outcome(ok: true, message: LayoutSpec.tilingTitle(layout), symbol: "arrow.uturn.backward")
        }
    }

    private func nothingToUndo() -> Outcome {
        Outcome(ok: false, message: tr("Nothing to undo", "没有可撤销的布局"), symbol: "arrow.uturn.backward")
    }

    private func missing(_ workspace: String) -> Outcome {
        Outcome(ok: false, message: tr("Workspace \(workspace) is not available", "工作区 \(workspace) 不可用"),
                symbol: "questionmark")
    }

    private func push(_ entry: UndoEntry, _ workspace: String) {
        var stack = undo[workspace] ?? []
        stack.append(entry)
        undoSteps += 1
        if stack.count > Self.undoDepth { stack.removeFirst(stack.count - Self.undoDepth) }
        undo[workspace] = stack
    }
}
