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
        case .off: return tr("Instant", "无动画")
        }
    }

    /// What sliding takes, what changing at once is like, and where the choice doesn't do what it says.
    static func caption(_ shown: SwitchStyle, allowed: Bool, reduceMotion: Bool = false, lowPower: Bool = false,
                        reduceTransparency: Bool = false) -> String? {
        let noBlur = tr("Reduce Transparency is on in System Settings, so windows change at once.",
                        "系统设置里打开了「降低透明度」，所以窗口直接更换。")
        if shown == .off { return tr("Windows change at once, as before 3.0.", "窗口直接更换，和 3.0 以前一样。") }
        guard shown == .slide else { return shown == .soft && reduceTransparency ? noBlur : nil }
        let pictures = tr("Slide takes pictures of your windows, only in memory, and macOS shows its dot by the clock.",
                          "滑动会给你的窗口拍画面，只留在内存里，macOS 会在时钟旁显示小圆点。")
        // Slide falls back to the blur, and without see-through things there is no blur either
        let instead = reduceTransparency ? tr("windows change at once", "窗口直接更换") : tr("Soft is used", "按「柔和」切换")
        if !allowed { return pictures + tr(" Until you allow Screen Recording, \(instead).", "允许「录屏」之前，\(instead)。") }
        if reduceMotion { return pictures + tr(" Reduce Motion is on in System Settings, so \(instead).", "系统设置里打开了「减弱动态效果」，所以\(instead)。") }
        if lowPower { return pictures + tr(" Low Power Mode is on, so \(instead).", "低电量模式已打开，所以\(instead)。") }
        return pictures
    }
}
