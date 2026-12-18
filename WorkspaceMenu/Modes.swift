import AppKit

// MARK: - Modes and settings

/// How the embedded engine treats a workspace's windows. Raw values match the engine and the CLI.
enum WindowMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case onDemand = "on-demand"
    case native

    var title: String {
        switch self {
        case .automatic: return tr("Automatic Tiling", "自动平铺")
        case .onDemand: return tr("On-Demand Tiling", "按需平铺")
        case .native: return tr("Native Floating", "原生浮动")
        }
    }

    var summary: String {
        switch self {
        case .automatic:
            return tr("AeroSpace tiles every window and reflows when windows open, close or move.",
                      "AeroSpace 自动平铺所有窗口，新建、关闭或移动窗口时重新排列。")
        case .onDemand:
            return tr("Windows float freely. They are arranged only when you choose a layout.",
                      "窗口自由浮动，仅在选择布局时排列一次。")
        case .native:
            return tr("Windows behave as in macOS. Workspaces and navigation still work.",
                      "保留 macOS 原生窗口行为，工作区切换与导航照常可用。")
        }
    }

    /// One icon family: a filled grid tiles all the time, an outlined grid tiles on request,
    /// and overlapping windows are left alone.
    var symbol: String {
        switch self {
        case .automatic: return "rectangle.split.2x2.fill"
        case .onDemand: return "rectangle.split.2x2"
        case .native: return "macwindow.on.rectangle"
        }
    }

    var next: WindowMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

struct WorkspacePreference: Codable, Equatable, Sendable {
    /// nil follows the global default.
    var mode: WindowMode?
    /// Preferred on-demand layout id.
    var layout: String?
    /// Preferred automatic root layout, such as h_tiles.
    var tiling: String?

    var isEmpty: Bool { mode == nil && layout == nil && tiling == nil }

    enum CodingKeys: String, CodingKey { case mode, layout, tiling }
}

struct WindowModeSettings: Codable, Equatable, Sendable {
    var defaultMode: WindowMode = .automatic
    var defaultLayout: String = LayoutSpec.builtIn[0].id
    var workspaces: [String: WorkspacePreference] = [:]

    static let key = "workspaceMenu.windowModes"

    init() {}

    // Tolerate missing or unknown values so settings written by other versions are kept where possible.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        defaultMode = (try? values.decodeIfPresent(WindowMode.self, forKey: .defaultMode)) ?? .automatic
        defaultLayout = (try? values.decodeIfPresent(String.self, forKey: .defaultLayout)) ?? LayoutSpec.builtIn[0].id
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
                tiling: try? values.decodeIfPresent(String.self, forKey: .tiling))
        }
    }

    func mode(for workspace: String) -> WindowMode { workspaces[workspace]?.mode ?? defaultMode }
    func layout(for workspace: String) -> String { workspaces[workspace]?.layout ?? defaultLayout }
    func tiling(for workspace: String) -> String? { workspaces[workspace]?.tiling }
    var overrides: [String: WindowMode] { workspaces.compactMapValues(\.mode) }

    mutating func update(_ workspace: String, _ change: (inout WorkspacePreference) -> Void) {
        var preference = workspaces[workspace] ?? WorkspacePreference()
        change(&preference)
        workspaces[workspace] = preference.isEmpty ? nil : preference
    }

    static func load(_ defaults: UserDefaults) -> WindowModeSettings {
        guard let data = defaults.data(forKey: key),
            let settings = try? JSONDecoder().decode(WindowModeSettings.self, from: data)
        else { return WindowModeSettings() }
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
    enum Kind: String, Codable, Sendable { case columns, rows, grid, main, centered, maximize, cascade, custom }

    var id: String
    var name: String
    var kind: Kind
    /// Column weights for custom column layouts, such as [1, 2, 1].
    var columns: [Double]?
    /// Explicit slots [x, y, width, height] in 0...1 for custom layouts.
    var slots: [[Double]]?

    var title: String {
        switch id {
        case "columns": return tr("Columns", "等宽分列")
        case "rows": return tr("Rows", "等高分行")
        case "grid": return tr("Grid", "网格")
        case "main-left": return tr("Main and stack", "主窗口与堆叠")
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
        LayoutSpec(id: "centered", name: "Centered main", kind: .centered),
        LayoutSpec(id: "maximize", name: "Maximize all", kind: .maximize),
        LayoutSpec(id: "cascade", name: "Cascade", kind: .cascade),
    ]

    /// Ids that a custom layout cannot use: built-in layouts, tiling layouts and `arrange` keywords.
    static let reserved: Set<String> = Set(builtIn.map(\.id) + tiling + ["next", "prev", "previous", "undo", "apply"])

    /// Root container layouts that automatic tiling cycles through.
    static let tiling = ["h_tiles", "v_tiles", "h_accordion", "v_accordion"]

    static func tilingTitle(_ layout: String) -> String {
        switch layout {
        case "h_tiles": return tr("Tiles side by side", "左右平铺")
        case "v_tiles": return tr("Tiles stacked", "上下平铺")
        case "h_accordion": return tr("Accordion side by side", "左右手风琴")
        case "v_accordion": return tr("Accordion stacked", "上下手风琴")
        default: return layout
        }
    }

    /// Validates a custom layout. Returns a message for the first problem.
    func problem() -> String? {
        if id.isEmpty || id.contains(where: { $0.isWhitespace }) { return "id must be non-empty without spaces" }
        if LayoutSpec.reserved.contains(id) || id.hasPrefix("-") { return "id '\(id)' is reserved" }
        switch (columns, slots) {
        case (let weights?, nil):
            if weights.isEmpty || weights.count > 12 || weights.contains(where: { !($0 > 0) || !$0.isFinite }) {
                return "columns needs 1 to 12 positive weights"
            }
        case (nil, let slots?):
            if slots.isEmpty || slots.count > 24 { return "slots needs 1 to 24 entries" }
            for slot in slots {
                guard slot.count == 4, slot.allSatisfy({ $0.isFinite }), slot[0] >= 0, slot[1] >= 0,
                    slot[2] > 0, slot[3] > 0, slot[0] + slot[2] <= 1.0001, slot[1] + slot[3] <= 1.0001
                else { return "each slot is [x, y, width, height] inside 0...1" }
            }
        default:
            return "give either columns or slots"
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
            return ([], ["layouts.json is not valid JSON in the form {\"layouts\": [...]}"])
        }
        var result: [LayoutSpec] = []
        var errors: [String] = []
        for entry in file.layouts {
            let spec = LayoutSpec(id: entry.id, name: entry.name ?? entry.id, kind: .custom,
                                  columns: entry.columns, slots: entry.slots)
            if let problem = spec.problem() {
                errors.append("\(entry.id): \(problem)")
            } else if result.contains(where: { $0.id == spec.id }) {
                errors.append("\(entry.id): duplicate id")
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
        if spec.kind == .main || spec.kind == .centered, let index = ordered.firstIndex(where: \.focused) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        let targets = spec.kind == .cascade ? cascade(count: ordered.count, bounds)
            : slots(spec, count: ordered.count).map { place($0, in: bounds, gapX: gapX, gapY: gapY) }
        var result: [UInt64: CGRect] = [:]
        var windows = ordered
        var free = Array(targets.indices)
        if spec.kind == .main || spec.kind == .centered, let first = windows.first, first.focused {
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
    static func assignment(_ cost: [[Double]]) -> [Int] {
        let n = cost.count
        guard n > 0 else { return [] }
        var u = [Double](repeating: 0, count: n + 1), v = u
        var match = [Int](repeating: 0, count: n + 1) // match[column] = row, 1-based; 0 is free
        var way = [Int](repeating: 0, count: n + 1)
        for row in 1...n {
            match[0] = row
            var column = 0
            var minimum = [Double](repeating: .infinity, count: n + 1)
            var used = [Bool](repeating: false, count: n + 1)
            repeat {
                used[column] = true
                let current = match[column]
                var delta = Double.infinity
                var next = 0
                for j in 1...n where !used[j] {
                    let reduced = cost[current - 1][j - 1] - u[current] - v[j]
                    if reduced < minimum[j] { minimum[j] = reduced; way[j] = column }
                    if minimum[j] < delta { delta = minimum[j]; next = j }
                }
                for j in 0...n {
                    if used[j] { u[match[j]] += delta; v[j] -= delta } else { minimum[j] -= delta }
                }
                column = next
            } while match[column] != 0
            repeat {
                let previous = way[column]
                match[column] = match[previous]
                column = previous
            } while column != 0
        }
        var result = [Int](repeating: 0, count: n)
        for j in 1...n where match[j] > 0 { result[match[j] - 1] = j - 1 }
        return result
    }

    /// Unit slots for `count` windows.
    static func slots(_ spec: LayoutSpec, count n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        switch spec.kind {
        case .columns: return split(full, weights: Array(repeating: 1, count: n), vertical: false)
        case .rows: return split(full, weights: Array(repeating: 1, count: n), vertical: true)
        case .maximize: return Array(repeating: full, count: n)
        case .cascade: return Array(repeating: full, count: n) // Placed by cascade()
        case .grid:
            let columns = Int(Double(n).squareRoot().rounded(.up))
            let rows = Int((Double(n) / Double(columns)).rounded(.up))
            var result: [CGRect] = []
            for row in 0..<rows {
                let inRow = min(columns, n - row * columns)
                let band = CGRect(x: 0, y: CGFloat(row) / CGFloat(rows), width: 1, height: 1 / CGFloat(rows))
                result += split(band, weights: Array(repeating: 1, count: inRow), vertical: false)
            }
            return result
        case .main:
            if n == 1 { return [full] }
            let stack = CGRect(x: 0.6, y: 0, width: 0.4, height: 1)
            return [CGRect(x: 0, y: 0, width: 0.6, height: 1)]
                + split(stack, weights: Array(repeating: 1, count: n - 1), vertical: true)
        case .centered:
            if n <= 2 { return slots(LayoutSpec(id: "", name: "", kind: .main), count: n) }
            let right = (n - 1 + 1) / 2
            let left = n - 1 - right
            return [CGRect(x: 0.25, y: 0, width: 0.5, height: 1)]
                + split(CGRect(x: 0.75, y: 0, width: 0.25, height: 1), weights: Array(repeating: 1, count: right), vertical: true)
                + split(CGRect(x: 0, y: 0, width: 0.25, height: 1), weights: Array(repeating: 1, count: left), vertical: true)
        case .custom:
            var base: [CGRect]
            if let weights = spec.columns {
                // Fewer windows than columns: keep the leading columns' proportions and fill the width.
                base = split(full, weights: Array(weights.prefix(n)).map { CGFloat($0) }, vertical: false)
            } else {
                base = (spec.slots ?? [[0, 0, 1, 1]]).map {
                    CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3])
                }
                base = Array(base.prefix(n))
            }
            if n > base.count, let last = base.popLast() {
                base += split(last, weights: Array(repeating: 1, count: n - base.count), vertical: true)
            }
            return base
        }
    }

    private static func split(_ rect: CGRect, weights: [CGFloat], vertical: Bool) -> [CGRect] {
        let total = weights.reduce(0, +)
        guard total > 0 else { return [] }
        var offset: CGFloat = 0
        return weights.map { weight in
            let share = weight / total
            defer { offset += share }
            return vertical
                ? CGRect(x: rect.minX, y: rect.minY + offset * rect.height, width: rect.width, height: share * rect.height)
                : CGRect(x: rect.minX + offset * rect.width, y: rect.minY, width: share * rect.width, height: rect.height)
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

enum ModeAction: Equatable, Sendable {
    case toggleAutomaticOnDemand, cycleMode, setMode(WindowMode)
    case nextLayout, previousLayout, toggleFloating, undoLayout
    case applyLayout(String?) // nil applies the workspace's preferred layout

    /// Actions offered for global shortcuts, in display order.
    static let bindable: [ModeAction] = [
        .toggleAutomaticOnDemand, .cycleMode, .setMode(.automatic), .setMode(.onDemand), .setMode(.native),
        .nextLayout, .previousLayout, .toggleFloating, .undoLayout, .applyLayout(nil),
    ]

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
        }
    }

    var title: String {
        switch self {
        case .toggleAutomaticOnDemand: return tr("Toggle Automatic / On-Demand Tiling", "切换自动 / 按需平铺")
        case .cycleMode: return tr("Cycle Window Management Mode", "循环切换窗口管理模式")
        case .setMode(.automatic): return tr("Switch to Automatic Tiling", "切换到自动平铺")
        case .setMode(.onDemand): return tr("Switch to On-Demand Tiling", "切换到按需平铺")
        case .setMode(.native): return tr("Switch to Native Floating", "切换到原生浮动")
        case .nextLayout: return tr("Cycle Next Layout", "下一个布局")
        case .previousLayout: return tr("Cycle Previous Layout", "上一个布局")
        case .toggleFloating: return tr("Toggle Focused Window Floating", "切换当前窗口浮动")
        case .undoLayout: return tr("Undo Last Layout", "撤销上次布局")
        case .applyLayout: return tr("Arrange Windows Now", "立即排列窗口")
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
        }
    }

    /// Parses `window-mode <action>` and `arrange <action>` from the CLI.
    static func parse(command: String, action: String) -> ModeAction? {
        switch (command, action) {
        case ("window-mode", "toggle"): return .toggleAutomaticOnDemand
        case ("window-mode", "cycle"): return .cycleMode
        case ("window-mode", "toggle-floating"): return .toggleFloating
        case ("window-mode", let raw): return WindowMode(rawValue: raw).map(ModeAction.setMode)
        case ("arrange", "next"): return .nextLayout
        case ("arrange", "prev"), ("arrange", "previous"): return .previousLayout
        case ("arrange", "undo"): return .undoLayout
        case ("arrange", "apply"): return .applyLayout(nil)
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

/// What the controller needs from the window manager. The embedded engine implements it. Tests use a fake.
@MainActor
protocol WindowEngine: AnyObject {
    /// tiling holds each workspace's preferred root layout for automatic tiling.
    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String])
    func focusedWorkspace() -> String
    func workspace(_ name: String) async -> EngineWorkspace?
    @discardableResult func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int
    @discardableResult func setTiling(_ layout: String, workspace: String) -> Bool
    func toggleFloating() async -> FloatingToggle
    /// Runs body in one engine session. Returns nil while the engine is paused.
    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)?
}

// MARK: - Controller

@MainActor
final class WindowModeController {
    struct Outcome: Equatable {
        var ok: Bool
        var message: String
        var symbol: String
    }

    enum UndoEntry: Equatable {
        case frames([UInt64: CGRect], layout: String?)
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
    private let defaults: UserDefaults
    let layoutsFile: URL
    var engine: WindowEngine?
    /// Called after settings or the focused workspace's mode may have changed.
    var changed: () -> Void = {}
    /// Shows the result of an action that did not come from WorkspaceMenu's own UI, such as a CLI binding.
    var announce: (Outcome) -> Void = { _ in }
    private var undo: [String: [UndoEntry]] = [:]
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
        let mode = settings.mode(for: workspace)
        return (undo[workspace] ?? []).contains { $0.applies(to: mode) }
    }

    // MARK: Settings

    func setDefault(_ mode: WindowMode) {
        settings.defaultMode = mode
        commit()
    }

    func setDefaultLayout(_ id: String) {
        guard layout(id) != nil else { return }
        settings.defaultLayout = id
        commit()
    }

    /// nil returns the workspace to the default mode.
    func setOverride(_ mode: WindowMode?, for workspace: String) {
        let stored = mode == settings.defaultMode ? nil : mode
        settings.update(workspace) { $0.mode = stored }
        undo[workspace] = nil
        commit()
    }

    func setPreferredLayout(_ id: String?, for workspace: String) {
        let stored = id == settings.defaultLayout ? nil : id
        settings.update(workspace) { $0.layout = stored }
        commit()
    }

    func setPreferredTiling(_ layout: String?, for workspace: String) {
        settings.update(workspace) { $0.tiling = layout }
        commit()
    }

    func forget(_ workspace: String) {
        settings.workspaces[workspace] = nil
        undo[workspace] = nil
        commit()
    }

    /// Installs the current table in the engine. Call before the engine starts.
    func installModes() {
        engine?.install(default: settings.defaultMode, workspaces: settings.overrides,
                        tiling: settings.workspaces.compactMapValues(\.tiling))
    }

    private func commit() {
        settings.save(defaults)
        installModes()
        changed()
        relayout()
    }

    /// Applies an installed table at once with one layout pass, instead of at the next window event.
    private func relayout() {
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

    /// The workspace's layout, falling back to the default and then the first built-in layout when a
    /// custom layout was removed.
    func preferredLayout(_ workspace: String) -> LayoutSpec {
        layout(settings.layout(for: workspace)) ?? layout(settings.defaultLayout) ?? LayoutSpec.builtIn[0]
    }

    /// Adds or replaces a column layout in layouts.json, keeping other entries.
    func saveColumnLayout(name: String, ratios: [Double]) throws -> String {
        var file = try readLayoutsForEditing()
        let base = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        var stem = String(base).split(separator: "-").joined(separator: "-")
        if stem.isEmpty || LayoutSpec.reserved.contains(stem) { stem = "custom-" + (stem.isEmpty ? "layout" : stem) }
        var id = stem
        var suffix = 2
        while file.layouts.contains(where: { $0.id == id }) {
            id = "\(stem)-\(suffix)"
            suffix += 1
        }
        file.layouts.append(.init(id: id, name: name, columns: ratios, slots: nil))
        try writeLayouts(file)
        return id
    }

    func removeCustomLayout(_ id: String) throws {
        var file = try readLayoutsForEditing()
        file.layouts.removeAll { $0.id == id }
        try writeLayouts(file)
    }

    struct LayoutsFileError: LocalizedError {
        var errorDescription: String? {
            tr("layouts.json has errors. Fix or remove it before changing layouts here.",
               "layouts.json 有错误，请先修正或删除该文件。")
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
        if !known.contains(pruned.defaultLayout) { pruned.defaultLayout = LayoutSpec.builtIn[0].id }
        for name in pruned.workspaces.keys {
            if let id = pruned.workspaces[name]?.layout, !known.contains(id) { pruned.update(name) { $0.layout = nil } }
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
            return Outcome(ok: false, message: tr("Window modes need built-in tiling.", "窗口管理模式需要内置平铺。"),
                           symbol: "exclamationmark.triangle")
        }
        var symbol = action.symbol
        let result = await engine.session(hotkey: hotkey) {
            let outcome = await self.execute(action, workspace: workspace ?? engine.focusedWorkspace())
            symbol = outcome.symbol
            return (outcome.ok, outcome.message)
        }
        guard let result else {
            return Outcome(ok: false, message: tr("The window manager is paused or still starting.", "窗口管理已暂停或仍在启动。"),
                           symbol: "pause.circle")
        }
        return Outcome(ok: result.ok, message: result.message, symbol: symbol)
    }

    /// Entry point for the `window-mode` and `arrange` CLI commands, which already run in a session.
    func handle(command: String, action raw: String, workspace: String) async -> (ok: Bool, message: String) {
        guard let action = ModeAction.parse(command: command, action: raw) else {
            return (false, "Unknown action '\(raw)'")
        }
        let outcome = await execute(action, workspace: workspace)
        announce(outcome)
        return (outcome.ok, outcome.message)
    }

    /// Performs an action. Must run inside an engine session. Actions from WorkspaceMenu shortcuts, the
    /// menu, configuration bindings and the CLI run one at a time, so fast repeats never read the same
    /// state across an await and never interleave undo steps.
    func execute(_ action: ModeAction, workspace: String) async -> Outcome {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        }
        busy = true
        defer {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() } // Hand over, still busy
        }
        return await perform(action, workspace: workspace)
    }

    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func perform(_ action: ModeAction, workspace: String) async -> Outcome {
        let mode = settings.mode(for: workspace)
        switch action {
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
                let current = ids.firstIndex(of: preferredLayout(workspace).id) ?? (step > 0 ? -1 : 0)
                let id = ids[((current + step) % ids.count + ids.count) % ids.count]
                return await arrange(workspace, layoutId: id)
            }
        case .applyLayout(let id):
            switch mode {
            case .native: return nativeHasNoLayouts()
            case .automatic:
                if let id, LayoutSpec.tiling.contains(id) { return await setTiling(workspace, id) }
                if id == nil, let preferred = settings.tiling(for: workspace) { return await setTiling(workspace, preferred) }
                return Outcome(ok: false, message: tr("Automatic tiling arranges windows already. Switch to On-Demand Tiling to use presets.",
                                                      "自动平铺已在排列窗口。切换到按需平铺后可使用预设布局。"),
                               symbol: WindowMode.automatic.symbol)
            case .onDemand:
                return await arrange(workspace, layoutId: id ?? preferredLayout(workspace).id)
            }
        }
    }

    private func nativeHasNoLayouts() -> Outcome {
        Outcome(ok: false, message: tr("Native Floating does not arrange windows.", "原生浮动模式不排列窗口。"),
                symbol: WindowMode.native.symbol)
    }

    private func switchMode(to target: WindowMode, workspace: String) -> Outcome {
        let previous = settings.mode(for: workspace)
        let stored = target == settings.defaultMode ? nil : target
        settings.update(workspace) { $0.mode = stored }
        undo[workspace] = nil // Frames and tree snapshots from another mode cannot be restored meaningfully
        settings.save(defaults)
        installModes()
        if target == .automatic, previous != .automatic, let tiling = settings.tiling(for: workspace) {
            engine?.setTiling(tiling, workspace: workspace)
        }
        changed()
        return Outcome(ok: true, message: tr("Workspace \(workspace): ", "工作区 \(workspace)：") + target.title,
                       symbol: target.symbol)
    }

    private func toggleFloating(_ mode: WindowMode) async -> Outcome {
        guard let engine else { return Outcome(ok: false, message: "", symbol: "pin") }
        switch await engine.toggleFloating() {
        case .floated: return Outcome(ok: true, message: tr("Window floats", "窗口已浮动"), symbol: "pin")
        case .tiled: return Outcome(ok: true, message: tr("Window tiles", "窗口已平铺"), symbol: "pin.slash")
        case .excluded: return Outcome(ok: true, message: tr("Window kept out of layouts", "该窗口不参与布局"), symbol: "pin")
        case .included: return Outcome(ok: true, message: tr("Window joins layouts", "该窗口参与布局"), symbol: "pin.slash")
        case .noWindow: return Outcome(ok: false, message: tr("No focused window", "没有聚焦的窗口"), symbol: "pin")
        case .unsupported:
            return Outcome(ok: false, message: mode == .native
                           ? tr("Every window floats in Native Floating.", "原生浮动模式下所有窗口均已浮动。")
                           : tr("This window cannot be toggled.", "无法切换此窗口。"), symbol: "pin")
        }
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

    private func arrange(_ workspace: String, layoutId: String) async -> Outcome {
        guard let spec = layout(layoutId) else {
            return Outcome(ok: false, message: tr("Unknown layout \(layoutId)", "未知布局 \(layoutId)"), symbol: "questionmark")
        }
        guard let state = await engine?.workspace(workspace) else { return missing(workspace) }
        guard !state.windows.isEmpty else {
            return Outcome(ok: false, message: tr("No windows to arrange", "没有可排列的窗口"), symbol: spec.symbol)
        }
        let previous = settings.workspaces[workspace]?.layout
        let stored = spec.id == settings.defaultLayout ? nil : spec.id
        settings.update(workspace) { $0.layout = stored }
        settings.save(defaults)
        changed()
        let before = Dictionary(uniqueKeysWithValues: state.windows.map { ($0.id, $0.frame) })
        let key = ArrangementKey(layout: spec.id, windows: Set(before.keys), bounds: state.bounds,
                                 gapX: state.gapX, gapY: state.gapY)
        // Applying the same layout to the same windows again keeps every window in its slot. Apps may refuse
        // a size or macOS may push a window back on screen, so the frames that actually resulted can differ
        // from the slots, and fresh matching would shuffle windows.
        let last = arranged[workspace].flatMap { $0.key == key ? $0 : nil }
        if let last, Self.same(before, last.result) {
            return Outcome(ok: true, message: spec.title, symbol: spec.symbol) // Already arranged; nothing moves
        }
        let frames = last?.targets
            ?? LayoutMath.frames(spec, windows: state.windows, bounds: state.bounds, gapX: state.gapX, gapY: state.gapY)
        // Undo restores the frames and the layout name; an arrangement that moves nothing adds no step.
        if !Self.same(before, frames) || previous != settings.workspaces[workspace]?.layout {
            push(.frames(before, layout: previous), workspace)
        }
        engine?.setFrames(frames, workspace: workspace)
        // Reads queue behind the frame changes on each app's accessibility thread, so this sees the result.
        let result = await engine?.workspace(workspace).map { Dictionary(uniqueKeysWithValues: $0.windows.map { ($0.id, $0.frame) }) }
        arranged[workspace] = Arrangement(key: key, targets: frames, result: result ?? frames)
        return Outcome(ok: true, message: spec.title, symbol: spec.symbol)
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
        let mode = settings.mode(for: workspace)
        var stack = undo[workspace] ?? []
        // Steps recorded in another mode cannot be replayed here; drop them.
        while let last = stack.last, !last.applies(to: mode) { stack.removeLast() }
        guard let entry = stack.popLast() else {
            undo[workspace] = stack
            return nothingToUndo()
        }
        undo[workspace] = stack
        switch entry {
        case .frames(let frames, let layout):
            let moved = engine?.setFrames(frames, workspace: workspace) ?? 0
            settings.update(workspace) { $0.layout = layout }
            settings.save(defaults)
            changed()
            return Outcome(ok: moved > 0, message: moved > 0 ? tr("Layout undone", "已撤销布局") :
                            tr("Those windows are gone", "相关窗口已关闭"), symbol: "arrow.uturn.backward")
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
        if stack.count > Self.undoDepth { stack.removeFirst(stack.count - Self.undoDepth) }
        undo[workspace] = stack
    }
}

extension MenuAction {
    /// The shortcut key of a bindable window mode action, if any.
    var modeKey: String? {
        if case .windowMode(let action, _) = self, ModeAction.bindable.contains(action) { return action.key }
        return nil
    }
}
