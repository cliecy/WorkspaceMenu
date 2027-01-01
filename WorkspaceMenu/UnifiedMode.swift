import Foundation

// MARK: - Unified window mode (settings version 3)

// The three window behaviours (Auto-tile, Arrange by layout, Manual) become one: snapping always works, and each
// workspace has one switch, Keep layout. On, the engine keeps the workspace's tiling tree in its layout's shape
// (or a free tree, like Auto-tile today); off, windows stay where they are put. Both use the same layout list.
// Each workspace has only its own state; there is no default to follow. "All" actions change every workspace at
// once, and "Restore previous" puts back what the first of them replaced.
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

    /// First-launch settings with the unified mode on: workspaces start keeping their layout, following the
    /// display. With an existing `aerospace.toml`, a free tiling tree, so people coming from AeroSpace keep the
    /// layout they know. Nil when settings or onboarding already exist.
    static func freshSettings(_ defaults: UserDefaults, hasUserConfig: Bool) -> WindowModeSettings? {
        guard defaults.object(forKey: EngineMode.preference) == nil,
              defaults.object(forKey: EngineMode.onboardedKey) == nil,
              defaults.object(forKey: WindowModeSettings.key) == nil else { return nil }
        var settings = WindowModeSettings()
        settings.newWorkspaceKeepLayout = true
        settings.newWorkspaceLayout = hasUserConfig ? WindowModeSettings.freeLayout : LayoutSpec.followScreen
        settings.writeOlderVersionDefaults()
        return settings
    }
}

/// Every workspace's state at one moment, for "Restore previous" and for Undo of the "all" actions.
struct WorkspaceStates: Codable, Equatable, Sendable {
    var workspaces: [String: WorkspacePreference]
    var newWorkspaceKeepLayout: Bool
    /// Stored like `WindowModeSettings.newWorkspaceLayout`: Columns plus `newWorkspaceFollowsDisplay` for a
    /// following Even split, so older versions read a layout they know.
    var newWorkspaceLayout: String
    var newWorkspaceFollowsDisplay: Bool? = nil
    var newWorkspaceScrolls: Bool? = nil
}

/// What "Restore previous" puts back: the states before the first of consecutive "all" actions, and the states
/// right after the last one, so a change made since then makes the next "all" action take a new snapshot.
struct RestorePoint: Codable, Equatable, Sendable {
    var before: WorkspaceStates
    var after: WorkspaceStates
}

extension WindowModeSettings {
    /// Whether the settings have one state per workspace, the unified window mode's model.
    var isUnified: Bool { newWorkspaceKeepLayout != nil }

    /// To one state per workspace, from version 2 or from a version 3 that still had a default. Returns false when
    /// the settings were already migrated. Nothing behaves differently afterwards:
    /// - each stored workspace gets the state it had: Keep layout from its own value, else from the default, else
    ///   from its version 2 behaviour (Auto-tile keeps its layout as a free tree, the same tree as before);
    /// - a workspace without a stored state starts the way the default made it start.
    /// The version 2 keys stay readable: each stored workspace's version 2 behaviour is written to match its state
    /// (Manual stays Manual), and the older-version defaults keep describing new workspaces, so 1.3.5 behaves as
    /// before.
    @discardableResult
    mutating func migrateToUnifiedMode() -> Bool {
        guard newWorkspaceKeepLayout == nil else { return false }
        // A version 3 from an earlier build had a default (defaultKeepLayout); version 2 only had behaviours.
        let hadVersion3 = defaultKeepLayout != nil
        var migrated = workspaces
        for (name, var preference) in workspaces {
            let keep = preference.keepLayout ?? defaultKeepLayout ?? (mode(for: name) == .automatic)
            let layout = migratedLayout(name, hadVersion3: hadVersion3)
            let oldMode = mode(for: name)
            preference.keepLayout = keep
            // Explicit, so 1.3.5 can't change it through its default and leave Keep layout behind.
            preference.mode = keep ? .automatic : (oldMode == .automatic ? .onDemand : oldMode)
            if layout == Self.freeLayout {
                preference.freeTiling = true
            } else {
                preference.freeTiling = false
                preference.layout = layout
            }
            migrated[name] = preference
        }
        workspaces = migrated
        newWorkspaceKeepLayout = defaultKeepLayout ?? (defaultMode == .automatic)
        newWorkspaceLayout = hadVersion3
            ? (defaultFreeTiling == true ? Self.freeLayout : defaultLayout)
            : (defaultMode == .automatic ? Self.freeLayout : defaultLayout)
        writeOlderVersionDefaults()
        return true
    }

    /// The layout a workspace used before the migration: its own, else the default's; Auto-tile used a free tree.
    private func migratedLayout(_ name: String, hadVersion3: Bool) -> String {
        let preference = workspaces[name]
        if let free = preference?.freeTiling { return free ? Self.freeLayout : (preference?.layout ?? defaultLayout) }
        if !hadVersion3 { return mode(for: name) == .automatic ? Self.freeLayout : layout(for: name) }
        if let own = preference?.layout { return own }
        return defaultFreeTiling == true ? Self.freeLayout : defaultLayout
    }

    /// The version 2 and early version 3 defaults, written for older versions from how new workspaces start. The
    /// unified mode never reads them after the migration; they go with the three behaviours.
    mutating func writeOlderVersionDefaults() {
        guard let keep = newWorkspaceKeepLayout else { return }
        // newWorkspaceLayout holds Columns for a following Even split, which older versions read.
        defaultKeepLayout = keep
        defaultMode = keep ? .automatic : (defaultMode == .automatic ? .onDemand : defaultMode)
        if newWorkspaceLayout == Self.freeLayout {
            defaultFreeTiling = true
        } else {
            defaultFreeTiling = nil
            if let layout = newWorkspaceLayout { defaultLayout = layout }
        }
    }

    func keepLayout(for workspace: String) -> Bool {
        workspaces[workspace]?.keepLayout ?? newWorkspaceKeepLayout ?? (mode(for: workspace) == .automatic)
    }

    /// The workspace's layout in the unified list: a layout id, `LayoutSpec.followScreen`,
    /// `LayoutFamily.evenSplit`, `freeLayout` or `scrollingLayout`.
    func unifiedLayout(for workspace: String) -> String {
        let preference = workspaces[workspace]
        if preference?.scrolling == true { return Self.scrollingLayout }
        if preference?.freeTiling == true { return Self.freeLayout }
        guard let own = preference?.layout else { return newWorkspaceChoice }
        return Self.choiceId(own, follows: preference?.followsDisplay)
    }

    /// The workspace's choice with its stored direction (Grid and Centered main; nil follows the display).
    func layoutChoice(for workspace: String) -> LayoutChoice {
        let id = unifiedLayout(for: workspace)
        return LayoutChoice(id: id, stacked: LayoutSpec.directionIsStoredApart(id) ? workspaces[workspace]?.layoutStacked : nil)
    }

    /// How a stored `layout` and `followsDisplay` read: Columns or Rows that follow the display are Even split.
    static func choiceId(_ layout: String, follows: Bool?) -> String {
        follows == true && LayoutFamily.of(layout) == .even ? LayoutFamily.evenSplit : layout
    }

    /// What a following Even split stores in `layout`: what the display shows, so versions that don't know it
    /// keep that.
    static func storedLayout(_ id: String, portrait: Bool) -> String {
        id == LayoutFamily.evenSplit ? (portrait ? "rows" : "columns") : id
    }

    /// The layout a workspace without its own starts with, in the unified list's ids.
    var newWorkspaceChoice: String {
        get {
            if newWorkspaceScrolls == true { return Self.scrollingLayout }
            return Self.choiceId(newWorkspaceLayout ?? LayoutSpec.followScreen, follows: newWorkspaceFollowsDisplay)
        }
        set {
            newWorkspaceScrolls = newValue == Self.scrollingLayout ? true : nil
            if newWorkspaceScrolls == true { return } // The rest stays for older versions
            newWorkspaceLayout = Self.storedLayout(newValue, portrait: false)
            newWorkspaceFollowsDisplay = newValue == LayoutFamily.evenSplit ? true : nil
        }
    }

    func ratios(for workspace: String) -> [Double]? { workspaces[workspace]?.ratios }

    // MARK: Changes, written back as version 2 values

    /// Keep layout on or off for one workspace. Version 2 sees Auto-tile for on, and Arrange by layout without
    /// auto-snap for off, the closest it has to "windows stay where you put them".
    mutating func setKeepLayout(_ keep: Bool, for workspace: String) {
        update(workspace) { preference in
            preference.keepLayout = keep
            preference.mode = keep ? .automatic : .onDemand
            preference.autoSnap = keep ? nil : false
        }
    }

    /// Chooses a workspace's layout from the unified list. A shaped layout also sets the version 2 Auto-tile root
    /// layout nearest to it; a free tree leaves the stored Arrange-by-layout choice alone. `portrait` is the
    /// workspace's display, which a following Even split writes for older versions.
    mutating func setUnifiedLayout(_ id: String, for workspace: String, portrait: Bool = false) {
        update(workspace) { preference in
            preference.ratios = nil
            preference.scrolling = id == Self.scrollingLayout ? true : nil
            if id == Self.scrollingLayout { return }
            if id == Self.freeLayout {
                preference.freeTiling = true
                preference.tiling = nil // 1.3.3 then tiles with its default root layout, as a free tree does
                return
            }
            let stored = Self.storedLayout(id, portrait: portrait)
            preference.freeTiling = false
            preference.layout = stored
            preference.followsDisplay = id == LayoutFamily.evenSplit ? true : nil
            preference.tiling = Self.nearestTiling(stored, stacked: preference.layoutStacked)
        }
    }

    /// Chooses a layout and its direction at once: Grid and Centered main store `stacked` (nil follows the display);
    /// the other layouts carry it in their id.
    mutating func setLayoutChoice(_ choice: LayoutChoice, for workspace: String, portrait: Bool = false) {
        if choice.id != Self.scrollingLayout {
            update(workspace) { $0.layoutStacked = LayoutSpec.directionIsStoredApart(choice.id) ? choice.stacked : nil }
        }
        setUnifiedLayout(choice.id, for: workspace, portrait: portrait)
    }

    // MARK: All workspaces at once

    var states: WorkspaceStates {
        get {
            WorkspaceStates(workspaces: workspaces, newWorkspaceKeepLayout: newWorkspaceKeepLayout ?? true,
                            newWorkspaceLayout: newWorkspaceLayout ?? LayoutSpec.followScreen,
                            newWorkspaceFollowsDisplay: newWorkspaceFollowsDisplay, newWorkspaceScrolls: newWorkspaceScrolls)
        }
        set {
            workspaces = newValue.workspaces
            newWorkspaceKeepLayout = newValue.newWorkspaceKeepLayout
            newWorkspaceLayout = newValue.newWorkspaceLayout
            newWorkspaceFollowsDisplay = newValue.newWorkspaceFollowsDisplay
            newWorkspaceScrolls = newValue.newWorkspaceScrolls
            writeOlderVersionDefaults()
        }
    }

    /// Changes every workspace, `names` (the ones that exist now) and every stored one, and how new ones start. The
    /// first of consecutive "all" actions takes the snapshot "Restore previous" puts back; one after a change to
    /// a single workspace takes a new one. An action that changes nothing a workspace does keeps the earlier one.
    private mutating func changeAll(_ names: [String], keep: Bool? = nil, layout: String? = nil,
                                    _ change: (inout WindowModeSettings, String) -> Void) {
        let before = states
        let earlier = restorePoint
        if restorePoint?.after != before { restorePoint = RestorePoint(before: before, after: before) }
        for name in Set(names).union(workspaces.keys).sorted() { change(&self, name) }
        if let keep { newWorkspaceKeepLayout = keep }
        if let layout { newWorkspaceChoice = layout }
        writeOlderVersionDefaults()
        let after = states
        if let earlier, Self.behaves(before, like: after) {
            // Still consecutive only if nothing changed since the earlier "all" action.
            restorePoint = earlier
            if earlier.after == before { restorePoint?.after = after }
            return
        }
        restorePoint?.after = after
    }

    /// Keep layout on or off in every workspace.
    mutating func setKeepLayoutForAll(_ keep: Bool, names: [String]) {
        changeAll(names, keep: keep) { $0.setKeepLayout(keep, for: $1) }
    }

    /// One layout in every workspace, in the same direction: following each display, or fixed like the selected
    /// workspace's (`stacked`, for Grid and Centered main; the other layouts carry it in their id). New workspaces
    /// start following the display.
    /// `portrait` says each workspace's display shape, so a following Even split is stored as what it shows there
    /// (Rows on a portrait display) for older versions.
    mutating func setLayoutForAll(_ id: String, stacked: Bool? = nil, names: [String],
                                  portrait: (String) -> Bool = { _ in false }) {
        changeAll(names, layout: id) { settings, name in
            settings.setLayoutChoice(LayoutChoice(id: id, stacked: stacked), for: name, portrait: portrait(name))
        }
    }

    /// The workspaces the "all" controls describe: the ones that exist now, or the stored ones when none is known.
    private func shownWorkspaces(_ names: [String]) -> Set<String> {
        names.isEmpty ? Set(workspaces.keys) : Set(names)
    }

    /// Whether every workspace keeps its layout (true), none does (false), or some do (nil). With no workspace
    /// known, how new workspaces start.
    func keepLayoutEverywhere(_ names: [String]) -> Bool? {
        let shown = shownWorkspaces(names)
        if shown.isEmpty { return newWorkspaceKeepLayout ?? true }
        let all = Set(shown.map { keepLayout(for: $0) })
        return all.count == 1 ? all.first : nil
    }

    /// Whether every workspace uses this layout in this direction.
    func usesLayoutEverywhere(_ id: String, stacked: Bool? = nil, _ names: [String]) -> Bool {
        let shown = shownWorkspaces(names)
        let choice = LayoutChoice(id: id, stacked: LayoutSpec.directionIsStoredApart(id) ? stacked : nil)
        if shown.isEmpty { return newWorkspaceChoice == id }
        return shown.allSatisfy { layoutChoice(for: $0) == choice }
    }

    /// What a workspace does: Keep layout, its layout and its direction. Stored values that change nothing, such
    /// as an explicit value equal to how new workspaces start, don't count.
    private struct Behaviour: Equatable {
        var keep: Bool
        var layout: String
        var stacked: Bool?
    }

    private func behaviour(_ workspace: String) -> Behaviour {
        Behaviour(keep: keepLayout(for: workspace), layout: unifiedLayout(for: workspace),
                  stacked: workspaces[workspace]?.layoutStacked)
    }

    /// Whether two sets of states make every workspace, and new ones, behave the same.
    static func behaves(_ a: WorkspaceStates, like b: WorkspaceStates) -> Bool {
        var left = WindowModeSettings(), right = WindowModeSettings()
        left.states = a
        right.states = b
        guard left.newWorkspaceKeepLayout == right.newWorkspaceKeepLayout,
              left.newWorkspaceChoice == right.newWorkspaceChoice else { return false }
        return Set(a.workspaces.keys).union(b.workspaces.keys).allSatisfy { left.behaviour($0) == right.behaviour($0) }
    }

    /// Whether "Restore previous" would change how any workspace behaves.
    var canRestore: Bool { restorePoint.map { !Self.behaves($0.before, like: states) } ?? false }

    /// Puts every workspace back as it was before the last "all" action. False when there is nothing to restore.
    @discardableResult
    mutating func restorePrevious() -> Bool {
        guard canRestore, let point = restorePoint else { return false }
        states = point.before
        restorePoint = nil
        return true
    }

    // MARK: Version 2 changes, carried into version 3

    /// After a version 2 setter changed a workspace's mode (with the three behaviours back), carries it into the
    /// version 3 keys the way the migration would, so they never go stale. No-op before the migration.
    mutating func followVersion2Mode(of workspace: String) {
        guard isUnified else { return }
        update(workspace) { preference in
            switch preference.mode {
            case .automatic?:
                preference.keepLayout = true
                preference.freeTiling = true
                preference.scrolling = nil
            case .onDemand?, .native?:
                preference.keepLayout = false
            case nil:
                preference.keepLayout = nil
            }
        }
    }

    /// The same for the version 2 default mode (with the three behaviours back), which version 2 workspaces without
    /// a behaviour of their own follow: they are the ones without a state of their own here.
    mutating func followVersion2DefaultMode() {
        guard isUnified else { return }
        newWorkspaceKeepLayout = defaultMode == .automatic
        newWorkspaceChoice = defaultMode == .automatic ? Self.freeLayout : defaultLayout
        writeOlderVersionDefaults()
    }

    /// The same for a version 2 default layout pick: new workspaces that don't keep their layout arrange with it.
    mutating func followVersion2DefaultLayout() {
        guard isUnified, defaultMode != .automatic else { return }
        newWorkspaceChoice = defaultLayout
    }

    /// After a version 2 Arrange-by-layout pick, the workspace's layout in the unified list is that layout.
    mutating func followVersion2Layout(of workspace: String) {
        guard isUnified, mode(for: workspace) != .automatic,
              workspaces[workspace]?.freeTiling == true || workspaces[workspace]?.scrolling == true else { return }
        update(workspace) { $0.freeTiling = false; $0.scrolling = nil }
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
