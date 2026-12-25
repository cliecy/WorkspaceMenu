import Foundation

/// What a change of the workspace looks like (Settings › General). The engine has the same three.
enum SwitchStyle: String, CaseIterable {
    case slide, soft, off

    static let key = "workspaceMenu.switchStyle"

    static func load(_ defaults: UserDefaults) -> SwitchStyle? { defaults.string(forKey: key).flatMap(SwitchStyle.init(rawValue:)) }

    static func save(_ style: SwitchStyle?, _ defaults: UserDefaults) {
        if let style { defaults.set(style.rawValue, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// As long as nobody has chosen, windows slide where macOS already allows it, and nobody is asked to allow it.
    static func shown(_ chosen: SwitchStyle?, allowed: Bool) -> SwitchStyle { chosen ?? (allowed ? .slide : .soft) }

    static var settingTitle: String { tr("Switching workspaces", "切换工作区时") }

    var title: String {
        switch self {
        case .slide: return tr("Slide", "滑动")
        case .soft: return tr("Soft", "柔和")
        case .off: return tr("Off", "关闭")
        }
    }

    /// Only where the choice doesn't do what it says.
    static func caption(_ shown: SwitchStyle, allowed: Bool, reduceMotion: Bool) -> String? {
        guard shown == .slide else { return nil }
        if !allowed {
            return tr("Sliding needs Screen Recording, for pictures of your windows that stay in memory. Until you allow it, Soft is used.",
                      "滑动需要「录屏」权限，用来给窗口拍画面，画面只留在内存里。允许之前按「柔和」切换。")
        }
        if reduceMotion {
            return tr("Reduce Motion is on in System Settings, so Soft is used.", "系统设置里打开了「减弱动态效果」，所以按「柔和」切换。")
        }
        return nil
    }
}
