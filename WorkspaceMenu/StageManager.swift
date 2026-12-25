import Foundation

/// Reads and writes the system-wide Stage Manager switch.
protocol StageManagerSwitch: AnyObject {
    /// nil when the setting cannot be read.
    var isOn: Bool? { get }
    func set(_ on: Bool)
}

/// The Stage Manager switch in Control Center is the `GloballyEnabled` preference of WindowManager,
/// which reacts to changes at once (checked on macOS 27 with the same write that `defaults` makes).
final class SystemStageManager: StageManagerSwitch {
    private let domain = "com.apple.WindowManager" as CFString
    private let key = "GloballyEnabled" as CFString

    var isOn: Bool? {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key, domain) as? Bool
    }

    func set(_ on: Bool) {
        if RealMac.isLeftAlone { return }
        CFPreferencesSetAppValue(key, on as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

/// Keeps Stage Manager out of tiling workspaces. Stage Manager shrinks and stacks windows, which fights both
/// tiling modes, and it is one switch for all displays. So it is turned off while any visible workspace tiles
/// (Automatic or On-Demand), and the user's own setting comes back when every visible workspace is Native
/// Floating, when the feature is turned off and when WorkspaceMenu stops managing windows. The switch is only
/// touched when that answer changes, so turning Stage Manager on by hand is respected until the next change.
@MainActor
final class StageManagerGuard {
    static let enabledKey = "workspaceMenu.stageManager.follow"
    /// The user's own setting while WorkspaceMenu overrides it. Stored so a crash cannot leave it off.
    static let restoreKey = "workspaceMenu.stageManager.restore"

    private let defaults: UserDefaults
    private let system: StageManagerSwitch
    private var last: Bool??

    init(defaults: UserDefaults = .standard, system: StageManagerSwitch = SystemStageManager()) {
        self.defaults = defaults
        self.system = system
    }

    var enabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Self.enabledKey)
            if !newValue { update(tiling: nil) }
        }
    }

    /// True while Stage Manager is off because of WorkspaceMenu.
    var overriding: Bool { defaults.object(forKey: Self.restoreKey) != nil }

    /// `tiling` is whether any visible workspace tiles, or nil when WorkspaceMenu manages no windows.
    func update(tiling: Bool?) {
        let tiling = enabled ? tiling : nil
        guard last != .some(tiling) else { return }
        last = .some(tiling)
        if tiling == true {
            guard system.isOn == true else { return }
            if !overriding { defaults.set(true, forKey: Self.restoreKey) }
            system.set(false)
        } else if let restore = defaults.object(forKey: Self.restoreKey) as? Bool {
            defaults.removeObject(forKey: Self.restoreKey)
            if system.isOn != restore { system.set(restore) }
        }
    }
}
