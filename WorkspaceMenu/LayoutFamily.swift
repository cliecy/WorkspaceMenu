import Foundation
#if INTEGRATED
import Common
#endif

// MARK: - The layouts people choose from

// Everywhere a layout is chosen (the panel, Settings, the main window, setup) shows the same list: six families,
// then More. A family with two directions has one entry; its direction follows the display (side by side on
// landscape, stacked on portrait) until the user turns it with ⇆, and turning it back to the display's own
// direction follows the display again. More holds the layouts without a family: Maximize all, Cascade and custom
// layouts.
//
// Nothing new is stored for the families. The ids of version 1.3 keep their meaning, so settings, shortcuts and
// CLI commands work as before and an older version can still read them:
//   Main window   follow-screen (follows) · main-left · main-top (fixed)
//   Even split    columns or rows with `followsDisplay` (follows) · columns · rows (fixed)
//   Grid          grid with no `layoutStacked` (follows) · grid with one (fixed)
//   Centered main centered, like Grid
//   Scrolling     its own key `scrolling`, next to the layout chosen before it, which older versions then use
// `even-split` names the following Even split in commands and in memory (`LayoutFamily.evenSplit`); in settings it
// is Columns or Rows plus `followsDisplay`, so 1.3.8 and older keep a Columns or Rows layout.

enum LayoutFamily: String, CaseIterable, Sendable {
    case free, main, even, grid, centered, scrolling

    /// The id of an Even split that follows the display.
    static let evenSplit = "even-split"
    /// Ids that name a choice without being a layout of their own.
    static let virtualIds: Set<String> = [WindowModeSettings.freeLayout, LayoutSpec.followScreen, evenSplit, WindowModeSettings.scrollingLayout]

    /// The family a layout id belongs to, nil for the layouts under More.
    static func of(_ id: String) -> LayoutFamily? {
        switch id {
        case WindowModeSettings.freeLayout: return .free
        case LayoutSpec.followScreen, "main-left", "main-top": return .main
        case evenSplit, "columns", "rows": return .even
        case "grid": return .grid
        case "centered": return .centered
        case WindowModeSettings.scrollingLayout: return .scrolling
        default: return nil
        }
    }

    /// The id that chooses the family following the display.
    var id: String {
        switch self {
        case .free: return WindowModeSettings.freeLayout
        case .main: return LayoutSpec.followScreen
        case .even: return Self.evenSplit
        case .grid: return "grid"
        case .centered: return "centered"
        case .scrolling: return WindowModeSettings.scrollingLayout
        }
    }

    /// The ids of the family's fixed directions, side by side then stacked, when they have ids of their own.
    var fixedIds: (sideBySide: String, stacked: String)? {
        switch self {
        case .main: return ("main-left", "main-top")
        case .even: return ("columns", "rows")
        case .free, .grid, .centered, .scrolling: return nil
        }
    }

    var hasDirection: Bool { self != .free && self != .scrolling }

    /// Whether only the engine can hold it, so that it can't be arranged once.
    var needsKeepLayout: Bool { self == .free || self == .scrolling }

    /// One line. `narrowTitle` is short enough for seven in a row of the narrowest Panel.
    var title: String {
        switch self {
        case .free: return tr("Free tiling", "自由平铺")
        case .main: return tr("Main window", "主窗口")
        case .even: return tr("Even split", "平分")
        case .grid: return tr("Grid", "网格")
        // "Centered main" is too wide for the narrowest Panel's cells; the help says it in full.
        case .centered: return tr("Centered", "居中主窗口")
        case .scrolling: return tr("Scrolling", "卷轴")
        }
    }

    /// For a cell of the narrowest Panel where `title` doesn't fit.
    var narrowTitle: String { self == .main ? tr("Main", "主窗口") : title }

    var help: String {
        switch self {
        case .free:
            return tr("A free tiling tree, like AeroSpace: split and join windows yourself",
                      "像 AeroSpace 那样的自由平铺树：自己拆分、合并窗口")
        case .main: return tr("One large main window, the others stacked beside it", "一个大的主窗口，其余窗口叠在旁边")
        case .even: return tr("Every window the same size, side by side or stacked", "每个窗口一样大，左右并排或上下排列")
        case .grid: return tr("Windows in rows and columns", "窗口排成行和列")
        case .centered: return tr("Centered main: the main window in the middle, the others on both sides", "居中主窗口：主窗口居中，其余窗口在两边")
        case .scrolling:
            return tr("Windows line up in one long row and scroll sideways instead of getting narrower",
                      "窗口排成一长条，横向滚动，不会越挤越窄")
        }
    }

    static var moreTitle: String { tr("More", "更多") }
    static var moreHelp: String {
        tr("Maximize all, Cascade and your own layouts", "全部最大化、层叠和你自定义的布局")
    }

    /// The layouts under More, in list order: every layout without a family.
    static func moreIds(_ layouts: [LayoutSpec]) -> [String] {
        layouts.map(\.id).filter { of($0) == nil }
    }

    /// The id of a family in one direction: the following id for nil, else the fixed one (for Grid and Centered
    /// main the id stays and the direction is stored apart).
    func id(stacked: Bool?) -> String {
        guard let stacked, let fixed = fixedIds else { return id }
        return stacked ? fixed.stacked : fixed.sideBySide
    }
}

/// A choice from the list: a layout id and, for Grid and Centered main, the stored direction (nil follows).
struct LayoutChoice: Equatable, Sendable {
    var id: String
    var stacked: Bool? = nil

    var family: LayoutFamily? { LayoutFamily.of(id) }

    /// The recipe this choice keeps, without asking whether a custom layout exists: Free tiling and the layouts
    /// under More have none here.
    var familyRecipe: LayoutRecipe? {
        switch id {
        case LayoutSpec.followScreen: return .followScreen
        case "main-left": return .main
        case "main-top": return .mainTop
        case LayoutFamily.evenSplit: return .evenSplit
        case "columns": return .columns
        case "rows": return .rows
        case "grid": return .grid(stacked: stacked)
        case "centered": return .centered(stacked: stacked)
        default: return nil
        }
    }

    /// Whether the direction follows the display; nil without a direction.
    var followsDisplay: Bool? { familyRecipe?.followsDisplay }

    /// Whether it runs top to bottom on a display of this shape; nil without a direction.
    func isStacked(portrait: Bool) -> Bool? { familyRecipe?.isStacked(portrait: portrait) }

    /// ⇆: the other direction, or the display's own direction again, which follows the display.
    func turned(portrait: Bool) -> LayoutChoice? {
        familyRecipe?.turned(portrait: portrait)?.layoutChoice.map { LayoutChoice(id: $0.id, stacked: $0.stacked) }
    }
}
