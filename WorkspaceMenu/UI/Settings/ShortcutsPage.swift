import AppKit
import SwiftUI

/// Settings › Shortcuts (§4.13): workspace switching in both engines, window behaviour and layout actions
/// with built-in tiling, the panel key, and the bindings from your config file.
struct ShortcutsPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel

    static var title: String { Page.shortcuts.title }
    static var symbol: String { Page.shortcuts.symbol }
    static var searchKeywords: [String] {
        ["shortcut", "hotkey", "key", "keyboard", "binding", "record", "快捷键", "按键", "键盘", "绑定", "录制"]
    }

    static let behaviourActions: [ModeAction] = [
        .toggleAutomaticOnDemand, .cycleMode, .setMode(.automatic), .setMode(.onDemand), .setMode(.native),
    ]
    static let layoutActions: [ModeAction] = [.previousLayout, .nextLayout, .applyLayout(nil), .undoLayout]

    var body: some View {
        SettingsPageScroll { proxy in
            Color.clear.frame(height: 0)
                .onAppear { scroll(proxy) }
                .onChange(of: model.recordingKey) { _, _ in scroll(proxy) }
            workspacesCard
            if model.integrated {
                group(L.windowBehaviour, Self.behaviourActions)
                layoutGroup
                group(tr("Windows", "窗口"), [.toggleFloating])
            } else {
                DSBanner(status: .info,
                         title: tr("Window behaviour and layout shortcuts need built-in tiling.", "窗口行为和布局快捷键需要内置平铺。"),
                         caption: tr("Workspace shortcuts and the panel key work with the separate AeroSpace app.",
                                     "工作区快捷键和面板快捷键在使用独立 AeroSpace 应用时仍可使用。"),
                         primary: (L.switchEllipsis, { model.perform(.showWindow(.general)) }))
            }
            DSCard(header: "WorkspaceMenu") {
                row(tr("Open the panel", "打开面板"), key: "panel")
            }
            configCard
        }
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

    private func group(_ title: String, _ actions: [ModeAction]) -> some View {
        DSCard(header: title, badge: .app) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(actions, id: \.key) { action in row(action.title, key: action.key) }
            }
        }
    }

    private var layoutGroup: some View {
        DSCard(header: L.layout, badge: .app) {
            DSButton(tr("Restore defaults", "恢复默认")) { model.restoreDefaultLayoutShortcuts() }
                .help(tr("Sets default shortcuts for layouts and mode toggle (⌃⌥[, ⌃⌥], ⌃⌥\\, ⌃⌥Z, ⌃⌥M) where free.",
                         "恢复布局与模式切换的默认快捷键（⌃⌥[、⌃⌥]、⌃⌥\\、⌃⌥Z、⌃⌥M），自动避开配置文件已占用按键。"))
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(Self.layoutActions, id: \.key) { action in row(action.title, key: action.key) }
                Text(tr("Your config's tiling layout keys (such as layout tiles/horizontal and layout floating tiling) also cycle layouts and toggle window arrangement in Arrange by layout.",
                        "配置文件中的平铺布局键（如 layout tiles/horizontal 与 layout floating tiling）在按布局排列工作区中也会直接切换布局和排除窗口。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DS.Space.xs)
            }
        }
    }

    // MARK: Workspaces

    private var workspacesCard: some View {
        DSCard(header: tr("Workspaces", "工作区"), badge: .app) {
            DSButton(tr("Fill ⌥1–⌥9", "一键设为 ⌥1–⌥9")) { model.addWorkspaceBindings() }
                .help(tr("Gives Go to workspace 1–9 the shortcuts ⌥1–⌥9 where they are free.",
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
                    HStack(spacing: DS.Space.xs) {
                        ForEach(fromConfig, id: \.self) { binding in
                            KeyHint(Shortcut(aerospace: binding)?.display ?? binding).help(binding)
                        }
                        Text(tr("From config file", "来自配置文件")).dsCaption().lineLimit(1)
                    }
                    .frame(minHeight: 22)
                    Button(tr("Edit in config file…", "在配置文件中编辑…")) { model.perform(.openConfigFile) }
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
        bindings.filter { $0.value.count == 1 && BindingText.tokens($0.value[0]) == [verb, workspace] }
            .map(\.key).sorted()
    }

    // MARK: From your config file

    private var configCard: some View {
        let bindings = model.config.config.bindings.sorted { $0.key < $1.key }
        return DSCard(header: tr("From your config file", "来自配置文件"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if bindings.isEmpty {
                    Text(tr("Your config file has no key bindings.", "配置文件中没有按键绑定。")).dsCaption()
                }
                ForEach(bindings, id: \.key) { binding in
                    HStack(spacing: DS.Space.m) {
                        KeyHint(Shortcut(aerospace: binding.key)?.display ?? binding.key)
                            .frame(minWidth: 70, alignment: .leading)
                            .help(binding.key)
                        Text(BindingText.describe(binding.value)).dsBody().lineLimit(1).truncationMode(.tail)
                            .help(binding.value.joined(separator: "; "))
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 24)
                }
                HStack {
                    DSButton(tr("Edit in config file…", "在配置文件中编辑…"), kind: .plain) { model.perform(.openConfigFile) }
                    Spacer()
                }
                .padding(.top, DS.Space.xs)
                Disclosure(id: "shortcuts.terminal") {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(tr("From Terminal", "终端命令")).dsSection()
                        Text(tr("With built-in tiling, the bundled command-line tool runs these too. Bind them in your config, e.g. alt-shift-m = 'window-mode cycle'.",
                                "使用内置平铺时，内置命令行工具也能执行这些操作。可在配置中绑定，例如 alt-shift-m = 'window-mode cycle'。"))
                            .dsCaption().fixedSize(horizontal: false, vertical: true)
                        ForEach(BindingText.terminalCommands, id: \.command) { item in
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
    /// written.
    static func describe(_ commands: [String]) -> String {
        commands.map(describe(command:)).joined(separator: tr(", then ", "，然后"))
    }

    static func describe(command: String) -> String {
        let words = tokens(command)
        guard let verb = words.first else { return command }
        let rest = Array(words.dropFirst())
        let argument = rest.first { !$0.hasPrefix("-") }
        func direction(_ word: String?) -> String? {
            switch word {
            case "left": return tr("left", "左")
            case "right": return tr("right", "右")
            case "up": return tr("up", "上")
            case "down": return tr("down", "下")
            default: return nil
            }
        }
        switch verb {
        case "workspace":
            if rest.contains("next") { return tr("Next workspace", "下一个工作区") }
            if rest.contains("prev") { return tr("Previous workspace", "上一个工作区") }
            if let argument { return L.goToWorkspace(argument) }
        case "move-node-to-workspace":
            if rest.contains("next") { return tr("Move window to the next workspace", "把窗口移到下一个工作区") }
            if rest.contains("prev") { return tr("Move window to the previous workspace", "把窗口移到上一个工作区") }
            if let argument { return tr("Move window to workspace \(argument)", "把窗口移到工作区 \(argument)") }
        case "workspace-back-and-forth":
            return tr("Back to the last workspace", "返回上一个工作区")
        case "focus":
            if let way = direction(argument) { return tr("Focus the window \(way)", "聚焦\(way)侧窗口") }
        case "move":
            if let way = direction(argument) { return tr("Move window \(way)", "向\(way)移动窗口") }
        case "join-with":
            if let way = direction(argument) { return tr("Join with the window \(way)", "与\(way)侧窗口合并") }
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
            if rest.contains("floating") && rest.contains("tiling") { return tr("Float or tile window", "浮动或平铺窗口") }
            if rest.contains("floating") { return tr("Float window", "浮动窗口") }
            if rest.contains("tiling") { return tr("Tile window", "平铺窗口") }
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
            return tr("Run a command", "运行命令")
        case "window-mode", "arrange":
            if let argument, let action = ModeAction.parse(command: verb, action: argument) { return action.title }
        default:
            break
        }
        return command
    }

    /// Words of a command, keeping quoted names such as "my desk" together and without their quotes.
    static func tokens(_ command: String) -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var started = false
        for character in command {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                started = true
            } else if character.isWhitespace {
                if started || !word.isEmpty { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(character)
            }
        }
        if started || !word.isEmpty { words.append(word) }
        return words
    }

    /// The commands WorkspaceMenu adds to the command-line tool, with what they do.
    static var terminalCommands: [(command: String, title: String)] {
        [("window-mode toggle", ModeAction.toggleAutomaticOnDemand.title),
         ("window-mode cycle", ModeAction.cycleMode.title),
         ("window-mode automatic", ModeAction.setMode(.automatic).title),
         ("window-mode on-demand", ModeAction.setMode(.onDemand).title),
         ("window-mode native", ModeAction.setMode(.native).title),
         ("window-mode toggle-floating", ModeAction.toggleFloating.title),
         ("arrange next", ModeAction.nextLayout.title),
         ("arrange prev", ModeAction.previousLayout.title),
         ("arrange undo", ModeAction.undoLayout.title),
         ("arrange apply", ModeAction.applyLayout(nil).title),
         ("arrange <layout-id>", tr("Arrange with that layout", "按该布局排列"))]
    }
}
