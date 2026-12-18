import AppKit
import IOKit

// MARK: - Health checks

enum HealthStatus: Equatable {
    case ok, warn, error, idle, info

    /// Warnings and errors count as issues; idle and info rows need nothing from the user.
    var isIssue: Bool { self == .warn || self == .error }
}

/// The one action a health row offers. The app model maps each to an AppAction.
enum HealthFix: Equatable {
    case openAccessibility, reconnect, resume, createConfig, revealConfigs([URL]), openConfig, loadConfigChanges
    case openDisplays, openGuide, openGeneral, enableDevice(InputDevice), openKarabinerConfig
}

struct HealthCheck: Identifiable, Equatable {
    /// Stable across refreshes, so a row can be selected from elsewhere, for example "config" or "device.<id>".
    let id: String
    let status: HealthStatus
    let title: String
    let detail: String
    var fix: HealthFix?
    var fixTitle: String?
    /// A second, quieter action such as "Learn why".
    var link: HealthFix?
    var linkTitle: String?
    /// Technical background for the Details disclosure.
    var details: String?
}

/// What the checks need to know about the rest of the app.
struct HealthContext {
    enum Engine: Equatable {
        case running
        case paused
        case connecting
        /// Not connected; the status sentence explains why.
        case problem(String)
    }

    var integrated: Bool
    var accessibility: Bool
    var engine: Engine
    var config: ConfigService.State
    var configChangedOutside: Bool
    /// The tiling workspace that keeps Stage Manager off, or nil when the user's own setting applies.
    var stageManagerWorkspace: String?
}

/// Keeps the latest device and display diagnostics. Devices refresh off the main thread whenever an input
/// device appears or disappears, so the Health page and the Panel open with current results.
@MainActor
final class HealthModel: ObservableObject {
    @Published private(set) var input = InputDiagnostics()
    @Published private(set) var arrangement: [ArrangementWarning] = []
    /// Whether karabiner-sync.sh held its lock at the last refresh.
    @Published private(set) var helperRunning = false
    @Published private(set) var refreshing = false

    private let queue = DispatchQueue(label: "WorkspaceMenu.health", qos: .utility)
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var scheduled: DispatchWorkItem?
    private var running = false
    private var pending = false
    private var observer: NSObjectProtocol?

    func start() {
        watchDevices()
        checkDisplays()
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkDisplays() }
            }
        }
        refresh()
    }

    /// Called on launch and whenever the display arrangement changes.
    func checkDisplays() {
        arrangement = Arrangement.check(NSScreen.screens.map { Display(name: $0.localizedName, frame: $0.frame) })
    }

    func stop() {
        scheduled?.cancel()
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Karabiner needs a moment to observe a newly connected device.
    func refresh(after delay: TimeInterval = 0) {
        scheduled?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.collect() }
        }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func collect() {
        scheduled = nil
        helperRunning = MouseMode.syncRunning()
        checkDisplays()
        if running {
            pending = true
            return
        }
        running = true
        refreshing = true
        let cli = AeroSpace.karabiner()
        queue.async { [weak self] in
            let result = InputDiagnostics.collect(cli: cli)
            DispatchQueue.main.async {
                guard let self else { return }
                self.input = result
                self.running = false
                self.refreshing = false
                if self.pending {
                    self.pending = false
                    self.collect()
                }
            }
        }
    }

    // Service matching needs no Input Monitoring permission, unlike IOHIDManager.
    private func watchDevices() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { context, iterator in
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            guard let context else { return }
            let model = Unmanaged<HealthModel>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { model.refresh(after: 1.5) }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(
                port, type, IOServiceMatching("IOHIDDevice"), callback, context, &iterator) == KERN_SUCCESS
            else { continue }
            // Arm the notification by draining the devices that already exist.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            iterators.append(iterator)
        }
    }

    // MARK: Fixes

    /// Lets Karabiner handle a device: backs up karabiner.json, then adds a devices entry. The caller asks
    /// first with an inline confirmation. Returns the backup.
    func enable(_ device: InputDevice) -> Result<URL, Error> {
        let result = Result { try KarabinerFix.apply(device, to: InputDiagnostics.configFile) }
        refresh(after: 1)
        return result
    }

    // MARK: Rows

    func issueCount(_ context: HealthContext) -> Int {
        checks(context).filter(\.status.isIssue).count
    }

    func mouseMode(_ context: HealthContext) -> MouseMode {
        MouseMode.resolve(karabiner: input.karabinerInstalled, sync: helperRunning,
                          aerospaceEnabled: context.engine == .running)
    }

    /// Every check, in the order the Health page shows them.
    func checks(_ context: HealthContext) -> [HealthCheck] {
        var rows: [HealthCheck] = []
        let accessibility = tr("Accessibility permission", "辅助功能权限")
        if !context.integrated {
            rows.append(HealthCheck(id: "accessibility", status: .idle, title: accessibility,
                                    detail: tr("Not needed with the separate AeroSpace app", "使用独立 AeroSpace 应用时不需要")))
        } else if context.accessibility {
            rows.append(HealthCheck(id: "accessibility", status: .ok, title: accessibility, detail: tr("Allowed", "已允许")))
        } else {
            rows.append(HealthCheck(id: "accessibility", status: .error, title: accessibility,
                                    detail: tr("Not allowed. WorkspaceMenu can't move windows.", "未允许，WorkspaceMenu 无法移动窗口。"),
                                    fix: .openAccessibility,
                                    fixTitle: tr("Open Accessibility Settings", "打开辅助功能设置")))
        }

        let engine = tr("Tiling engine", "平铺引擎")
        switch context.engine {
        case .running:
            rows.append(HealthCheck(id: "engine", status: .ok, title: engine, detail: tr("Running", "运行中")))
        case .paused:
            rows.append(HealthCheck(id: "engine", status: .idle, title: engine, detail: tr("Paused", "已暂停"), fix: .resume,
                                    fixTitle: context.integrated ? tr("Resume tiling", "恢复平铺")
                                        : tr("Resume AeroSpace", "恢复 AeroSpace")))
        case .connecting:
            rows.append(HealthCheck(id: "engine", status: .idle, title: engine, detail: tr("Connecting…", "正在连接…")))
        case .problem(let sentence):
            rows.append(HealthCheck(id: "engine", status: .error, title: engine, detail: sentence, fix: .reconnect,
                                    fixTitle: tr("Reconnect", "重新连接")))
        }

        rows.append(configCheck(context))

        let arrangementTitle = tr("Display arrangement", "显示器排列")
        if arrangement.isEmpty {
            rows.append(HealthCheck(id: "arrangement", status: .ok, title: arrangementTitle,
                                    detail: tr("Every display has a free bottom corner", "每台显示器都有空闲的底角")))
        }
        for warning in arrangement {
            rows.append(HealthCheck(id: "arrangement." + warning.display, status: .warn, title: arrangementTitle,
                                    detail: warning.message, fix: .openDisplays,
                                    fixTitle: tr("Open Displays Settings", "打开显示器设置"), link: .openGuide,
                                    linkTitle: tr("Learn why", "了解原因"), details: warning.advice))
        }

        let stage = tr("Stage Manager", "台前调度")
        if !context.integrated {
            rows.append(HealthCheck(id: "stageManager", status: .idle, title: stage,
                                    detail: tr("Only with built-in tiling", "仅适用于内置平铺")))
        } else if let workspace = context.stageManagerWorkspace {
            rows.append(HealthCheck(id: "stageManager", status: .info, title: stage,
                                    detail: tr("Off while workspace \(workspace) tiles", "工作区 \(workspace) 平铺时已关闭"),
                                    fix: .openGeneral, fixTitle: tr("Settings…", "设置…")))
        } else {
            rows.append(HealthCheck(id: "stageManager", status: .ok, title: stage,
                                    detail: tr("Left alone (your system setting applies)", "未干预（使用你的系统设置）"), fix: .openGeneral,
                                    fixTitle: tr("Settings…", "设置…")))
        }

        let mouse = mouseMode(context)
        rows.append(HealthCheck(id: "mouse", status: Self.mouseStatus(mouse, sideButtonRule: input.sideButtonRule), title: tr("Mouse side buttons", "鼠标侧键"),
                                detail: mouse.title, details: mouse.details))

        guard input.karabinerInstalled else { return rows }
        if let error = input.configError {
            rows.append(HealthCheck(id: "karabiner", status: .warn, title: "karabiner.json", detail: error,
                                    fix: .openKarabinerConfig, fixTitle: tr("Open in editor", "在编辑器中打开"),
                                    details: InputDiagnostics.configFile.path))
        }
        for report in input.reports {
            for issue in report.issues {
                let device = report.device
                var row = HealthCheck(id: "device.\(device.vendor):\(device.product).\(device.keyboard).\(issue)",
                                      status: .warn, title: device.name, detail: InputDiagnostics.sentence(issue),
                                      details: "\(device.vendor):\(device.product)")
                if issue == .ungrabbed {
                    row.fix = .enableDevice(device)
                    row.fixTitle = tr("Let Karabiner handle it", "让 Karabiner 接管")
                }
                rows.append(row)
            }
        }
        return rows
    }

    /// The mouse row is a warning only when side-button switching was set up (karabiner.json has the rule)
    /// and does not work. Without the rule, Karabiner simply isn't used for it, which needs nothing.
    nonisolated static func mouseStatus(_ mode: MouseMode, sideButtonRule: Bool) -> HealthStatus {
        switch mode {
        case .workspaceMenu: return .ok
        case .fallback(.karabinerMissing): return .info
        case .fallback: return sideButtonRule ? .warn : .info
        }
    }

    private func configCheck(_ context: HealthContext) -> HealthCheck {
        let title = tr("Config file", "配置文件")
        switch context.config {
        case .loading:
            return HealthCheck(id: "config", status: .idle, title: title, detail: tr("Reading…", "正在读取…"))
        case .ready(let url):
            if context.configChangedOutside {
                return HealthCheck(id: "config", status: .warn, title: title,
                                   detail: tr("The config file changed outside WorkspaceMenu.", "配置文件已在外部修改。"),
                                   fix: .loadConfigChanges, fixTitle: tr("Load changes", "载入更改"), details: url.path)
            }
            return HealthCheck(id: "config", status: .ok, title: title,
                               detail: tr("Using \(Self.abbreviated(url))", "正在使用 \(Self.abbreviated(url))"),
                               details: url.path)
        case .missing:
            // Expected before the first change: informational, so it is not counted as an issue.
            return HealthCheck(id: "config", status: .info, title: title,
                               detail: tr("No config file. Built-in defaults are in use. One is created when you first change a setting that lives there.",
                                          "没有配置文件，正在使用内置默认设置。首次更改相关设置时会自动创建。"),
                               fix: .createConfig, fixTitle: tr("Create config file", "创建配置文件"))
        case .duplicate(let urls):
            return HealthCheck(id: "config", status: .error, title: title,
                               detail: tr("Two config files exist. Keep only one.", "存在两个配置文件，请只保留一个。"),
                               fix: .revealConfigs(urls), fixTitle: tr("Show in Finder", "在 Finder 中显示"),
                               details: urls.map(\.path).joined(separator: "\n"))
        case .broken(let url, let message):
            return HealthCheck(id: "config", status: .error, title: title, detail: message, fix: .openConfig,
                               fixTitle: tr("Open in editor", "在编辑器中打开"), details: url.path)
        }
    }

    /// A path with the home folder shown as ~.
    static func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
