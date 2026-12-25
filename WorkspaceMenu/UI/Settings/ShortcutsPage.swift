import AppKit
import SwiftUI

/// A single teachable shortcut per destination. Skip command sequences because they have other side effects.
struct WorkspaceKeys {
    let go: [String: String]
    let move: [String: String]

    static func target(verb: String, commands: [String]) -> String? {
        guard commands.count == 1 else { return nil }
        let words = ConfigActionMap.tokens(commands[0])
        guard words.first == verb, let name = words.last, !name.isEmpty,
              name != "next", name != "prev", !name.hasPrefix("-") else { return nil }
        if words.count == 2 { return name }
        if words.count == 3, verb == "move-node-to-workspace", words[1] == "--focus-follows-window" { return name }
        return nil
    }

    init(app: [String: Shortcut], bindings: [String: [String]]) {
        func keys(_ prefix: String, _ verb: String) -> [String: String] {
            var result: [String: String] = [:]
            for key in bindings.keys.sorted() {
                guard let name = Self.target(verb: verb, commands: bindings[key] ?? []), result[name] == nil else { continue }
                result[name] = Shortcut(aerospace: key)?.display ?? key
            }
            for (action, shortcut) in app where action.hasPrefix(prefix) {
                let name = String(action.dropFirst(prefix.count))
                if !name.isEmpty { result[name] = shortcut.display }
            }
            return result
        }
        go = keys("workspace.go.", "workspace")
        move = keys("workspace.move.", "move-node-to-workspace")
    }
}

/// Settings › Shortcuts (§4.13): workspace switching in both engines, window behaviour and layout actions
/// with built-in tiling, the panel key, and the bindings from your config file.
struct ShortcutsPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.shortcuts.title }
    static var symbol: String { Page.shortcuts.symbol }
    static var searchKeywords: [String] {
        ["fullscreen", "全屏", "shortcut", "hotkey", "key", "keyboard", "binding", "record",
         "mouse", "side button", "middle button", "中键", "侧键", "快捷键", "按键", "键盘", "绑定", "录制", "鼠标",
         "侧键", "workspace", "工作区", "hold", "modifier", "forgot", "按住", "修饰键", "忘记"]
    }

    static let coreActions: [ModeAction] = [
        .toggleAutomaticOnDemand, .nextLayout, .previousLayout, .applyLayout(nil), .undoLayout, .toggleFloating,
    ]
    static let extraModeActions: [ModeAction] = [
        .cycleMode, .setMode(.native), .setMode(.onDemand), .setMode(.automatic),
    ]
    /// With the unified window mode, Keep layout on and off (stored under the same keys as before), the same for all
    /// workspaces at once, and Restore previous (no default key).
    static let unifiedExtraActions: [ModeAction] = [
        .setMode(.automatic), .setMode(.onDemand), .allKeepLayout(true), .allKeepLayout(false), .restorePrevious,
    ]

    /// The main rows: with the unified mode, Keep layout for all workspaces (⌃⌥⇧M) follows the current one (⌃⌥M).
    static func mainActions(unified: Bool) -> [ModeAction] {
        guard unified else { return coreActions }
        var actions = coreActions
        actions.insert(.allKeepLayout(nil), at: 1)
        return actions
    }
    /// Former behaviour actions that do the same as a row above with the unified mode: Next window behaviour toggles
    /// Keep layout, Use Manual turns it off. Shown only while they have a shortcut, so it can be seen and cleared.
    static let formerModeActions: [ModeAction] = [.cycleMode, .setMode(.native)]

    /// The rows under "Direct mode shortcuts".
    static func directModeActions(unified: Bool, isBound: (ModeAction) -> Bool) -> [ModeAction] {
        unified ? unifiedExtraActions + formerModeActions.filter(isBound) : extraModeActions
    }

    var body: some View {
        SettingsPageScroll { proxy in
            Color.clear.frame(height: 0)
                .onAppear { scroll(proxy) }
                .onChange(of: model.recordingKey) { _, _ in scroll(proxy) }
            conflictBanner
            holdCard
            workspacesCard
            if model.integrated {
                quickArrangeCard
                if !model.unified { modeAdaptationCard }
            } else {
                DSBanner(status: .info,
                         title: tr("Window behaviour and layout shortcuts need built-in tiling.", "窗口行为和布局快捷键需要内置平铺。"),
                         caption: tr("Workspace shortcuts and the panel key work with the separate AeroSpace app.",
                                     "工作区快捷键和面板快捷键在使用独立 AeroSpace 应用时仍可使用。"),
                         primary: (L.switchEllipsis, { model.perform(.showWindow(.general)) }))
            }
            mouseSideButtonsCard
            DSCard(header: "WorkspaceMenu") {
                row(tr("Open the panel", "打开面板"), key: "panel")
            }
            configCard
        }
    }

    /// A row's title. A former behaviour action also names what it used to be, so it isn't mistaken for the row
    /// with the same action above it.
    static func rowTitle(_ action: ModeAction, unified: Bool) -> String {
        guard unified, formerModeActions.contains(action) else { return action.title(unified: unified) }
        return tr("\(action.title(unified: true)) (was “\(action.title)”)", "\(action.title(unified: true))（原「\(action.title)」）")
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let key = model.recordingKey else { return }
        DispatchQueue.main.async { withDSAnimation(DS.Motion.reveal) { proxy.scrollTo(key, anchor: .center) } }
    }

    private func row(_ title: String, key: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.l) {
            Text(title).dsBody().frame(minHeight: 22)
            Spacer(minLength: DS.Space.m)
            KeyRecorder(model: model, key: key)
        }
        .frame(minHeight: DS.Height.row)
        .id(key)
    }

    private var quickArrangeCard: some View {
        DSCard(header: tr("Quick arrange & window behaviour", "快速排列与窗口行为"), badge: .app) {
            DSButton(tr("Restore defaults", "恢复默认")) { model.restoreDefaultLayoutShortcuts() }
                .help(tr("Fills defaults only for actions not already covered by aerospace.toml (⌃⌥M, ⌃⌥⇧M, ⌃⌥\\, ⌃⌥Z — and ⌃⌥] only if your config has no next-layout key). Previous layout has no default.",
                         "仅给 aerospace.toml 未覆盖的操作补齐默认键（⌃⌥M、⌃⌥⇧M、⌃⌥\\、⌃⌥Z；若配置里没有「下一个布局」键才补 ⌃⌥]），避免两套快捷键重复。「上一个布局」没有默认键。"))
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(tr("Actions already bound in aerospace.toml reuse those keys directly — one key per action, no duplicate set.",
                        "凡是 aerospace.toml 已绑定的平铺键会直接复用，每个操作只保留唯一一套快捷键。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, DS.Space.xs)
                ForEach(Self.mainActions(unified: model.unified), id: \.key) { action in
                    modeActionRow(action)
                }
                Disclosure(id: "shortcuts.moreModes",
                           title: tr("Direct mode shortcuts", "更多模式快捷键")) {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        ForEach(Self.directModeActions(unified: model.unified, isBound: isBound), id: \.key) { action in
                            modeActionRow(action)
                        }
                    }
                    .padding(.top, DS.Space.xs)
                }
                .padding(.top, DS.Space.xs)
            }
        }
    }

    /// Whether an action has a shortcut, recorded here or from aerospace.toml.
    private func isBound(_ action: ModeAction) -> Bool {
        model.hotkeys.shortcuts[action.key] != nil
            || !ConfigActionMap.rawKeys(for: action, in: model.config.config.bindings).isEmpty
    }

    /// Shows an action's single active shortcut: its `aerospace.toml` key read-only when already covered
    /// there (matching how Workspaces works), or the recorder otherwise.
    private func modeActionRow(_ action: ModeAction) -> some View {
        let fromConfig = ConfigActionMap.rawKeys(for: action, in: model.config.config.bindings)
        return HStack(alignment: .top, spacing: DS.Space.l) {
            Text(Self.rowTitle(action, unified: model.unified)).dsBody().frame(minHeight: 22)
            Spacer(minLength: DS.Space.m)
            if !fromConfig.isEmpty, model.hotkeys.shortcuts[action.key] == nil, model.recordingKey != action.key {
                VStack(alignment: .trailing, spacing: DS.Space.xxs) {
                    // Keys are never cut: what doesn't fit beside them wraps below.
                    PillFlow {
                        ForEach(fromConfig, id: \.self) { binding in
                            KeyHint(Shortcut(aerospace: binding)?.display ?? binding).fixedSize().help(binding)
                        }
                        Text(usingDefaults ? tr("Built-in", "内置") : tr("From config file", "来自配置文件")).dsCaption().lineLimit(1)
                    }
                    .frame(minHeight: 22, alignment: .leading)
                    Button(configActionTitle) { editConfig() }
                        .buttonStyle(.plain).font(DS.Font.caption).foregroundStyle(DS.textMuted)
                }
                .accessibilityElement(children: .combine)
            } else {
                KeyRecorder(model: model, key: action.key)
            }
        }
        .frame(minHeight: DS.Height.row)
        .id(action.key)
    }

    // MARK: Hold to see shortcuts

    private var holdCard: some View {
        let flags = model.shortcutFlags
        let most = HoldModifier.mostUsed(flags)
        var modifiers: [HoldModifier] = [.option, .control, .command]
        for other in [most, model.holdModifier].compactMap({ $0 }) where !modifiers.contains(other) { modifiers.append(other) }
        return DSCard(header: tr("See your shortcuts anywhere", "随时查看快捷键"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                DSToggleRow(title: HoldShortcutsText.title,
                            caption: tr("Hold \(model.holdModifier.symbols) in any app and a panel lists what it can do. Let go or press a key and it is gone. Add ⇧, ⌃ or ⌘ to see those.",
                                        "在任何应用里按住 \(model.holdModifier.symbols)，就会显示它能做什么；松开或按下其他键就消失。再按住 ⇧、⌃ 或 ⌘，可以看对应的组合。"),
                            isOn: Binding(get: { model.holdShortcuts }, set: { model.setHoldShortcuts($0) }))
                if model.holdShortcuts {
                    DSPickerRow(title: HoldShortcutsText.modifier) {
                        DSSegmented(selection: Binding(get: { model.holdModifier }, set: { model.setHoldModifier($0) }),
                                    options: modifiers.map { ($0, $0.title, "") })
                            .frame(width: CGFloat(modifiers.count) * 96)
                    }
                    if let most, most != .option, most != model.holdModifier {
                        HStack(spacing: DS.Space.m) {
                            Text(tr("Most of your shortcuts use \(most.symbols).", "你的快捷键大多用 \(most.symbols)。")).dsCaption()
                            TextLink(tr("Hold \(most.symbols) instead", "改为按住 \(most.symbols)")) { model.setHoldModifier(most) }
                        }
                    } else if !flags.contains(where: { $0.isSuperset(of: model.holdModifier.flags) }) {
                        Text(tr("No shortcut uses \(model.holdModifier.symbols), so nothing shows.",
                                "没有快捷键用到 \(model.holdModifier.symbols)，按住时不会显示。")).dsCaption()
                    }
                    DSPickerRow(title: HoldShortcutsText.delay) {
                        DSSegmented(selection: Binding(get: { model.holdDelay }, set: { model.setHoldDelay($0) }),
                                    options: HoldDelay.allCases.map { ($0, $0.title, "") })
                            .frame(width: 240)
                    }
                    if !model.axTrusted {
                        accessBanner(tr("Allow \(L.permission) so WorkspaceMenu can notice the held key.",
                                        "请先授予\(L.permission)权限，WorkspaceMenu 才能知道你按住了按键。"))
                    }
                }
            }
        }
    }

    // MARK: Mouse buttons

    private var mouseSideButtonsCard: some View {
        DSCard(header: tr("Mouse buttons", "鼠标按键"), badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSSegmented(
                    selection: Binding(get: { model.mouseSideButtons }, set: { model.setMouseSideButtons($0) }),
                    options: MouseSideButtonsMode.allCases.map { ($0, $0.title, $0.symbol) }
                )
                .frame(maxWidth: 520)
                Text(model.mouseSideButtons.summary).dsCaption().fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(MouseButton.allCases, id: \.self) { button in
                        mouseButtonRow(button)
                    }
                }
                Text(tr("Previous and Next switch workspaces on the display under the pointer. With fewer than two occupied numbered workspaces there, the click goes to your app. Last used workspace goes back on whichever display that workspace is; with none yet, the click goes to your app too.",
                        "上一个/下一个工作区作用于指针所在屏幕；该屏幕上有窗口的数字工作区不足两个时，点击仍交给应用处理。「回到刚才的工作区」不限屏幕；还没有可以回去的工作区时，点击也交给应用。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                Text(tr("Built-in — works with any 5-button mouse with no third-party tools or helper scripts.",
                        "内置支持 — 任意带侧键鼠标即插即用，无需安装第三方软件或外部脚本。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                if model.mouseSideButtons != .off && !model.axTrusted {
                    accessBanner(tr("Allow \(L.permission) so WorkspaceMenu can listen for mouse buttons.",
                                    "请先授予\(L.permission)权限，WorkspaceMenu 才能监听鼠标按键。"))
                }
            }
        }
    }

    /// `text` says what the permission is for. Where it isn't simply missing, the reason says more.
    private func accessBanner(_ text: String) -> some View {
        DSBanner(status: .warn, title: model.accessProblem == .notAllowed ? text : L.accessSentence(model.accessProblem),
                 primary: (model.accessFix.title, { model.perform(model.accessFix.action) }))
    }

    /// One button and a menu of what it does. Picking anything here switches to Custom unless it equals a preset.
    private func mouseButtonRow(_ button: MouseButton) -> some View {
        let current = model.mouseBindings[button]
        let choices = MouseButtonAction.menu(integrated: model.integrated, unified: model.unified, current: current)
        return HStack(spacing: DS.Space.l) {
            Text(button.title).dsBody().frame(minHeight: 22)
            Spacer(minLength: DS.Space.m)
            Menu {
                ForEach(choices, id: \.self) { action in
                    if action == .shortcut("panel") || (action == choices.dropFirst(MouseButtonAction.choices(integrated: false).count).first) { Divider() }
                    Button {
                        model.setMouseButton(button, action)
                    } label: {
                        if action == current { Image(systemName: "checkmark") }
                        Text(action.title(unified: model.unified))
                    }
                }
            } label: {
                Text(current.title(unified: model.unified)).lineLimit(1).truncationMode(.tail)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, DS.Space.m)
            .frame(height: DS.Height.button)
            .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.card))
            .dsHairline(radius: DS.Radius.control, color: DS.input)
            .accessibilityLabel(L.settingNow(button.title, current.title(unified: model.unified)))
        }
        .frame(minHeight: DS.Height.row)
    }

    // MARK: Conflict banner & mode adaptation

    @ViewBuilder
    private var conflictBanner: some View {
        let conflicts = model.hotkeys.conflicts
        let failed = model.hotkeys.failed.subtracting(conflicts)
        if !conflicts.isEmpty || !failed.isEmpty {
            let names = (conflicts.union(failed)).sorted().map { ShortcutTitles.title(for: $0, unified: model.unified) }.joined(separator: tr(", ", "、"))
            let title = !conflicts.isEmpty
                ? tr("Some WorkspaceMenu shortcuts are already used in your config file.",
                     "部分 WorkspaceMenu 快捷键已被你的配置文件占用。")
                : tr("Some shortcuts could not be registered because macOS or another app uses them.",
                     "部分快捷键已被系统或其他应用占用，未能生效。")
            DSBanner(status: .warn,
                     title: title,
                     caption: tr("Affected: \(names). Your config file always keeps priority; record another key below or edit your config.",
                                 "受影响项：\(names)。配置文件绑定始终优先，你可以在下方改录其他按键或编辑配置文件。"),
                     primary: (tr("Open config file…", "打开配置文件…"), { model.perform(.openConfigFile) }))
        }
    }

    private var modeAdaptationCard: some View {
        let rows = Self.modeAdaptationRows(
            bindings: model.config.config.bindings,
            appShortcuts: model.hotkeys.shortcuts
        )
        return DSCard(header: tr("Same keys, adapted to each window behaviour", "同一套快捷键，自动适配三种窗口行为"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(tr("Your aerospace.toml shortcuts automatically adapt to the current workspace's behaviour — no duplicate muscle memory and no fighting between modes.",
                        "你的 aerospace.toml 快捷键会自动适配当前工作区的窗口行为，无需记忆两套按键，也不会在不同模式间互相打架。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                DSDivider()
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                    Text(tr("Your keys", "你的按键")).dsSection().frame(width: 112, alignment: .leading)
                    ForEach(WindowMode.progressiveOrder, id: \.self) { mode in
                        Text(mode.shortTitle).dsSection().frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ForEach(rows) { item in
                    DSDivider()
                    HStack(alignment: .top, spacing: DS.Space.m) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(item.action).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
                            if item.keys.isEmpty {
                                Text(tr("Not bound", "未绑定")).dsCaption()
                            } else {
                                PillFlow(spacing: DS.Space.xxs) {
                                    ForEach(item.keys.prefix(4), id: \.self) { key in
                                        KeyHint(key).fixedSize()
                                    }
                                }
                            }
                        }
                        .frame(width: 112, alignment: .leading)
                        Text(item.native).dsCaption().fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.onDemand).dsCaption().fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.automatic).dsCaption().fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, DS.Space.xxs)
                }
            }
        }
    }

    struct ModeAdaptationRow: Identifiable, Equatable {
        let id: String
        let action: String
        let keys: [String]
        let automatic: String
        let onDemand: String
        let native: String
    }

    /// Maps the user's live `aerospace.toml` bindings (plus app fallbacks where config doesn't bind one)
    /// onto the 8 mode-aware actions so every row shows the exact single key active in WorkspaceMenu.
    static func modeAdaptationRows(
        bindings: [String: [String]],
        appShortcuts: [String: Shortcut] = [:]
    ) -> [ModeAdaptationRow] {
        func keys(matching predicate: ([String]) -> Bool) -> [String] {
            bindings
                .filter { _, commands in commands.contains { predicate(BindingText.tokens($0)) } }
                .keys.sorted()
                .map { Shortcut(aerospace: $0)?.display ?? $0 }
        }
        return [
            ModeAdaptationRow(
                id: "fullscreen",
                action: tr("Maximize / Fullscreen", "最大化 / 全屏"),
                keys: keys { $0.first == "fullscreen" },
                automatic: tr("Fill screen & restore tile", "铺满屏幕 / 恢复平铺"),
                onDemand: tr("Maximize & restore (auto-snap won't pull it back)", "最大化 / 恢复原位（不会被自动吸附拉回）"),
                native: tr("Maximize & restore window", "最大化 / 恢复原位")
            ),
            ModeAdaptationRow(
                id: "focus",
                action: tr("Focus direction", "方向聚焦"),
                keys: keys { $0.first == "focus" && $0.contains { ["left", "right", "up", "down"].contains($0) } },
                automatic: tr("Focus adjacent tile", "聚焦相邻平铺窗口"),
                onDemand: tr("2D spatial focus across slots", "按屏幕 2D 位置聚焦上下左右窗口"),
                native: tr("2D spatial focus across windows", "按屏幕 2D 位置聚焦上下左右窗口")
            ),
            ModeAdaptationRow(
                id: "move",
                action: tr("Move / Swap", "移动 / 交换"),
                keys: keys { $0.first == "move" || $0.first == "swap" },
                automatic: tr("Move or swap in tiling tree", "在平铺树中移动或交换"),
                onDemand: tr("Move or swap layout slot (undoable)", "移到或交换相邻布局槽位（可撤销）"),
                native: tr("Drag freely with mouse", "鼠标自由拖动")
            ),
            ModeAdaptationRow(
                id: "resize",
                action: tr("Resize", "调整大小"),
                keys: keys { $0.first == "resize" },
                automatic: tr("Resize tile share", "调整平铺比例"),
                onDemand: tr("Resize focused window directly", "直接缩放当前窗口尺寸"),
                native: tr("Resize focused window directly", "直接缩放当前窗口尺寸")
            ),
            ModeAdaptationRow(
                id: "next-layout",
                action: tr("Next layout", "下一个布局"),
                keys: ConfigActionMap.effectiveKeys(for: .nextLayout, appShortcuts: appShortcuts, configBindings: bindings),
                automatic: tr("Switch tiling / focus layout", "切换平铺 / 叠放布局"),
                onDemand: tr("Next arrangement layout", "切换到下一个预设布局"),
                native: tr("No auto-layout", "不参与自动排列")
            ),
            ModeAdaptationRow(
                id: "prev-layout",
                action: tr("Previous layout", "上一个布局"),
                keys: ConfigActionMap.effectiveKeys(for: .previousLayout, appShortcuts: appShortcuts, configBindings: bindings),
                automatic: tr("Previous tiling shape", "切换到上一个平铺形状"),
                onDemand: tr("Previous arrangement layout", "切换到上一个预设布局"),
                native: tr("No auto-layout", "不参与自动排列")
            ),
            ModeAdaptationRow(
                id: "flip",
                action: ModeAction.flipOrientation.title,
                keys: ConfigActionMap.effectiveKeys(for: .flipOrientation, appShortcuts: appShortcuts, configBindings: bindings),
                automatic: tr("Switch horizontal / vertical", "切换水平 / 垂直方向"),
                onDemand: tr("Flip the direction (Columns ⇄ Rows, Main and stack ⇄ Main on top; Grid and Centered main turn in place)",
                             "翻转方向（等宽分列 ⇄ 等高分行，主窗口与堆叠 ⇄ 主窗口在上；网格和居中主窗口原地转向）"),
                native: tr("No auto-layout", "不参与自动排列")
            ),
            ModeAdaptationRow(
                id: "toggle-float",
                action: ModeAction.toggleFloating.title,
                keys: ConfigActionMap.effectiveKeys(for: .toggleFloating, appShortcuts: appShortcuts, configBindings: bindings),
                automatic: tr("Float the window, or return it to the layout", "让窗口浮动，或放回布局"),
                onDemand: tr("Keep the window out of layouts, or return it", "让窗口不参与布局，或放回布局"),
                native: tr("All windows already float", "窗口本就全部自由浮动")
            ),
            ModeAdaptationRow(
                id: "reset",
                action: tr("Reset / Arrange now", "重置 / 立即重排"),
                keys: ConfigActionMap.effectiveKeys(for: .applyLayout(nil), appShortcuts: appShortcuts, configBindings: bindings),
                automatic: tr("Flatten tree or equalize sizes", "展平平铺树或均分尺寸"),
                onDemand: tr("Re-apply workspace layout now", "立即按工作区布局重新对齐"),
                native: tr("No auto-layout", "不参与自动排列")
            ),
        ]
    }

    // MARK: Workspaces

    private var workspacesCard: some View {
        let count = model.fillableWorkspaceBindings.count
        return DSCard(header: tr("Workspaces", "工作区"), badge: .app) {
            DSButton(tr("Fill ⌥1–⌥9", "一键设为 ⌥1–⌥9")) { model.addWorkspaceBindings() }
                .disabled(count == 0)
                .help(count == 0 ? tr("Workspaces 1–9 already have shortcuts or the keys are in use.",
                                      "工作区 1–9 已有快捷键或对应按键已被占用。")
                      : tr("Gives Go to workspace 1–9 the shortcuts ⌥1–⌥9 where they are free.",
                         "为“切换到工作区 1–9”设置空闲的 ⌥1–⌥9。"))
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                let names = model.config.workspaces
                if names.isEmpty {
                    Text(tr("No workspaces yet.", "还没有工作区。")).dsCaption()
                } else {
                    HStack(spacing: DS.Space.l) {
                        Spacer().frame(width: 120)
                        Text(tr("Go to", "切换到")).dsSection().frame(width: 130, alignment: .leading)
                        Text(tr("Move window here", "把窗口移到此处")).dsSection().frame(width: 130, alignment: .leading)
                    }
                }
                ForEach(names, id: \.self) { name in
                    HStack(alignment: .top, spacing: DS.Space.l) {
                        Text(L.workspaceShort(name)).dsBody().frame(width: 120, height: 22, alignment: .leading)
                            .help(L.workspace(name))
                        workspaceKey(name, verb: "workspace", key: "workspace.go.\(name)")
                        workspaceKey(name, verb: "move-node-to-workspace", key: "workspace.move.\(name)")
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: DS.Height.row)
                }
            }
        }
    }

    /// A workspace action's shortcut: the config file's binding for it, read-only, when the file has one and
    /// WorkspaceMenu does not; otherwise the recorder.
    @ViewBuilder
    private func workspaceKey(_ name: String, verb: String, key: String) -> some View {
        let fromConfig = Self.configKeys(verb: verb, workspace: name, in: model.config.config.bindings)
        Group {
            if !fromConfig.isEmpty, model.hotkeys.shortcuts[key] == nil {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    // Keys are never cut: what doesn't fit beside them wraps below.
                    PillFlow {
                        ForEach(fromConfig, id: \.self) { binding in
                            KeyHint(Shortcut(aerospace: binding)?.display ?? binding).fixedSize().help(binding)
                        }
                        Text(usingDefaults ? tr("Built-in", "内置") : tr("From config file", "来自配置文件")).dsCaption().lineLimit(1)
                    }
                    .frame(minHeight: 22, alignment: .leading)
                    Button(configActionTitle) { editConfig() }
                        .buttonStyle(.plain).font(DS.Font.caption).foregroundStyle(DS.textMuted)
                }
                .accessibilityElement(children: .combine)
            } else {
                KeyRecorder(model: model, key: key)
            }
        }
        .frame(width: 130, alignment: .leading)
        .id(key)
    }

    /// The config's key bindings whose whole value is `<verb> <workspace>`, such as alt-3 = 'workspace 3'.
    static func configKeys(verb: String, workspace: String, in bindings: [String: [String]]) -> [String] {
        bindings.filter { WorkspaceKeys.target(verb: verb, commands: $0.value) == workspace }.keys.sorted()
    }

    // MARK: From your config file

    private var usingDefaults: Bool { model.config.useTemplateFallback && model.config.state == .missing }

    private var configActionTitle: String {
        usingDefaults ? L.createConfigFile : tr("Edit in config file…", "在配置文件中编辑…")
    }

    private func editConfig() {
        model.perform(usingDefaults ? .createConfigFile : .openConfigFile)
    }

    private var configCard: some View {
        let bindings = model.config.config.bindings.sorted { $0.key < $1.key }
        let notes = model.config.config.notes["main"] ?? [:]
        return DSCard(header: usingDefaults ? tr("Built-in shortcuts", "内置快捷键") : tr("From your config file", "来自配置文件"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if bindings.isEmpty {
                    Text(tr("Your config file has no key bindings.", "配置文件中没有按键绑定。")).dsCaption()
                }
                ForEach(bindings, id: \.key) { binding in
                    HStack(alignment: .top, spacing: DS.Space.m) {
                        KeyHint(Shortcut(aerospace: binding.key)?.display ?? binding.key)
                            .fixedSize()
                            .frame(minWidth: 70, minHeight: 24, alignment: .leading)
                            .help(binding.key)
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(ShortcutSheet.title(binding.value, unified: model.unified, note: notes[binding.key])).dsBody()
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 24)
                            // What a named command really runs; long scripts show their start, and all of it on hover.
                            if binding.value.contains(where: CommandName.isCustom) {
                                Text(binding.value.map { $0.hasPrefix("exec-and-forget ") ? String($0.dropFirst(16)) : $0 }.joined(separator: "; "))
                                    .font(DS.Font.mono).foregroundStyle(DS.textMuted).lineLimit(2).truncationMode(.tail)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.bottom, DS.Space.xs)
                            }
                        }
                        .help(binding.value.joined(separator: "; "))
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 24)
                }
                HStack {
                    DSButton(configActionTitle, kind: .plain) { editConfig() }
                    Spacer()
                }
                .padding(.top, DS.Space.xs)
                Disclosure(id: "shortcuts.terminal") {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(tr("From Terminal", "终端命令")).dsSection()
                        Text(tr("With built-in tiling, the bundled command-line tool runs these too. Bind them in your config, e.g. alt-shift-m = 'window-mode cycle'.",
                                "使用内置平铺时，内置命令行工具也能执行这些操作。可在配置中绑定，例如 alt-shift-m = 'window-mode cycle'。"))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                        ForEach(BindingText.terminalCommands(unified: model.unified), id: \.command) { item in
                            HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                                Text(item.command).font(DS.Font.mono).foregroundStyle(DS.text).textSelection(.enabled)
                                    .frame(width: 230, alignment: .leading)
                                Text(item.title).dsCaption()
                            }
                        }
                        Text(tr("Add --workspace <name> to act on another workspace.", "加上 --workspace <名称> 可作用于其他工作区。"))
                            .dsCaption()
                    }
                }
            }
        }
    }
}

/// Plain sentences for AeroSpace bindings, so the config's shortcuts read like the rest of the page.
enum BindingText {
    /// "Go to workspace 3", "Move window left, then go to workspace 3". Commands it doesn't know stay as
    /// written. `note` is the user's own name for the commands they wrote (`WorkspaceConfig.notes`).
    static func describe(_ commands: [String], unified: Bool = false, note: String? = nil) -> String {
        CommandName.joined(commands, note: note) { describe(command: $0, unified: unified) }
    }

    static let directions = ["left", "down", "up", "right"]

    /// "Focus the window left", or for several directions "Focus the window left, down, up, right".
    static func directional(_ verb: String, _ words: [String]) -> String? {
        let names = ["left": tr("left", "左"), "right": tr("right", "右"), "up": tr("up", "上"), "down": tr("down", "下")]
        let way = words.compactMap { names[$0] }.joined(separator: tr(", ", "、"))
        switch verb {
        case "focus": return tr("Focus the window \(way)", "聚焦\(way)侧窗口")
        case "move": return tr("Move window \(way)", "向\(way)移动窗口")
        case "swap": return tr("Swap with the window \(way)", "与\(way)侧窗口交换")
        case "join-with": return tr("Join with the window \(way)", "与\(way)侧窗口合并")
        default: return nil
        }
    }

    static func describe(command: String, unified: Bool = false) -> String {
        let words = tokens(command)
        guard let verb = words.first else { return command }
        let rest = Array(words.dropFirst())
        let argument = rest.first { !$0.hasPrefix("-") }
        // The direction is not always the first word: focus --boundaries all-monitors-outer-frame left.
        if let word = rest.first(where: directions.contains), let title = directional(verb, [word]) { return title }
        switch verb {
        case "workspace":
            if rest.contains("next") { return L.nextWorkspace }
            if rest.contains("prev") { return L.previousWorkspace }
            if let argument { return L.goToWorkspace(argument) }
        case "move-node-to-workspace":
            if rest.contains("next") { return tr("Move window to the next workspace", "把窗口移到下一个工作区") }
            if rest.contains("prev") { return tr("Move window to the previous workspace", "把窗口移到上一个工作区") }
            if let argument { return tr("Move window to workspace \(argument)", "把窗口移到工作区 \(argument)") }
        case "workspace-back-and-forth":
            return L.lastWorkspace
        case "resize":
            return tr("Resize window", "调整窗口大小")
        case "balance-sizes":
            return tr("Make windows the same size", "平均窗口大小")
        case "fullscreen", "macos-native-fullscreen":
            return tr("Full screen", "全屏")
        case "close":
            return tr("Close window", "关闭窗口")
        case "flatten-workspace-tree":
            return tr("Reset the workspace layout", "重置工作区布局")
        case "layout":
            if rest.contains("floating") && rest.contains("tiling") { return ModeAction.toggleFloating.title }
            if rest.contains("floating") { return tr("Float window", "浮动窗口") }
            if rest.contains("tiling") { return tr("Return window to layout", "把窗口放回布局") }
            if rest.contains("accordion") { return tr("Focus layout", "聚焦布局") }
            if rest.contains("tiles") { return tr("Tiles layout", "平铺布局") }
            if rest.contains("horizontal") || rest.contains("vertical") { return tr("Change direction", "切换方向") }
        case "mode":
            if let argument { return argument == "main" ? tr("Back to normal keys", "恢复常规按键") : L.keys(argument) }
        case "reload-config":
            return L.reloadConfig
        case "enable":
            return tr("Pause or resume tiling", "暂停或恢复平铺")
        case "focus-monitor":
            return tr("Focus another display", "聚焦其他显示器")
        case "move-node-to-monitor":
            return tr("Move window to another display", "把窗口移到其他显示器")
        case "move-workspace-to-monitor":
            return tr("Move workspace to another display", "把工作区移到其他显示器")
        case "summon-workspace":
            if let argument { return tr("Bring workspace \(argument) here", "把工作区 \(argument) 移到这里") }
        case "exec-and-forget":
            return CommandName.title(command)
        case "window-mode", "arrange":
            if let argument, let action = ModeAction.parse(command: verb, action: argument) { return action.title(unified: unified) }
        default:
            break
        }
        return command
    }

    /// Words of a command, keeping quoted names such as "my desk" together and without their quotes.
    static func tokens(_ command: String) -> [String] { ConfigActionMap.tokens(command) }

    /// The commands WorkspaceMenu adds to the command-line tool, with what they do.
    static func terminalCommands(unified: Bool) -> [(command: String, title: String)] {
        guard unified else { return terminalCommands }
        let scrolling = LayoutFamily.scrolling.title
        let commands: [(command: String, title: String)] = [
                ("window-mode keep-layout", ModeAction.keepLayout(nil).title),
                ("window-mode keep-layout-on", ModeAction.keepLayout(true).title),
                ("window-mode keep-layout-off", ModeAction.keepLayout(false).title),
                ("window-mode keep-layout-all-toggle", ModeAction.allKeepLayout(nil).title),
                ("window-mode keep-layout-all", ModeAction.allKeepLayout(true).title),
                ("window-mode keep-layout-none", ModeAction.allKeepLayout(false).title),
                ("window-mode restore-previous", ModeAction.restorePrevious.title),
                ("window-mode toggle-floating", ModeAction.toggleFloating.title),
                ("arrange next", ModeAction.nextLayout.title),
                ("arrange prev", ModeAction.previousLayout.title),
                ("arrange undo", ModeAction.undoLayout.title),
                ("arrange flip", ModeAction.flipOrientation.title),
                ("arrange promote", ModeAction.promote.title),
                ("arrange free", L.freeTiling),
                ("arrange scrolling", LayoutFamily.scrolling.title),
                ("arrange all:<layout-id>", ModeAction.allLayout("").title),
                ("arrange <layout-id>", tr("Use that layout: kept with Keep layout on, arranged once with it off",
                                           "使用该布局：保持布局开时一直保持，关时排一次"))]
        return commands + StripAction.allCases.map { (command: "arrange \($0.rawValue)", title: "\(scrolling): \($0.title)") }
    }

    static var terminalCommands: [(command: String, title: String)] {
        [("window-mode toggle", ModeAction.toggleAutomaticOnDemand.title),
         ("window-mode cycle", ModeAction.cycleMode.title),
         ("window-mode native", ModeAction.setMode(.native).title),
         ("window-mode on-demand", ModeAction.setMode(.onDemand).title),
         ("window-mode automatic", ModeAction.setMode(.automatic).title),
         ("window-mode toggle-floating", ModeAction.toggleFloating.title),
         ("arrange next", ModeAction.nextLayout.title),
         ("arrange prev", ModeAction.previousLayout.title),
         ("arrange undo", ModeAction.undoLayout.title),
         ("arrange apply", ModeAction.applyLayout(nil).title),
         ("arrange move-left|right|up|down", tr("Move or swap focused window across layout slots", "沿方向移动或交换当前窗口的布局槽位")),
         ("arrange <layout-id>", tr("Arrange with that layout", "按该布局排列"))]
    }
}
