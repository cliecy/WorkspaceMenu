import AppKit
import SwiftUI

/// Settings › Window behaviour (§4.9): the default behaviour and the workspaces that keep their own, the
/// default layout for Arrange by layout, Auto-tile in new workspaces, and Spacing.
struct BehaviourPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @State private var hoveredMode: WindowMode?
    @State private var hoveredShape: String?

    static var title: String { Page.behaviour.title }
    static var symbol: String { Page.behaviour.symbol }
    static var searchKeywords: [String] {
        ["gap", "间距", "spacing", "accordion", "focus", "手风琴", "聚焦", "manual", "手动", "auto", "tile", "tiling",
         "default", "layout", "orientation", "snap", "drag", "自动", "平铺", "默认", "布局", "方向", "吸附", "拖动"]
    }

    var body: some View {
        SettingsPageScroll {
            BuiltInOnlyBanner(model: model)
            if model.unified {
                KeepLayoutDefaultCard(model: model)
                UnifiedDefaultLayoutCard(model: model)
            } else {
                defaultCard
                defaultLayoutCard
            }
            ConfigLockBanner(model: model)
            Disclosure(id: "behaviour.autoTile", title: model.unified ? tr("Free tiling defaults", "自由平铺默认选项")
                                                                       : tr("Auto-tile defaults", "自动平铺默认选项")) {
                autoTileCard
            }
            SpacingCard(model: model)
        }
    }

    // MARK: Default for workspaces

    private var defaultCard: some View {
        DSCard(header: tr("Default for workspaces", "工作区默认行为"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSSegmented(selection: Binding(get: { model.defaultMode }, set: { model.setDefaultMode($0) }),
                            options: WindowMode.progressiveOrder.map { ($0, $0.title, $0.symbol) },
                            onHover: { hoveredMode = $0 })
                Text((hoveredMode ?? model.defaultMode).summary).dsCaption().fixedSize(horizontal: false, vertical: true)
                Text(tr("Workspaces that follow the default use this, including the current one if it follows. Workspaces you set yourself keep their setting.",
                        "跟随默认的工作区（包括当前工作区，如果它跟随默认）都使用此项；你单独设置过的工作区保持不变。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                DSDivider()
                DSSection(tr("Workspaces with their own setting", "单独设置的工作区")) {
                    let overrides = model.overrides
                    if overrides.isEmpty {
                        Text(L.none).dsCaption()
                    }
                    ForEach(overrides, id: \.workspace) { item in
                        HStack(spacing: DS.Space.m) {
                            Image(systemName: item.mode.symbol).symbolRenderingMode(.hierarchical)
                                .font(.system(size: DS.Icon.row)).foregroundStyle(DS.textMuted).frame(width: 18)
                            Text("\(L.shortName(item.workspace)) · \(item.mode.title)").dsBody()
                                .help(L.workspace(item.workspace))
                            if item.mode == model.defaultMode {
                                Text(tr("same as the default", "与默认相同")).dsCaption()
                            }
                            Spacer(minLength: DS.Space.m)
                            DSButton(L.useDefault, kind: .plain) { model.useDefault(item.workspace) }
                        }
                        .frame(minHeight: DS.Height.row)
                    }
                }
            }
            .settingsDisabled(model.builtInLockReason)
        }
    }

    // MARK: Default layout

    private var defaultLayoutCard: some View {
        DSCard(header: tr("Default layout for Arrange by layout", "按布局排列的默认布局"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                let layouts = model.modes?.layouts ?? LayoutSpec.builtIn
                let chosen = model.modes?.settings.defaultLayout ?? LayoutSpec.followScreen
                Chip(title: LayoutSpec.followScreenTitle, chosen: chosen == LayoutSpec.followScreen) {
                    model.setDefaultLayout(LayoutSpec.followScreen)
                }
                .disabled(!model.integrated)
                Text(tr("Or always use one layout:", "或者固定使用一种布局："))
                    .dsCaption()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: DS.Space.m, alignment: .top)], alignment: .leading,
                          spacing: DS.Space.m) {
                    ForEach(layouts, id: \.id) { layout in
                        LayoutThumb(kind: .spec(layout), chosen: layout.id == chosen, enabled: model.integrated,
                                    showsTitle: true) {
                            model.setDefaultLayout(layout.id)
                        }
                    }
                }
                Text(tr("Workspaces that use Arrange by layout and haven't picked a layout use this one.",
                        "使用按布局排列且没有单独选择布局的工作区都使用此布局。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                DSDivider()
                DSToggleRow(title: tr("Snap windows while dragging", "拖动窗口时自动吸附"),
                            caption: tr("Drag a window to a screen edge to snap into the workspace's layout, or hold ⌥ while dragging to pick any slot.",
                                        "将窗口拖到屏幕边缘即可吸附到本工作区的布局槽位，拖动时按住 ⌥ 可选任意布局槽位。"),
                            isOn: Binding(get: { model.modes?.settings.dragSnap ?? true }, set: { model.setDragSnap($0) }))
                DSToggleRow(title: tr("Auto-snap new windows to layout", "新窗口自动按布局吸附"),
                            caption: tr("When a new window opens in an Arrange by layout workspace, snap it into that workspace's layout automatically. You can still move windows freely afterwards.",
                                        "在按布局排列的工作区打开新窗口时，自动按该工作区设定的布局吸附就位；之后仍可自由拖动调整。"),
                            isOn: Binding(get: { model.modes?.settings.autoSnap ?? true }, set: { model.setDefaultAutoSnap($0) }))
            }
            .settingsDisabled(model.builtInLockReason)
        }
    }

    // MARK: Auto-tile in new workspaces

    private var autoTileCard: some View {
        let config = model.config.config
        let header = model.unified ? tr("Free tiling in new workspaces", "新工作区的自由平铺")
                                   : tr("Auto-tile in new workspaces", "新工作区的自动平铺")
        return DSCard(header: header, badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSPickerRow(title: L.shape) {
                    DSSegmented(selection: Binding(get: { config.layout }, set: { model.setAutoTile(layout: $0) }),
                                options: Self.options(Self.shapes, current: config.layout),
                                onHover: { hoveredShape = $0 })
                        .frame(width: 260)
                }
                DSPickerRow(title: tr("Direction", "方向")) {
                    DSSegmented(selection: Binding(get: { config.orientation }, set: { model.setAutoTile(orientation: $0) }),
                                options: Self.options(Self.directions, current: config.orientation))
                        .frame(width: 380)
                }
                Text(Self.shapeSummary(hoveredShape ?? config.layout))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            .settingsDisabled(model.configLockReason)
        }
    }

    /// The §1 shape names: "Side by side" and "Focus" (the direction comes from the row below).
    static var shapes: [(String, String, String)] {
        [("tiles", tr("Side by side", "并排"), "rectangle.split.2x1"), ("accordion", tr("Focus", "聚焦"), "rectangle.stack")]
    }

    /// What a shape does, under the segment: the hovered one, else the chosen one.
    static func shapeSummary(_ shape: String) -> String {
        switch shape {
        case "accordion": return LayoutSpec.focusSummary
        case "tiles":
            return tr("Each window gets an equal share of the screen, in a row or a column.", "每个窗口按行或列平分屏幕。")
        default: return tr("Set in your config file as “\(shape)”.", "配置文件中设为“\(shape)”。")
        }
    }

    static var directions: [(String, String, String)] {
        [("auto", tr("Match display shape", "随显示器方向"), ""), ("horizontal", tr("Left to right", "从左到右"), ""),
         ("vertical", tr("Top to bottom", "从上到下"), "")]
    }

    /// The known options, plus the config's own value when it is one the page doesn't know.
    static func options(_ known: [(String, String, String)], current: String) -> [(String, String, String)] {
        known.contains { $0.0 == current } ? known : known + [(current, current, "")]
    }
}

// MARK: - Spacing

/// Gaps between windows and at screen edges, in aerospace.toml. Sliders commit on release, fields on Return.
private struct SpacingCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let config = model.config.config
        DSCard(header: tr("Spacing", "间距"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                GapRow(model: model, title: tr("Between windows", "窗口之间"), value: config.innerGap,
                       keys: WorkspaceConfig.innerKeys) { model.setGap(inner: $0) }
                GapRow(model: model, title: tr("At screen edges", "屏幕边缘"), value: config.outerGap,
                       keys: WorkspaceConfig.outerKeys) { model.setGap(outer: $0) }
            }
            .settingsDisabled(model.configLockReason)
        }
    }
}

private struct GapRow: View {
    @ObservedObject var model: AppModel
    let title: String
    /// nil when the config uses different values per side or display.
    let value: Int?
    let keys: [[String]]
    let commit: (Int) -> Void
    @State private var slider: Double = 0
    @State private var text = ""
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            DSPickerRow(title: title) {
                HStack(spacing: DS.Space.m) {
                    Slider(value: $slider, in: 0...64, step: 1) { editing in
                        self.editing = editing
                        if !editing { send(Int(slider)) }
                    }
                    .frame(width: 180)
                    .disabled(value == nil)
                    .accessibilityLabel(title)
                    TextField("", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 48)
                        .onSubmit { if let number = Int(text.trimmingCharacters(in: .whitespaces)) { send(number) } else { sync() } }
                        .disabled(value == nil)
                        .accessibilityLabel(title)
                    Text("pt").dsCaption()
                }
            }
            if value == nil {
                HStack(spacing: DS.Space.m) {
                    Text(tr("Different per side or display", "各边或各显示器不同")).dsCaption()
                    Spacer(minLength: DS.Space.m)
                    DSButton(tr("Edit in config file…", "在配置文件中编辑…"), kind: .plain) { model.perform(.openConfigFile) }
                    InlineConfirm(tr("Use one value everywhere", "统一为一个值"), confirmTitle: tr("Use \(firstValue) pt", "统一为 \(firstValue) pt"),
                                  explanation: tr("Replaces the per-side values with \(firstValue) pt.", "用 \(firstValue) pt 替换各边的值。"),
                                  role: .normal) { send(firstValue) }
                }
            }
        }
        .onAppear(perform: sync)
        .onChange(of: value) { _, _ in if !editing { sync() } }
    }

    /// The first value the config gives for these keys, used when making them all the same.
    private var firstValue: Int {
        guard let file = model.config.configFile, let text = try? String(contentsOf: file, encoding: .utf8),
              let document = try? TOMLDocument(text) else { return 0 }
        return keys.lazy.compactMap { document.value($0)?.integer }.first ?? 0
    }

    private func sync() {
        slider = Double(min(64, max(0, value ?? 0)))
        text = value.map(String.init) ?? ""
    }

    private func send(_ number: Int) {
        let clamped = min(200, max(0, number))
        text = String(clamped)
        slider = Double(min(64, clamped))
        guard clamped != value else { return }
        commit(clamped)
    }
}
