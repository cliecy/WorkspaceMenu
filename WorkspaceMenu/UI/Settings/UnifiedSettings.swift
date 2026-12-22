import SwiftUI

// MARK: - Unified window mode in Settings

// With the unified window mode (hidden flag, UnifiedMode.swift), Settings › Window behaviour shows the default for
// Keep layout and one default layout list instead of the three behaviours, and Settings › Layouts says which
// layouts can be kept. With the flag off nothing here is used.

extension AppModel {
    /// Workspaces with their own Keep layout choice, in workspace order.
    var keepLayoutOverrides: [(workspace: String, keep: Bool)] {
        (modes?.settings.workspaces ?? [:]).compactMap { name, preference in preference.keepLayout.map { (name, $0) } }
            .sorted { WorkspaceConfig.workspaceOrder($0.workspace, $1.workspace) }
    }

    /// The default layout in the unified list: a layout id, Follow screen, or Free tiling.
    var defaultUnifiedLayout: String {
        guard let settings = modes?.settings else { return LayoutSpec.followScreen }
        return settings.defaultFreeTiling == true ? WindowModeSettings.freeLayout : settings.defaultLayout
    }

    func setDefaultUnifiedLayout(_ id: String) {
        guard let modes else { return needsBuiltIn() }
        guard id != defaultUnifiedLayout else { return }
        let previous = modes.settings.defaultChoices
        modes.editSettings { $0.setDefaultUnifiedLayout(id) }
        modes.commit()
        let title = modes.keptLayoutTitle(id)
        feedback.post(L.defaultLayoutChanged(title), symbol: "rectangle.3.group", kind: .success,
                      undo: { [weak self] in self?.modes?.restoreDefaults(previous) })
    }
}

extension L {
    static var keepLayoutByDefault: String { tr("Keep layout in workspaces by default", "工作区默认保持布局") }
    static var keepLayoutDefaultCaption: String {
        tr("Workspaces that follow the default use this, including the current one if it follows. Workspaces you set yourself keep their setting.",
           "跟随默认的工作区（包括当前工作区，如果它跟随默认）都使用此项；你单独设置过的工作区保持不变。")
    }
    static var canBeKept: String { tr("Can be kept", "可以保持") }
    static var turnOffKeepLayoutFirst: String {
        tr("Turn off Keep layout for the current workspace first", "请先关闭当前工作区的保持布局")
    }
}

/// Settings › Window behaviour, Keep layout: the default, and the workspaces with their own setting.
struct KeepLayoutDefaultCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        DSCard(header: tr("Default for workspaces", "工作区默认行为"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSToggleRow(title: L.keepLayoutByDefault,
                            caption: (model.defaultKeepLayout ? L.keepLayoutOnSummary : L.keepLayoutOffSummary)
                                + " " + L.keepLayoutDefaultCaption,
                            isOn: Binding(get: { model.defaultKeepLayout }, set: { model.setDefaultKeepLayout($0) }))
                DSDivider()
                DSSection(tr("Workspaces with their own setting", "单独设置的工作区")) {
                    let overrides = model.keepLayoutOverrides
                    if overrides.isEmpty {
                        Text(L.none).dsCaption()
                    }
                    ForEach(overrides, id: \.workspace) { item in
                        HStack(spacing: DS.Space.m) {
                            Image(systemName: item.keep ? "lock.fill" : "lock.open")
                                .font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted).frame(width: 18)
                            Text("\(L.shortName(item.workspace)) · \(L.keepLayoutTitle(item.keep))").dsBody()
                                .help(L.workspace(item.workspace))
                            if item.keep == model.defaultKeepLayout {
                                Text(tr("same as the default", "与默认相同")).dsCaption()
                            }
                            Spacer(minLength: DS.Space.m)
                            DSButton(L.useDefault, kind: .plain) { model.setKeepLayout(nil, item.workspace) }
                        }
                        .frame(minHeight: DS.Height.row)
                    }
                }
            }
            .settingsDisabled(model.builtInLockReason)
        }
    }
}

/// Settings › Window behaviour, the default layout from the unified list, and snapping while dragging.
struct UnifiedDefaultLayoutCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        DSCard(header: tr("Default layout", "默认布局"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                let layouts = model.modes?.layouts ?? LayoutSpec.builtIn
                let chosen = model.defaultUnifiedLayout
                Chip(title: LayoutSpec.followScreenTitle, chosen: chosen == LayoutSpec.followScreen) {
                    model.setDefaultUnifiedLayout(LayoutSpec.followScreen)
                }
                Text(tr("Or always use one layout:", "或者固定使用一种布局：")).dsCaption()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: DS.Space.m, alignment: .top)], alignment: .leading,
                          spacing: DS.Space.m) {
                    ForEach(layouts, id: \.id) { layout in
                        LayoutThumb(kind: .spec(layout), chosen: layout.id == chosen, showsTitle: true,
                                    reason: layout.canBeKept ? nil : L.onlyArrangedOnce) {
                            model.setDefaultUnifiedLayout(layout.id)
                        }
                    }
                    LayoutThumb(kind: .free, chosen: chosen == WindowModeSettings.freeLayout, showsTitle: true) {
                        model.setDefaultUnifiedLayout(WindowModeSettings.freeLayout)
                    }
                }
                Text(tr("Workspaces that haven't picked a layout use this one. Free tiling and layouts that can only be arranged once apply only where they can.",
                        "没有单独选择布局的工作区都使用此布局。自由平铺和只能排一次的布局只在适用的地方生效。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                DSDivider()
                DSToggleRow(title: tr("Snap windows while dragging", "拖动窗口时自动吸附"),
                            caption: tr("Drag a window to a screen edge to snap into the workspace's layout, or hold ⌥ while dragging to pick any slot. Where the layout is kept, dropping a window on another swaps them.",
                                        "将窗口拖到屏幕边缘即可吸附到本工作区的布局槽位，拖动时按住 ⌥ 可选任意槽位。保持布局时，把窗口拖到另一个窗口上会交换两者。"),
                            isOn: Binding(get: { model.modes?.settings.dragSnap ?? true }, set: { model.setDragSnap($0) }))
            }
            .settingsDisabled(model.builtInLockReason)
        }
    }
}
