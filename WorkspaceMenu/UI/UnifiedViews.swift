import SwiftUI

// MARK: - Unified window mode in the panel and the Inspector

// With the unified window mode (hidden flag, UnifiedMode.swift) a workspace has one switch, Keep layout, and one
// list of layouts for both states. These views replace the three-behaviour picker where it was shown; with the
// flag off nothing here is used.

extension L {
    static var keepLayout: String { tr("Keep layout", "保持布局") }
    static var freeTiling: String { tr("Free tiling", "自由平铺") }
    static var keepLayoutOnSummary: String {
        tr("Windows tile into the layout and keep it as they open, close or move.",
           "窗口平铺进布局，开关或移动窗口时一直保持。")
    }
    static var keepLayoutOffSummary: String {
        tr("Windows stay where you put them. Pick a layout to arrange them once; dragging snaps.",
           "窗口留在你放的位置。点布局排一次；拖动可吸附。")
    }
    static var freeTilingNeedsKeepLayout: String {
        tr("Free tiling needs Keep layout. Turn it on to tile freely.", "自由平铺需要打开保持布局。")
    }
    static func needsKeepLayout(_ family: LayoutFamily) -> String {
        family == .scrolling ? tr("Scrolling needs Keep layout. Turn it on first.", "卷轴需要打开保持布局。") : freeTilingNeedsKeepLayout
    }
    static var onlyArrangedOnce: String { tr("This layout can only be arranged once", "这个布局只能排一次") }

    /// "Side by side (follows the screen)", "Stacked (fixed)".
    static func directionState(_ state: LayoutDirectionState) -> String {
        switch state {
        case .none: return layoutHasNoDirection
        case .follows(let stacked):
            return stacked ? tr("Stacked (follows the screen)", "上下排（随屏幕方向）")
                : tr("Side by side (follows the screen)", "左右排（随屏幕方向）")
        case .fixed(let stacked, _):
            return stacked ? tr("Stacked (fixed)", "上下排（固定）") : tr("Side by side (fixed)", "左右排（固定）")
        }
    }

    /// The direction line's button: what a press does, the same as ⌥\ (`LayoutRecipe.turned`). Following the screen,
    /// it fixes the other direction. Fixed the other way from the screen, it follows the screen again. Fixed the same
    /// way as the screen, it fixes the other direction (a second press then follows the screen).
    static func flipButton(_ state: LayoutDirectionState) -> String {
        switch state {
        case .none: return ""
        case .follows(let stacked), .fixed(let stacked, true):
            return stacked ? tr("Change to side by side", "改成左右排") : tr("Change to stacked", "改成上下排")
        case .fixed(_, false): return tr("Follow the screen again", "改回跟随屏幕")
        }
    }

    /// The button's tooltip: what follows after the press.
    static func flipHelp(_ state: LayoutDirectionState) -> String {
        switch state {
        case .none: return layoutHasNoDirection
        case .follows:
            return tr("Fixes the other direction. It stays that way on any screen until you follow the screen again.",
                      "固定成另一个方向，换到哪块屏都不变，直到你改回跟随屏幕。")
        case .fixed(_, true):
            return tr("Fixes the other direction. Pressing again then follows the screen.",
                      "固定成另一个方向。之后再按一次就跟随屏幕。")
        case .fixed(_, false):
            return tr("Runs the way the screen does: side by side on landscape screens, stacked on portrait ones.",
                      "按屏幕方向排：横屏左右排，竖屏上下排。")
        }
    }

    static func keepLayoutTitle(_ keep: Bool) -> String { keep ? keepLayout : tr("Free placement", "自由摆放") }

    static func keepLayoutChanged(_ workspace: String, _ keep: Bool) -> String {
        keep ? tr("Workspace \(workspace) keeps its layout", "工作区 \(workspace) 保持布局")
            : tr("Windows on workspace \(workspace) stay where you put them", "工作区 \(workspace) 的窗口留在你放的位置")
    }

    static func layoutChoicesCaption(_ workspace: String) -> String {
        tr("For the current workspace, \(workspace). The direction follows the screen until you change it.",
           "用于当前工作区 \(workspace)。方向随屏幕，直到你改成另一个方向。")
    }

    static var allWorkspacesLabel: String { tr("All workspaces:", "所有工作区：") }
    static var keepAll: String { tr("Keep layout in all", "都保持布局") }
    static var keepNone: String { tr("Keep none", "都不保持") }
    static var useLayoutForAll: String { tr("Use this layout", "都用这个布局") }
    static var restorePrevious: String { tr("Restore previous", "恢复之前") }
    static var keepAllHelp: String { tr("Keep the layout in every workspace", "所有工作区都保持布局") }
    static var keepNoneHelp: String {
        tr("Stop keeping the layout in every workspace; windows stay where they are", "所有工作区都不再保持布局，窗口留在原处")
    }
    static func useLayoutForAllHelp(_ title: String, keepable: Bool = true) -> String {
        keepable ? tr("Use \(title) in every workspace", "所有工作区都用\(title)")
            : tr("Use \(title) in every workspace. It can only be arranged once, so workspaces that keep their layout keep a free tiling tree.",
                 "所有工作区都用\(title)。它只能排一次，所以保持布局的工作区会保持自由平铺。")
    }
    static var panelHint: String {
        tr("Drag a window onto a workspace to move it · right-click for more", "把窗口拖到工作区上就能移过去 · 右键有更多操作")
    }
    static var dragWorkspaceHint: String {
        tr("Drag onto another display to open it there", "拖到另一块屏上，就在那块屏上打开")
    }
    static func goesBack(to display: String) -> String {
        tr("Goes back to \(display) when it is connected", "接上 \(display) 后自动回去")
    }
    /// The end of the selected workspace's title: where it is shown.
    static func workspaceStatus(_ space: Workspace) -> String {
        space.focus ? tr("current", "当前") : space.visible ? tr("shown", "显示中") : tr("hidden", "未显示")
    }
    static var restorePreviousHelp: String {
        tr("Put every workspace back as it was before the last change to all", "把各工作区恢复到上次改全部之前的样子")
    }
}

extension AppModel {
    /// Whether the unified window mode is on: built-in tiling, the hidden flag and migrated settings.
    var unified: Bool { integrated && modes?.unifiedActive == true }

    func keepLayout(_ workspace: String) -> Bool { modes?.settings.keepLayout(for: workspace) ?? false }

    /// The layout id the unified list shows as chosen (`WindowModeSettings.freeLayout` for a free tree): what the
    /// engine keeps, or what arranging once uses (`WindowModeController.shownLayout`).
    func unifiedLayout(_ workspace: String) -> String? { modes?.shownLayout(for: workspace) }

    /// The name of the layout a workspace keeps ("Main window"), or nil when it doesn't keep one.
    func keptLayoutName(_ workspace: String) -> String? {
        guard keepLayout(workspace), let id = unifiedLayout(workspace) else { return nil }
        return LayoutFamily.of(id)?.title ?? modes?.layout(id)?.title ?? id
    }

    /// The last line of a workspace card in the main window: the layout it keeps, after a lock, or "Free placement".
    func workspaceCardLine(_ workspace: String) -> String {
        keptLayoutName(workspace) ?? L.keepLayoutTitle(false)
    }

    /// The workspaces an "all" action changes: the ones that exist now (stored ones are added by the settings).
    var allWorkspaceNames: [String] { spaces.map(\.name) }

    /// Whether every workspace keeps its layout (true), none does (false), or some do (nil).
    var keepLayoutEverywhere: Bool? { modes?.settings.keepLayoutEverywhere(allWorkspaceNames) }

    func usesLayoutEverywhere(_ choice: LayoutChoice) -> Bool {
        modes?.settings.usesLayoutEverywhere(choice.id, stacked: choice.stacked, allWorkspaceNames) ?? true
    }

    var canRestorePrevious: Bool { modes?.settings.canRestore ?? false }

    /// Turns Keep layout on or off. A running workspace goes through the window behaviour action, which reports it
    /// with Undo; another one is only stored.
    func setKeepLayout(_ keep: Bool, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        if isRunning(workspace), connection == .online {
            return perform(.windowMode(.keepLayout(keep), workspace: workspace))
        }
        let previous = modes.settings.workspaces[workspace]
        let suffix = stageManagerSuffix { modes.storeKeepLayout(keep, for: workspace) }
        feedback.post(L.keepLayoutChanged(workspace, keep) + suffix, symbol: keep ? "lock" : "lock.open",
                      kind: .success, undo: { [weak self] in self?.modes?.restoreChoice(previous, for: workspace) })
    }

    /// An action that changes every workspace: through the engine while it runs, which tiles or frees the windows
    /// at once; otherwise only stored. Both report it with Undo.
    func performForAll(_ action: ModeAction) {
        guard let modes else { return needsBuiltIn() }
        if connection == .online { return perform(.windowMode(action, workspace: nil)) }
        let previous = (modes.settings.states, modes.settings.restorePoint)
        var outcome: WindowModeController.Outcome?
        let suffix = stageManagerSuffix { outcome = modes.storeForAll(action, names: allWorkspaceNames) }
        guard let outcome else { return }
        feedback.post(outcome.message + (outcome.ok ? suffix : ""), symbol: outcome.symbol,
                      kind: outcome.ok ? .success : .warning,
                      undo: outcome.ok ? { [weak self] in self?.modes?.restoreStates(previous.0, restorePoint: previous.1) } : nil)
    }

    /// Picks a layout from the unified list: kept when Keep layout is on, arranged once when it is off. A
    /// workspace that isn't running only stores the pick.
    func chooseUnifiedLayout(_ id: String, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        if isRunning(workspace), connection == .online {
            return perform(.windowMode(.applyLayout(id), workspace: workspace))
        }
        let keep = keepLayout(workspace)
        if !keep, let family = LayoutFamily.of(id), family.needsKeepLayout {
            feedback.post(L.needsKeepLayout(family), symbol: modes.choiceSymbol(id), kind: .warning)
            return
        }
        // Only stored: kept the next time the workspace runs, or used by Arrange.
        let previous = modes.settings.workspaces[workspace]
        let outcome = keep ? modes.setKeptLayout(id, for: workspace) : modes.storeLayout(id, for: workspace)
        feedback.post(outcome.message, symbol: outcome.symbol, kind: outcome.ok ? .success : .warning,
                      undo: outcome.ok ? { [weak self] in self?.modes?.restoreChoice(previous, for: workspace) } : nil)
    }
}

extension WindowModeController {
    /// Stores Keep layout for a workspace without arranging anything.
    func storeKeepLayout(_ keep: Bool, for workspace: String) {
        editSettings { $0.setKeepLayout(keep, for: workspace) }
        commit()
    }

    /// Stores the layout of a workspace that doesn't keep its layout without arranging it. The same layout keeps
    /// its direction.
    func storeLayout(_ id: String, for workspace: String) -> Outcome {
        guard LayoutFamily.virtualIds.contains(id) || layout(id) != nil else {
            return Outcome(ok: false, message: tr("No such layout", "没有这个布局"), symbol: "questionmark")
        }
        let current = settings.layoutChoice(for: workspace)
        let choice = current.id == id ? current : LayoutChoice(id: id)
        editSettings { $0.setLayoutChoice(choice, for: workspace, portrait: isPortrait(workspace)) }
        commit()
        return Outcome(ok: true, message: L.layoutChosen(workspace, choiceTitle(choice)), symbol: choiceSymbol(id))
    }

    /// Stores an "all" action while the engine isn't running. Nil for other actions.
    func storeForAll(_ action: ModeAction, names: [String]) -> Outcome? {
        switch action {
        case .allKeepLayout(let on):
            return setKeepLayoutForAll(on ?? (settings.keepLayoutEverywhere(names) == false), names: names)
        case .allLayout(let id, let stacked): return setLayoutForAll(id, stacked: stacked, names: names)
        case .restorePrevious: return restorePrevious()
        default: return nil
        }
    }
}

/// One cell of the layout list.
enum LayoutCell: Equatable {
    case family(LayoutFamily, chosen: Bool, dimmed: Bool)
    /// More, showing the layout under it that is in use, if any.
    case more(inUse: String?, open: Bool)
    case layout(String, chosen: Bool, dimmed: Bool)
    /// Opens Settings › Layouts to make one.
    case custom
}

/// The list everywhere a layout is chosen (the panel, the Inspector, Settings › Layouts): the six families and
/// More in one row, and under it, once More is opened, Maximize all, Cascade, custom layouts and Custom…. A layout
/// under More that is in use shows in More's place while it is closed, so it is visible without opening it. Every
/// row fills the width; a short row under More spreads its cells, the size of those above, evenly over it.
struct LayoutChoices: View {
    @ObservedObject var model: AppModel
    let workspace: String
    var onHover: ((String?) -> Void)? = nil
    /// Opens Settings › Layouts from the last cell under More; nil leaves the cell out (on that page itself).
    var onCustom: (() -> Void)? = nil
    /// Where More's state lives, such as the Panel's, which closes it with the Panel; nil keeps it here.
    var moreOpen: Binding<Bool>? = nil

    static let perRow = 7
    @State private var ownMoreOpen = false
    private var opened: Binding<Bool> { moreOpen ?? $ownMoreOpen }

    /// The cells: the first row, then what More holds while open. `shown` is the layout the list shows as chosen
    /// (`WindowModeController.shownLayout`).
    static func cells(shown: String?, keep: Bool, more: [String], keepable: Set<String>, open: Bool, custom: Bool = true)
        -> (row: [LayoutCell], more: [LayoutCell]) {
        let family = shown.flatMap(LayoutFamily.of)
        let row = LayoutFamily.allCases.map { item in
            LayoutCell.family(item, chosen: family == item, dimmed: item.needsKeepLayout && !keep)
        } + [.more(inUse: family == nil && !open ? shown : nil, open: open)]
        let moreCells = open ? more.map { id in
            LayoutCell.layout(id, chosen: shown == id, dimmed: keep && !keepable.contains(id))
        } + (custom ? [.custom] : []) : []
        return (row, moreCells)
    }

    var body: some View {
        let modes = model.modes
        let layouts = modes?.layouts ?? LayoutSpec.builtIn
        let cells = Self.cells(shown: model.unifiedLayout(workspace), keep: model.keepLayout(workspace),
                               more: LayoutFamily.moreIds(layouts), keepable: Set(layouts.filter(\.canBeKept).map(\.id)),
                               open: opened.wrappedValue, custom: onCustom != nil)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            FillRowsLayout(perRow: Self.perRow) {
                ForEach(Array(cells.row.enumerated()), id: \.offset) { _, cell in self.cell(cell) }
            }
            if !cells.more.isEmpty {
                FillRowsLayout(perRow: Self.perRow, sameSize: true) {
                    ForEach(Array(cells.more.enumerated()), id: \.offset) { _, cell in self.cell(cell) }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: workspace) { _, _ in opened.wrappedValue = false }
    }

    @ViewBuilder
    private func cell(_ cell: LayoutCell) -> some View {
        switch cell {
        case .family(let family, let chosen, let dimmed):
            let reason = dimmed ? L.needsKeepLayout(family) : nil
            LayoutThumb(kind: drawing(family), chosen: chosen, dimmed: dimmed, reason: reason, title: family.title,
                        narrowTitle: family.narrowTitle, elastic: true, onHover: { onHover?($0 ? (reason ?? help(family)) : nil) }) {
                choose(family)
            }
        case .more(let inUse, let open):
            let spec = inUse.flatMap { model.modes?.layout($0) }
            let badge = open ? "chevron.up" : "chevron.down"
            LayoutThumb(kind: spec.map { .spec($0) } ?? .symbol("ellipsis"), chosen: spec != nil,
                        title: spec?.title ?? LayoutFamily.moreTitle, elastic: true, badge: badge,
                        onHover: { onHover?($0 ? LayoutFamily.moreHelp : nil) }) {
                withDSAnimation(DS.Motion.quick) { opened.wrappedValue.toggle() }
            }
            .accessibilityHint(LayoutFamily.moreHelp)
        case .layout(let id, let chosen, let dimmed):
            if let spec = model.modes?.layout(id) {
                LayoutThumb(kind: .spec(spec), chosen: chosen, dimmed: dimmed, reason: dimmed ? L.onlyArrangedOnce : nil,
                            elastic: true, onHover: { onHover?($0 ? (dimmed ? L.onlyArrangedOnce : spec.title) : nil) }) {
                    model.chooseUnifiedLayout(id, workspace)
                }
            }
        case .custom:
            LayoutThumb(kind: .symbol("plus"), title: tr("Custom…", "自定义…"), elastic: true,
                        onHover: { onHover?($0 ? tr("Make your own layouts in Settings › Layouts", "在设置 › 布局里自定义布局") : nil) },
                        action: { onCustom?() })
        }
    }

    /// A family drawn in the direction it would have here: the workspace's own for its family, else the display's.
    private func drawing(_ family: LayoutFamily) -> LayoutThumb.Kind {
        guard let modes = model.modes else { return .free }
        let choice = modes.settings.layoutChoice(for: workspace)
        let portrait = modes.isPortrait(workspace)
        let stacked = choice.family == family ? (choice.isStacked(portrait: portrait) ?? portrait) : portrait
        switch family {
        case .free: return .free
        case .scrolling: return .scrolling
        case .main, .even:
            return modes.layout(family.id(stacked: stacked)).map { .spec($0) } ?? .free
        case .grid, .centered:
            return modes.layout(family.id).map { .spec($0.with(stacked: stacked)) } ?? .free
        }
    }

    private func help(_ family: LayoutFamily) -> String {
        guard family.hasDirection, let modes = model.modes,
              modes.settings.layoutChoice(for: workspace).family == family else { return family.help }
        return family.help + " · " + L.directionState(modes.directionState(workspace))
    }

    /// The workspace's own family keeps its direction; another one starts following the display.
    private func choose(_ family: LayoutFamily) {
        let shown = model.unifiedLayout(workspace)
        let id = shown.flatMap(LayoutFamily.of) == family ? shown ?? family.id : family.id
        model.chooseUnifiedLayout(id, workspace)
    }
}

/// The panel's selected-workspace section with the unified mode: Keep layout, the "all" actions next to it, and the
/// layouts (`LayoutChoices`).
struct KeepLayoutSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String

    var body: some View {
        let keep = model.keepLayout(workspace)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: keep ? "lock.fill" : "lock.open").font(.system(size: DS.Icon.caption))
                    .foregroundStyle(keep ? DS.text : DS.textMuted).accessibilityHidden(true)
                Text(L.keepLayout).dsBody()
                Spacer(minLength: DS.Space.s)
                Toggle(L.keepLayout, isOn: Binding(get: { keep }, set: { model.setKeepLayout($0, workspace) }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            .help(keep ? L.keepLayoutOnSummary : L.keepLayoutOffSummary)
            AllWorkspacesLine(model: model, layout: model.modes?.shownChoice(for: workspace))
            LayoutChoices(model: model, workspace: workspace, onCustom: { state.perform(.showWindow(.layouts)) },
                          moreOpen: $state.moreLayoutsOpen)
        }
    }
}

/// "All workspaces: Keep all · Keep none · Use this layout · Restore previous", each shown only when it would change
/// something. One line, or two when it doesn't fit. `layout` is the selected workspace's layout and direction,
/// offered for all.
struct AllWorkspacesLine: View {
    @ObservedObject var model: AppModel
    var layout: LayoutChoice?

    var body: some View {
        let links = self.links
        if !links.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) {
                    label
                    ForEach(links, id: \.title) { link($0) }
                }
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    label
                    HStack(spacing: DS.Space.s) { ForEach(links, id: \.title) { link($0) } }
                }
            }
        }
    }

    private var label: some View {
        Text(L.allWorkspacesLabel).font(DS.Font.caption).foregroundStyle(DS.textMuted).lineLimit(1).fixedSize()
    }

    private struct Link {
        let title: String
        let help: String
        let action: ModeAction
    }

    private var links: [Link] {
        let everywhere = model.keepLayoutEverywhere
        var links: [Link] = []
        if everywhere != true { links.append(Link(title: L.keepAll, help: L.keepAllHelp, action: .allKeepLayout(true))) }
        if everywhere != false { links.append(Link(title: L.keepNone, help: L.keepNoneHelp, action: .allKeepLayout(false))) }
        if let layout, !model.usesLayoutEverywhere(layout) {
            let title = model.modes?.choiceTitle(layout) ?? layout.id
            let keepable = LayoutFamily.virtualIds.contains(layout.id) || model.modes?.layout(layout.id)?.canBeKept != false
            links.append(Link(title: L.useLayoutForAll, help: L.useLayoutForAllHelp(title, keepable: keepable),
                              action: .allLayout(layout.id, stacked: layout.stacked)))
        }
        if model.canRestorePrevious {
            links.append(Link(title: L.restorePrevious, help: L.restorePreviousHelp, action: .restorePrevious))
        }
        return links
    }

    private func link(_ link: Link) -> some View {
        TextLink(link.title, help: link.help) { model.performForAll(link.action) }.fixedSize()
    }
}
