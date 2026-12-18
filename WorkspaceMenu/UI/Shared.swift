import Foundation

/// Picks the English or the Chinese text by the first preferred language. Both strings must mean the same.
func tr(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

/// What the menu bar Strip shows for each workspace (spec §4.8). The raw values are stored under the
/// "density" key and must not change.
enum Density: String, CaseIterable {
    case full, numbers, current

    var label: String {
        switch self {
        case .full: return tr("Numbers and app icons", "编号和应用图标")
        case .numbers: return tr("Numbers", "仅编号")
        case .current: return tr("Current workspace only", "仅当前工作区")
        }
    }
}

/// The legacy menu's action type is gone; surfaces use AppAction. This empty stand-in exists only because
/// Modes.swift (owned by another unit) still extends it, and is removed together with that extension.
enum MenuAction {
    case windowMode(ModeAction, workspace: String?)
}
