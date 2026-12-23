import AppKit
#if INTEGRATED
import Common
#endif

// MARK: - Unified window mode: the host side

// With the unified window mode (hidden flag, see UnifiedMode.swift), each workspace either keeps its layout or
// doesn't. Keep layout on: the workspace tiles and the engine holds its tiling tree in the layout's shape
// (LayoutConform.swift), or a free tree. Off: windows float and are arranged once on request, like Arrange by
// layout without auto-snap. Snapping works in both.

/// The layout a tiling workspace keeps, as the engine takes it.
enum KeptLayout: Equatable, Sendable {
    case free
    case shaped(LayoutRecipe)
}

extension LayoutSpec {
    /// The layout as the engine keeps it, with the stored direction of Grid and Centered main (nil follows the
    /// display). Nil when no tiling tree can hold it: Cascade, and custom slot layouts whose first n slots don't
    /// cover the whole area for every window count n (`LayoutShapes.slots`). That leaves most custom slot layouts
    /// with more than one slot to be arranged once; custom column widths can always be kept.
    func keptRecipe(stacked: Bool?) -> LayoutRecipe? {
        let recipe: LayoutRecipe?
        switch kind {
        case .grid: recipe = .grid(stacked: stacked)
        case .centered: recipe = .centered(stacked: stacked)
        default: recipe = self.recipe
        }
        guard let recipe else { return nil }
        // Every window count must fit a tree; a slot layout fails as soon as its first slots leave a gap.
        let counts = [1, 2, 3, max(4, slots?.count ?? 0)]
        return counts.allSatisfy({ recipe.shape($0) != nil }) ? recipe : nil
    }

    /// Whether Keep layout can hold this layout.
    var canBeKept: Bool { keptRecipe(stacked: nil) != nil }
}

extension LayoutRecipe {
    /// The layout id and stored direction a recipe chosen by an engine command maps to.
    var layoutChoice: (id: String, stacked: Bool?)? {
        switch self {
        case .columns: return ("columns", nil)
        case .rows: return ("rows", nil)
        case .main: return ("main-left", nil)
        case .mainTop: return ("main-top", nil)
        case .grid(let stacked): return ("grid", stacked)
        case .centered(let stacked): return ("centered", stacked)
        case .maximize: return ("maximize", nil)
        case .followScreen: return (LayoutSpec.followScreen, nil)
        case .customColumns, .customSlots: return nil
        }
    }
}

extension WindowModeController {
    /// Whether the unified window mode is on: the hidden flag, and settings migrated to version 3. Turning the flag
    /// off again goes back to the three behaviours, which the version 2 fields still describe.
    var unifiedActive: Bool { UnifiedMode.isEnabled(defaults) && settings.isUnified }

    /// The behaviour a workspace has now. With the unified mode, Keep layout tiles and otherwise windows float with
    /// snapping (Manual folds into Keep layout off), whatever the version 2 `mode` says for older versions.
    func effectiveMode(for workspace: String) -> WindowMode {
        guard unifiedActive else { return settings.mode(for: workspace) }
        return settings.keepLayout(for: workspace) ? .automatic : .onDemand
    }

    /// Whether a visible workspace makes WorkspaceMenu turn Stage Manager off: one that keeps its layout with the
    /// unified mode (D4), any but Manual otherwise.
    func turnsStageManagerOff(_ workspace: String) -> Bool {
        unifiedActive ? settings.keepLayout(for: workspace) : settings.mode(for: workspace) != .native
    }

    /// Puts back a workspace's stored choice (Keep layout, the layout kept, its direction), for Undo.
    func restoreChoice(_ preference: WorkspacePreference?, for workspace: String) {
        editSettings { $0.workspaces[workspace] = preference.flatMap { $0.isEmpty ? nil : $0 } }
        commit()
    }

    /// The layout the panel, the Inspector and ⇆ show as chosen, so they never disagree with the windows. With
    /// Keep layout on it is what the engine keeps: a stored layout that can't be kept shows as Free tiling. With it
    /// off it is what arranging once uses: Free tiling (or a removed custom layout) shows the layout Arrange takes.
    func shownLayout(for workspace: String) -> String {
        let id = settings.unifiedLayout(for: workspace)
        if settings.keepLayout(for: workspace) {
            return keptLayout(for: workspace) == .free ? WindowModeSettings.freeLayout : id
        }
        if id == LayoutSpec.followScreen || layout(id) != nil { return id }
        if let own = settings.workspaces[workspace]?.layout, layout(own) != nil { return own }
        let fallback = settings.newWorkspaceLayout ?? LayoutSpec.followScreen
        return layout(fallback) != nil ? fallback : LayoutSpec.followScreen
    }

    /// The layout a workspace keeps. A layout that can't be kept (or a missing custom layout) keeps a free tree.
    func keptLayout(for workspace: String) -> KeptLayout {
        let id = settings.unifiedLayout(for: workspace)
        if id == WindowModeSettings.freeLayout { return .free }
        if id == LayoutSpec.followScreen { return .shaped(.followScreen) }
        guard let recipe = layout(id)?.keptRecipe(stacked: settings.workspaces[workspace]?.layoutStacked) else { return .free }
        return .shaped(recipe)
    }

    /// Installs Keep layout into the engine: tiling for workspaces that keep their layout, floating with snapping
    /// for the others, and each tiling workspace's layout.
    func installUnified() {
        guard let engine else { return }
        let names = Array(settings.workspaces.keys)
        let mode: (Bool) -> WindowMode = { $0 ? .automatic : .onDemand }
        var modes: [String: WindowMode] = [:]
        var tiling: [String: String] = [:]
        var layouts: [String: KeptLayout] = [:]
        for name in names {
            modes[name] = mode(settings.keepLayout(for: name))
            layouts[name] = keptLayout(for: name)
            if layouts[name] == .free, let root = settings.tiling(for: name) { tiling[name] = root }
        }
        // An empty name never matches a workspace, so it reads how new workspaces start.
        engine.install(default: mode(settings.newWorkspaceKeepLayout ?? false), workspaces: modes, tiling: tiling)
        engine.installKeptLayouts(default: keptLayout(for: ""), workspaces: layouts)
    }

    /// Keep layout on, off, or toggled (nil) for one workspace.
    func setKeepLayout(_ keep: Bool?, for workspace: String) -> Outcome {
        let on = keep ?? !settings.keepLayout(for: workspace)
        editSettings { $0.setKeepLayout(on, for: workspace) }
        commit()
        return on
            ? Outcome(ok: true, message: tr("Keeping the layout", "保持布局"), symbol: "lock")
            : Outcome(ok: true, message: tr("Windows stay where you put them", "窗口留在你放的位置"), symbol: "lock.open")
    }

    /// Chooses the layout a workspace keeps, including a free tree.
    func setKeptLayout(_ id: String, stacked: Bool? = nil, for workspace: String) -> Outcome {
        if id != WindowModeSettings.freeLayout, id != LayoutSpec.followScreen {
            guard let spec = layout(id) else { return Outcome(ok: false, message: tr("No such layout", "没有这个布局"), symbol: "questionmark") }
            guard spec.canBeKept else {
                return Outcome(ok: false, message: tr("This layout can only be arranged once", "这个布局只能排一次"),
                               symbol: spec.symbol)
            }
        }
        editSettings { settings in
            // A new layout starts from the display's direction unless one is given, like engine choices.
            if let stacked {
                settings.update(workspace) { $0.layoutStacked = stacked }
            } else if settings.unifiedLayout(for: workspace) != id {
                settings.update(workspace) { $0.layoutStacked = nil }
            }
            settings.setUnifiedLayout(id, for: workspace)
        }
        commit()
        return Outcome(ok: true, message: keptLayoutTitle(id), symbol: id == WindowModeSettings.freeLayout
            ? "square.grid.2x2" : layout(id)?.symbol ?? "rectangle.3.group")
    }

    func keptLayoutTitle(_ id: String) -> String {
        if id == WindowModeSettings.freeLayout { return tr("Free tiling", "自由平铺") }
        if id == LayoutSpec.followScreen { return LayoutSpec.followScreenShortTitle }
        return layout(id)?.title ?? id
    }

    /// The layouts Keep layout can cycle through: Follow screen, the keepable layouts in list order, a free tree.
    var keepableLayoutIds: [String] {
        [LayoutSpec.followScreen] + layouts.filter(\.canBeKept).map(\.id) + [WindowModeSettings.freeLayout]
    }

    /// An engine command (`layout …`, `join-with`, `split`) changed the layout a workspace keeps: store it.
    func engineChose(_ layout: KeptLayout, for workspace: String) {
        guard unifiedActive else { return }
        switch layout {
        case .free: editSettings { $0.setUnifiedLayout(WindowModeSettings.freeLayout, for: workspace) }
        case .shaped(let recipe):
            guard let choice = recipe.layoutChoice else { return }
            editSettings { settings in
                settings.update(workspace) { $0.layoutStacked = choice.stacked }
                settings.setUnifiedLayout(choice.id, for: workspace)
            }
        }
        saveSettings()
        changed()
    }

    /// Mode and layout actions with the unified mode on. Nil when the action works as before (arranging once in
    /// a workspace that doesn't keep its layout, floating, slots, undo).
    func performUnified(_ action: ModeAction, workspace: String) async -> Outcome? {
        let keep = settings.keepLayout(for: workspace)
        switch action {
        case .keepLayout(let on): return setKeepLayout(on, for: workspace)
        case .setMode(let target): return setKeepLayout(target == .automatic, for: workspace)
        case .cycleMode, .toggleAutomaticOnDemand: return setKeepLayout(nil, for: workspace)
        case .promote:
            guard keep else { return Outcome(ok: false, message: tr("Turn on Keep layout first", "请先打开保持布局"), symbol: "lock") }
            return engine?.promoteFocusedWindow() == true
                ? Outcome(ok: true, message: tr("Main window", "主窗口"), symbol: "arrow.up.left")
                : Outcome(ok: false, message: tr("Only a tiled window that isn't main yet can become main",
                                                 "只有已平铺、还不是主窗口的窗口才能设为主窗口"), symbol: "arrow.up.left")
        case .nextLayout, .previousLayout:
            guard keep else { return nil }
            let ids = keepableLayoutIds
            let step = action == .nextLayout ? 1 : -1
            let current = ids.firstIndex(of: shownLayout(for: workspace)) ?? (step > 0 ? -1 : 0)
            return setKeptLayout(ids[((current + step) % ids.count + ids.count) % ids.count], for: workspace)
        case .applyLayout(let id):
            guard keep else { return nil }
            guard let id else { return Outcome(ok: true, message: keptLayoutTitle(settings.unifiedLayout(for: workspace)), symbol: "lock") }
            return setKeptLayout(id, for: workspace)
        case .flipOrientation:
            guard keep else { return nil }
            guard case .shaped(let recipe) = keptLayout(for: workspace) else {
                return Outcome(ok: false, message: tr("Free tiling has no direction", "自由平铺没有方向"), symbol: "arrow.left.arrow.right")
            }
            let bounds = await readWorkspace(workspace)?.bounds ?? .zero
            guard let flipped = recipe.flipped(portrait: bounds.height > bounds.width)?.layoutChoice else {
                return Outcome(ok: false, message: tr("This layout has no direction", "这个布局没有方向"), symbol: "arrow.left.arrow.right")
            }
            return setKeptLayout(flipped.id, stacked: flipped.stacked, for: workspace)
        case .allKeepLayout(let on):
            let names = workspaceNames()
            return setKeepLayoutForAll(on ?? (settings.keepLayoutEverywhere(names) == false), names: names)
        case .allLayout(let id):
            return setLayoutForAll(id, names: workspaceNames())
        case .restorePrevious:
            return restorePrevious()
        case .toggleFloating, .undoLayout, .moveSlot:
            return nil
        }
    }

    // MARK: All workspaces at once

    /// Keep layout on or off in every workspace and in new ones. Visible workspaces tile at once, hidden ones when
    /// they are shown; turning it off leaves windows where they are.
    func setKeepLayoutForAll(_ keep: Bool, names: [String]) -> Outcome {
        editSettings { $0.setKeepLayoutForAll(keep, names: names) }
        commit()
        return keep
            ? Outcome(ok: true, message: tr("All workspaces keep their layout", "所有工作区保持布局"), symbol: "lock")
            : Outcome(ok: true, message: tr("In all workspaces, windows stay where you put them",
                                            "所有工作区的窗口都留在你放的位置"), symbol: "lock.open")
    }

    /// One layout in every workspace and in new ones: kept where Keep layout is on, used by Arrange where it's off.
    func setLayoutForAll(_ id: String, names: [String]) -> Outcome {
        if id != WindowModeSettings.freeLayout, id != LayoutSpec.followScreen, layout(id) == nil {
            return Outcome(ok: false, message: tr("No such layout", "没有这个布局"), symbol: "questionmark")
        }
        editSettings { $0.setLayoutForAll(id, names: names) }
        commit()
        return Outcome(ok: true, message: tr("All workspaces: \(keptLayoutTitle(id))", "所有工作区：\(keptLayoutTitle(id))"),
                       symbol: "rectangle.3.group")
    }

    /// Puts every workspace back as it was before the last "all" action.
    func restorePrevious() -> Outcome {
        var restored = false
        editSettings { restored = $0.restorePrevious() }
        guard restored else {
            return Outcome(ok: false, message: tr("Nothing to restore", "没有可恢复的内容"), symbol: "arrow.uturn.backward")
        }
        commit()
        return Outcome(ok: true, message: tr("Workspaces restored", "已恢复各工作区"), symbol: "arrow.uturn.backward")
    }

    /// Puts back every workspace's state and the restore point, for Undo of the "all" actions and Restore.
    func restoreStates(_ states: WorkspaceStates, restorePoint: RestorePoint?) {
        editSettings {
            $0.states = states
            $0.restorePoint = restorePoint
        }
        commit()
    }
}
