import AppKit
import SwiftUI

/// Settings for window management modes, layouts and shortcuts.
struct ModesView: View {
    @ObservedObject var model: OverviewModel
    @SwiftUI.State private var layoutName = ""
    @SwiftUI.State private var layoutRatios = "1:2:1"
    @SwiftUI.State private var layoutError = ""

    private var modes: WindowModeController? { model.engine == .integrated ? model.modes : nil }

    var body: some View {
        // Reading the revision makes the page refresh after any settings change.
        let _ = model.modeRevision
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let modes {
                    defaults(modes)
                    Divider()
                    workspaces(modes)
                    Divider()
                    customLayouts(modes)
                    Divider()
                    shortcuts
                } else {
                    unavailable
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 26).padding(.vertical, 10)
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("Window modes need built-in tiling", "窗口管理模式需要内置平铺"), systemImage: "exclamationmark.triangle")
                .font(.system(size: 15, weight: .semibold))
            Text(tr("A separate AeroSpace app always tiles new windows first and cannot keep a floating window's size when it changes layout. WorkspaceMenu therefore offers On-Demand Tiling and Native Floating only with its built-in engine. Choose Built-in tiling under Menu bar → Next launch, then reopen WorkspaceMenu.",
                    "独立运行的 AeroSpace 总会先平铺新窗口，并且在切换布局时无法保持浮动窗口的尺寸，因此按需平铺和原生浮动仅在内置引擎下提供。请在“菜单栏外观 → 下次启动”中选择内置平铺，然后重新打开 WorkspaceMenu。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func defaults(_ modes: WindowModeController) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Default for workspaces", "工作区默认模式")).font(.system(size: 15, weight: .semibold))
            Picker(tr("Mode", "模式"), selection: Binding(get: { modes.settings.defaultMode }, set: { modes.setDefault($0) })) {
                ForEach(WindowMode.allCases, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }.pickerStyle(.segmented).labelsHidden()
            Text(modes.settings.defaultMode.summary).foregroundStyle(.secondary).font(.caption)
            if let stage = model.stageManager {
                Toggle(tr("Turn off Stage Manager in tiling workspaces", "在平铺工作区关闭台前调度"), isOn: Binding(
                    get: { stage.enabled },
                    set: { stage.enabled = $0; modes.changed() }))
                Text(tr("Stage Manager is one switch for the whole Mac. WorkspaceMenu turns it off while any visible workspace uses Automatic or On-Demand Tiling, and puts your own setting back when all are Native Floating and when it quits.",
                        "台前调度是整台 Mac 共用的开关。只要有可见的工作区为自动平铺或按需平铺，WorkspaceMenu 就会关闭它；全部为原生浮动或退出时恢复你原来的设置。"))
                    .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            Picker(tr("On-demand layout", "按需平铺布局"),
                   selection: Binding(get: { modes.settings.defaultLayout }, set: { modes.setDefaultLayout($0) })) {
                ForEach(modes.layouts, id: \.id) { Label($0.title, systemImage: $0.symbol).tag($0.id) }
            }.frame(maxWidth: 360)
        }
    }

    private func names(_ modes: WindowModeController) -> [String] {
        let all = Set(model.spaces.map(\.name)).union(modes.settings.workspaces.keys)
        return all.sorted {
            let left = Int($0) ?? Int.max
            let right = Int($1) ?? Int.max
            return left == right ? $0 < $1 : left < right
        }
    }

    private func workspaces(_ modes: WindowModeController) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Workspaces", "各工作区")).font(.system(size: 15, weight: .semibold))
            Text(tr("Settings follow the workspace name and are restored after a restart.",
                    "设置按工作区名称保存，重新启动后自动恢复。"))
                .font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(names(modes), id: \.self) { name in
                    WorkspaceModeRow(name: name, modes: modes, live: model.spaces.contains { $0.name == name },
                                     focused: model.spaces.contains { $0.name == name && $0.focus }) { action in
                        model.perform(.windowMode(action, workspace: name))
                    }
                }
            }
        }
    }

    private func customLayouts(_ modes: WindowModeController) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Custom layouts", "自定义布局")).font(.system(size: 15, weight: .semibold))
            ForEach(modes.customLayouts, id: \.id) { layout in
                HStack {
                    Label(layout.title, systemImage: layout.symbol)
                    Text(layout.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        do { try modes.removeCustomLayout(layout.id) } catch { layoutError = error.localizedDescription }
                    } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        .help(tr("Remove layout", "删除布局"))
                }
            }
            HStack(spacing: 8) {
                TextField(tr("Name", "名称"), text: $layoutName).frame(width: 150)
                TextField(tr("Column ratios, e.g. 1:2:1", "列宽比例，例如 1:2:1"), text: $layoutRatios).frame(width: 170)
                Button(tr("Add", "添加")) {
                    guard let ratios = CustomLayoutFile.ratios(layoutRatios) else {
                        layoutError = tr("Use 1 to 12 positive numbers separated by colons.", "请输入 1 至 12 个以冒号分隔的正数。")
                        return
                    }
                    let name = layoutName.trimmingCharacters(in: .whitespaces).isEmpty
                        ? tr("Columns ", "分列 ") + layoutRatios : layoutName
                    do {
                        _ = try modes.saveColumnLayout(name: name, ratios: ratios)
                        layoutError = ""
                        layoutName = ""
                    } catch { layoutError = error.localizedDescription }
                }
            }
            HStack(spacing: 12) {
                Button(tr("Edit layouts.json", "编辑 layouts.json")) {
                    do {
                        try modes.ensureLayoutsFile()
                        NSWorkspace.shared.open([modes.layoutsFile],
                                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                configuration: NSWorkspace.OpenConfiguration())
                    } catch { layoutError = error.localizedDescription }
                }
                Button(tr("Reload", "重新载入")) { modes.reloadLayouts(); model.modeRevision += 1 }
            }
            Text(tr("layouts.json also accepts free-form slots: [x, y, width, height] in fractions of the workspace. Extra windows share the last slot.",
                    "layouts.json 也支持自由槽位：[x, y, 宽, 高]，取值为工作区的比例。多出的窗口共享最后一个槽位。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(modes.layoutErrors + (layoutError.isEmpty ? [] : [layoutError]), id: \.self) {
                Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Global shortcuts", "全局快捷键")).font(.system(size: 15, weight: .semibold))
            Text(tr("Shortcuts act on the focused workspace. You can also bind `window-mode` and `arrange` in your AeroSpace configuration.",
                    "快捷键作用于当前工作区。也可在 AeroSpace 配置中绑定 `window-mode` 与 `arrange` 命令。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(ModeAction.bindable, id: \.key) { action in
                    GridRow {
                        Label(action.title, systemImage: action.symbol)
                        ShortcutRecorder(action: action.key) { model.modeRevision += 1 }
                    }
                }
            }
        }
    }
}

private struct WorkspaceModeRow: View {
    let name: String
    let modes: WindowModeController
    let live: Bool
    let focused: Bool
    let run: (ModeAction) -> Void

    var body: some View {
        let preference = modes.settings.workspaces[name]
        let effective = modes.settings.mode(for: name)
        GridRow {
            HStack(spacing: 6) {
                Image(systemName: effective.symbol).frame(width: 18)
                Text(name).fontWeight(focused ? .bold : .medium).lineLimit(1)
            }
            Picker("", selection: Binding<WindowMode?>(get: { preference?.mode }, set: { mode in
                if let mode, live { run(.setMode(mode)) } else { modes.setOverride(mode, for: name) }
            })) {
                Text(tr("Default · ", "默认 · ") + modes.settings.defaultMode.title).tag(WindowMode?.none)
                Divider()
                ForEach(WindowMode.allCases, id: \.self) { Text($0.title).tag(WindowMode?.some($0)) }
            }.labelsHidden().frame(width: 230)
            Group {
                switch effective {
                case .onDemand:
                    Picker("", selection: Binding(get: { modes.preferredLayout(name).id }, set: { id in
                        if live { run(.applyLayout(id)) } else { modes.setPreferredLayout(id, for: name) }
                    })) {
                        ForEach(modes.layouts, id: \.id) { Label($0.title, systemImage: $0.symbol).tag($0.id) }
                    }.labelsHidden().frame(width: 190)
                case .automatic:
                    Picker("", selection: Binding<String?>(get: { preference?.tiling }, set: { layout in
                        if let layout, live { run(.applyLayout(layout)) } else { modes.setPreferredTiling(layout, for: name) }
                    })) {
                        Text(tr("Configuration default", "配置默认")).tag(String?.none)
                        ForEach(LayoutSpec.tiling, id: \.self) { Text(LayoutSpec.tilingTitle($0)).tag(String?.some($0)) }
                    }.labelsHidden().frame(width: 190)
                case .native:
                    Text(tr("No layout", "不排列")).foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
                }
            }
            Button {
                modes.forget(name)
            } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless).disabled(preference == nil)
                .help(tr("Use the defaults for this workspace", "此工作区恢复默认设置"))
        }
    }
}

/// Click, then press a key combination. Escape cancels and Delete removes the shortcut.
private struct ShortcutRecorder: View {
    let action: String
    let changed: () -> Void
    @SwiftUI.State private var recording = false
    @SwiftUI.State private var monitor: Any?
    @SwiftUI.State private var hint = ""

    var body: some View {
        let center = HotkeyCenter.shared
        let current = center.shortcuts[action]
        HStack(spacing: 6) {
            Button {
                recording ? finish() : start()
            } label: {
                Text(recording ? tr("Press keys…", "请按下快捷键…") : current?.display ?? tr("Record", "录制"))
                    .monospaced().frame(minWidth: 96)
            }
            if current != nil && !recording {
                Button { center.set(action, nil); changed() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).help(tr("Remove shortcut", "移除快捷键"))
            }
            if center.conflicts.contains(action) {
                Label(tr("In use", "已被占用"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .font(.caption).help(tr("A binding in your AeroSpace configuration uses these keys. The binding keeps them.",
                                            "AeroSpace 配置中的绑定使用了此快捷键，该绑定优先。"))
            } else if center.failed.contains(action) {
                Label(tr("In use", "已被占用"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .font(.caption).help(tr("Another app already uses this shortcut.", "其他应用已使用此快捷键。"))
            } else if !hint.isEmpty {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { if recording { finish() } }
        // Recording ends when focus leaves, so shortcuts never stay suspended in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if recording { finish() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording { finish() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.began)) { note in
            if recording, note.object as? String != action { finish() }
        }
    }

    /// Posted when a recorder starts, so only one records at a time.
    private static let began = Notification.Name("WorkspaceMenu.shortcutRecordingBegan")

    private func start() {
        NotificationCenter.default.post(name: Self.began, object: action)
        hint = ""
        recording = true
        HotkeyCenter.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let plain = flags.intersection([.command, .option, .control, .shift]).isEmpty
            if plain && event.keyCode == 53 { // Escape
                finish()
            } else if plain && (event.keyCode == 51 || event.keyCode == 117) { // Delete, Forward Delete
                HotkeyCenter.shared.set(action, nil)
                finish()
            } else {
                let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: flags)
                if shortcut.isAcceptable {
                    finish()
                    HotkeyCenter.shared.set(action, shortcut)
                } else {
                    hint = tr("Add ⌘, ⌥ or ⌃", "请加入 ⌘、⌥ 或 ⌃")
                }
            }
            return nil
        }
    }

    private func finish() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotkeyCenter.shared.suspend(false)
        changed()
    }
}
