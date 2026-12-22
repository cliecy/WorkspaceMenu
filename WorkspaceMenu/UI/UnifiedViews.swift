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

    /// "Keep layout · Main and stack", with "(default)" when the workspace follows the default.
    static func keepLayoutTitle(_ keep: Bool) -> String { keep ? keepLayout : tr("Free placement", "自由摆放") }

    static func keepLayoutFollowLine(stored: Bool?, default keep: Bool) -> String {
        stored == nil ? tr("Follows the default: \(keepLayoutTitle(keep))", "跟随默认：\(keepLayoutTitle(keep))") : setForWorkspace
    }

    static func keepLayoutChanged(_ workspace: String, _ keep: Bool) -> String {
        keep ? tr("Workspace \(workspace) keeps its layout", "工作区 \(workspace) 保持布局")
            : tr("Windows on workspace \(workspace) stay where you put them", "工作区 \(workspace) 的窗口留在你放的位置")
    }

    static func keepLayoutDefaultChanged(_ keep: Bool) -> String {
        keep ? tr("Workspaces keep their layout by default", "工作区默认保持布局")
            : tr("By default, windows stay where you put them", "默认窗口留在你放的位置")
    }
}

extension AppModel {
    /// Whether the unified window mode is on: built-in tiling, the hidden flag and migrated settings.
    var unified: Bool { integrated && modes?.unifiedActive == true }

    func keepLayout(_ workspace: String) -> Bool { modes?.settings.keepLayout(for: workspace) ?? false }

    /// The workspace's own Keep layout choice, nil when it follows the default.
    func storedKeepLayout(_ workspace: String) -> Bool? { modes?.settings.workspaces[workspace]?.keepLayout }

    var defaultKeepLayout: Bool { modes?.settings.defaultKeepLayout ?? false }

    func keepLayoutFollowLine(_ workspace: String) -> String {
        L.keepLayoutFollowLine(stored: storedKeepLayout(workspace), default: defaultKeepLayout)
    }

    /// The layout id the unified list shows as chosen (`WindowModeSettings.freeLayout` for a free tree): what the
    /// engine keeps, or what arranging once uses (`WindowModeController.shownLayout`).
    func unifiedLayout(_ workspace: String) -> String? { modes?.shownLayout(for: workspace) }

    /// Turns Keep layout on or off, nil following the default. A running workspace goes through the window
    /// behaviour action, which reports it with Undo; another one is only stored.
    func setKeepLayout(_ keep: Bool?, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        if let keep, isRunning(workspace), connection == .online {
            return perform(.windowMode(.keepLayout(keep), workspace: workspace))
        }
        let previous = modes.settings.workspaces[workspace]
        let suffix = stageManagerSuffix { modes.storeKeepLayout(keep, for: workspace) }
        let text = keep.map { L.keepLayoutChanged(workspace, $0) }
            ?? tr("Workspace \(workspace) follows the default again", "工作区 \(workspace) 重新跟随默认")
        feedback.post(text + suffix, symbol: modes.settings.keepLayout(for: workspace) ? "lock" : "lock.open",
                      kind: .success, undo: { [weak self] in self?.modes?.restoreChoice(previous, for: workspace) })
    }

    func setDefaultKeepLayout(_ keep: Bool) {
        guard let modes else { return needsBuiltIn() }
        guard modes.settings.defaultKeepLayout != keep else { return }
        let previous = modes.settings.defaultChoices
        let suffix = stageManagerSuffix { modes.storeDefaultKeepLayout(keep) }
        feedback.post(L.keepLayoutDefaultChanged(keep) + suffix, symbol: keep ? "lock" : "lock.open", kind: .success,
                      undo: { [weak self] in self?.modes?.restoreDefaults(previous) })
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
    /// Stores Keep layout for a workspace (nil follows the default) without arranging anything.
    func storeKeepLayout(_ keep: Bool?, for workspace: String) {
        editSettings { $0.setKeepLayout(keep, for: workspace) }
        commit()
    }

    func storeDefaultKeepLayout(_ keep: Bool) {
        editSettings { $0.setDefaultKeepLayout(keep) }
        commit()
    }

    /// Undo of a default: puts back only the defaults, keeping changes made to single workspaces since then.
    func restoreDefaults(_ choices: WindowModeSettings.Defaults) {
        editSettings { $0.defaultChoices = choices }
        commit()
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

/// The panel's selected-workspace section with the unified mode: Keep layout, the follow line, and the layouts
/// (at most two rows, the last cell opening Layouts).
struct KeepLayoutSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PanelState
    let workspace: String

    static let columns = 5

    var body: some View {
        let keep = model.keepLayout(workspace)
        let stored = model.storedKeepLayout(workspace)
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
            // "Make it the default" goes on a line of its own when it doesn't fit beside the follow line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) {
                    followLine(stored: stored)
                    Spacer(minLength: DS.Space.xs)
                    makeDefault(keep)
                }
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    followLine(stored: stored)
                    makeDefault(keep)
                }
            }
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

    private func followLine(stored: Bool?) -> some View {
        HStack(spacing: DS.Space.s) {
            Text(model.keepLayoutFollowLine(workspace)).font(DS.Font.caption)
                .foregroundStyle(stored == nil ? DS.textMuted : DS.info).lineLimit(1).fixedSize()
            if stored != nil {
                TextLink(L.useDefault) { model.setKeepLayout(nil, workspace) }.fixedSize()
            }
        }
    }

    @ViewBuilder
    private func makeDefault(_ keep: Bool) -> some View {
        if keep != model.defaultKeepLayout {
            TextLink(tr("Make it the default for all workspaces", "设为所有工作区的默认")) {
                model.setDefaultKeepLayout(keep)
            }
            .fixedSize()
        }
    }
}
