import Foundation

// MARK: - Unified window mode (settings version 3)

// The three window behaviours (Auto-tile, Arrange by layout, Manual) become one: snapping always works, and each
// workspace has one switch, Keep layout. On, the engine keeps the workspace's tiling tree in its layout's shape
// (or a free tree, like Auto-tile today); off, windows stay where they are put. Both use the same layout list.
//
// It is on by default. For one release the `workspaceMenu.unifiedMode` flag can still turn it off, bringing back
// the three behaviours, which the version 2 keys still describe. The version 3 keys sit next to the version 2
// ones, and every version 3 change also writes the nearest version 2 values, so going back to 1.3.3 (or turning
// the flag off) keeps the user's choices.

enum UnifiedMode {
    /// On unless turned off: `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false`.
    static let key = "workspaceMenu.unifiedMode"

    static func isEnabled(_ defaults: UserDefaults) -> Bool { isEnabled(stored: defaults.object(forKey: key) as? Bool) }

    static func isEnabled(stored: Bool?) -> Bool { stored ?? true }

    /// First-launch settings with the unified mode on (decision D9): keep layout, following the display. With an
    /// existing `aerospace.toml`, a free tiling tree, so people coming from AeroSpace keep the layout they know.
    /// Nil when settings or onboarding already exist.
    static func freshSettings(_ defaults: UserDefaults, hasUserConfig: Bool) -> WindowModeSettings? {
        guard defaults.object(forKey: EngineMode.preference) == nil,
              defaults.object(forKey: EngineMode.onboardedKey) == nil,
              defaults.object(forKey: WindowModeSettings.key) == nil else { return nil }
        var settings = WindowModeSettings()
        settings.defaultKeepLayout = true
        settings.defaultMode = .automatic
        settings.defaultLayout = LayoutSpec.followScreen
        if hasUserConfig { settings.defaultFreeTiling = true }
        return settings
    }
}

extension WindowModeSettings {
    var isUnified: Bool { defaultKeepLayout != nil }

    /// The defaults for workspaces that follow them, so Undo of a default can restore just these and leave the
    /// workspaces' own choices made since then alone.
    struct Defaults: Equatable {
        var keepLayout: Bool?
        var mode: WindowMode
        var layout: String
        var freeTiling: Bool?
    }

    var defaultChoices: Defaults {
        get { Defaults(keepLayout: defaultKeepLayout, mode: defaultMode, layout: defaultLayout, freeTiling: defaultFreeTiling) }
        set {
            defaultKeepLayout = newValue.keepLayout
            defaultMode = newValue.mode
            defaultLayout = newValue.layout
            defaultFreeTiling = newValue.freeTiling
        }
    }

    /// Version 2 → 3, from the plan's table. Returns false when the settings were already migrated.
    /// - Auto-tile (default or workspace) → keep layout, free tiling tree: the same tree as before (D2).
    /// - Arrange by layout → keep layout off, its layout kept (D3). Manual → keep layout off.
    /// The version 2 keys are left as they are, so 1.3.3 reads the same settings as before the migration.
    @discardableResult
    mutating func migrateToUnifiedMode() -> Bool {
        guard defaultKeepLayout == nil else { return false }
        let autoTileDefault = defaultMode == .automatic
        defaultKeepLayout = autoTileDefault
        // Workspaces not seen yet would otherwise get a shaped layout the day the feature ships.
        if autoTileDefault { defaultFreeTiling = true }
        for (name, var preference) in workspaces {
            switch preference.mode {
            case .automatic?:
                preference.keepLayout = true
                preference.freeTiling = true
            case .onDemand?, .native?:
                preference.keepLayout = false
            case nil where autoTileDefault:
                // Explicit, so a later change of the default does not reshape a tree that Auto-tile managed.
                preference.keepLayout = true
                preference.freeTiling = true
            case nil:
                break
            }
            workspaces[name] = preference
        }
        return true
    }

    func keepLayout(for workspace: String) -> Bool {
        workspaces[workspace]?.keepLayout ?? defaultKeepLayout ?? (mode(for: workspace) == .automatic)
    }

    /// The workspace's layout in the unified list: a layout id, `LayoutSpec.followScreen` or `freeLayout`.
    func unifiedLayout(for workspace: String) -> String {
        let preference = workspaces[workspace]
        if let free = preference?.freeTiling { return free ? Self.freeLayout : layout(for: workspace) }
        if preference?.layout != nil { return layout(for: workspace) }
        return defaultFreeTiling == true ? Self.freeLayout : defaultLayout
    }

    func ratios(for workspace: String) -> [Double]? { workspaces[workspace]?.ratios }

    // MARK: Changes, written back as version 2 values

    /// Keep layout on or off for one workspace; nil follows the default. Version 2 sees Auto-tile for on, and
    /// Arrange by layout without auto-snap for off, the closest it has to "windows stay where you put them".
    mutating func setKeepLayout(_ keep: Bool?, for workspace: String) {
        update(workspace) { preference in
            preference.keepLayout = keep
            preference.mode = keep.map { $0 ? .automatic : .onDemand }
            preference.autoSnap = keep == false ? false : nil
        }
    }

    /// The global auto-snap setting is left alone: workspaces following it keep it, here and in 1.3.3.
    mutating func setDefaultKeepLayout(_ keep: Bool) {
        defaultKeepLayout = keep
        defaultMode = keep ? .automatic : .onDemand
    }

    /// Chooses a workspace's layout from the unified list. A shaped layout also sets the version 2 Auto-tile root
    /// layout nearest to it; a free tree leaves the stored Arrange-by-layout choice alone.
    mutating func setUnifiedLayout(_ id: String, for workspace: String) {
        update(workspace) { preference in
            preference.ratios = nil
            if id == Self.freeLayout {
                preference.freeTiling = true
                preference.tiling = nil // 1.3.3 then tiles with its default root layout, as a free tree does
                return
            }
            preference.freeTiling = false
            preference.layout = id
            preference.tiling = Self.nearestTiling(id, stacked: preference.layoutStacked)
        }
    }

    mutating func setDefaultUnifiedLayout(_ id: String) {
        if id == Self.freeLayout {
            defaultFreeTiling = true
        } else {
            defaultFreeTiling = nil
            defaultLayout = id
        }
    }

    // MARK: Version 2 changes, carried into version 3

    /// After a version 2 setter changed a workspace's mode (Settings, the panel, the CLI), carries it into the
    /// version 3 keys the way the migration would, so they never go stale. No-op before the migration.
    mutating func followVersion2Mode(of workspace: String) {
        guard isUnified else { return }
        update(workspace) { preference in
            switch preference.mode {
            case .automatic?:
                preference.keepLayout = true
                preference.freeTiling = true
            case .onDemand?, .native?:
                preference.keepLayout = false
            case nil:
                preference.keepLayout = nil
            }
        }
    }

    /// The same for the default mode.
    mutating func followVersion2DefaultMode() {
        guard isUnified else { return }
        defaultKeepLayout = defaultMode == .automatic
        if defaultMode == .automatic { defaultFreeTiling = true }
    }

    /// After a version 2 Arrange-by-layout pick, the workspace's layout in the unified list is that layout.
    mutating func followVersion2Layout(of workspace: String) {
        guard isUnified, mode(for: workspace) != .automatic, workspaces[workspace]?.freeTiling == true else { return }
        update(workspace) { $0.freeTiling = false }
    }

    mutating func setRatios(_ ratios: [Double]?, for workspace: String) {
        update(workspace) { $0.ratios = ratios }
    }

    /// The Auto-tile root layout of version 2 nearest to a layout: accordion for Maximize all, vertical tiles for
    /// stacked layouts, horizontal tiles otherwise.
    static func nearestTiling(_ id: String, stacked: Bool?) -> String {
        if id == "maximize" { return "h_accordion" }
        if id == "rows" || LayoutSpec.isStackedLayout(id) || stacked == true { return "v_tiles" }
        return "h_tiles"
    }
}
