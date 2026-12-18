import AppKit
import Darwin
#if INTEGRATED && !LOCAL_BUILD
import NotifyCompat
#endif

// MARK: - AeroSpace data

struct Workspace: Equatable, Sendable {
    let screen: Int
    let name: String
    let visible: Bool
    let focus: Bool
    let display: String
    var apps: [String] = []
    var pids: [Int32] = []

    private struct Row: Decodable {
        let screen: Int
        let name: String
        let visible: Bool
        let focus: Bool
        let display: String

        enum CodingKeys: String, CodingKey {
            case screen = "monitor-appkit-nsscreen-screens-id"
            case name = "workspace"
            case visible = "workspace-is-visible"
            case focus = "workspace-is-focused"
            case display = "monitor-name"
        }
    }

    private struct Window: Decodable {
        let workspace: String
        let app: String
        let pid: Int32

        enum CodingKeys: String, CodingKey {
            case workspace
            case app = "app-name"
            case pid = "app-pid"
        }
    }

    // JSON preserves names containing pipes, spaces, quotes and newlines.
    static func parse(workspaces: Data, windows: Data) throws -> [Workspace] {
        let decoder = JSONDecoder()
        let rows = try decoder.decode([Row].self, from: workspaces)
        let windows = try decoder.decode([Window].self, from: windows)
        let grouped = Dictionary(grouping: windows, by: \.workspace)

        return rows.map { row in
            var space = Workspace(
                screen: row.screen, name: row.name, visible: row.visible,
                focus: row.focus, display: row.display)
            var seen = Set<String>()
            for window in grouped[row.name, default: []] where seen.insert(window.app).inserted {
                space.apps.append(window.app)
                space.pids.append(window.pid)
            }
            return space
        }.sorted {
            if $0.screen != $1.screen { return $0.screen < $1.screen }
            let left = Int($0.name) ?? Int.max
            let right = Int($1.name) ?? Int.max
            return left == right ? $0.name < $1.name : left < right
        }
    }
}

struct WorkspaceCycle {
    // The next button can arrive before the previous workspace change is visible.
    private var requested: [Int: (name: String, time: TimeInterval)] = [:]

    mutating func next(in spaces: [Workspace], screen: Int, now: TimeInterval) -> String? {
        let group = spaces.filter { $0.screen == screen }
        let occupied = group.filter { !$0.apps.isEmpty && Int($0.name) != nil }
        guard let first = occupied.first else { return nil }

        var current = group.first(where: \.visible)?.name
        if let last = requested[screen], now - last.time < 0.45 {
            current = last.name
        }
        let number = current.flatMap(Int.init) ?? Int.min
        let target = occupied.first { (Int($0.name) ?? Int.min) > number } ?? first
        guard target.name != current else { return nil }
        requested[screen] = (target.name, now)
        return target.name
    }
}

// A single read from the subscription can span multiple JSON lines or end mid-line.
struct SubscriptionEvents {
    private var buffer = Data()
    private(set) var mode: String? = "main"
    var enabled: Bool { mode != nil }

    mutating func receive(_ bytes: Data) -> Int {
        buffer.append(bytes)
        var count = 0
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let kind = event["_event"] as? String
            else { continue }
            if kind == "mode-changed" {
                mode = event["mode"] as? String
            }
            count += 1
        }
        return count
    }
}

// MARK: - Menu bar layout

struct BarLayout {
    static let iconWidth: CGFloat = 14
    let width: CGFloat
    let counts: [Int]
    let rects: [NSRect]
    private let names: [String]

    init(spaces: [Workspace], iconCounts: [Int], limit: CGFloat = 340) {
        names = spaces.map(\.name)
        let gaps = CGFloat(max(0, Set(spaces.map(\.screen)).count - 1))
        var spacing: CGFloat = 5
        var widths = spaces.map { CGFloat($0.name.count > 1 ? 19 : 13) }
        var total = widths.reduce(0, +) + gaps * spacing
        if total + CGFloat(iconCounts.filter { $0 > 0 }.count) * Self.iconWidth > limit {
            widths = spaces.map { CGFloat($0.name.count > 1 ? 17 : 11) }
            total = widths.reduce(0, +) + gaps * spacing
        }
        if total > limit && total > 0 {
            let scale = max(0, limit) / total
            widths = widths.map { $0 * scale }
            spacing *= scale
            total = max(0, limit)
        }

        // Give visible workspaces their first icon before allocating additional icons.
        let order = spaces.indices.sorted {
            (spaces[$0].visible ? 0 : 1, $0) < (spaces[$1].visible ? 0 : 1, $1)
        }
        var counts = Array(repeating: 0, count: spaces.count)
        for slot in 0..<4 {
            for i in order where iconCounts.indices.contains(i) && iconCounts[i] > slot {
                guard total + Self.iconWidth <= limit else { break }
                counts[i] += 1
                widths[i] += Self.iconWidth
                total += Self.iconWidth
            }
        }
        self.counts = counts
        width = total
        var x: CGFloat = 0
        rects = spaces.indices.map { i in
            if i > 0 && spaces[i].screen != spaces[i - 1].screen { x += spacing }
            defer { x += widths[i] }
            return NSRect(x: x, y: 0, width: widths[i], height: 20)
        }
    }

    func workspace(at x: CGFloat) -> String? {
        guard let i = rects.firstIndex(where: { $0.minX <= x && x < $0.maxX }) else { return nil }
        return names[i]
    }
}

// MARK: - Command line clients

enum AeroSpace {
    private static func executable(at path: String) -> URL? {
        let files = FileManager.default
        var directory: ObjCBool = false
        guard path.hasPrefix("/"), files.fileExists(atPath: path, isDirectory: &directory),
            !directory.boolValue, files.isExecutableFile(atPath: path)
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func executable(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override = environment["AEROSPACE_CLI"] { return executable(at: override) }
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in path + ["/opt/homebrew/bin", "/usr/local/bin"] {
            if let url = executable(at: directory + "/aerospace") { return url }
        }
        return nil
    }

    static func karabiner() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["KARABINER_CLI"] { return executable(at: override) }
        if let cli = executable(at: "/Applications/Karabiner-Elements.app/Contents/Helpers/karabiner_cli") {
            return cli
        }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            if let url = executable(at: String(directory) + "/karabiner_cli") { return url }
        }
        return nil
    }

    // Run short-lived requests off the main thread, never through a shell.
    static func run(_ executable: URL, _ args: [String]) -> Data? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = args
        var environment = ProcessInfo.processInfo.environment
        environment["AEROSPACE_WINDOW_ID"] = nil
        environment["AEROSPACE_WORKSPACE"] = nil
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        defer { timeout.cancel() }
        let data = try? pipe.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? (data ?? Data()) : nil
    }

    static func snapshot(_ cli: URL) -> [Workspace]? {
        let fields =
            "%{monitor-appkit-nsscreen-screens-id} %{workspace} %{workspace-is-visible} "
            + "%{workspace-is-focused} %{monitor-name}"
        let apps = "%{workspace} %{app-name} %{app-pid}"
        guard let workspaces = run(cli, ["list-workspaces", "--all", "--json", "--format", fields]),
            let windows = run(cli, ["list-windows", "--all", "--json", "--format", apps])
        else { return nil }
        return try? Workspace.parse(workspaces: workspaces, windows: windows)
    }
}

// MARK: - App lifecycle and event subscription

@MainActor
final class MenuController: NSObject, NSApplicationDelegate {
    // The first and only item keeps AppKit's default Item-0 identity across launches.
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let commands = DispatchQueue(label: "WorkspaceMenu.commands", qos: .userInitiated)
    private let signals = DispatchQueue(label: "WorkspaceMenu.karabiner")
    private var token: Int32 = 0
    private var registered = false
    private var ready = false
    private var spaces: [Workspace] = []
    private var strip: StatusStrip?
    private let engine = EngineSession()
    private let modes = WindowModeController()
    private let stageManager = StageManagerGuard()
    private let diagnostics = DiagnosticsMonitor()
    private lazy var model = OverviewModel()
    private lazy var panel = OverviewPanel(model)
    private lazy var settings: ConfigSettingsWindow = {
        let settings = ConfigSettingsModel()
        settings.client = { [weak self] in self?.subscription?.executableURL ?? self?.engine.client }
        settings.running = { [weak self] in self?.spaces.map(\.name) ?? [] }
        settings.reloaded = { [weak self] in self?.refresh() }
        return ConfigSettingsWindow(settings)
    }()
    private var visibility: NSKeyValueObservation?
    private var cachedConfig: URL?
    private var clearNotice: DispatchWorkItem?
    private var cycle = WorkspaceCycle()
    private var subscription: Process?
    private var stream = SubscriptionEvents()
    private var connectedAt: TimeInterval = 0
    private var retry: DispatchWorkItem?
    private var retryDelay: TimeInterval = 2
    private var scheduled: DispatchWorkItem?
    private var refreshing = false
    private var pending = false
    private var events = 0
    private var changes = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard engine.begin(modes: modes) else { NSApp.terminate(nil); return }
        model.modes = modes
        model.stageManager = stageManager
        if engine.mode == .integrated { startWindowModes() }
        model.engine = engine.mode
        model.nextEngine = UserDefaults.standard.string(forKey: EngineMode.preference)
            .flatMap(EngineMode.init(rawValue:)) ?? engine.mode
        guard let button = item.button else { return }
        model.perform = { [weak self] action in self?.perform(action) }
        visibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.reportAvailability() }
        }
        button.target = self
        button.action = #selector(click(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        registered =
            notify_register_dispatch("local.cliecy.WorkspaceMenu.next", &token, .main) {
                [weak self] _ in
                Task { @MainActor in self?.advance() }
            } == NOTIFY_STATUS_OK

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(reconnect), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification,
            object: nil)
        center.addObserver(
            self, selector: #selector(appChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification,
            object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reportAvailability), name: .init("local.cliecy.WorkspaceMenu.query"),
            object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(
            self, selector: #selector(rediagnose), name: NSWorkspace.didWakeNotification, object: nil)
        diagnostics.start()
        signal(false)
        showStatus(tr("Connecting to AeroSpace…", "正在连接 AeroSpace…"))
        connect()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyCenter.shared.stop()
        visibility?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        publishAvailability(false)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if registered { notify_cancel(token) }
        disconnect()
        diagnostics.stop()
        if ready { signal(false) }
        stageManager.update(tiling: nil)
        engine.stop()
        signals.sync {}
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        diagnostics.checkDisplays()
        refresh()
    }

    @objc private func rediagnose() {
        diagnostics.refresh(after: 2)
    }

    @objc private func appChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        if subscription == nil, notification.name == NSWorkspace.didLaunchApplicationNotification,
            app.bundleIdentifier?.lowercased().contains("aerospace") == true
        {
            reconnect()
        } else if spaces.contains(where: { $0.pids.contains(app.processIdentifier) }) {
            refresh()
        }
    }

    // Compatible AeroSpace builds can restore their own menu when this strip is unavailable.
    // This carries only a readiness bit. It never accepts commands from other apps.
    private func publishAvailability(_ available: Bool) {
        DistributedNotificationCenter.default().postNotificationName(
            .init("local.cliecy.WorkspaceMenu.ready"), object: available ? "1" : "0",
            userInfo: nil, deliverImmediately: true)
    }

    @objc private func reportAvailability() {
        publishAvailability(engine.mode == .companion && item.isVisible && (ready || (subscription != nil && !stream.enabled)))
    }

    private func signal(_ active: Bool) {
        guard let cli = AeroSpace.karabiner() else { return }
        let variables = "{\"mpanda_menu\":\(active ? 1 : 0)}"
        signals.async { _ = AeroSpace.run(cli, ["--set-variables", variables]) }
    }

    @objc private func reconnect() {
        disconnect()
        retryDelay = 2
        connect()
    }

    private func disconnect() {
        retry?.cancel()
        retry = nil
        scheduled?.cancel()
        scheduled = nil
        let old = subscription
        subscription = nil
        stream = SubscriptionEvents()
        if old?.isRunning == true { old?.terminate() }
        refreshing = false
        pending = false
    }

    private func unavailable(_ message: String) {
        if subscription != nil && ProcessInfo.processInfo.systemUptime - connectedAt >= 30 {
            retryDelay = 2
        }
        disconnect()
        clearWorkspaces(message)
        let retry = DispatchWorkItem { [weak self] in self?.connect() }
        self.retry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: retry)
        retryDelay = min(60, retryDelay * 2)
    }

    private func clearWorkspaces(_ message: String) {
        if ready { signal(false) }
        ready = false
        spaces = []
        strip = nil
        model.strip = nil
        model.icons = [:]
        model.spaces = []
        cycle = WorkspaceCycle()
        showStatus(message)
        reportAvailability()
    }

    private func showStatus(_ message: String) {
        let paused = subscription != nil && !stream.enabled
        model.connection = paused ? .paused : subscription == nil ? .offline : .connecting
        model.detail = message
        let image = model.logo.copy() as? NSImage
        image?.size = NSSize(width: 20, height: 20)
        item.button?.image = image
        item.button?.imagePosition = .imageLeading
        item.button?.title = paused ? "Ⅱ" : "…"
        item.button?.toolTip = message
        item.button?.setAccessibilityLabel(message)
    }

    private func connect() {
        guard subscription == nil else { return }
        if engine.mode == .integrated && !AXIsProcessTrusted() {
            unavailable(tr("Allow WorkspaceMenu in System Settings → Privacy & Security → Accessibility.",
                           "请在系统设置 → 隐私与安全性 → 辅助功能中允许 WorkspaceMenu。"))
            retry?.cancel()
            let check = DispatchWorkItem { [weak self] in self?.connect() }
            retry = check
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: check)
            return
        }
        guard let cli = engine.client else {
            unavailable(tr("AeroSpace CLI not found. Install it or set AEROSPACE_CLI to its absolute path.", "未找到命令行程序。请安装或设置 AEROSPACE_CLI 绝对路径。"))
            return
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = cli
        process.arguments = ["subscribe", "--all"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor in
                guard let self, let process, self.subscription === process else { return }
                let count = self.stream.receive(data)
                guard count > 0 else { return }
                self.events += count
                if self.stream.enabled {
                    self.refresh()
                } else {
                    // Remain subscribed so enabling AeroSpace resumes immediately.
                    self.stageManager.update(tiling: nil)
                    self.clearWorkspaces(tr("AeroSpace is disabled. Enable it to show workspaces.", "恢复 AeroSpace 后即可再次查看工作区。"))
                }
            }
        }
        process.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                guard let self, self.subscription === finished else { return }
                self.unavailable(tr("Waiting for AeroSpace. Start AeroSpace to reconnect.", "等待 AeroSpace 启动。"))
            }
        }
        do {
            connectedAt = ProcessInfo.processInfo.systemUptime
            subscription = process
            try process.run()
            refresh()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            unavailable(tr("Could not launch the AeroSpace CLI. Check its path and permissions.", "无法启动 AeroSpace 命令行程序，请检查路径和权限。"))
        }
    }

    // Combine bursts of notifications. At most one snapshot runs and one more waits.
    private func refresh() {
        guard subscription != nil, stream.enabled, scheduled == nil else { return }
        if refreshing {
            pending = true
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.loadSnapshot() }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35), execute: work)
    }

    private func loadSnapshot() {
        scheduled = nil
        guard let process = subscription, stream.enabled, let cli = process.executableURL else { return }
        refreshing = true
        commands.async { [weak self] in
            let result = AeroSpace.snapshot(cli)
            DispatchQueue.main.async {
                guard let self, self.subscription === process else { return }
                self.refreshing = false
                guard self.stream.enabled else { return }
                guard let result, !result.isEmpty else {
                    self.unavailable(tr("Cannot read workspaces. Check that AeroSpace is running and enabled.", "暂时无法读取工作区，请检查 AeroSpace 是否正在运行。"))
                    return
                }
                if self.spaces != result || !self.ready || self.model.mode != self.stream.mode {
                    self.spaces = result
                    self.render()
                }
                if !self.ready {
                    self.ready = true
                    self.reportAvailability()
                    if self.registered { self.signal(true) }
                }
                if self.pending {
                    self.pending = false
                    self.refresh()
                }
            }
        }
    }

    // MARK: - Window management modes

    private func startWindowModes() {
        modes.changed = { [weak self] in self?.modesChanged() }
        modes.announce = { outcome in Hud.shared.show(outcome.message, symbol: outcome.symbol, failed: !outcome.ok) }
        HotkeyCenter.shared.fire = { [weak self] key in
            guard let action = ModeAction.bindable.first(where: { $0.key == key }) else { return }
            self?.runModeAction(action, workspace: nil, hotkey: true)
        }
        // HotkeyCenter starts when the engine is ready; see EngineSession.begin.
    }

    private func modesChanged() {
        model.modeRevision += 1
        render()
    }

    private func runModeAction(_ action: ModeAction, workspace: String?, hotkey: Bool = false) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.modes.trigger(action, workspace: workspace, hotkey: hotkey)
            Hud.shared.show(outcome.message, symbol: outcome.symbol, failed: !outcome.ok)
            self.refresh()
        }
    }

    /// The badge menu: modes, layouts and configuration for the focused workspace.
    private func fillModeMenu(_ menu: NSMenu) {
        func add(_ name: String, _ symbol: String, _ action: MenuAction, checked: Bool = false, enabled: Bool = true,
                 to parent: NSMenu? = nil) {
            let row = (parent ?? menu).addItem(withTitle: name, action: enabled ? #selector(menuAction(_:)) : nil, keyEquivalent: "")
            row.target = self
            row.representedObject = action
            row.state = checked ? .on : .off
            row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if let shortcut = (action.modeKey).flatMap({ HotkeyCenter.shared.shortcuts[$0] }) {
                row.toolTip = shortcut.display
            }
        }
        guard let workspace = spaces.first(where: \.focus)?.name else {
            menu.addItem(withTitle: tr("No focused workspace", "没有聚焦的工作区"), action: nil, keyEquivalent: "")
            return
        }
        let current = modes.settings.mode(for: workspace)
        menu.addItem(withTitle: tr("Workspace \(workspace)", "工作区 \(workspace)"), action: nil, keyEquivalent: "")
        for mode in WindowMode.allCases {
            add(mode.title, mode.symbol, .windowMode(.setMode(mode), workspace: workspace), checked: mode == current)
        }
        menu.addItem(.separator())
        switch current {
        case .onDemand:
            let preferred = modes.preferredLayout(workspace).id
            for layout in modes.layouts {
                add(layout.title, layout.symbol, .windowMode(.applyLayout(layout.id), workspace: workspace),
                    checked: layout.id == preferred)
            }
        case .automatic:
            let preferred = modes.settings.tiling(for: workspace)
            for layout in LayoutSpec.tiling {
                add(LayoutSpec.tilingTitle(layout), "rectangle.split.2x2", .windowMode(.applyLayout(layout), workspace: workspace),
                    checked: layout == preferred)
            }
        case .native:
            add(tr("Native Floating does not arrange windows", "原生浮动模式不排列窗口"), "macwindow.on.rectangle",
                .modeSettings, enabled: false)
        }
        if current != .native {
            add(ModeAction.nextLayout.title, ModeAction.nextLayout.symbol, .windowMode(.nextLayout, workspace: workspace))
            add(ModeAction.undoLayout.title, ModeAction.undoLayout.symbol, .windowMode(.undoLayout, workspace: workspace),
                enabled: modes.canUndo(workspace))
        }
        add(current == .onDemand ? tr("Keep Focused Window Out of Layouts", "当前窗口不参与布局") : ModeAction.toggleFloating.title,
            "pin", .windowMode(.toggleFloating, workspace: nil), enabled: current != .native)
        menu.addItem(.separator())
        let defaults = NSMenu()
        menu.addItem(withTitle: tr("Default for other workspaces", "其他工作区默认模式"), action: nil, keyEquivalent: "").submenu = defaults
        for mode in WindowMode.allCases {
            add(mode.title, mode.symbol, .defaultMode(mode), checked: mode == modes.settings.defaultMode, to: defaults)
        }
        add(tr("Window Mode Settings…", "窗口管理模式设置…"), "gearshape", .modeSettings)
    }

    // MARK: - Switching and menu actions

    private func advance() {
        guard ready,
            let index = NSScreen.screens.firstIndex(where: { $0.frame.contains(NSEvent.mouseLocation) })
        else { return }
        if let name = cycle.next(in: spaces, screen: index + 1, now: ProcessInfo.processInfo.systemUptime) {
            go(name)
        }
    }

    private func go(_ name: String) {
        guard ready, let process = subscription, let cli = process.executableURL else { return }
        changes += 1
        commands.async { [weak self] in
            let switched = AeroSpace.run(cli, ["workspace", "--", name]) != nil
            DispatchQueue.main.async {
                guard let self, self.subscription === process else { return }
                if !switched {
                    self.cycle = WorkspaceCycle()
                    self.feedback(tr("Could not switch workspace.", "切换失败，请检查 AeroSpace。"))
                }
                self.refresh()
            }
        }
    }

    // The status item and the tiling session outlive every window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showOverview()
        return true
    }

    @objc private func showOverview() {
        model.settings = false
        model.modesPage = false
        panel.makeKeyAndOrderFront(nil)
    }

    private func feedback(_ message: String) {
        clearNotice?.cancel()
        model.notice = message
        if !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
        let task = DispatchWorkItem { [weak self] in self?.model.notice = "" }
        clearNotice = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: task)
    }

    private func command(_ arguments: [String], completion: @escaping @MainActor @Sendable (Data?) -> Void) {
        guard let cli = subscription?.executableURL ?? engine.client else {
            completion(nil)
            return
        }
        commands.async {
            let result = AeroSpace.run(cli, arguments)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func editConfig(_ data: Data?) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let path = data.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }
        let userConfig = [home.appendingPathComponent(".aerospace.toml"),
                          home.appendingPathComponent(".config/aerospace/aerospace.toml")]
        let file = path.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        guard let url = file ?? cachedConfig ?? userConfig.first(where: {
            FileManager.default.isReadableFile(atPath: $0.path)
        }), url.pathExtension == "toml" else {
            feedback(tr("No configuration found.", "未找到配置文件。"))
            return
        }
        if url.path.contains(".app/Contents/Resources/") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            feedback(tr("Using the built-in template. Copy it before editing.", "正在使用内置模板，请先复制到用户目录再编辑。"))
            return
        }
        cachedConfig = url
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: .init()) {
            [weak self] _, error in
            if error != nil {
                Task { @MainActor in self?.feedback(tr("Cannot open config.", "无法打开配置文件。")) }
            }
        }
    }

    private func perform(_ action: MenuAction) {
        switch action {
        case .select(let name):
            panel.orderOut(nil)
            go(name)
        case .toggle:
            let enable = !stream.enabled
            command(["enable", enable ? "on" : "off"]) { [weak self] result in
                if result == nil { self?.feedback(tr("AeroSpace did not respond.", "AeroSpace 没有响应。")) }
            }
        case .reload:
            command(["reload-config"]) { [weak self] result in
                self?.feedback(result == nil ? tr("Reload failed. Check your config.", "重载失败，请检查配置。") :
                                   tr("Configuration reloaded.", "已重新载入配置。"))
                self?.refresh()
            }
        case .edit:
            if ready {
                command(["config", "--config-path"]) { [weak self] data in self?.editConfig(data) }
            } else {
                editConfig(nil)
            }
        case .engine(let selected):
            model.nextEngine = selected
            UserDefaults.standard.set(selected.rawValue, forKey: EngineMode.preference)
        case .launch:
            if engine.mode == .integrated {
                if !AXIsProcessTrusted(),
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                } else {
                    reconnect()
                }
                return
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "bobko.aerospace") else {
                feedback(tr("Install AeroSpace first.", "请先安装 AeroSpace。"))
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, _ in
                Task { @MainActor in self?.reconnect() }
            }
        case .reconnect: reconnect()
        case .configure:
            panel.orderOut(nil)
            settings.present()
        case .about:
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: "WorkspaceMenu for AeroSpace", .applicationIcon: model.logo,
            ])
        case .windowMode(let action, let workspace):
            runModeAction(action, workspace: workspace)
        case .defaultMode(let mode):
            modes.setDefault(mode)
        case .modeSettings:
            model.settings = false
            model.modesPage = true
            panel.makeKeyAndOrderFront(nil)
        case .quit:
            NSLog("WorkspaceMenu: explicit quit action")
            NSApp.terminate(nil)
        case .quitAeroSpace:
            guard engine.mode == .companion else { return }
            let alert = NSAlert()
            alert.messageText = tr("Quit AeroSpace?", "退出 AeroSpace？")
            alert.informativeText = tr("Window tiling will stop. WorkspaceMenu will stay open.",
                                      "窗口平铺将停止，WorkspaceMenu 会继续运行。")
            alert.addButton(withTitle: tr("Cancel", "取消"))
            alert.addButton(withTitle: tr("Quit AeroSpace", "退出 AeroSpace"))
            if alert.runModal() == .alertSecondButtonReturn {
                NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").first?.terminate()
            }
        case .style(let style):
            model.density = style
            UserDefaults.standard.set(style.rawValue, forKey: "density")
            render()
        case .width(let width):
            model.width = width
            UserDefaults.standard.set(width, forKey: "width")
            render()
        case .grab(let device):
            if let message = diagnostics.grab(device) { feedback(message) }
        case .open(let url):
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? MenuAction { perform(action) }
    }

    @objc private func click(_ button: NSStatusBarButton) {
        let target = NSApp.currentEvent.flatMap { event in
            strip.flatMap { $0.target(at: button.convert(event.locationInWindow, from: nil).x
                                       - (button.bounds.width - $0.image.size.width) / 2) }
        }
        if let event = NSApp.currentEvent, event.type == .leftMouseUp {
            switch target {
            case .workspace(let name)?:
                perform(.select(name))
            case .mode?:
                perform(.windowMode(.cycleMode, workspace: spaces.first(where: \.focus)?.name))
            case nil:
                if panel.isVisible { panel.orderOut(nil) } else { showOverview() }
            }
            return
        }
        if target == .mode {
            let menu = NSMenu()
            fillModeMenu(menu)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
            return
        }

        let menu = NSMenu()
        func add(_ name: String, _ symbol: String, _ action: MenuAction, to parent: NSMenu? = nil) {
            let row = (parent ?? menu).addItem(withTitle: name, action: #selector(menuAction(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = action
            row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        let open = menu.addItem(withTitle: tr("Show workspaces", "打开工作区窗口"),
                                action: #selector(showOverview), keyEquivalent: "")
        open.target = self
        open.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        for screen in model.screens {
            let list = NSMenu()
            let parent = menu.addItem(withTitle: screen.display, action: nil, keyEquivalent: "")
            parent.submenu = list
            for space in spaces where space.screen == screen.screen {
                let label = String((space.name + "    " + space.apps.joined(separator: " · ")).prefix(65))
                add(label, space.visible ? "checkmark.circle.fill" : "circle", .select(space.name), to: list)
            }
        }
        menu.addItem(.separator())
        if ready || !stream.enabled {
            add(ready ? tr("Pause AeroSpace", "暂停 AeroSpace") : tr("Resume AeroSpace", "恢复 AeroSpace"),
                ready ? "pause.circle" : "play.circle", .toggle)
        } else {
            if engine.mode == .companion {
                add(tr("Launch AeroSpace", "启动 AeroSpace"), "play.circle", .launch)
            } else if !AXIsProcessTrusted() {
                add(tr("Accessibility settings", "辅助功能设置"), "hand.raised", .launch)
            }
            add(tr("Reconnect", "重新连接"), "arrow.triangle.2.circlepath", .reconnect)
        }
        add(tr("Workspace settings…", "工作区设置…"), "slider.horizontal.3", .configure)
        if engine.mode == .integrated && ready {
            let list = NSMenu()
            let current = spaces.first(where: \.focus).map { modes.settings.mode(for: $0.name) } ?? modes.settings.defaultMode
            let parent = menu.addItem(withTitle: tr("Window mode · ", "窗口模式 · ") + current.title, action: nil, keyEquivalent: "")
            parent.image = NSImage(systemSymbolName: current.symbol, accessibilityDescription: nil)
            parent.submenu = list
            fillModeMenu(list)
        }
        add(tr("Open config", "打开配置文件"), "doc.text", .edit)
        if ready { add(tr("Reload config", "重新载入配置"), "arrow.clockwise", .reload) }
        addDiagnostics(to: menu, add: add)
        let appearance = NSMenu()
        menu.addItem(withTitle: tr("Menu bar", "菜单栏外观"), action: nil, keyEquivalent: "").submenu = appearance
        for style in Density.allCases {
            add(style.label, style == model.density ? "checkmark" : "circle", .style(style), to: appearance)
        }
        menu.addItem(.separator())
        add(tr("About WorkspaceMenu", "关于 WorkspaceMenu"), "info.circle", .about)
        if engine.mode == .companion && (ready || !stream.enabled) {
            add(tr("Quit AeroSpace…", "退出 AeroSpace…"), "power", .quitAeroSpace)
        }
        add(tr("Quit WorkspaceMenu", "退出 WorkspaceMenu"), "xmark.circle", .quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func addDiagnostics(to menu: NSMenu, add: (String, String, MenuAction, NSMenu?) -> Void) {
        let mode = MouseMode.resolve(
            karabiner: AeroSpace.karabiner() != nil, sync: MouseMode.syncRunning(),
            aerospaceEnabled: ready && stream.enabled)
        let list = NSMenu()
        list.autoenablesItems = false
        for row in diagnostics.rows(mouseMode: mode) {
            if let action = row.action {
                add(row.title, row.symbol, action, list)
            } else {
                let item = list.addItem(withTitle: row.title, action: nil, keyEquivalent: "")
                item.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)
            }
        }
        for warning in diagnostics.arrangement {
            let details = NSMenu()
            details.autoenablesItems = false
            details.addItem(withTitle: warning.message, action: nil, keyEquivalent: "")
            details.addItem(withTitle: warning.advice, action: nil, keyEquivalent: "")
            add(tr("AeroSpace guide: proper monitor arrangement", "AeroSpace 指南：正确的显示器排列"),
                "safari", .open(ArrangementWarning.guide), details)
            let row = menu.addItem(
                withTitle: tr("\(warning.display) has no free bottom corner", "\(warning.display) 没有空闲的底角"),
                action: nil, keyEquivalent: "")
            row.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            row.submenu = details
        }
        let issues = diagnostics.issueCount
        let title = issues == 0 ? tr("Diagnostics", "诊断") : tr("Diagnostics (\(issues) issues)", "诊断（\(issues) 个问题）")
        let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: issues == 0 ? "stethoscope" : "exclamationmark.triangle",
                               accessibilityDescription: nil)
        parent.submenu = list
        // Results for the next opening, in case a device changed without a notification.
        diagnostics.refresh()
    }

    // MARK: - Rendering

    private func render() {
        guard let button = item.button, !spaces.isEmpty else { return }
        var icons: [Int32: NSImage] = [:]
        for pid in Set(spaces.flatMap(\.pids)) {
            icons[pid] = model.icons[pid] ?? NSRunningApplication(processIdentifier: pid)?.icon
        }
        model.icons = icons
        model.spaces = spaces
        model.connection = .online
        model.mode = stream.mode ?? "main"
        let focused = spaces.first(where: \.focus)?.name
        model.focusMode = engine.mode == .integrated ? focused.map { modes.settings.mode(for: $0) } : nil
        if engine.mode == .integrated {
            // Stage Manager is one switch for all displays, so any visible tiling workspace needs it off.
            stageManager.update(tiling: spaces.contains { $0.visible && modes.settings.mode(for: $0.name) != .native })
        }
        let rendered = StatusStrip(model)
        strip = rendered
        model.strip = rendered.image
        button.title = ""
        button.image = rendered.image
        button.imagePosition = .imageOnly
        button.toolTip = (model.mode == "main" ? "" : "\(model.mode)\n")
            + (model.focusMode.map { tr("Window mode: ", "窗口模式：") + $0.title + "\n" } ?? "") + spaces.map {
            ($0.focus ? "◆ " : $0.visible ? "● " : "") + $0.name + "  " + $0.apps.joined(separator: " · ")
        }.joined(separator: "\n")
        button.setAccessibilityLabel(tr("Workspaces ", "工作区 ") + spaces.map(\.name).joined(separator: " "))
        let rightInset =
            button.window.flatMap { window in window.screen.map { $0.frame.maxX - window.frame.maxX } } ?? -1
        let status =
            "screens=\(model.screens.count) workspaces=\(spaces.count) "
            + "icons=\(rendered.layout.counts.reduce(0, +)) events=\(events) changes=\(changes) "
            + "visible=\(item.isVisible) width=\(rendered.image.size.width) rightInset=\(rightInset)"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenu-status.txt")
        try? status.write(to: file, atomically: true, encoding: .utf8)
    }
}
