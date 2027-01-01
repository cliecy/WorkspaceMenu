import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Shared by the settings pages

/// What the sidebar and its search need from a settings page.
protocol SettingsPageInfo {
    static var title: String { get }
    static var symbol: String { get }
    /// Extra words the sidebar search matches, in both languages (§4.2).
    static var searchKeywords: [String] { get }
}

/// The scrolling column every settings page uses: cards 12 pt apart, 16 pt from the edges.
struct SettingsPageScroll<Content: View>: View {
    private let content: (ScrollViewProxy) -> Content

    init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {
        self.content = content
    }

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = { _ in content() }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    content(proxy)
                }
                .padding(DS.Space.xl)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension AppModel {
    /// Why controls backed by aerospace.toml can't be used right now, or nil when they can. A missing file
    /// never blocks: the first change creates it.
    var configLockReason: String? {
        switch config.state {
        case .ready, .missing: return nil
        case .loading: return tr("Reading the config file…", "正在读取配置文件…")
        case .duplicate: return tr("Two config files exist. Keep only one.", "存在两个配置文件，请只保留一个。")
        case .broken: return tr("Your config file has an error. Fix it to change this here.", "配置文件有错误，修复后才能在此修改。")
        }
    }

    /// Why window behaviour controls can't be used, or nil with built-in tiling.
    var builtInLockReason: String? { integrated ? nil : L.needsBuiltInTiling }
}

extension View {
    /// Disables a control and says why in its tooltip. Controls are never hidden for a state (§5).
    func settingsDisabled(_ reason: String?) -> some View {
        disabled(reason != nil).help(reason ?? "")
    }
}

/// Shows the selected files in Finder.
@MainActor
func revealInFinder(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    NSWorkspace.shared.activateFileViewerSelecting(urls)
}

/// The banner config-backed cards show while the config file can't be edited, with the fix.
struct ConfigLockBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        switch model.config.state {
        case .duplicate(let urls):
            DSBanner(status: .error, title: tr("Two config files exist. Keep only one.", "存在两个配置文件，请只保留一个。"),
                     caption: urls.map(HealthModel.abbreviated).joined(separator: "\n"),
                     primary: (L.showInFinder, { revealInFinder(urls) }))
        case .broken(_, let message):
            DSBanner(status: .error,
                     title: tr("Your config file has an error. Fix it to change these settings.", "配置文件有错误，修复后才能更改这些设置。"),
                     caption: message, primary: (L.openInEditor, { model.perform(.openConfigFile) }))
        case .ready, .missing, .loading:
            EmptyView()
        }
    }
}

/// The banner pages that need built-in tiling show with the separate AeroSpace app.
struct BuiltInOnlyBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if !model.integrated {
            DSBanner(status: .info, title: L.needsBuiltInTiling,
                     caption: tr("These settings stay here and are used once you switch.", "这些设置会保留，切换后生效。"),
                     primary: (L.switchEllipsis, { model.perform(.showWindow(.general)) }))
        }
    }
}

// MARK: - General

/// Settings › General (§4.7): language, startup and the heads-up, Stage Manager, the tiling engine and About.
struct GeneralPage: View, SettingsPageInfo {
    @ObservedObject var model: AppModel
    @AppStorage(FeedbackCenter.hudKey) private var hud = true
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @State private var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    @State private var externalRunning = EngineSession.externalRunning
    @State private var hoveredEngine: EngineMode?
    @State private var screenRecording = GuidedPermission.screenRecording.allowed
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    static var title: String { Page.general.title }
    static var symbol: String { Page.general.symbol }
    static var searchKeywords: [String] {
        ["engine", "aerospace", "login", "startup", "stage manager", "heads-up", "hud", "about",
         "switching", "slide", "soft", "blur", "animation", "instant", "screen recording", "pointer", "mouse", "wallpaper", "desktop", "鼠标", "墙纸", "桌面", "切换", "滑动", "柔和", "动画", "无动画", "录屏",
         "version", "update", "更新", "引擎", "登录", "台前调度", "提示", "关于",
         "版本", "language", "english", "chinese", "语言", "中文", "英文", "简体中文"]
    }

    private static var bundleId: String { Bundle.main.bundleIdentifier ?? "local.cliecy.WorkspaceMenu" }

    var body: some View {
        SettingsPageScroll { proxy in
            DSCard(header: tr("Language, startup and heads-up", "语言、启动与提示")) {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    DSPickerRow(title: L.languagePicker) {
                        DSSegmented(selection: Binding(get: { model.language }, set: model.setLanguage),
                                    options: AppLanguage.allCases.map { ($0, $0.title, "") })
                    }
                    switchStyleRows
                    if model.integrated, model.pointerFollowsFocus() {
                        DSToggleRow(title: L.pointerStays, caption: L.pointerStaysCaption,
                                    isOn: Binding(get: { model.pointerStaysOnSwitch }, set: model.setPointerStaysOnSwitch))
                    }
                    DSToggleRow(title: L.wallpaperClick, caption: L.wallpaperClickCaption,
                                isOn: Binding(get: { model.wallpaperClick.isOn }, set: model.setWallpaperClick))
                    DSToggleRow(title: tr("Open WorkspaceMenu when you log in", "登录时打开 WorkspaceMenu"),
                                caption: loginNeedsApproval
                                    ? tr("Allow WorkspaceMenu in System Settings › General › Login Items.",
                                         "请在“系统设置 › 通用 › 登录项”中允许 WorkspaceMenu。") : nil,
                                isOn: Binding(get: { loginEnabled }, set: setLogin))
                    DSToggleRow(title: tr("Show a heads-up for shortcut actions", "使用快捷键时显示提示"),
                                caption: tr("Errors always show.", "错误信息始终显示。"),
                                isOn: Binding(get: { hud }, set: {
                                    model.setFlag(FeedbackCenter.hudKey, $0, default: true, title: tr("Heads-up", "提示"))
                                }))
                }
            }
            stageManagerCard
            engineCard
            aboutCard
                .id("updates")
                .onChange(of: model.revealUpdates, initial: true) { _, requested in
                    guard requested else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo("updates", anchor: .top)
                        model.revealUpdates = false
                    }
                }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in refresh() }
    }

    private func refresh() {
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled
        loginNeedsApproval = status == .requiresApproval
        externalRunning = EngineSession.externalRunning
        screenRecording = GuidedPermission.screenRecording.allowed
    }

    // MARK: Switching workspaces

    @ViewBuilder private var switchStyleRows: some View {
        let shown = model.switchStyle ?? .standard
        DSPickerRow(title: SwitchStyle.settingTitle,
                    caption: SwitchStyle.caption(shown, allowed: screenRecording, reduceMotion: reduceMotion, lowPower: lowPower,
                                                 reduceTransparency: reduceTransparency)) {
            DSSegmented(selection: Binding(get: { shown }, set: model.setSwitchStyle),
                        options: SwitchStyle.allCases.map { ($0, $0.title, "") })
        }
        .settingsDisabled(model.integrated ? nil : tr("Only with built-in tiling", "仅适用于内置平铺"))
        if model.integrated, shown == .slide, !screenRecording {
            TextLink(L.openScreenRecording) { model.perform(.allowSliding) }
        }
    }

    // MARK: Tiling engine

    private var engineCard: some View {
        DSCard(header: tr("Tiling engine", "平铺引擎")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSSegmented(selection: Binding(get: { model.nextEngine }, set: { engine in
                    guard engine != model.nextEngine, !(externalRunning && engine == .integrated) else { return }
                    model.perform(.setEngine(engine))
                }), options: EngineMode.allCases.map { ($0, $0.title, $0 == .integrated ? "square.grid.2x2" : "app.badge") },
                onHover: { hoveredEngine = $0 },
                disabled: externalRunning ? [.integrated: Self.externalSentence] : [:])
                .frame(maxWidth: 420)
                Text(Self.caption(hoveredEngine ?? model.nextEngine)).dsCaption().fixedSize(horizontal: false, vertical: true)
                // Built-in tiling can't start while AeroSpace runs, so a relaunch would not bring it.
                if model.nextEngine != model.engine, !(externalRunning && model.nextEngine == .integrated) {
                    DSBanner(status: .info, title: tr("Takes effect after a relaunch", "重新启动后生效"),
                             caption: tr("Now: \(model.engine.title)", "当前：\(model.engine.title)"),
                             primary: (tr("Relaunch now", "立即重新启动"), { EngineSession.relaunch() }))
                }
                if externalRunning {
                    HStack(spacing: DS.Space.m) {
                        Text(Self.externalSentence).dsCaption().fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: DS.Space.m)
                        InlineConfirm(L.quitAeroSpace, confirmTitle: L.quitAeroSpace,
                                      explanation: L.quitAeroSpaceExplanation) {
                            model.perform(.quitAeroSpace)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { refresh() }
                        }
                    }
                }
                if !model.integrated {
                    DSDivider()
                    selfRuleRow
                }
            }
        }
    }

    private static var externalSentence: String {
        tr("AeroSpace is running, so WorkspaceMenu works with it.", "AeroSpace 正在运行，WorkspaceMenu 将配合它使用。")
    }

    static func caption(_ engine: EngineMode) -> String {
        switch engine {
        case .integrated:
            return tr("WorkspaceMenu arranges windows itself. Everything is available, including window behaviour and layouts.",
                      "由 WorkspaceMenu 自行排列窗口，所有功能都可使用，包括窗口行为和布局。")
        case .companion:
            return tr("Use your installed AeroSpace app. WorkspaceMenu shows your workspaces, edits your config and keeps workspace shortcuts. Not available: window behaviour, layouts, behaviour and layout shortcuts.",
                      "使用已安装的 AeroSpace 应用，WorkspaceMenu 显示工作区、编辑配置，工作区快捷键照常可用。不可用：窗口行为、布局、行为与布局快捷键。")
        }
    }

    /// True when the config already floats WorkspaceMenu's own windows.
    private var selfRuleExists: Bool {
        model.config.config.rules.contains { $0.appId == Self.bundleId && $0.action == .float && $0.title == nil }
    }

    private var selfRuleRow: some View {
        HStack(alignment: .top, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(tr("Keep AeroSpace from tiling WorkspaceMenu's window", "让 AeroSpace 不平铺 WorkspaceMenu 窗口")).dsBody()
                Text(tr("Adds an app rule that floats this window.", "添加一条让此窗口浮动的应用规则。")).dsCaption()
            }
            Spacer(minLength: DS.Space.m)
            if selfRuleExists {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "checkmark").font(.system(size: DS.Icon.caption, weight: .semibold))
                        .foregroundStyle(DS.ok)
                    Text(tr("Rule added", "已添加规则")).dsCaption()
                    DSButton(Page.rules.title, kind: .plain) { model.perform(.showWindow(.rules)) }
                }
            } else {
                DSButton(tr("Add rule", "添加规则")) {
                    model.addRule(.make(.float, appId: Self.bundleId), applyNow: true)
                }
                .settingsDisabled(model.configLockReason)
            }
        }
    }

    // MARK: Open at login

    private func setLogin(_ on: Bool) {
        if RealMac.isLeftAlone { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refresh()
            model.feedback.post(on ? tr("WorkspaceMenu opens when you log in", "登录时将打开 WorkspaceMenu")
                                   : tr("WorkspaceMenu no longer opens at login", "登录时不再打开 WorkspaceMenu"),
                                symbol: "power", kind: .success, undo: { setLogin(!on) })
        } catch {
            refresh()
            model.feedback.post(tr("Couldn't change Open at login: \(error.localizedDescription)",
                                   "无法更改登录时打开：\(error.localizedDescription)"), kind: .error)
        }
    }

    // MARK: Stage Manager

    private var stageManagerEnabled: Bool { model.stageManager?.enabled ?? true }

    private var stageManagerCard: some View {
        DSCard(header: tr("Stage Manager compatibility", "台前调度兼容性")) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                DSToggleRow(title: tr("Turn off Stage Manager while a workspace tiles", "工作区平铺时关闭台前调度"),
                            caption: model.unified ? Self.keepLayoutStageManagerCaption : Self.stageManagerCaption,
                            isOn: Binding(get: { stageManagerEnabled }, set: setStageManager))
                    .settingsDisabled(model.integrated ? nil : tr("Only with built-in tiling", "仅适用于内置平铺"))
                if let workspace = model.stageManagerReason {
                    HStack(spacing: DS.Space.s) {
                        StatusDot(.info)
                        Text(tr("Temporarily off while workspace \(workspace) tiles",
                                "工作区 \(workspace) 正在平铺，台前调度已暂时关闭")).dsCaption()
                    }
                }
            }
        }
    }

    static var keepLayoutStageManagerCaption: String {
        tr("If you use Stage Manager, this pauses it across all displays while any visible workspace keeps its layout. It resumes when none does, or when you pause or quit WorkspaceMenu.",
           "仅在你使用台前调度时生效。任一屏幕有可见工作区保持布局时，所有屏幕都会暂时关闭台前调度。都不保持布局、暂停或退出时恢复。")
    }

    static var stageManagerCaption: String {
        tr("If you use Stage Manager, this pauses it across all displays while any visible workspace tiles. It resumes when all visible workspaces use Manual, or when you pause or quit WorkspaceMenu.",
           "仅在你使用台前调度时生效。任一屏幕有可见工作区平铺时，所有屏幕都会暂时关闭台前调度。全部改回手动摆放、暂停或退出时恢复。")
    }

    private func setStageManager(_ on: Bool) {
        guard let guardian = model.stageManager, guardian.enabled != on else { return }
        let suffix = model.stageManagerSuffix {
            guardian.enabled = on
            if on, model.connection == .online {
                guardian.update(tiling: model.spaces.contains { space in
                    space.visible && (model.modes?.turnsStageManagerOff(space.name) ?? (model.mode(of: space.name) != .native))
                })
            }
        }
        model.objectWillChange.send()
        let text = on ? tr("Stage Manager turns off while a workspace tiles", "工作区平铺时将关闭台前调度")
                      : tr("Stage Manager keeps your setting", "台前调度将保持你的设置")
        model.feedback.post(text + suffix, symbol: "rectangle.stack", kind: .success, undo: { setStageManager(!on) })
    }

    // MARK: About

    private var aboutCard: some View {
        DSCard(header: tr("About", "关于")) {
            HStack(alignment: .top, spacing: DS.Space.l) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage()).resizable().interpolation(.high)
                    .frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("WorkspaceMenu").font(DS.Font.title).foregroundStyle(DS.text)
                    Text(Self.version).dsCaption().textSelection(.enabled)
                    Text(tr("Built on AeroSpace by Nikita Bobko.", "基于 Nikita Bobko 的 AeroSpace。")).dsCaption()
                    HStack(spacing: DS.Space.s) {
                        DSButton(Page.guide.title) { model.perform(.showWindow(.guide)) }
                        DSButton(tr("Documentation", "文档")) { model.perform(.openURL(GuidePage.manualURL)) }
                        DSButton(tr("Licenses", "许可证")) { revealInFinder(Self.licenses) }
                            .disabled(Self.licenses.isEmpty)
                    }
                    .padding(.top, DS.Space.xs)
                    DSButton(L.openSetup, kind: .plain) { model.openSetup() }
                }
                Spacer(minLength: 0)
            }
            UpdateControls(model: model, updates: model.updates)
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return tr("Version \(version) (\(build))", "版本 \(version)（\(build)）")
    }

    static let documentation = URL(string: "https://github.com/cliecy/WorkspaceMenu#readme")!

    static var licenses: [URL] { Bundle.main.resourceURL.map(licenses(in:)) ?? [] }

    /// The licenses of WorkspaceMenu, AeroSpace and Defi, as the app bundle carries them (`scripts/bundle.sh`).
    static func licenses(in resources: URL) -> [URL] {
        ["LICENSE", "AeroSpace", "Defi"].map(resources.appendingPathComponent)
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

private struct UpdateControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            DSDivider()
            DSToggleRow(title: tr("Check for updates automatically", "自动检查更新"),
                        caption: tr("Checks GitHub Releases quietly once a day. No analytics or tracking.",
                                    "每天静默检查一次 GitHub Releases，不含任何统计或追踪。"),
                        isOn: $updates.autoCheckUpdates)
            HStack {
                DSButton(tr("Check for updates", "检查更新")) { updates.checkNow() }
                    .disabled(updates.state == .checking)
                if updates.state == .checking { ProgressView().controlSize(.small) }
            }
            switch updates.state {
            case .idle, .checking: EmptyView()
            case .upToDate(let current, _):
                Text(tr("You’re up to date (v\(current))", "已是最新版本（v\(current)）")).dsCaption()
            case .failed(let message): Text(message).dsCaption().foregroundStyle(DS.warn)
            case .available(let release):
                DSBanner(status: .info,
                         title: tr("WorkspaceMenu \(release.version) is available", "发现新版本 WorkspaceMenu \(release.version)"),
                         caption: release.notesPreview.isEmpty ? nil : release.notesPreview,
                         primary: (tr("Download ZIP", "下载安装包"), {
                             model.perform(.openURL(release.downloadURL))
                         }))
                DSButton(tr("Release notes", "查看更新说明"), kind: .plain) {
                    model.perform(.openURL(release.releaseURL))
                }
            }
            if let line = updates.unsupportedLine { Text(line).dsCaption() }
        }
    }
}

struct UpdateMenuItems: View {
    @ObservedObject var model: AppModel
    let perform: (AppAction) -> Void
    var body: some View {
        if let release = model.updates.availableRelease {
            Button(tr("Update available · \(release.version)", "发现新版本 · \(release.version)")) {
                model.revealUpdates = true
                perform(.showWindow(.general))
            }
        }
        Button(tr("Check for updates…", "检查更新…")) {
            model.revealUpdates = true
            perform(.showWindow(.general))
            model.updates.checkNow()
        }
    }
}
