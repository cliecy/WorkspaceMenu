import Foundation

/// "Click wallpaper to show desktop", a setting of macOS 14 and later (System Settings › Desktop & Dock). An empty workspace is nothing
/// but wallpaper, so one click there moves the windows on every display aside. WorkspaceMenu only changes it when the user says so.
protocol WallpaperClickSwitch: AnyObject {
    var isOn: Bool { get }
    func set(_ on: Bool)
}

final class SystemWallpaperClick: WallpaperClickSwitch {
    private let domain = "com.apple.WindowManager" as CFString
    private let key = "EnableStandardClickToShowDesktop" as CFString

    /// On until somebody has changed it.
    var isOn: Bool {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key, domain) as? Bool ?? true
    }

    /// Off is "Only in Stage Manager" in System Settings.
    func set(_ on: Bool) {
        if RealMac.isLeftAlone { return }
        CFPreferencesSetAppValue(key, on as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
