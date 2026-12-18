import AppKit
import SwiftUI

/// Settings › Advanced (§4.15): the config file, its backups, the layouts file, the command line,
/// integrations and debugging.
struct AdvancedPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @AppStorage(MenuBarStripHost.debugStatusKey) private var debugStatusFile = false

    static var title: String { Page.advanced.title }
    static var symbol: String { Page.advanced.symbol }
    static var searchKeywords: [String] {
        ["config", "aerospace.toml", "backup", "restore", "CLI", "command line", "terminal", "karabiner", "debug",
         "integration", "layouts.json", "配置", "备份", "恢复", "命令行", "终端", "调试", "集成"]
    }

    static let statusFile = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenu-status.txt")

    var body: some View {
        SettingsPageScroll {
            configCard
            backupsCard
            layoutsCard
            commandLineCard
            integrationsCard
            DSCard(header: tr("Debug", "调试")) {
                DSToggleRow(title: tr("Write a status file for debugging", "写入调试状态文件"),
                            caption: HealthModel.abbreviated(Self.statusFile), isOn: Binding(get: { debugStatusFile }, set: {
                                model.setFlag(MenuBarStripHost.debugStatusKey, $0, default: false,
                                              title: tr("Write a status file for debugging", "写入调试状态文件"))
                            }))
            }
        }
        .onAppear { model.config.reloadIfChangedOnDisk() }
    }

    // MARK: Config file

    private var configCard: some View {
        DSCard(header: tr("Config file", "配置文件"), badge: .config) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                switch model.config.state {
                case .missing:
                    DSBanner(status: .info,
                             title: tr("No config file. Built-in defaults are in use. One is created when you first change a setting that lives there.",
                                       "没有配置文件，正在使用内置默认设置。首次更改相关设置时会自动创建。"),
                             primary: (L.createConfigFile, { model.perform(.createConfigFile) }))
                case .duplicate, .broken:
                    ConfigLockBanner(model: model)
                case .ready, .loading:
                    EmptyView()
                }
                if model.config.changedOutside {
                    DSBanner(status: .warn, title: tr("The config file changed outside WorkspaceMenu.", "配置文件已在外部修改。"),
                             primary: (tr("Load changes", "载入更改"), {
                                 model.config.load()
                                 model.perform(.reload)
                             }))
                }
                Text(HealthModel.abbreviated(model.config.configFile ?? model.config.newConfigFile))
                    .font(DS.Font.mono).foregroundStyle(model.config.configFile == nil ? DS.textMuted : DS.text)
                    .textSelection(.enabled)
                Text(tr("WorkspaceMenu changes only the lines it needs and keeps your comments and formatting. It backs the file up before saving.",
                        "只改动相关行，保留注释和格式；保存前自动备份。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Space.s) {
                    DSButton(L.openInEditor) { model.perform(.openConfigFile) }
                    DSButton(L.showInFinder) {
                        if case .duplicate(let urls) = model.config.state { revealInFinder(urls) } else { model.perform(.revealConfigFile) }
                    }
                    .disabled(model.config.configFile == nil)
                    DSButton(L.reloadConfig, symbol: "arrow.clockwise", shortcut: "⌘R") { model.perform(.reload) }
                }
            }
        }
    }

    // MARK: Backups

    private var backups: [URL] {
        model.config.backups.sorted { (ConfigStore.backupDate($0) ?? .distantPast) > (ConfigStore.backupDate($1) ?? .distantPast) }
    }

    private var backupsCard: some View {
        let backups = backups
        return DSCard(header: tr("Backups", "备份")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.m) {
                    Text(Self.backupCount(backups.count)).dsBody()
                    Spacer(minLength: DS.Space.m)
                    DSButton(L.showInFinder) { revealInFinder(Array(backups.prefix(1))) }
                        .disabled(backups.isEmpty)
                }
                if !backups.isEmpty {
                    Disclosure(id: "advanced.backups", title: tr("Newest backups", "最近的备份")) {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            ForEach(backups.prefix(10), id: \.self) { backup in
                                HStack(spacing: DS.Space.m) {
                                    Text(Self.label(backup)).dsBody().help(backup.path)
                                    Spacer(minLength: DS.Space.m)
                                    InlineConfirm(tr("Restore", "恢复"), confirmTitle: tr("Restore", "恢复"),
                                                  explanation: tr("Replaces your config with this backup. The current file is backed up first.",
                                                                  "用此备份替换配置，当前文件会先备份。")) {
                                        restore(backup)
                                    }
                                    .settingsDisabled(model.configLockReason)
                                }
                                .frame(minHeight: DS.Height.row)
                            }
                        }
                    }
                    InlineConfirm(tr("Delete backups older than 30 days", "删除 30 天前的备份"),
                                  confirmTitle: tr("Move to Trash", "移到废纸篓"),
                                  explanation: tr("Moves them to the Trash.", "将它们移到废纸篓。")) {
                        let moved = model.config.trashBackups()
                        model.feedback.post(moved == 0 ? tr("No backups are older than 30 days", "没有 30 天前的备份")
                                            : tr("Moved \(moved) backups to the Trash", "已将 \(moved) 个备份移到废纸篓"),
                                            symbol: "trash", kind: moved == 0 ? .info : .success)
                    }
                }
            }
        }
    }

    static func backupCount(_ count: Int) -> String {
        switch count {
        case 0: return tr("No backups yet", "还没有备份")
        case 1: return tr("1 backup next to your config", "配置旁有 1 个备份")
        default: return tr("\(count) backups next to your config", "配置旁有 \(count) 个备份")
        }
    }

    static func label(_ backup: URL) -> String {
        guard let date = ConfigStore.backupDate(backup) else { return backup.lastPathComponent }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func restore(_ backup: URL) {
        model.config.restore(backup) { [weak model] result in
            guard let model else { return }
            switch result {
            case .success(let safety):
                model.feedback.post(tr("Restored the backup from \(Self.label(backup))", "已恢复 \(Self.label(backup)) 的备份"),
                                    symbol: "clock.arrow.circlepath", kind: .success,
                                    undo: { [weak model] in model?.config.restore(safety) { _ in } })
            case .failure(let error):
                model.feedback.post(error.localizedDescription, kind: .error,
                                    details: .showWindow(.health, select: "config"))
            }
        }
    }

    // MARK: Layouts file

    private var layoutsCard: some View {
        DSCard(header: tr("Layouts file", "布局文件"), badge: .app) {
            HStack(spacing: DS.Space.m) {
                Text(model.modes.map { HealthModel.abbreviated($0.layoutsFile) } ?? "—")
                    .font(DS.Font.mono).foregroundStyle(DS.text).textSelection(.enabled)
                Spacer(minLength: DS.Space.m)
                DSButton(L.openInEditor) {
                    guard let modes = model.modes else { return }
                    do {
                        try modes.ensureLayoutsFile()
                        NSWorkspace.shared.open(modes.layoutsFile)
                    } catch {
                        model.feedback.post(error.localizedDescription, kind: .error)
                    }
                }
                .disabled(model.modes == nil)
            }
        }
    }

    // MARK: Command line

    private var commandLineCard: some View {
        DSCard(header: tr("Command line", "命令行")) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(model.integrated
                     ? tr("The bundled aerospace CLI talks to the built-in engine. It accepts every AeroSpace command plus these:",
                          "内置的 aerospace CLI 连接内置引擎，支持所有 AeroSpace 命令，另外还支持：")
                     : tr("With the separate AeroSpace app, use its own aerospace CLI. These extra commands need built-in tiling:",
                          "使用独立 AeroSpace 应用时，请使用它自带的 aerospace CLI。以下附加命令需要内置平铺："))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
                if model.integrated {
                    Text(HealthModel.abbreviated(EngineSession.helper)).font(DS.Font.mono).foregroundStyle(DS.textMuted)
                        .textSelection(.enabled)
                }
                ForEach(BindingText.terminalCommands, id: \.command) { item in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                        Text("aerospace " + item.command).font(DS.Font.mono).foregroundStyle(DS.text).textSelection(.enabled)
                            .frame(width: 280, alignment: .leading)
                        Text(item.title).dsCaption()
                    }
                }
                Text(tr("Add --workspace <name> to act on another workspace. Results show in the heads-up.",
                        "加上 --workspace <名称> 可作用于其他工作区，结果会显示在提示中。"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Integrations

    private var integrationsCard: some View {
        DSCard(header: tr("Integrations", "集成")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                integration(tr("Mouse side buttons", "鼠标侧键"),
                            tr("With Karabiner-Elements, karabiner-sync.sh sets the variable mpanda_aero to 1 while WorkspaceMenu can switch workspaces, so the side buttons step through numbered workspaces; otherwise they switch macOS Spaces.",
                               "配合 Karabiner-Elements 时，karabiner-sync.sh 会在 WorkspaceMenu 可以切换工作区时把变量 mpanda_aero 设为 1，侧键便在编号工作区之间切换；否则侧键切换 macOS 桌面。"))
                integration(tr("Menu signal", "菜单信号"),
                            tr("While WorkspaceMenu can read your workspaces, it sets the Karabiner variable mpanda_menu to 1, so side-button rules send the buttons to WorkspaceMenu instead of the workspace.sh script. It goes back to 0 when WorkspaceMenu stops.",
                               "WorkspaceMenu 能读取工作区时，会把 Karabiner 变量 mpanda_menu 设为 1，侧键规则便把按键交给 WorkspaceMenu，而不是 workspace.sh 脚本。WorkspaceMenu 停止时会恢复为 0。"))
                integration(tr("AeroSpace menu", "AeroSpace 菜单"),
                            tr("With the separate AeroSpace app, WorkspaceMenu announces local.cliecy.WorkspaceMenu.ready, so compatible AeroSpace builds hide their own menu bar item while this one is shown. It carries only that bit and accepts no commands.",
                               "使用独立 AeroSpace 应用时，WorkspaceMenu 会广播 local.cliecy.WorkspaceMenu.ready，兼容的 AeroSpace 版本据此隐藏自己的菜单栏图标。它只传递这一状态，不接受任何命令。"))
            }
        }
    }

    private func integration(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(title).font(DS.Font.bodyStrong).foregroundStyle(DS.text)
            Text(text).dsCaption().fixedSize(horizontal: false, vertical: true)
        }
    }
}
