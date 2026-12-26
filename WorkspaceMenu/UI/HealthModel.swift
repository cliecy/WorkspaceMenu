import AppKit

// MARK: - Health checks

enum HealthStatus: Equatable {
    case ok, warn, error, idle, info

    /// Warnings and errors count as issues; idle and info rows need nothing from the user.
    var isIssue: Bool { self == .warn || self == .error }
}

/// The one action a health row offers. The app model maps each to an AppAction.
enum HealthFix: Equatable {
    case openAccessibility, restart, reconnect, resume, createConfig, revealConfigs([URL]), openConfig, loadConfigChanges
    case openDisplays, openGuide, openGeneral, openShortcuts, openInputMonitoring
    /// Quits, and starts the app once more only to bring windows back (StuckWindows).
    case bringWindowsBack
}

struct HealthCheck: Identifiable, Equatable {
    /// Stable across refreshes, so a row can be selected from elsewhere, for example "config" or "arrangement".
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
    /// Why not, while `accessibility` is false. `.replaced` counts either way: apps can refuse WorkspaceMenu then.
    var accessProblem = AccessProblem.notAllowed
    /// macOS has said no for a while, which can be an old answer.
    var offersRestart = false
    /// Apps that macOS keeps from WorkspaceMenu although it has the permission.
    var refusedApps: [String] = []
    var engine: Engine
    var config: ConfigService.State
    var configChangedOutside: Bool
    /// The tiling workspace that keeps Stage Manager off, or nil when the user's own setting applies.
    var stageManagerWorkspace: String?
    var mouseSideButtons: MouseSideButtonsMode = .workspaces
    var mouseButtonsActive: Bool = false
    var fullscreenCount = 0
    var autoUpdates = true
    var mouseBindings: MouseButtonBindings = .workspaces
    /// The same in words.
    var mouseSummary = ""
    /// Nil while the trackpad gestures are off.
    var trackpad: String?
    /// The same in words, nil if no gesture does anything.
    var trackpadSummary: String?
    var trackpadActive = false
    /// macOS doesn't let WorkspaceMenu listen.
    var trackpadRefused = false
    var unified = false
}

/// Keeps the latest display arrangement diagnostics. Updates automatically when screens change.
@MainActor
final class HealthModel: ObservableObject {
    @Published private(set) var arrangement: [ArrangementWarning] = []
    @Published private(set) var refreshing = false

    private var scheduled: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    func start() {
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
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    func refresh(after delay: TimeInterval = 0) {
        scheduled?.cancel()
        if delay <= 0 {
            checkDisplays()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduled = nil
                self?.checkDisplays()
            }
        }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Rows

    func issueCount(_ context: HealthContext) -> Int {
        checks(context).filter(\.status.isIssue).count
    }

    /// Every check, in the order the Health page shows them.
    func checks(_ context: HealthContext) -> [HealthCheck] {
        var rows: [HealthCheck] = []
        let accessibility = L.permissionTitle
        if !context.integrated {
            rows.append(HealthCheck(id: "accessibility", status: .idle, title: accessibility,
                                    detail: tr("Not needed with the separate AeroSpace app", "使用独立 AeroSpace 应用时不需要")))
        } else if context.accessibility {
            rows.append(HealthCheck(id: "accessibility", status: .ok, title: accessibility, detail: tr("Allowed", "已允许")))
        } else {
            let isStuck = context.offersRestart && context.accessProblem != .replaced
            var detail = context.accessProblem == .notAllowed
                ? tr("Not allowed. WorkspaceMenu can't move windows.", "未允许，WorkspaceMenu 无法移动窗口。") : L.accessSentence(context.accessProblem)
            if isStuck {
                detail += tr(" If System Settings shows that it is allowed, restart WorkspaceMenu.", "如果系统设置里显示已经允许，请重新启动 WorkspaceMenu。")
            }
            let fix = Self.accessFix(context)
            rows.append(HealthCheck(id: "accessibility", status: .error, title: accessibility, detail: detail, fix: fix.fix, fixTitle: fix.title,
                                    link: isStuck ? .restart : nil, linkTitle: GuidedPermission.restartButton))
        }
        if let refused = Self.refusedCheck(context) { rows.append(refused) }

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
            // Without the permission nothing can bring them back
            rows.append(HealthCheck(id: "engine", status: .error, title: engine, detail: sentence, fix: .reconnect,
                                    fixTitle: tr("Reconnect", "重新连接"), link: context.integrated && context.accessibility ? .bringWindowsBack : nil,
                                    linkTitle: tr("Quit and bring back lost windows", "退出并找回看不见的窗口")))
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

        rows.append(Self.mouseCheck(context))
        rows.append(Self.trackpadCheck(context))
        return rows
    }

    nonisolated private static func accessFix(_ context: HealthContext) -> (fix: HealthFix, title: String) {
        context.accessProblem == .replaced ? (.restart, GuidedPermission.restartButton) : (.openAccessibility, L.openAccessibilitySettings)
    }

    /// Only while an app refuses. macOS keeps newly opened apps from a WorkspaceMenu whose files were replaced, for
    /// example by an update, until it restarts. Otherwise there is nothing the user has to do.
    nonisolated static func refusedCheck(_ context: HealthContext) -> HealthCheck? {
        guard context.integrated, context.accessibility, !context.refusedApps.isEmpty else { return nil }
        let title = tr("Apps that can't be moved", "无法移动的 App")
        let apps = L.names(context.refusedApps)
        guard context.accessProblem == .replaced else {
            return HealthCheck(id: "refused", status: .info, title: title,
                               detail: tr("macOS keeps the windows of \(apps) from WorkspaceMenu.", "macOS 不让 WorkspaceMenu 控制 \(apps) 的窗口。"))
        }
        return HealthCheck(id: "refused", status: .warn, title: title,
                           detail: tr("WorkspaceMenu was updated while it was running. Until it restarts, macOS keeps the windows of \(apps) from it.",
                                      "WorkspaceMenu 在运行时被更新了。重新启动之前，macOS 不让它控制 \(apps) 的窗口。"),
                           fix: .restart, fixTitle: GuidedPermission.restartButton)
    }

    nonisolated static func mouseCheck(_ context: HealthContext) -> HealthCheck {
        let title = tr("Mouse buttons", "鼠标按键")
        switch context.mouseSideButtons {
        case .off:
            return HealthCheck(
                id: "mouse",
                status: .idle,
                title: title,
                detail: tr("Off — side buttons keep normal Back and Forward.", "已关闭 — 鼠标侧键保持默认前进/后退。"),
                fix: .openShortcuts,
                fixTitle: tr("Settings…", "设置…")
            )
        case .workspaces, .forwardOnly, .custom:
            // Custom with every button on its normal click (or only actions this engine can't run)
            // leaves the listener off on purpose: that is not "starting".
            if context.mouseBindings.allPassThrough {
                return HealthCheck(
                    id: "mouse",
                    status: .idle,
                    title: title,
                    detail: tr("All buttons keep their normal click.", "所有按键保持原功能。"),
                    fix: .openShortcuts,
                    fixTitle: tr("Settings…", "设置…")
                )
            }
            if !context.accessibility {
                return HealthCheck(
                    id: "mouse",
                    status: context.integrated ? .idle : .warn,
                    title: title,
                    detail: context.accessProblem == .notAllowed
                        ? tr("Needs \(L.permission) permission to listen for mouse side buttons.", "需要\(L.permission)权限才能监听鼠标侧键。")
                        : L.accessSentence(context.accessProblem),
                    fix: accessFix(context).fix,
                    fixTitle: accessFix(context).title
                )
            }
            if context.engine != .running {
                return HealthCheck(
                    id: "mouse",
                    status: .idle,
                    title: title,
                    detail: tr("Paused — side buttons pass through to apps while tiling is paused or offline.",
                               "已暂停 — 平铺暂停或未连接时，侧键自动恢复应用默认行为。")
                )
            }
            if !context.mouseButtonsActive {
                return HealthCheck(
                    id: "mouse",
                    status: .info,
                    title: title,
                    detail: tr("Built-in mouse listener is starting…", "内置鼠标监听正在启动…"),
                    fix: .openShortcuts,
                    fixTitle: tr("Settings…", "设置…")
                )
            }
            let targets = tr("occupied numbered workspaces", "在用数字工作区")
            let detail = switch context.mouseSideButtons {
            case .workspaces:
                tr("Back and Forward cycle \(targets) on the pointer’s display. Hold ⌘ to pass through.",
                   "后退和前进键循环切换指针所在屏幕的\(targets)。按住 ⌘ 透传。")
            case .forwardOnly:
                tr("Forward cycles \(targets). Back stays normal. Hold ⌘ to pass through.",
                   "前进键循环切换\(targets)，后退键保持默认。按住 ⌘ 透传。")
            default:
                tr("\(context.mouseSummary). Hold ⌘ to pass through.", "\(context.mouseSummary)。按住 ⌘ 透传。")
            }
            return HealthCheck(
                id: "mouse",
                status: .ok,
                title: title,
                detail: detail,
                fix: .openShortcuts,
                fixTitle: tr("Settings…", "设置…")
            )
        }
    }

    nonisolated static func trackpadCheck(_ context: HealthContext) -> HealthCheck {
        func row(_ status: HealthStatus, _ detail: String, _ fix: HealthFix = .openShortcuts, _ fixTitle: String = tr("Settings…", "设置…")) -> HealthCheck {
            HealthCheck(id: "trackpad", status: status, title: tr("Trackpad gestures", "触控板手势"), detail: detail, fix: fix, fixTitle: fixTitle)
        }
        guard context.trackpad != nil, let summary = context.trackpadSummary else { return row(.idle, tr("Off", "已关闭")) }
        if !context.accessibility {
            return row(context.integrated ? .idle : .warn,
                       context.accessProblem == .notAllowed ? tr("Needs \(L.permission) permission to notice gestures.", "需要\(L.permission)权限才能识别手势。")
                           : L.accessSentence(context.accessProblem), accessFix(context).fix, accessFix(context).title)
        }
        if context.trackpadRefused { return row(.warn, TrackpadCard.refused, .openInputMonitoring, TrackpadCard.listeningTitle) }
        if context.engine != .running {
            return row(.idle, tr("Paused: gestures do nothing while tiling is paused or offline.", "已暂停：平铺暂停或未连接时，手势不起作用。"))
        }
        return context.trackpadActive ? row(.ok, summary) : row(.info, tr("Starting…", "正在启动…"))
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
                               details: urls.map(Self.abbreviated).joined(separator: "\n"))
        case .broken(let url, let message):
            return HealthCheck(id: "config", status: .error, title: title, detail: message, fix: .openConfig,
                               fixTitle: tr("Open in editor", "在编辑器中打开"), details: url.path)
        }
    }

    /// Export only typed state and known labels. UI strings (even IDs after "arrangement.")
    /// can include monitor names, workspace names, config paths, parser input or command output.
    nonisolated static func diagnosticReport(version: String, build: String, macOS: String, architecture: String,
                                             context: HealthContext, connection: AppModel.Connection,
                                             settings: WindowModeSettings, displays: [CGRect],
                                             checks: [HealthCheck]) -> String {
        let config: String = switch context.config {
        case .ready: "ready"
        case .missing: "missing"
        case .broken: "broken"
        case .duplicate: "duplicate"
        case .loading: "loading"
        }
        let engine = context.integrated ? "integrated" : "companion"
        let mouse = context.mouseSideButtons == .custom
            ? context.mouseBindings.report
            : context.mouseSideButtons.rawValue
        let reason = context.accessProblem == .chosenApps ? " (chosen apps only)" : context.accessProblem == .replaced ? " (app replaced on disk)" : ""
        var lines = [
            "WorkspaceMenu \(version) (build \(build))",
            "macOS \(macOS) | \(architecture)",
            "Engine: \(engine) | connection: \(connection) | accessibility: \(context.accessibility)\(reason)",
            "Mouse: \(mouse) | tap active: \(context.mouseButtonsActive)",
            "Fullscreen windows: \(context.fullscreenCount)",
            "Auto-check updates: \(context.autoUpdates)",
            // With Keep layout the default behaviour and auto-snap are gone; the Keep layout line below says the rest.
            context.unified ? "drag-snap: \(settings.dragSnap)"
                : "Default: \(settings.defaultMode.rawValue) | drag-snap: \(settings.dragSnap) | auto-snap: \(settings.autoSnap)",
            "Config: \(config) | changed outside: \(context.configChangedOutside)",
            "Displays: \(displays.count) (AppKit points)",
        ]
        if let trackpad = context.trackpad { lines.append("Trackpad: \(trackpad)") }
        if let keep = settings.newWorkspaceKeepLayout {
            // Counts only: workspace names can be personal.
            let stored = settings.workspaces.values.compactMap(\.keepLayout)
            let free = settings.newWorkspaceLayout == WindowModeSettings.freeLayout
            lines.append("Keep layout: \(stored.filter { $0 }.count) on, \(stored.filter { !$0 }.count) off"
                         + " | new workspaces: \(keep ? "on" : "off")\(settings.newWorkspaceChoice == WindowModeSettings.scrollingLayout ? ", scrolling" : free ? ", free tiling" : "")"
                         + " | restore available: \(settings.canRestore)")
        }
        for (index, frame) in displays.enumerated() {
            lines.append("  \(index + 1): \(Int(frame.width))x\(Int(frame.height)) at (\(Int(frame.minX)), \(Int(frame.minY)))")
        }
        lines.append("Health:")
        for check in checks {
            let id = check.id.hasPrefix("arrangement.") ? "arrangement" : check.id
            let summary: String
            switch id {
            case "accessibility": summary = "Accessibility permission: " + (context.accessibility ? "granted" : "not granted") + reason
            // How many, not which: the names of someone's apps can be personal.
            case "refused": summary = "Apps that refuse: \(context.refusedApps.count)"
            case "engine": summary = "Tiling engine: \(engine), \(connection)"
            case "mouse": summary = "Mouse side buttons: \(mouse), tap active: \(context.mouseButtonsActive)"
            case "trackpad": summary = "Trackpad gestures: \(context.trackpad ?? "off"), tap active: \(context.trackpadActive), refused: \(context.trackpadRefused)"
            case "config": summary = "Config file: \(config)" + (context.configChangedOutside ? " (external changes)" : "")
            case "arrangement": summary = "Display arrangement: " + (check.status.isIssue ? "check display corners" : "clear")
            case "stageManager":
                let state = context.stageManagerWorkspace == nil ? "system preference" : "overridden"
                summary = "Stage Manager: " + (context.integrated ? state : "not managed")
            default:
                lines.append("  other [\(check.status)] Additional check: details omitted")
                continue
            }
            lines.append("  \(id) [\(check.status)] \(summary)")
        }
        return lines.joined(separator: "\n")
    }

    /// A path with the home folder shown as ~.
    static func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
