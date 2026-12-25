import AppKit
#if INTEGRATED
import Common
#endif

// MARK: - Unified window mode: the host side

// With the unified window mode (hidden flag, see UnifiedMode.swift), each workspace either keeps its layout or
// doesn't. Keep layout on: the workspace tiles and the engine holds its tiling tree in the layout's shape
// (LayoutConform.swift), or a free tree. Off: windows float and are arranged once on request, like Arrange by
// layout without auto-snap. Snapping works in both.

/// Which way a workspace's layout runs: following the display, or fixed (and whether that is the display's own
/// direction, which one more ⇆ turns into following).
enum LayoutDirectionState: Equatable {
    case none
    case follows(stacked: Bool)
    case fixed(stacked: Bool, likeDisplay: Bool)
}

/// The layout a tiling workspace keeps, as the engine takes it.
enum KeptLayout: Equatable, Sendable {
    case free
    case shaped(LayoutRecipe)
    /// Columns on a strip wider than the display.
    case scrolling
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
        case .evenSplit: return (LayoutFamily.evenSplit, nil)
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
        if LayoutFamily.of(id)?.needsKeepLayout != true, LayoutFamily.virtualIds.contains(id) || layout(id) != nil { return id }
        if let own = settings.workspaces[workspace]?.layout, layout(own) != nil {
            return WindowModeSettings.choiceId(own, follows: settings.workspaces[workspace]?.followsDisplay)
        }
        let fallback = settings.newWorkspaceChoice
        return LayoutFamily.of(fallback)?.needsKeepLayout != true && (LayoutFamily.virtualIds.contains(fallback) || layout(fallback) != nil)
            ? fallback : LayoutSpec.followScreen
    }

    /// The choice the list shows: the stored one with its direction, or what `shownLayout` falls back to.
    func shownChoice(for workspace: String) -> LayoutChoice {
        let shown = shownLayout(for: workspace)
        let stored = settings.layoutChoice(for: workspace)
        return stored.id == shown ? stored : LayoutChoice(id: shown)
    }

    /// Which way the workspace's layout runs and whether that follows the display, for ⇆ and the list.
    func directionState(_ workspace: String) -> LayoutDirectionState {
        let portrait = isPortrait(workspace)
        let choice = shownChoice(for: workspace)
        guard let stacked = choice.isStacked(portrait: portrait), let follows = choice.followsDisplay else { return .none }
        return follows ? .follows(stacked: stacked) : .fixed(stacked: stacked, likeDisplay: stacked == portrait)
    }

    /// The layout a workspace keeps. A layout that can't be kept (or a missing custom layout) keeps a free tree.
    func keptLayout(for workspace: String) -> KeptLayout {
        let id = settings.unifiedLayout(for: workspace)
        if id == WindowModeSettings.freeLayout { return .free }
        if id == WindowModeSettings.scrollingLayout { return .scrolling }
        if id == LayoutSpec.followScreen { return .shaped(.followScreen) }
        if id == LayoutFamily.evenSplit { return .shaped(.evenSplit) }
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

    /// Chooses the layout a workspace keeps, including a free tree. The same layout keeps its direction; another
    /// one starts following the display, like a pick in the list.
    func setKeptLayout(_ id: String, for workspace: String) -> Outcome {
        let current = settings.layoutChoice(for: workspace)
        return setKeptChoice(current.id == id ? current : LayoutChoice(id: id), for: workspace)
    }

    /// Chooses the layout a workspace keeps and its direction.
    func setKeptChoice(_ choice: LayoutChoice, for workspace: String) -> Outcome {
        let id = choice.id
        if !LayoutFamily.virtualIds.contains(id) {
            guard let spec = layout(id) else { return Outcome(ok: false, message: tr("No such layout", "没有这个布局"), symbol: "questionmark") }
            guard spec.canBeKept else {
                return Outcome(ok: false, message: tr("This layout can only be arranged once", "这个布局只能排一次"),
                               symbol: spec.symbol)
            }
        }
        let portrait = isPortrait(workspace)
        editSettings { $0.setLayoutChoice(choice, for: workspace, portrait: portrait) }
        commit()
        return Outcome(ok: true, message: choiceTitle(choice), symbol: choiceSymbol(id))
    }

    func keptLayoutTitle(_ id: String) -> String {
        if LayoutFamily.virtualIds.contains(id) {
            return LayoutFamily.of(id)?.title ?? id
        }
        return layout(id)?.title ?? id
    }

    /// A choice's name for messages: the family for a following direction, else the layout with its direction.
    func choiceTitle(_ choice: LayoutChoice) -> String {
        let title = keptLayoutTitle(choice.id)
        guard LayoutSpec.directionIsStoredApart(choice.id), let stacked = choice.stacked else { return title }
        return title + " · " + (stacked ? L.stacked : L.sideBySide)
    }

    func choiceSymbol(_ id: String) -> String {
        switch id {
        case WindowModeSettings.freeLayout: return "square.grid.2x2"
        case LayoutSpec.followScreen: return "rectangle.leadinghalf.inset.filled"
        case LayoutFamily.evenSplit: return "rectangle.split.3x1"
        case WindowModeSettings.scrollingLayout: return "arrow.left.and.right.square"
        default: return layout(id)?.symbol ?? "rectangle.3.group"
        }
    }

    /// The list as Next and Previous layout step through it, the order the Panel shows: the six families, then
    /// the layouts under More. With Keep layout on, those it can keep; with it off, those Arrange can use.
    func cycleIds(keep: Bool) -> [String] {
        let families = LayoutFamily.allCases.filter { keep || !$0.needsKeepLayout }.map(\.id)
        let more = LayoutFamily.moreIds(keep ? layouts.filter(\.canBeKept) : layouts)
        return families + more
    }

    /// The layouts Keep layout can cycle through.
    var keepableLayoutIds: [String] { cycleIds(keep: true) }

    /// The layout to arrange once for a choice, on a display with these bounds.
    func spec(for choice: LayoutChoice, bounds: CGRect?) -> LayoutSpec? {
        let portrait = LayoutSpec.isPortrait(bounds)
        switch choice.id {
        case LayoutSpec.followScreen: return layout(LayoutSpec.followScreenLayout(bounds: bounds))
        case LayoutFamily.evenSplit: return layout(portrait ? "rows" : "columns")
        default: return layout(choice.id)?.with(stacked: choice.stacked ?? portrait)
        }
    }

    /// Arranges a workspace that doesn't keep its layout once, with a choice from the list, and stores the choice.
    func arrangeChoice(_ choice: LayoutChoice, workspace: String) async -> Outcome {
        if let family = choice.family, family.needsKeepLayout {
            return Outcome(ok: false, message: L.needsKeepLayout(family), symbol: choiceSymbol(choice.id))
        }
        let bounds = await readWorkspace(workspace)?.bounds
        guard let spec = spec(for: choice, bounds: bounds) else {
            return Outcome(ok: false, message: tr("Unknown layout \(choice.id)", "未知布局 \(choice.id)"), symbol: "questionmark")
        }
        // Only what the undo step restores (layout, direction, following) is stored, as `arrange` stores it: a
        // free tree, proportions and the older versions' tiling stay for when Keep layout is turned on again.
        let stored = WindowModeSettings.storedLayout(choice.id, portrait: LayoutSpec.isPortrait(bounds))
        let outcome = await arrange(workspace, layoutId: spec.id,
                                    stacked: LayoutSpec.mirroredKinds.contains(spec.kind) ? spec.stacked : nil,
                                    storing: { preference in
                                        preference.layout = stored
                                        preference.layoutStacked = LayoutSpec.directionIsStoredApart(choice.id) ? choice.stacked : nil
                                        preference.followsDisplay = choice.id == LayoutFamily.evenSplit ? true : nil
                                    })
        guard outcome.ok else { return outcome }
        return Outcome(ok: true, message: choiceTitle(choice), symbol: outcome.symbol)
    }

    /// An engine command (`layout …`, `join-with`, `split`) changed the layout a workspace keeps: store it.
    func engineChose(_ layout: KeptLayout, for workspace: String) {
        guard unifiedActive else { return }
        switch layout {
        case .scrolling: return // No engine command chooses it
        case .free: editSettings { $0.setUnifiedLayout(WindowModeSettings.freeLayout, for: workspace) }
        case .shaped(let recipe):
            guard let choice = recipe.layoutChoice else { return }
            let portrait = isPortrait(workspace)
            editSettings { $0.setLayoutChoice(LayoutChoice(id: choice.id, stacked: choice.stacked), for: workspace, portrait: portrait) }
        }
        saveSettings()
        changed()
    }

    /// Why an engine command (`join-with up`, `resize`, …) did nothing in a scrolling workspace. The reasons are the
    /// raw values of the engine's `WorkspaceMenuStripRefusal`.
    static func stripRefusal(_ reason: String) -> Outcome {
        let message = switch reason {
        case "joins-sideways": tr("Windows join to the left or right here", "这里只能向左或向右叠放窗口")
        case "too-tall": tr("These windows don't fit on top of each other", "这些窗口叠在一起放不下")
        case "no-direction": tr("Scrolling always runs side by side", "卷轴总是左右排")
        case "only-stacks-have-heights": tr("Only stacked windows can change height", "只有上下叠放的窗口能改高度")
        case "smallest": tr("The window doesn't get smaller", "窗口不能再小了")
        case "largest": tr("The window doesn't get larger", "窗口不能再大了")
        default: tr("Not available", "不可用")
        }
        return Outcome(ok: false, message: message, symbol: "arrow.left.and.right.square")
    }

    /// Mode and layout actions with the unified mode on. Nil when the action works as before (arranging once in
    /// a workspace that doesn't keep its layout, floating, slots, undo).
    func performUnified(_ action: ModeAction, workspace: String) async -> Outcome? {
        let keep = settings.keepLayout(for: workspace)
        switch action {
        case .keepLayout(let on): return setKeepLayout(on, for: workspace)
        case .setMode(let target): return setKeepLayout(target == .automatic, for: workspace)
        case .cycleMode, .toggleAutomaticOnDemand: return setKeepLayout(nil, for: workspace)
        case .strip(let action):
            guard engine?.scrolls(workspace) == true else {
                return Outcome(ok: false, message: tr("Only in a scrolling workspace", "只能在用卷轴的工作区里用"), symbol: action.symbol)
            }
            // What it did shows in the workspace itself.
            return engine?.runStripAction(action, workspace: workspace) == true
                ? Outcome(ok: true, message: "", symbol: action.symbol)
                : Outcome(ok: false, message: tr("No windows here", "这里没有窗口"), symbol: action.symbol)
        case .promote:
            if engine?.scrolls(workspace) == true {
                return Outcome(ok: false, message: tr("A scrolling workspace has no main window", "卷轴没有主窗口"), symbol: "arrow.up.left")
            }
            guard keep else { return Outcome(ok: false, message: tr("Turn on Keep layout first", "请先打开保持布局"), symbol: "lock") }
            return engine?.promoteFocusedWindow() == true
                ? Outcome(ok: true, message: tr("Main window", "主窗口"), symbol: "arrow.up.left")
                : Outcome(ok: false, message: tr("Only a tiled window that isn't main yet can become main",
                                                 "只有已平铺、还不是主窗口的窗口才能设为主窗口"), symbol: "arrow.up.left")
        case .nextLayout, .previousLayout:
            // Steps through the list the Panel shows; a fixed direction counts as its family.
            let ids = cycleIds(keep: keep)
            let step = action == .nextLayout ? 1 : -1
            let shown = shownLayout(for: workspace)
            let current = ids.firstIndex(of: LayoutFamily.of(shown)?.id ?? shown) ?? (step > 0 ? -1 : 0)
            let id = ids[((current + step) % ids.count + ids.count) % ids.count]
            return keep ? setKeptLayout(id, for: workspace) : await arrangeChoice(LayoutChoice(id: id), workspace: workspace)
        case .applyLayout(let id):
            guard keep else {
                // "Arrange now" (no id) arranges with the stored choice, as before.
                guard let id else { return nil }
                let current = settings.layoutChoice(for: workspace)
                return await arrangeChoice(current.id == id ? current : LayoutChoice(id: id), workspace: workspace)
            }
            guard let id else { return Outcome(ok: true, message: keptLayoutTitle(settings.unifiedLayout(for: workspace)), symbol: "lock") }
            return setKeptLayout(id, for: workspace)
        case .flipOrientation:
            if engine?.scrolls(workspace) == true { return Self.stripRefusal("no-direction") }
            if keep, keptLayout(for: workspace) == .free {
                return Outcome(ok: false, message: tr("Free tiling has no direction", "自由平铺没有方向"), symbol: "arrow.left.arrow.right")
            }
            // A layout that can't be kept shows as Free tiling; with Keep layout off it is arranged as shown.
            let bounds = await readWorkspace(workspace)?.bounds
            let current = settings.layoutChoice(for: workspace)
            let shown = shownLayout(for: workspace)
            let choice = shown == current.id ? current : LayoutChoice(id: shown)
            guard let turned = choice.turned(portrait: LayoutSpec.isPortrait(bounds)) else {
                // Maximize all, Cascade and custom layouts have no direction. Like the dimmed ⇆, ⌥\ does nothing.
                return Outcome(ok: false, message: keep ? L.layoutHasNoDirection : "", symbol: "arrow.left.arrow.right")
            }
            return keep ? setKeptChoice(turned, for: workspace) : await arrangeChoice(turned, workspace: workspace)
        case .allKeepLayout(let on):
            let names = workspaceNames()
            return setKeepLayoutForAll(on ?? (settings.keepLayoutEverywhere(names) == false), names: names)
        case .allLayout(let id, let stacked):
            return setLayoutForAll(id, stacked: stacked, names: workspaceNames())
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
            ? Outcome(ok: true, message: ModeAction.allKeepLayout(true).title, symbol: "lock")
            : Outcome(ok: true, message: ModeAction.allKeepLayout(false).title, symbol: "lock.open")
    }

    /// One layout in every workspace and in new ones, in the same direction: kept where Keep layout is on, used by
    /// Arrange where it's off.
    func setLayoutForAll(_ id: String, stacked: Bool? = nil, names: [String]) -> Outcome {
        if !LayoutFamily.virtualIds.contains(id), layout(id) == nil {
            return Outcome(ok: false, message: tr("No such layout", "没有这个布局"), symbol: "questionmark")
        }
        editSettings { $0.setLayoutForAll(id, stacked: stacked, names: names, portrait: isPortrait) }
        commit()
        let title = choiceTitle(LayoutChoice(id: id, stacked: stacked))
        return Outcome(ok: true, message: tr("All workspaces: \(title)", "所有工作区：\(title)"), symbol: "rectangle.3.group")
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
