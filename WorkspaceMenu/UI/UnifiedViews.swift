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
    static var onlyArrangedOnce: String { tr("This layout can only be arranged once", "这个布局只能排一次") }

    static func keepLayoutTitle(_ keep: Bool) -> String { keep ? keepLayout : tr("Free placement", "自由摆放") }

    static func keepLayoutChanged(_ workspace: String, _ keep: Bool) -> String {
        keep ? tr("Workspace \(workspace) keeps its layout", "工作区 \(workspace) 保持布局")
            : tr("Windows on workspace \(workspace) stay where you put them", "工作区 \(workspace) 的窗口留在你放的位置")
    }

    static var allWorkspacesLabel: String { tr("All workspaces:", "所有工作区：") }
    static var keepAll: String { tr("Keep all", "全部保持") }
    static var keepNone: String { tr("Keep none", "全部不保持") }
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

    /// The workspaces an "all" action changes: the ones that exist now (stored ones are added by the settings).
    var allWorkspaceNames: [String] { spaces.map(\.name) }

    /// Whether every workspace keeps its layout (true), none does (false), or some do (nil).
    var keepLayoutEverywhere: Bool? { modes?.settings.keepLayoutEverywhere(allWorkspaceNames) }

    func usesLayoutEverywhere(_ id: String) -> Bool {
        modes?.settings.usesLayoutEverywhere(id, allWorkspaceNames) ?? true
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
        if keepLayout(workspace) {
            let previous = modes.settings.workspaces[workspace]
            let outcome = modes.setKeptLayout(id, for: workspace)
            feedback.post(outcome.message, symbol: outcome.symbol, kind: outcome.ok ? .success : .warning,
                          undo: outcome.ok ? { [weak self] in self?.modes?.restoreChoice(previous, for: workspace) } : nil)
        } else if id != WindowModeSettings.freeLayout {
            setPreferredLayout(id, workspace)
        }
    }
}

extension WindowModeController {
    /// Stores Keep layout for a workspace without arranging anything.
    func storeKeepLayout(_ keep: Bool, for workspace: String) {
        editSettings { $0.setKeepLayout(keep, for: workspace) }
        commit()
    }

    /// Stores an "all" action while the engine isn't running. Nil for other actions.
    func storeForAll(_ action: ModeAction, names: [String]) -> Outcome? {
        switch action {
        case .allKeepLayout(let on):
            return setKeepLayoutForAll(on ?? (settings.keepLayoutEverywhere(names) == false), names: names)
        case .allLayout(let id): return setLayoutForAll(id, names: names)
        case .restorePrevious: return restorePrevious()
        default: return nil
        }
    }
}

/// The unified list as thumbnails: Follow screen, every layout, and Free tiling while Keep layout is on. Layouts
/// that can't be kept are dimmed while it is on and go last; clicking one says why. `limit` caps the cells (the
/// panel's two rows), always keeping Follow screen, Free tiling and the chosen layout.
struct UnifiedLayoutCells: View {
    @ObservedObject var model: AppModel
    let workspace: String
    var limit: Int? = nil
    var onHover: ((String?) -> Void)? = nil

    static func ids(layouts: [String], keepable: Set<String>, keep: Bool, chosen: String?, limit: Int?) -> [String] {
        let first = [LayoutSpec.followScreen]
        let last = keep ? [WindowModeSettings.freeLayout] : []
        var middle = keep ? layouts.filter(keepable.contains) + layouts.filter { !keepable.contains($0) } : layouts
        if let limit {
            let room = max(0, limit - first.count - last.count)
            let shown = Array(middle.prefix(room))
            if let chosen, room > 0, middle.contains(chosen), !shown.contains(chosen) {
                middle = Array(shown.dropLast()) + [chosen]
            } else {
                middle = shown
            }
        }
        return first + middle + last
    }

    var body: some View {
        let modes = model.modes
        let keep = model.keepLayout(workspace)
        let chosen = model.unifiedLayout(workspace)
        let stacked = modes?.layoutStacked(workspace) ?? false
        let layouts = modes?.layouts ?? []
        let ids = Self.ids(layouts: layouts.map(\.id), keepable: Set(layouts.filter(\.canBeKept).map(\.id)), keep: keep,
                           chosen: chosen, limit: limit)
        ForEach(ids, id: \.self) { id in
            if id == WindowModeSettings.freeLayout {
                LayoutThumb(kind: .free, chosen: chosen == id, showsTitle: limit != nil,
                            onHover: { onHover?($0 ? L.freeTiling : nil) }) {
                    model.chooseUnifiedLayout(id, workspace)
                }
            } else if id == LayoutSpec.followScreen, let modes {
                LayoutThumb(kind: .followScreen(modes.followScreenSpec(workspace)), chosen: chosen == id,
                            showsTitle: limit != nil,
                            onHover: { onHover?($0 ? LayoutSpec.followScreenTitle : nil) }) {
                    model.chooseUnifiedLayout(id, workspace)
                }
            } else if let spec = modes?.layout(id) {
                let dimmed = keep && !spec.canBeKept
                LayoutThumb(kind: .spec(spec.with(stacked: stacked)), chosen: chosen == id, showsTitle: limit != nil,
                            dimmed: dimmed, reason: dimmed ? L.onlyArrangedOnce : nil,
                            onHover: { onHover?($0 ? (dimmed ? L.onlyArrangedOnce : spec.title) : nil) }) {
                    model.chooseUnifiedLayout(id, workspace)
                }
            }
        }
    }
}

extension WindowModeController {
    /// The layout Follow screen uses on the workspace's last known display.
    func followScreenSpec(_ workspace: String) -> LayoutSpec {
        let bounds = knownBounds[workspace]
        let spec = layout(LayoutSpec.followScreenLayout(bounds: bounds)) ?? LayoutSpec.builtIn[0]
        return spec.with(stacked: LayoutSpec.isPortrait(bounds))
    }
}

/// The panel's selected-workspace section with the unified mode: Keep layout, the "all" actions next to it, and the
/// layouts (at most two rows, the last cell opening Layouts).
struct KeepLayoutSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String

    static let columns = 5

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
            AllWorkspacesLine(model: model, layout: model.unifiedLayout(workspace))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: DS.Space.xs), count: Self.columns),
                      alignment: .leading, spacing: DS.Space.s) {
                UnifiedLayoutCells(model: model, workspace: workspace, limit: 2 * Self.columns - 1)
                Button { state.perform(.showWindow(.layouts)) } label: {
                    VStack(spacing: DS.Space.xxs) {
                        Image(systemName: "plus.square.dashed").font(.system(size: 18)).foregroundStyle(DS.textMuted)
                            .frame(width: 44, height: 28)
                        Text(tr("Custom…", "自定义…")).font(DS.Font.caption).foregroundStyle(DS.textMuted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Make your own layouts in Settings › Layouts", "在设置 › 布局里自定义布局"))
            }
        }
    }
}

/// "All workspaces: Keep all · Keep none · Use this layout · Restore previous", each shown only when it would change
/// something. One line, or two when it doesn't fit. `layout` is the selected workspace's layout, offered for all.
struct AllWorkspacesLine: View {
    @ObservedObject var model: AppModel
    var layout: String?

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
            let title = model.modes?.keptLayoutTitle(layout) ?? layout
            let keepable = layout == LayoutSpec.followScreen || layout == WindowModeSettings.freeLayout
                || model.modes?.layout(layout)?.canBeKept != false
            links.append(Link(title: L.useLayoutForAll, help: L.useLayoutForAllHelp(title, keepable: keepable),
                              action: .allLayout(layout)))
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
