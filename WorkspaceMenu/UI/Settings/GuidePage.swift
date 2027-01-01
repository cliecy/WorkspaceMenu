import AppKit
import SwiftUI

/// Settings › Quick guide (⌘/): interactive checklist, three-behaviour guide, Moom-style drag-to-snap visual
/// diagram, live shortcut cheatsheet, and direct links to the bilingual user manual.
struct GuidePage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.guide.title }
    static var symbol: String { Page.guide.symbol }
    static var searchKeywords: [String] {
        ["guide", "help", "manual", "quickstart", "cheatsheet", "tips", "snap", "drag",
         "moom", "fullscreen", "modes", "setup", "checklist", "shortcuts", "tutorial", "指南",
         "帮助", "手册", "上手", "教程", "速查", "吸附", "拖动", "全屏",
         "模式", "引导", "快捷键", "space", "update", "空间", "更新", "panel", "menu bar", "面板", "菜单栏", "stacked", "overlap",
         "accordion", "side by side", "叠放", "重叠", "聚焦布局", "并排"]
    }

    static var manualURL: URL {
        let path = interfaceIsChinese ? "docs/manual.zh-CN.md" : "docs/manual.md"
        return URL(string: "https://github.com/cliecy/WorkspaceMenu/blob/main/\(path)")!
    }

    static var gettingStartedURL: URL {
        let path = interfaceIsChinese ? "docs/getting-started.zh-CN.md" : "docs/getting-started.md"
        return URL(string: "https://github.com/cliecy/WorkspaceMenu/blob/main/\(path)")!
    }

    var body: some View {
        SettingsPageScroll {
            checklistCard
            panelCard
            if model.unified { keepLayoutCard } else { behavioursCard }
            DSCard(header: tr("Windows on top of each other", "窗口互相叠放")) {
                Text(Self.stackedWindowsText(key: Self.tilesKeys(in: model.config.config.bindings).first,
                                             unified: model.unified))
                    .dsBody().fixedSize(horizontal: false, vertical: true)
            }
            if model.integrated {
                DSCard(header: tr("macOS Fullscreen", "系统原生全屏")) {
                    Text(model.fullscreenTip).dsBody()
                    Text(tr("When windows are fullscreen, open the panel or Workspaces to exit all and bring them to one desktop. Expand Show windows to exit just one; Workspaces can also visit one.",
                            "有原生全屏窗口时，可在面板或工作区页一键全部退出全屏并移至同一桌面。展开「查看窗口」可单独退出（工作区页还能单独前往）。")).dsCaption()
                }
            }
            snapCard
            cheatsheetCard
            DSCard(header: tr("Check for updates", "检查更新")) {
                Text(tr("Open General → About to check GitHub Releases or turn off daily checks. You choose when to download and install.",
                        "在通用 → 关于中检查 GitHub 发布版本或关闭每日检查。下载和安装由你决定。")).dsBody()
                DSButton(Page.general.title) {
                    model.revealUpdates = true
                    model.perform(.showWindow(.general))
                }
            }
            resourcesCard
        }
    }

    // MARK: 1. Interactive checklist

    static func snapStatus(drag: Bool, auto: Bool, unified: Bool) -> (isOn: Bool, title: String, detail: String) {
        // With Keep layout, new windows take their place or stay where their app puts them. There is no switch for it.
        if unified {
            return (drag, tr("Drag-to-snap", "拖动吸附"), tr("Snap windows while dragging: \(L.onOff(drag))", "拖动窗口时自动吸附：\(L.onOff(drag))"))
        }
        return (drag || auto, tr("Drag-to-snap & Auto-snap", "拖动吸附与新窗口自动吸附"),
         tr("Drag snap: \(L.onOff(drag)) · Auto-snap new windows: \(L.onOff(auto))",
            "拖动吸附：\(L.onOff(drag)) · 新窗口自动吸附：\(L.onOff(auto))"))
    }

    private var checklistCard: some View {
        let hasConflicts = !model.hotkeys.conflicts.isEmpty || !model.hotkeys.failed.isEmpty
        let dragSnapOn = model.modes?.settings.dragSnap ?? true
        let autoSnapOn = model.modes?.settings.autoSnap ?? true
        let activeAppShortcuts = model.hotkeys.shortcuts.count
        let configBindings = model.config.config.bindings.count

        return DSCard(header: tr("Quick setup & status", "快速上手与状态检查")) {
            DSButton(L.openSetup, kind: .plain) { model.openSetup() }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if model.unified {
                    checklistRow(
                        status: .ok,
                        title: L.keepLayout,
                        detail: Self.keepLayoutDetail(model.keepLayoutEverywhere),
                        button: (L.changeEllipsis, { model.perform(.showWindow(.behaviour)) })
                    )
                    DSDivider()
                } else if model.integrated {
                    checklistRow(
                        status: .ok,
                        title: tr("Default window behaviour", "默认窗口行为"),
                        detail: tr("Currently \(model.defaultMode.title). You can change each workspace independently.",
                                   "当前为「\(model.defaultMode.title)」。你可以单独调整每个工作区。"),
                        button: (L.changeEllipsis, { model.perform(.showWindow(.behaviour)) })
                    )
                    DSDivider()
                }
                checklistRow(
                    status: !model.integrated || model.axTrusted ? .ok : .warn,
                    title: L.permissionTitle,
                    detail: !model.integrated
                        ? tr("Handled by the separate AeroSpace app.", "由独立 AeroSpace 应用处理。")
                        : model.axTrusted
                            ? tr("Granted. You can switch workspaces.", "已授权，可以切换工作区。")
                            : model.accessProblem == .notAllowed ? tr("Required to switch workspaces.", "切换工作区需要授权。")
                                : L.accessSentence(model.accessProblem),
                    button: model.integrated && !model.axTrusted
                        ? (model.accessFix.title, { model.perform(model.accessFix.action) })
                        : nil
                )
                if model.integrated {
                    DSDivider()
                    let snap = Self.snapStatus(drag: dragSnapOn, auto: autoSnapOn, unified: model.unified)
                    checklistRow(
                        status: snap.isOn ? .ok : .idle,
                        title: snap.title,
                        detail: snap.detail,
                        button: (L.settings, { model.perform(.showWindow(.behaviour)) })
                    )
                }
                DSDivider()
                checklistRow(
                    status: model.activeMouseBindings.allPassThrough ? .idle : (model.mouseButtonsActive ? .ok : .info),
                    title: tr("Built-in mouse buttons", "内置鼠标按键"),
                    detail: model.mouseSideButtons == .off
                        ? tr("Off — side buttons stay normal Back / Forward.", "已关闭 — 鼠标侧键保持默认前进/后退。")
                        : tr("\(model.activeMouseBindings.summary(model.catalogue)) — works with any 5-button mouse, zero third-party tools needed (hold ⌘ to pass through).",
                             "\(model.activeMouseBindings.summary(model.catalogue)) — 任意带侧键鼠标开箱即用，无需第三方工具（按住 ⌘ 透传给应用）。"),
                    button: model.mouseSideButtons == .off
                        ? (tr("Enable switching", "开启切换"), { model.setMouseSideButtons(.workspaces) })
                        : (Page.shortcuts.title, { model.perform(.showWindow(.shortcuts)) })
                )
                DSDivider()
                let trackpad = HealthModel.trackpadCheck(model.healthContext())
                checklistRow(
                    status: trackpad.status, title: trackpad.title, detail: trackpad.detail,
                    button: trackpad.fix.flatMap(model.action).map { action in
                        (trackpad.fix == .openShortcuts ? Page.shortcuts.title : trackpad.fixTitle ?? "", { model.perform(action) })
                    }
                )
                DSDivider()
                checklistRow(
                    status: hasConflicts ? .warn : .ok,
                    title: tr("Shortcuts", "快捷键"),
                    detail: hasConflicts
                        ? tr("Some shortcuts conflict with your config file or macOS — review them in Shortcuts.",
                             "部分快捷键与配置文件或系统冲突，请在快捷键页面查看。")
                        : tr("\(activeAppShortcuts) app shortcuts · \(configBindings) config bindings active.",
                             "\(activeAppShortcuts) 个应用快捷键 · \(configBindings) 个配置文件绑定生效中。"),
                    button: (Page.shortcuts.title, { model.perform(.showWindow(.shortcuts)) })
                )
            }
        }
    }

    /// The guide's Keep layout row: whether all, none or some workspaces keep their layout.
    static func keepLayoutDetail(_ everywhere: Bool?) -> String {
        switch everywhere {
        case true?: return tr("On in all workspaces. You can change each workspace in the panel.",
                              "所有工作区都已打开。你可以在面板里单独调整每个工作区。")
        case false?: return tr("Off in all workspaces. You can change each workspace in the panel.",
                               "所有工作区都已关闭。你可以在面板里单独调整每个工作区。")
        case nil: return tr("On in some workspaces. You can change each workspace in the panel.",
                            "部分工作区已打开。你可以在面板里单独调整每个工作区。")
        }
    }

    private func checklistRow(
        status: HealthStatus,
        title: String,
        detail: String,
        button: (String, () -> Void)?
    ) -> some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            StatusDot(status)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
                Text(detail).dsCaption().fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Space.m)
            if let (label, action) = button {
                DSButton(label, action: action)
            }
        }
        .padding(.vertical, DS.Space.xxs)
    }

    // MARK: 2. Three window behaviours

    struct KeyHints {
        let keys: [String: [String]]

        init(bindings: [String: [String]], shortcuts: [String: Shortcut]) {
            let rows = ShortcutsPage.modeAdaptationRows(bindings: bindings, appShortcuts: shortcuts)
            var result = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.keys) })
            result["undo"] = ConfigActionMap.effectiveKeys(for: .undoLayout, appShortcuts: shortcuts,
                                                          configBindings: bindings)
            result["toggle"] = ConfigActionMap.effectiveKeys(for: .toggleAutomaticOnDemand, appShortcuts: shortcuts,
                                                            configBindings: bindings)
            keys = result
        }

        func label(_ id: String, _ title: String) -> String {
            guard let active = keys[id], !active.isEmpty else { return title }
            return title + " (" + active.joined(separator: " / ") + ")"
        }
    }

    // MARK: Stacked windows

    /// Why windows can cover each other, without calling it a problem: a Focus layout may be what you chose.
    /// `key` is the shortcut that puts them side by side, if the config binds one.
    static func stackedWindowsText(key: String?, unified: Bool = false) -> String {
        let way = key.map { tr("press \($0)", "请按 \($0)") }
            ?? tr("bind a key to layout tiles accordion in your config file", "请在配置文件里为 layout tiles accordion 绑定一个按键")
        // With Keep layout there is no Focus layout: an upgraded Focus workspace keeps its stacked Free tiling tree.
        if unified {
            return tr("If tiled windows sit on top of each other, with the focused one taking most of the space and the others showing as thin edges, the workspace keeps Maximize all, or uses Free tiling with its windows stacked. You may have pressed a layout key some time ago, or it was a Focus workspace before the upgrade; it stays until you change it. To put the windows side by side, \(way), or choose another layout for that workspace in the panel.",
                      "如果平铺的窗口互相叠放，当前窗口占据大部分空间、其他窗口只露出边缘，说明这个工作区保持全部最大化，或者用的是自由平铺、窗口叠放在一起。这可能是之前按过布局快捷键，也可能是升级前的聚焦工作区；它会一直保持到你更改。想让窗口并排，\(way)，或在面板中为这个工作区换一种布局。")
        }
        return tr("If tiled windows sit on top of each other, with the focused one taking most of the space and the others showing as thin edges, the workspace uses a Focus layout. You may have chosen it, or pressed a layout key some time ago; it stays until you change it. To put the windows side by side, \(way), or choose another layout for that workspace.",
                  "如果平铺的窗口互相叠放，当前窗口占据大部分空间、其他窗口只露出边缘，说明这个工作区用的是聚焦布局。这可能是你选的，也可能是之前按过布局快捷键；它会一直保持到你更改。想让窗口并排，\(way)，或为这个工作区换一种布局。")
    }

    /// The keys of `layout` bindings that bring tiles back, such as ⌥/ for `layout tiles accordion`.
    static func tilesKeys(in bindings: [String: [String]]) -> [String] {
        bindings.filter { _, commands in
            commands.contains { command in
                let words = ConfigActionMap.tokens(command)
                guard words.first == "layout" else { return false }
                let rest = Set(words.dropFirst())
                return rest.contains("tiles") || rest.contains("h_tiles") || rest.contains("v_tiles")
            }
        }
        .map(\.key).sorted().map { Shortcut(aerospace: $0)?.display ?? $0 }
    }

    // MARK: 2. The menu bar and its panel

    /// What the panel card says, as (English, Chinese) pairs: open it from the strip, browse details, what it
    /// can adjust, and that switching stays on shortcuts and mouse buttons.
    static let panelPoints: [(en: String, zh: String)] = [
        ("Click the menu bar strip, left or right, to open the panel on that display. It starts with the workspace shown there, or with the one you clicked if you choose that in Settings › Menu bar.",
         "单击菜单栏条（左键右键都一样），面板会在那块屏上打开，先选中那里正在显示的工作区。也可以在设置 › 菜单栏里改成选中你点到的工作区。"),
        ("Click a workspace to see its details in the panel. Browsing workspaces and windows leaves every display unchanged.",
         "单击工作区可在面板里查看详情。浏览工作区和窗口时，所有屏幕都保持原来的工作区。"),
        ("See every display where it really is, with each workspace's apps.",
         "按真实位置看到每块显示器，以及每个工作区里的应用。"),
        ("Drag a workspace onto another display to keep it there; drag a window card onto another workspace to move that window.",
         "把工作区拖到另一块屏上就固定在那里；把窗口卡片拖到别的工作区就把那个窗口移过去。"),
        ("Set each workspace to Manual, Arrange by layout or Auto-tile, and pick its layout.",
         "为每个工作区单独选择手动摆放、按布局排列或自动平铺，并选择它的布局。"),
        ("The line under the layouts says which way windows run; its button changes the direction, like ⌥\\.",
         "布局下面那行写出窗口怎么排，旁边的按钮改方向，和 ⌥\\ 一样。"),
        ("Switch workspaces with your shortcuts and mouse buttons. Nothing in the menu bar switches them. Return or Esc closes the panel.",
         "切换工作区请用快捷键和鼠标按键，菜单栏里的点击都不会切换。按回车或 Esc 关闭面板。"),
    ]

    /// The panel point about window behaviours, and what it says with the unified window mode.
    static let behaviourPoint = 4
    static let keepLayoutPoint = (
        en: "Turn Keep layout on or off for each workspace, and pick its layout.",
        zh: "为每个工作区单独开关保持布局，并选择它的布局。"
    )

    private var panelCard: some View {
        DSCard(header: tr("The menu bar and its panel", "菜单栏和面板")) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(Self.panelPoints.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: DS.Space.xs) {
                        Text("·").dsCaption()
                        let point = model.unified && index == Self.behaviourPoint ? Self.keepLayoutPoint : Self.panelPoints[index]
                        Text(tr(point.en, point.zh))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var hints: KeyHints {
        KeyHints(bindings: model.config.config.bindings, shortcuts: model.hotkeys.shortcuts)
    }

    private var behavioursCard: some View {
        let keys = hints
        return DSCard(header: tr("Three levels of window management", "三种窗口行为，逐级自动化")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(alignment: .top, spacing: DS.Space.m) {
                    modeColumn(
                        mode: .native,
                        bestFor: tr("1 · Place windows yourself", "1 · 自己摆放窗口"),
                        bullets: [
                            tr("Windows stay where you put them", "窗口留在你放的位置"),
                            keys.label("fullscreen", tr("Maximize", "最大化")),
                            keys.label("focus", tr("Focus a window", "聚焦窗口")),
                            keys.label("resize", tr("Resize", "调整大小")),
                        ]
                    )
                    modeColumn(
                        mode: .onDemand,
                        bestFor: tr("2 · Rectangle / Moom-style snapping", "2 · Rectangle / Moom 式吸附与布局"),
                        bullets: [
                            tr("Auto-snap new windows or drag to edges", "可自动吸附新窗口，也可拖动吸附"),
                            tr("Hold ⌥ while dragging to pick any slot", "拖动时按住 ⌥ 显示全部槽位并直投"),
                            keys.label("fullscreen", tr("Maximize and restore freely", "自由最大化和还原")),
                        ]
                    )
                    modeColumn(
                        mode: .automatic,
                        bestFor: tr("3 · Code and terminals without overlap", "3 · 编程和终端，互不遮挡"),
                        bullets: [
                            tr("New windows divide the screen automatically", "新窗口自动切分屏幕，无遮挡"),
                            keys.label("focus", tr("Focus a tile", "聚焦窗口")),
                            keys.label("move", tr("Move or swap tiles", "移动或交换窗口")),
                            keys.label("fullscreen", tr("Maximize and restore a tile", "铺满屏幕并还原")),
                        ]
                    )
                }
                Text(tr("Keep your first workspace manual. Try layouts for chat on Workspace 2 and auto-tiling for code on Workspace 3.",
                        "第一个工作区保留手动摆放，工作区 2 可按布局排列聊天窗口，工作区 3 可自动平铺代码窗口。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// With the unified window mode: one switch, Keep layout, and what each state does.
    private var keepLayoutCard: some View {
        let keys = hints
        return DSCard(header: tr("Keep layout", "保持布局")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(alignment: .top, spacing: DS.Space.m) {
                    keepColumn(
                        title: tr("Keep layout on", "保持布局：开"), symbol: "lock.fill",
                        bestFor: tr("Tiles that stay in their layout", "窗口平铺，一直保持布局"),
                        bullets: [
                            tr("New windows take their slot; closing one lets the others fill the gap",
                               "新窗口直接进入槽位；关掉一个，其余的补位"),
                            tr("Resize a window and its neighbours follow", "调整一个窗口大小，相邻窗口跟着变"),
                            tr("Drop a window on another to swap them", "把窗口拖到另一个窗口上即可交换"),
                            keys.label("move", tr("Move or swap tiles", "移动或交换窗口")),
                        ]
                    )
                    keepColumn(
                        title: tr("Keep layout off", "保持布局：关"), symbol: "lock.open",
                        bestFor: tr("Windows stay where you put them", "窗口留在你放的位置"),
                        bullets: [
                            tr("Pick a layout to arrange the windows once", "点一个布局，把窗口排一次"),
                            tr("Drag to an edge to snap; hold ⌥ to pick any slot", "拖到边缘吸附；按住 ⌥ 可选任意槽位"),
                            keys.label("undo", tr("Undo arrangement", "撤销排列")),
                            keys.label("fullscreen", tr("Maximize and restore freely", "自由最大化和还原")),
                        ]
                    )
                }
                Text(keys.label("toggle", tr("Turn Keep layout on or off", "开关保持布局")) + tr(". Both use the same layouts; Free tiling splits wherever windows open, like AeroSpace.",
                        "。两种状态使用同一份布局；自由平铺像 AeroSpace 一样在窗口打开处切分。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keepColumn(title: String, symbol: String, bestFor: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: symbol).font(.system(size: DS.Icon.row)).foregroundStyle(DS.text)
                Text(title).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
            }
            Text(bestFor).font(DS.Font.caption).foregroundStyle(DS.info)
            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: DS.Space.xs) {
                    Text("·").dsCaption()
                    Text(bullet).dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
        .dsHairline(radius: DS.Radius.control)
    }

    private func modeColumn(mode: WindowMode, bestFor: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: mode.symbol).symbolRenderingMode(.hierarchical)
                    .font(.system(size: DS.Icon.row)).foregroundStyle(DS.text)
                Text(mode.title).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
            }
            Text(bestFor).font(DS.Font.caption).foregroundStyle(DS.info)
            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: DS.Space.xs) {
                    Text("·").dsCaption()
                    Text(bullet).dsCaption().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted))
        .dsHairline(radius: DS.Radius.control)
    }

    // MARK: 3. Drag-to-snap visual guide

    private var snapCard: some View {
        DSCard(header: model.unified ? tr("Moom-style drag-to-snap", "Moom 风格拖动吸附")
                                     : tr("Moom-style drag-to-snap & auto-snap", "Moom 风格拖动吸附与自动吸附")) {
            DSButton(Page.layouts.title, kind: .plain) { model.perform(.showWindow(.layouts)) }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(alignment: .top, spacing: DS.Space.l) {
                    snapEdgeDiagram
                    snapAllSlotsDiagram
                }
                if model.integrated {
                    DSDivider()
                    DSToggleRow(
                        title: tr("Snap windows while dragging", "拖动窗口时自动吸附"),
                        caption: tr("Drag to an edge or corner and release to snap. ", "拖至边缘或角落后松开即可吸附。")
                            + hints.label("undo", tr("Undo arrangement", "撤销排列")),
                        isOn: Binding(get: { model.modes?.settings.dragSnap ?? true }, set: { model.setDragSnap($0) })
                    )
                    if !model.unified { DSToggleRow(
                        title: tr("Auto-snap new windows to layout", "新窗口自动按布局吸附"),
                        caption: tr("New windows fit the chosen layout. You can still move them freely. ",
                                    "新窗口自动按所选布局排列，之后仍可自由移动。")
                            + hints.label("fullscreen", tr("Maximize and restore", "最大化和还原")),
                        isOn: Binding(get: { model.modes?.settings.autoSnap ?? true }, set: { model.setDefaultAutoSnap($0) })
                    ) }
                }
            }
        }
    }

    private var snapEdgeDiagram: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(DS.muted)
                    .dsHairline(radius: DS.Radius.control)
                VStack(spacing: 4) {
                    // Top edge = maximize
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(DS.statusTint(DS.info))
                        .overlay(Text(tr("Top edge → Maximize", "顶部边缘 → 最大化")).font(DS.Font.caption).foregroundStyle(DS.info))
                        .frame(height: 22)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(DS.statusTint(DS.info))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(DS.info.opacity(0.6), lineWidth: 1)
                            )
                            .overlay(Text(tr("Left / Corner", "左侧 / 角落")).font(DS.Font.caption).foregroundStyle(DS.info))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(DS.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .overlay(Text(tr("Right / Corner", "右侧 / 角落")).dsCaption())
                    }
                }
                .padding(8)
            }
            .frame(height: 102)
            Text(tr("1. Drag to screen edge or corner", "1. 拖到屏幕边缘或角落")).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
            Text(tr("Snaps into the nearest slot of this workspace's active layout (respecting your gaps).",
                    "自动贴合当前工作区布局的对应槽位，并保留你设置的窗口间距。"))
                .dsCaption().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var snapAllSlotsDiagram: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(DS.muted)
                    .dsHairline(radius: DS.Radius.control)
                HStack(spacing: 4) {
                    slotBox("1", highlighted: false)
                    slotBox("2", highlighted: true)
                    VStack(spacing: 4) {
                        slotBox("3", highlighted: false)
                        slotBox("4", highlighted: false)
                    }
                }
                .padding(8)
            }
            .frame(height: 102)
            Text(tr("2. Hold ⌥ while dragging", "2. 拖动时按住 ⌥ (Option)")).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
            Text(tr("Reveals every numbered slot of your layout — including custom 3-column or saved layouts — drop straight into any slot.",
                    "立即显示当前布局的全部编号槽位（包括三列或自定义布局），松手即精准落位。"))
                .dsCaption().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func slotBox(_ number: String, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(highlighted ? DS.statusTint(DS.info) : DS.card.opacity(0.6))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(highlighted ? DS.info : DS.divider, lineWidth: highlighted ? 1.5 : 1)
            )
            .overlay(
                Text(number).font(DS.Font.number).foregroundStyle(highlighted ? DS.info : DS.textMuted)
            )
    }

    // MARK: 4. Live shortcut cheatsheet

    private var cheatsheetCard: some View {
        let sections = Self.cheatsheetSections(
            appShortcuts: model.availableShortcuts,
            configBindings: model.config.config.bindings,
            mouseSideButtons: model.mouseSideButtons,
            mouseBindings: model.activeMouseBindings,
            trackpad: model.activeTrackpad,
            unified: model.unified,
            notes: model.config.config.notes["main"] ?? [:],
            catalogue: model.catalogue
        )
        return DSCard(header: tr("Your live shortcut cheatsheet", "你的快捷键速查表")) {
            DSButton(tr("View all shortcuts", "查看全部快捷键"), kind: .plain) { model.perform(.showWindow(.shortcuts)) }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if model.holdShortcutsWorks {
                    Text(HoldShortcutsText.tip(model.holdModifier)).dsBody().fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 { DSDivider() }
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(section.title).dsSection()
                        ForEach(section.items) { item in
                            HStack(alignment: .center, spacing: DS.Space.m) {
                                Text(item.label).dsBody()
                                Spacer(minLength: DS.Space.m)
                                if item.keys.isEmpty {
                                    Text(tr("Unassigned", "未设置")).dsCaption()
                                } else {
                                    PillFlow {
                                        ForEach(item.keys.prefix(4), id: \.self) { KeyHint($0).fixedSize() }
                                    }
                                }
                            }
                            .frame(minHeight: 24)
                        }
                    }
                }
            }
        }
    }

    struct CheatsheetItem: Identifiable, Equatable {
        let id: String
        let label: String
        let keys: [String]
    }

    struct CheatsheetSection: Identifiable, Equatable {
        let id: String
        let title: String
        let items: [CheatsheetItem]
    }

    /// Builds a clean, grouped, deduplicated live shortcut summary from the user's current shortcuts.
    /// Every action appears once with its single active key (explicit app shortcut or reused config key).
    static func cheatsheetSections(
        appShortcuts: [String: Shortcut],
        configBindings: [String: [String]],
        mouseSideButtons: MouseSideButtonsMode = .workspaces,
        mouseBindings: MouseButtonBindings = .workspaces,
        trackpad: TrackpadBindings = .off,
        unified: Bool = false,
        notes: [String: String] = [:],
        catalogue: ShortcutCatalogue? = nil
    ) -> [CheatsheetSection] {
        func resolved(_ action: ModeAction) -> [String] {
            ConfigActionMap.effectiveKeys(for: action, appShortcuts: appShortcuts, configBindings: configBindings)
        }
        func configKeys(matching predicate: ([String]) -> Bool) -> [String] {
            configBindings
                .filter { _, cmds in cmds.contains { predicate(BindingText.tokens($0)) } }
                .keys.sorted()
                .map { Shortcut(aerospace: $0)?.display ?? $0 }
        }

        let workspaceKeys = WorkspaceKeys(app: appShortcuts, bindings: configBindings)
        func example(_ id: String, _ label: String, _ keys: [String: String]) -> CheatsheetItem {
            guard let name = keys.keys.min(by: WorkspaceConfig.workspaceOrder), let key = keys[name] else {
                return CheatsheetItem(id: id, label: label, keys: [])
            }
            return CheatsheetItem(id: id, label: "\(label) · \(L.workspace(name))", keys: [key])
        }
        let backAndForth = configKeys { $0.first == "workspace-back-and-forth" }

        let layoutsSection = CheatsheetSection(
            id: "layouts",
            title: tr("Quick arrange & window behaviour", "快速排列与窗口行为"),
            items: [
                CheatsheetItem(id: "toggle", label: ModeAction.toggleAutomaticOnDemand.title(unified: unified), keys: resolved(.toggleAutomaticOnDemand)),
                CheatsheetItem(id: "next", label: ModeAction.nextLayout.title, keys: resolved(.nextLayout)),
                CheatsheetItem(id: "prev", label: ModeAction.previousLayout.title, keys: resolved(.previousLayout)),
                CheatsheetItem(id: "flip", label: ModeAction.flipOrientation.title, keys: resolved(.flipOrientation)),
                CheatsheetItem(id: "apply", label: ModeAction.applyLayout(nil).title, keys: resolved(.applyLayout(nil))),
                CheatsheetItem(id: "undo", label: ModeAction.undoLayout.title, keys: resolved(.undoLayout)),
            ]
        )

        let windowRowIds: Set<String> = ["fullscreen", "focus", "move", "resize", "toggle-float"]
        let adapted = ShortcutsPage.modeAdaptationRows(bindings: configBindings, appShortcuts: appShortcuts)
            .filter { windowRowIds.contains($0.id) }
        let windowSection = CheatsheetSection(
            id: "window",
            title: unified ? tr("Window control", "窗口控制") : tr("Window control (adapts to every mode)", "窗口控制（自动适配三种模式）"),
            items: adapted.map { CheatsheetItem(id: $0.id, label: $0.action, keys: $0.keys) }
        )

        let catalogue = catalogue ?? ShortcutCatalogue(bindings: configBindings, unified: unified)
        let gestures = trackpad.rows(catalogue).map { tr("\($0.keys): \($0.title)", "\($0.keys)：\($0.title)") }
        let mouseLabel: [String] = switch mouseSideButtons {
        case .workspaces: [tr("Back / Forward (hold ⌘ to pass through)", "后退 / 前进（按住 ⌘ 透传）")]
        case .forwardOnly: [tr("Forward button (hold ⌘ to pass through)", "前进键（按住 ⌘ 透传）")]
        case .custom: mouseBindings.rows(catalogue)
            .map { tr("\($0.keys): \($0.title)", "\($0.keys)：\($0.title)") }
        case .off: [tr("Off", "已关闭")]
        }

        let workspaceSection = CheatsheetSection(
            id: "workspaces",
            title: tr("Workspaces", "工作区切换"),
            items: [
                example("ws-go", tr("Switch workspace", "切换工作区"), workspaceKeys.go),
                example("ws-move", tr("Move window", "移动窗口"), workspaceKeys.move),
                CheatsheetItem(
                    id: "ws-back",
                    label: L.lastWorkspace,
                    keys: backAndForth
                ),
                CheatsheetItem(
                    id: "ws-mouse",
                    label: mouseSideButtons == .custom ? tr("Mouse buttons", "鼠标按键")
                        : tr("Mouse side buttons (pointer's display)", "鼠标侧键（切换指针所在屏幕工作区）"),
                    keys: mouseLabel
                ),
            ] + (gestures.isEmpty ? [] : [CheatsheetItem(id: "ws-trackpad", label: ShortcutSheet.Kind.trackpad.title, keys: gestures)])
        )

        let appSection = CheatsheetSection(
            id: "app",
            title: tr("Inside WorkspaceMenu", "WorkspaceMenu 窗口内"),
            items: [
                CheatsheetItem(id: "app-search", label: tr("Search workspaces & settings", "搜索工作区与设置"), keys: ["⌘F"]),
                CheatsheetItem(id: "app-all", label: L.allDisplays, keys: ["⌘0"]),
                CheatsheetItem(id: "app-settings", label: Page.general.title, keys: ["⌘,"]),
                CheatsheetItem(id: "app-guide", label: Page.guide.title, keys: ["⌘/"]),
                CheatsheetItem(id: "app-inspector", label: tr("Toggle inspector", "显示 / 隐藏检查器"), keys: ["⌥⌘I"]),
                CheatsheetItem(id: "app-reload", label: L.reloadConfig, keys: ["⌘R"]),
                CheatsheetItem(id: "app-undo", label: tr("Undo last change", "撤销上次修改"), keys: ["⌘Z"]),
            ]
        )

        // The commands the user wrote, under the names the shortcut panel gives them.
        let own = configBindings.filter { $0.value.contains(where: CommandName.isCustom) }.sorted { $0.key < $1.key }.map { key, commands in
            CheatsheetItem(id: "own-" + key, label: BindingText.describe(commands, unified: unified, note: notes[key]),
                           keys: [Shortcut(aerospace: key)?.display ?? key])
        }
        let ownSection = CheatsheetSection(id: "own", title: tr("Your own commands", "你自己的命令"), items: own)

        return [layoutsSection, windowSection, workspaceSection] + (own.isEmpty ? [] : [ownSection]) + [appSection]
    }

    // MARK: 5. Full documentation & quick links

    private var resourcesCard: some View {
        DSCard(header: tr("Handbook & troubleshooting", "完整手册与排查")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text(tr("Read the full bilingual handbook for custom layouts.json templates, multi-display commuter setups, app rules cookbooks, and troubleshooting.",
                        "完整中英双语手册包含自定义 layouts.json 模板、多屏通勤方案、常用应用规则配方和详尽排查指南。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Space.s) {
                    DSButton(tr("Open full manual", "打开完整手册"), kind: .primary) {
                        model.perform(.openURL(Self.manualURL))
                    }
                    DSButton(tr("Getting started", "新手引导")) {
                        model.perform(.openURL(Self.gettingStartedURL))
                    }
                    DSButton(Page.rules.title) { model.perform(.showWindow(.rules)) }
                    DSButton(Page.health.title) { model.perform(.showWindow(.health)) }
                }
            }
        }
    }
}
