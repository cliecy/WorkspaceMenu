import Foundation

/// What a change of the workspace looks like (Settings › General). The engine has the same three.
enum SwitchStyle: String, CaseIterable {
    case slide, soft, off

    static let key = "workspaceMenu.switchStyle"

    static func load(_ defaults: UserDefaults) -> SwitchStyle? { defaults.string(forKey: key).flatMap(SwitchStyle.init(rawValue:)) }

    static func save(_ style: SwitchStyle?, _ defaults: UserDefaults) {
        if let style { defaults.set(style.rawValue, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// As long as nobody has chosen. Sliding takes pictures of all windows, so it is always the user's own choice, also
    /// for somebody who allowed Screen Recording for the pictures in the panel.
    static let standard = SwitchStyle.soft

    static var settingTitle: String { tr("Switching workspaces", "切换工作区时") }

    var title: String {
        switch self {
        case .slide: return tr("Slide", "滑动")
        case .soft: return tr("Soft", "柔和")
        case .off: return tr("Off", "关闭")
        }
    }

    /// What sliding takes, and where the choice doesn't do what it says.
    static func caption(_ shown: SwitchStyle, allowed: Bool, reduceMotion: Bool) -> String? {
        guard shown == .slide else { return nil }
        let pictures = tr("Slide takes pictures of your windows, only in memory, and macOS shows its dot by the clock.",
                          "滑动会给你的窗口拍画面，只留在内存里，macOS 会在时钟旁显示小圆点。")
        if !allowed {
            return pictures + tr(" Until you allow Screen Recording, Soft is used.", "允许「录屏」之前，按「柔和」切换。")
        }
        if reduceMotion {
            return pictures + tr(" Reduce Motion is on in System Settings, so Soft is used.", "系统设置里打开了「减弱动态效果」，所以按「柔和」切换。")
        }
        return pictures
    }
}
