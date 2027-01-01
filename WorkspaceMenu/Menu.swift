import AppKit
import UniformTypeIdentifiers
import Combine
import Darwin

// MARK: - AeroSpace data

/// The windows of a scrolling workspace that wait left and right of what it shows.
struct WindowsAside: Equatable, Sendable {
    var left: Int
    var right: Int
}

struct Workspace: Equatable, Sendable {
    let screen: Int
    let name: String
    let visible: Bool
    let focus: Bool
    let display: String
    var apps: [String] = []
    var pids: [Int32] = []
    /// Every window, for the Panel's window list. Titles stay in memory only.
    var windows: [WindowEntry] = []
    /// A maximized window that covers other tiled windows here. Only the built-in engine knows.
    var maximized: MaximizedWindow?
    /// How many windows wait out of view in a scrolling workspace. Nil when all are in view.
    var aside: WindowsAside?
    var target: SwitchTarget { .workspace(name) }

    struct WindowEntry: Equatable, Sendable, Identifiable {
        let id: UInt64
        let app: String
        let pid: Int32
        var bundleId: String?
        var title: String = ""
        /// The window floats (`%{window-layout}` is "floating").
        var floating = false
        /// A person floated it, in a workspace that keeps its layout: "Return all" puts it back. Only the built-in
        /// engine knows; rule-floated windows and dialogs stay out.
        var handFloated = false
    }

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
        let id: UInt64?
        let bundleId: String?
        let title: String?
        let layout: String?

        enum CodingKeys: String, CodingKey {
            case workspace
            case app = "app-name"
            case pid = "app-pid"
            case id = "window-id"
            case bundleId = "app-bundle-id"
            case title = "window-title"
            case layout = "window-layout"
        }
    }

    /// The engine writes "NULL-APP-BUNDLE-ID" when an app has no bundle id; read that, and an empty value, as none.
    static func bundleId(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw != "NULL-APP-BUNDLE-ID" else { return nil }
        return raw
    }

    // JSON preserves names containing pipes, spaces, quotes and newlines.
    static func parse(workspaces: Data, windows: Data, excluding: Set<UInt64> = []) throws -> [Workspace] {
        let decoder = JSONDecoder()
        let rows = try decoder.decode([Row].self, from: workspaces)
        let windows = try decoder.decode([Window].self, from: windows)
        let grouped = Dictionary(grouping: windows.filter { $0.id.map(excluding.contains) != true }, by: \.workspace)

        return rows.map { row in
            var space = Workspace(
                screen: row.screen, name: row.name, visible: row.visible,
                focus: row.focus, display: row.display)
            var seen = Set<String>()
            for window in grouped[row.name, default: []] {
                if let id = window.id {
                    space.windows.append(WindowEntry(id: id, app: window.app, pid: window.pid, bundleId: Self.bundleId(window.bundleId),
                                                     title: window.title ?? "", floating: window.layout == "floating"))
                }
                guard seen.insert(window.app).inserted else { continue }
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

extension Workspace {
    /// Marks the floating windows a person floated (from the built-in engine), for "Return all".
    static func markingHandFloated(_ spaces: [Workspace], _ ids: Set<UInt64>) -> [Workspace] {
        guard !ids.isEmpty else { return spaces }
        return spaces.map { space in
            var space = space
            for index in space.windows.indices where space.windows[index].floating {
                space.windows[index].handFloated = ids.contains(space.windows[index].id)
            }
            return space
        }
    }

    /// The windows "Return all" puts back: floated by a person, still floating.
    var handFloatedWindows: [WindowEntry] { windows.filter { $0.floating && $0.handFloated } }
}

struct WorkspaceCycle {
    // The next/previous button can arrive before the previous workspace change is visible.
    private var requested: [Int: (target: SwitchTarget, time: TimeInterval)] = [:]

    mutating func mouseTarget(_ action: MouseSideButtonAction, location: CGPoint, frames: [CGRect],
                              spaces: [Workspace], now: TimeInterval) -> SwitchTarget? {
        guard let primary = frames.first, let index = frames.firstIndex(where: { frame in
            CGRect(x: frame.minX, y: primary.maxY - frame.maxY, width: frame.width, height: frame.height)
                .contains(location)
        }) else { return nil }
        return step(action == .next ? 1 : -1, in: spaces, screen: index + 1, now: now,
                    minimum: 2)
    }

    mutating func next(in spaces: [Workspace], screen: Int, now: TimeInterval) -> String? {
        if case .workspace(let name) = step(1, in: spaces, screen: screen, now: now) { return name }
        return nil
    }

    mutating func previous(in spaces: [Workspace], screen: Int, now: TimeInterval) -> String? {
        if case .workspace(let name) = step(-1, in: spaces, screen: screen, now: now) { return name }
        return nil
    }

    private mutating func step(_ direction: Int, in spaces: [Workspace], screen: Int, now: TimeInterval,
                               minimum: Int = 1) -> SwitchTarget? {
        let group = spaces.filter { $0.screen == screen }
        // Keep an empty current desktop in the order as a starting point only.
        let ordered = group.sorted { (Int($0.name) ?? Int.min, $0.name) < (Int($1.name) ?? Int.min, $1.name) }
        func eligible(_ item: Workspace) -> Bool { !item.apps.isEmpty && Int(item.name) != nil }
        guard ordered.lazy.filter(eligible).prefix(minimum).count == minimum else { return nil }
        var current = (group.first(where: { $0.visible && $0.focus }) ?? group.first(where: \.visible))?.target
        if let pending = requested[screen], now - pending.time < 0.45,
           group.contains(where: { $0.target == pending.target }) { current = pending.target }
        let sequence = direction > 0 ? ordered : Array(ordered.reversed())
        let after = sequence.firstIndex { $0.target == current }.map { $0 + 1 } ?? 0
        let rotated = sequence.dropFirst(after) + sequence.prefix(after)
        guard let target = rotated.first(where: { $0.target != current && eligible($0) })?.target else { return nil }
        requested[screen] = (target, now)
        return target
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

    static let listWorkspaces = [
        "list-workspaces", "--all", "--json", "--format",
        "%{monitor-appkit-nsscreen-screens-id} %{workspace} %{workspace-is-visible} "
            + "%{workspace-is-focused} %{monitor-name}",
    ]
    static let listWindows = [
        "list-windows", "--all", "--json", "--format",
        "%{workspace} %{app-name} %{app-pid} %{window-id} %{app-bundle-id} %{window-title} %{window-layout}",
    ]

    static func snapshot(_ cli: URL, excluding: Set<UInt64> = []) -> [Workspace]? {
        guard let workspaces = run(cli, listWorkspaces), let windows = run(cli, listWindows) else { return nil }
        return try? Workspace.parse(workspaces: workspaces, windows: windows, excluding: excluding)
    }
}


// MARK: - App lifecycle and event subscription

/// Owns the status item, the AeroSpace subscription and every surface: the Strip, the Panel and the main
/// window. Surfaces ask for work through AppAction; this controller performs it and reports results only
/// through FeedbackCenter (spec §0 P4, §9).
@MainActor
final class MenuController: NSObject, NSApplicationDelegate {
    // The first and only item keeps AppKit's default Item-0 identity across launches.
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let commands = CommandQueue()
    private var ready = false
    private var spaces: [Workspace] = []
    private var history = WorkspaceHistory()
    private let engine = EngineSession()
    private let nativeSpaces = NativeSpaces()
    private var stageManagerTask: Task<Void, Never>?
    private var collectionTask: Task<Void, Never>?
    private var settled: DispatchWorkItem?
    private var screenReturn: DispatchWorkItem?
    private var lockWatcher: ScreenLockWatcher?
    private var capturing: Task<Void, Never>?
    private let modes = WindowModeController()
    private let places = WindowPlacesController()
    private let quitSignals = QuitSignals()
    private lazy var dragSnap = DragSnapController(modes: modes)
    private let mouseButtons = MouseButtonsController()
    private let trackpad = TrackpadGesturesController()
    private lazy var holdShortcuts = HoldShortcutsController(model: model)
    private let stageManager = StageManagerGuard()
    private let feedback = FeedbackCenter()
    private lazy var model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback)
    private lazy var stripHost = MenuBarStripHost(model: model)
    private lazy var panel = MenuPanelController(model: model)
    private lazy var mainWindow = MainWindowController(model: model)
    private var panelVisible = false
    private var windowKey = false
    private var observers: Set<AnyCancellable> = []
    private var visibility: NSKeyValueObservation?
    private var appearance: NSKeyValueObservation?
    /// Tracks light vs. dark so replicant redraws on macOS 27 that touch effectiveAppearance do not loop.
    private var lastAppearanceDark: Bool?
    private var appearanceCheckScheduled = false
    private var renderScheduled = false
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
    private var hotkeysStarted = false
    /// Post "Connected" (or "Permission granted") the next time the workspaces load.
    private var announceConnection = false
    /// Set while resuming, so "Tiling resumed" can name the Stage Manager change once workspaces load.
    private var resuming: (stageManager: Bool, timeout: DispatchWorkItem)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        quitSignals.install()
        // Before anything reads the config off the main thread, which may need key labels.
        KeyboardLabels.refresh()
        guard engine.begin(modes: modes, places: places) else { NSApp.terminate(nil); return }
        setUpModel()
        model.updates.schedule()
        if engine.mode == .integrated { startWindowModes() }
        setUpHotkeys()
        guard let button = item.button else { return }
        if engine.mode == .integrated {
            panel.observeMenuClicks(button)
            engine.handlingMenuClick = { [weak self] in self?.panel.handlingMenuClick == true }
            engine.floatingChanged = { [weak self] id, app, floating, focused in
                guard let self else { return }
                self.model.windowFloatingChanged(id, app: app, floating: floating, focused: focused)
                // A float sends no engine event, so the cards would not learn of it otherwise. The report comes before
                // the window moves, and a returned window tiles in the next layout pass, so look again shortly after.
                self.refresh()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(400))
                    self?.refresh()
                }
            }
        }
        engine.accessChanged = { [weak self] in self?.accessChanged() }
        engine.shortcutRefused = { [weak self] in self?.shortcutRefused() }
        // `fullscreen` sends no engine event either, so look again for the panel's line.
        engine.maximizedChanged = { [weak self] id, app, maximized, focused in
            self?.model.windowMaximizedChanged(id, app: app, maximized: maximized, focused: focused)
            self?.refresh()
        }
        engine.windowsChanged = { [weak self] in self?.refresh() }
        stripHost.handle = { [weak self] click in self?.handle(click) }
        stripHost.debugExtra = { [weak self] in
            guard let self else { return "" }
            return "events=\(self.events) changes=\(self.changes) visible=\(self.item.isVisible)"
        }
        visibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.reportAvailability() }
        }
        // The Strip is drawn for one appearance. On macOS 27, _redrawReplicantSnapshot temporarily flips
        // button.effectiveAppearance synchronously while capturing a replicant snapshot and restores it
        // before returning to the run loop. Checking asynchronously after the call stack unwinds ignores
        // transient snapshot flips and only redraws when the menu bar appearance genuinely changes.
        lastAppearanceDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        appearance = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.appearanceCheckScheduled else { return }
                self.appearanceCheckScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.appearanceCheckScheduled = false
                    guard let button = self.item.button else { return }
                    let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    guard self.lastAppearanceDark != dark else { return }
                    self.lastAppearanceDark = dark
                    self.scheduleRender()
                }
            }
        }
        if let window = button.window {
            NotificationCenter.default.addObserver(self, selector: #selector(updateStripHint),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        button.target = self
        button.action = #selector(click(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        mouseButtons.resolveTarget = { [weak self] action, point in
            guard let self, self.ready, self.model.connection == .online else { return nil }
            return self.cycle.mouseTarget(action, location: point, frames: NSScreen.screens.map(\.frame),
                                          spaces: self.spaces, now: ProcessInfo.processInfo.systemUptime)
        }
        mouseButtons.onSelect = { [weak self] target in self?.go(target) }
        mouseButtons.canGoBack = { [weak self] in
            guard let self, self.ready, self.model.connection == .online else { return false }
            // A separate AeroSpace may have run before us, so only it knows; it says so when there is none.
            return !self.model.integrated || self.history.canGoBack
        }
        mouseButtons.onGoBack = { [weak self] in self?.goBack() }
        mouseButtons.onShortcut = { [weak self] key in self?.hotkey(key) }
        mouseButtons.canRun = { [weak self] chord in
            guard let self else { return false }
            if self.model.integrated { return self.modes.engine?.hasBinding(chord) == true }
            return self.model.catalogue.entry(.config(chord)) != nil
        }
        mouseButtons.onConfig = { [weak self] chord in self?.run(chord) }
        mouseButtons.onCommand = { [weak self] in self?.run($0) }
        mouseButtons.onPress = { [weak self] shortcut in
            self?.modes.engine?.pressesKeys(isCommand: shortcut.flags.contains(.command))
            KeySender.post(shortcut)
        }
        mouseButtons.repeats = { [weak self] action in self?.model.catalogue.repeats(action) == true }
        mouseButtons.onEscapeFree = { [weak self] in self?.modes.engine?.renewEscape() }
        mouseButtons.onHold = { [weak self] button in self?.holdShortcuts.mouse(button) }
        mouseButtons.confirmAccess = { [weak self] in await self?.confirmAccess() ?? false }
        mouseButtons.onAccessLost = { [weak self] in self?.accessChanged() }
        mouseButtons.onStateChange = { [weak self] in
            guard let self else { return }
            if self.model.mouseButtonsActive != self.mouseButtons.isRunning {
                self.model.mouseButtonsActive = self.mouseButtons.isRunning
            }
        }
        trackpad.run = { [weak self] action, point in self?.mouseButtons.run(action, at: point) }
        trackpad.repeats = { [weak self] action in self?.model.catalogue.repeats(action) == true }
        trackpad.onFingers = { [weak self] in self?.holdShortcuts.input() }
        trackpad.onStateChange = { [weak self] in
            guard let self else { return }
            if model.trackpadActive != trackpad.isRunning { model.trackpadActive = trackpad.isRunning }
            if model.trackpadRefused != trackpad.isRefused { model.trackpadRefused = trackpad.isRefused }
            modes.engine?.setRowGesture(trackpad.movesRow)
        }
        trackpad.pan = { [weak self] phase, translation, velocity, point in
            guard let self, self.model.integrated, let engine = self.modes.engine else { return .noRow }
            return engine.panRow(phase, translation: translation, velocity: velocity, at: point, time: self.trackpad.eventTime)
        }
        trackpad.onRowNear = { [weak self] point in
            if let self, self.model.integrated { self.modes.engine?.fingersDown(at: point) }
        }
        trackpad.note = { [weak self] in self?.modes.engine?.noteSwipe($0) }
        trackpad.onRecord = { [weak self] gesture in self?.model.gestureMade(gesture) }
        trackpad.isBlocked = { [weak self] in self?.panel.isVisible != false || ScreenLock.isLocked }
        trackpad.isShowingShortcuts = { [weak self] in self?.holdShortcuts.isShowing == true }
        syncMouseButtons()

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
        // Not documented, so only a hint: macOS sends it when the permission of any app changes. Without it the engine
        // finds out with the next thing it does.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(permissionsChanged), name: .init("com.apple.accessibility.api"),
            object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(
            self, selector: #selector(rediagnose), name: NSWorkspace.didWakeNotification, object: nil)
        if engine.mode == .integrated { observeScreenAbsence() }
        // Health rows hold their text; read them again in the new language.
        NotificationCenter.default.addObserver(
            self, selector: #selector(languageChanged), name: AppModel.languageChanged, object: model)
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        model.health.start()
        model.config.load()
        render()
        connect()
        // A fresh install shows the setup card once; the Strip alone would not explain anything.
        if !model.onboarded { mainWindow.show(page: .workspaces(display: nil)) }
    }

    private func setUpModel() {
        model.engine = engine.mode
        if model.integrated {
            nativeSpaces.install { [weak self] in self?.spaceChanged() }
            nativeSpaces.anchor.failed = { [weak self] in
                self?.feedback.post(tr("Swipe back to the desktop or use Mission Control.",
                                       "请滑回桌面，或使用调度中心返回桌面。"), kind: .warning)
            }
            for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
                NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged), name: name, object: nil)
            }
        }
        model.config.useTemplateFallback = engine.mode == .integrated
        if model.config.useTemplateFallback { model.config.loadNow() }
        model.nextEngine = UserDefaults.standard.string(forKey: EngineMode.preference)
            .flatMap(EngineMode.init(rawValue:)) ?? engine.mode
        model.modes = modes
        model.stageManager = stageManager
        model.perform = { [weak self] action in self?.perform(action) }
        model.runCommand = { [weak self] arguments, done in
            guard let self else { return done(nil) }
            self.command(arguments) { data in done(data) }
        }
        model.config.client = { [weak self] in self?.subscription?.executableURL ?? self?.engine.client }
        model.config.running = { [weak self] in self?.spaces.map(\.name) ?? [] }
        model.config.reloaded = { [weak self] in self?.refresh() }
        #if INTEGRATED
        model.switchStyleChanged = EmbeddedWindowEngine.setSwitchStyle
        EmbeddedWindowEngine.setSwitchStyle(model.switchStyle)
        model.pointerStaysChanged = EmbeddedWindowEngine.setPointerStaysOnSwitch
        EmbeddedWindowEngine.setPointerStaysOnSwitch(model.pointerStaysOnSwitch)
        model.pointerFollowsFocus = { EmbeddedWindowEngine.pointerFollowsFocus }
        EmbeddedWindowEngine.pointerMoved { [weak self] in self?.mouseButtons.pointerMoved(to: $0) }
        EngineMessages.report = { [weak self] in
            self?.model.config.load()
            self?.feedback.post(L.configReloadFailed, kind: .error, details: .showWindow(.health, select: "config"))
        }
        #endif
        feedback.surface = { [weak self] in
            guard let self else { return .none }
            return self.panelVisible ? .panel : self.windowKey ? .window : .none
        }
        panel.onVisibilityChange = { [weak self] visible in self?.panelVisible = visible }
        mainWindow.onKeyChange = { [weak self] key in
            self?.windowKey = key
            if key { self?.updateStripHint() }
        }
        // Every published change can alter the Strip: settings, displays, workspaces, the key mode.
        model.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRender() }
        }.store(in: &observers)
        model.$mouseSideButtons.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncMouseButtons() }
        }.store(in: &observers)
        model.$customMouseButtons.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncMouseButtons() }
        }.store(in: &observers)
        model.$trackpadMode.map { _ in }.merge(with: model.$customTrackpad.map { _ in }, model.$recordingGesture.map { _ in }).dropFirst(3)
            .sink { [weak self] in DispatchQueue.main.async { self?.syncMouseButtons() } }.store(in: &observers)
        model.$recordingMouse.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncMouseButtons() }
        }.store(in: &observers)
        // Escape can be the key that leaves a key mode. Then the engine has it, and it stops a held button all the same.
        model.$keyMode.removeDuplicates().dropFirst().filter { $0 == "main" }.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseButtons.interrupt() }
        }.store(in: &observers)
        model.$connection.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncMouseButtons() }
        }.store(in: &observers)
        model.$axTrusted.dropFirst().sink { [weak self] trusted in
            DispatchQueue.main.async {
                if trusted { PermissionGuide.shared.close(.accessibility) }
                self?.syncMouseButtons()
            }
        }.store(in: &observers)
        model.config.$config.map(\.boundKeys).removeDuplicates().dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.engine.mode == .integrated else { return }
                if HotkeyCenter.shared.deduplicateDefaultsAgainstConfig() > 0 {
                    self.model.objectWillChange.send()
                }
            }
        }.store(in: &observers)
    }

    private func syncMouseButtons() {
        let trusted = Permission.trusted && model.problem != .accessibility
        mouseButtons.sync(bindings: model.activeMouseBindings, canIntercept: ready && model.connection == .online && !model.recordingMouse,
                          axTrusted: trusted)
        trackpad.sync(bindings: model.activeTrackpad, canRun: ready && model.connection == .online, axTrusted: trusted,
                      isRecording: model.recordingGesture)
        modes.engine?.setRowGesture(trackpad.movesRow)
        holdShortcuts.sync(canRun: ready && model.connection == .online && trusted)
        if model.mouseButtonsActive != mouseButtons.isRunning {
            model.mouseButtonsActive = mouseButtons.isRunning
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel.stopObservingMenuClicks()
        model.updates.cancel()
        mouseButtons.stop()
        trackpad.stop()
        holdShortcuts.stop()
        dragSnap.stop()
        HotkeyCenter.shared.stop()
        visibility?.invalidate()
        appearance?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        publishAvailability(false)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        disconnect()
        collectionTask?.cancel()
        nativeSpaces.reset()
        model.health.stop()
        model.config.flushNow()
        stageManager.update(tiling: nil)
        engine.stop(places: places)
    }

    @objc private func spaceChanged() {
        refresh()
        guard model.integrated else { return }
        settled?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        settled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        model.health.checkDisplays()
        spaceChanged()
        scheduleRender()
        updateStripHint()
    }

    @objc private func languageChanged() {
        model.health.refresh()
        scheduleRender()
    }

    @objc private func rediagnose() {
        model.health.refresh(after: 2)
    }

    /// The display slept or the screen was locked, and came back: a maximized window that was showing is announced.
    private func observeScreenAbsence() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(screenLeft), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screenReturned), name: NSWorkspace.screensDidWakeNotification, object: nil)
        lockWatcher = ScreenLockWatcher { [weak self] locked in locked ? self?.screenLeft() : self?.screenReturned() }
    }

    @objc private func screenLeft() {
        screenReturn?.cancel()
        model.returnWatch.screenLeft()
    }

    /// Waits a moment, once, for the lock screen to fade out, so the message is not shown under it. Waking to the
    /// lock screen does nothing; the unlock comes later.
    @objc private func screenReturned() {
        screenReturn?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model.returnWatch.screenReturned(locked: ScreenLock.isLocked, paused: self.model.connection == .paused,
                                                                  now: self.model.clock()) else { return }
            self.refresh()
        }
        screenReturn = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: - Permission

    /// Asks the engine each time, which notices this way that the permission went or came back.
    private var canMoveWindows: Bool { modes.engine?.canMoveWindows() ?? Permission.trusted }

    /// The same, but an app has to say so.
    private func confirmAccess() async -> Bool {
        if let engine = modes.engine { return await engine.confirmAccess() }
        return await Permission.isConfirmed()
    }

    /// macOS may have taken or given the permission, or an app may refuse the engine or let it in again.
    @objc private func accessChanged() {
        let refused = modes.engine?.refusedApps() ?? []
        if model.refusedApps != refused { model.refusedApps = refused }
        guard model.integrated, canMoveWindows == (model.problem == .accessibility) else {
            // It was only gone for a moment
            if model.problem != .accessibility { permissionWait = PermissionWait() }
            model.noteAccess()
            return syncMouseButtons()
        }
        reconnect()
    }

    /// The notification can come a moment before the answer changes. For longer than that, macOS may still say yes to an app
    /// that has lost the permission, so an app is asked as well.
    @objc private func permissionsChanged() {
        accessChanged()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            _ = await self?.confirmAccess()
            self?.accessChanged()
        }
    }

    /// A shortcut did nothing because macOS doesn't let WorkspaceMenu move windows.
    private func shortcutRefused() {
        model.noteAccess()
        report(permissionWait.shortcutRefused())
    }

    private func report(_ message: PermissionWait.Message?) {
        switch message {
        case .lost: feedback.post(L.permissionLost(model.accessProblem), kind: .error)
        case .reason: feedback.post(L.accessSentence(model.accessProblem), kind: .warning)
        case nil: break
        }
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

    // Visibility is a hint only. A hidden menu bar or a display change can also obscure the status item.
    @objc private func updateStripHint() {
        let obscured = !item.isVisible || item.button?.window?.occlusionState.contains(.visible) == false
        if model.stripMayBeHidden != obscured { model.stripMayBeHidden = obscured }
    }

    @objc private func reportAvailability() {
        updateStripHint()
        publishAvailability(engine.mode == .companion && item.isVisible && (ready || (subscription != nil && !stream.enabled)))
    }

    // MARK: - Connection

    @objc private func reconnect() {
        disconnect()
        retryDelay = 2
        connect()
    }

    private func disconnect() {
        settled?.cancel()
        capturing?.cancel()
        nativeSpaces.cancel()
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

    /// The connection failed or ended. Shows why and tries again with a growing delay.
    private func unavailable(_ problem: Problem) {
        if subscription != nil && ProcessInfo.processInfo.systemUptime - connectedAt >= 30 {
            retryDelay = 2
        }
        disconnect()
        if ready { announceConnection = true }
        clearWorkspaces()
        set(problem == .none ? .connecting : .offline, problem: problem)
        let retry = DispatchWorkItem { [weak self] in self?.connect() }
        self.retry = retry
        model.retryAt = Date().addingTimeInterval(retryDelay)
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: retry)
        retryDelay = min(60, retryDelay * 2)
    }

    private func clearWorkspaces() {
        ready = false
        syncMouseButtons()
        spaces = []
        collectionTask?.cancel()
        nativeSpaces.reset()
        model.fullscreenSpaces = []
        if !model.spaces.isEmpty { model.spaces = [] }
        model.icons = [:]
        cycle = WorkspaceCycle()
        // Without the permission the engine leaves every binding mode
        if model.keyMode != "main" { model.keyMode = "main" }
        reportAvailability()
    }

    private func set(_ connection: AppModel.Connection, problem: Problem) {
        if model.connection != connection { model.connection = connection }
        if model.problem != problem { model.problem = problem }
        model.noteAccess()
    }

    /// Why the separate AeroSpace app can't be reached.
    private var companionProblem: Problem {
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "bobko.aerospace") == nil,
           AeroSpace.executable() == nil {
            return .aeroSpaceNotInstalled
        }
        return EngineSession.externalRunning ? .none : .aeroSpaceNotRunning
    }

    private func connect() {
        guard subscription == nil else { return }
        if engine.mode == .integrated && !canMoveWindows {
            // Poll the permission every 2 s, so granting it starts tiling without a relaunch.
            let wasManaging = model.connection == .online || model.connection == .paused
            let message = permissionWait.missing(wasManaging: wasManaging, now: Date())
            announceConnection = true
            disconnect()
            // The reason first: with it the mouse tap ends too, even while macOS itself still says yes.
            set(.offline, problem: .accessibility)
            report(message)
            let offersRestart = permissionWait.offersRestart(now: Date())
            if model.accessOffersRestart != offersRestart { model.accessOffersRestart = offersRestart }
            clearWorkspaces()
            let check = DispatchWorkItem { [weak self] in self?.connect() }
            retry = check
            model.retryAt = Date().addingTimeInterval(2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: check)
            return
        }
        guard let cli = engine.client else {
            unavailable(engine.mode == .companion && companionProblem == .aeroSpaceNotInstalled
                        ? .aeroSpaceNotInstalled : .cliMissing)
            return
        }
        if model.problem == .accessibility || model.connection == .offline {
            set(.connecting, problem: model.problem == .accessibility ? .none : model.problem)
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
                    // Remain subscribed so enabling AeroSpace resumes immediately. The last workspaces stay
                    // listed so the window and the Panel remain usable while paused.
                    self.stageManager.update(tiling: nil)
                    self.nativeSpaces.cancel()
                    self.ready = false
                    self.set(.paused, problem: .none)
                    self.model.returnWatch.settled()
                    self.syncMouseButtons()
                    self.model.retryAt = nil
                    self.reportAvailability()
                }
            }
        }
        process.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                guard let self, self.subscription === finished else { return }
                self.unavailable(self.engine.mode == .companion ? self.companionProblem : .none)
            }
        }
        do {
            connectedAt = ProcessInfo.processInfo.systemUptime
            subscription = process
            try process.run()
            refresh()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            unavailable(.cliFailed)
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
        capturing = Task { @MainActor [weak self] in
            guard let self else { return }
            let native = self.model.integrated ? await self.nativeSpaces.capture() : []
            let maximized = self.model.integrated ? await self.modes.engine?.maximizedWindows() ?? [:] : [:]
            guard !Task.isCancelled, self.subscription === process else { return }
            let excluded = Set(native.map(\.windowId))
            guard self.model.integrated, let engine = self.modes.engine else {
                self.readSnapshot(process, native: native, maximized: maximized) { AeroSpace.snapshot(cli, excluding: excluded) }
                return
            }
            // The embedded engine answers in this process. Its command line would lay every window out again.
            let workspaces = await engine.list(AeroSpace.listWorkspaces)
            let windows = await engine.list(AeroSpace.listWindows)
            guard !Task.isCancelled, self.subscription === process else { return }
            self.readSnapshot(process, native: native, maximized: maximized) {
                guard let workspaces, let windows else { return nil }
                return try? Workspace.parse(workspaces: workspaces, windows: windows, excluding: excluded)
            }
        }
    }

    private func readSnapshot(_ process: Process, native: [FullscreenSpace], maximized: [String: MaximizedWindow],
                              read: @escaping @Sendable () -> [Workspace]?) {
        commands.outside(onlyReads: true, read) { [weak self] result in
            guard let self, self.subscription === process else { return }
            self.refreshing = false
            guard self.stream.enabled else { return }
            guard let result, !result.isEmpty else {
                self.unavailable(.unreadable)
                return
            }
            let hand = self.model.integrated ? self.modes.engine?.handFloatedWindows() ?? [] : []
            let aside = self.model.integrated ? self.modes.engine?.windowsAside() ?? [:] : [:]
            var spaces = Workspace.markingMaximized(Workspace.markingHandFloated(result, hand), maximized)
            for index in spaces.indices { spaces[index].aside = aside[spaces[index].name] }
            self.loaded(spaces, native: native)
            if self.pending {
                self.pending = false
                self.refresh()
            }
        }
    }

    private func loaded(_ result: [Workspace], native: [FullscreenSpace]) {
        let keyMode = stream.mode ?? "main"
        let first = !ready
        history.note(result)
        // Online first: the Stage Manager update below skips a paused engine.
        set(.online, problem: .none)
        if spaces != result || model.fullscreenSpaces != native || first || model.keyMode != keyMode {
            spaces = result
            model.fullscreenSpaces = native
            var icons: [Int32: NSImage] = [:]
            for pid in Set(result.flatMap(\.pids) + native.map(\.pid)) {
                icons[pid] = model.icons[pid] ?? NSRunningApplication(processIdentifier: pid)?.icon
            }
            model.icons = icons
            if model.spaces != result { model.spaces = result }
            if model.keyMode != keyMode { model.keyMode = keyMode }
            updateFocusMode()
            updateStageManager()
        }
        // Focus moving between apps on one workspace changes no snapshot, so this runs on every one.
        model.noteFrontmost(NSWorkspace.shared.frontmostApplication?.processIdentifier)
        if model.retryAt != nil { model.retryAt = nil }
        defer { model.noteReturns() }
        guard first else { return }
        ready = true
        syncMouseButtons()
        reportAvailability()
        startHotkeysIfNeeded()
        if model.config.state == .loading || model.config.configFile == nil { model.config.load() }
        if let resuming {
            resuming.timeout.cancel()
            self.resuming = nil
            feedback.post(L.tilingResumed + L.stageManagerSuffix(before: resuming.stageManager, after: stageManager.overriding),
                          symbol: "play.circle", kind: .success)
        } else if announceConnection, permissionWait.isKnown || permissionWait.since == nil {
            feedback.post(permissionWait.isKnown ? L.permissionGranted : L.connected, symbol: "checkmark.circle", kind: .success)
        }
        announceConnection = false
        permissionWait = PermissionWait()
        if model.accessOffersRestart { model.accessOffersRestart = false }
    }

    private var permissionWait = PermissionWait()

    // MARK: - Rendering

    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.render()
        }
    }

    /// Draws the Strip from the model.
    private func render() {
        guard let button = item.button else { return }
        lastAppearanceDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        stripHost.render(button: button)
    }

    /// Stage Manager is one switch for all displays, so any visible tiling workspace needs it off.
    /// Runs synchronously while no window moves, so an edit can compare `overriding` before and after (§6).
    private func updateStageManager() {
        guard engine.mode == .integrated, ready || !spaces.isEmpty, model.connection != .paused else { return }
        // It moves windows itself, so it waits for a switch to end
        guard modes.engine?.isMovingWindows != true else {
            if stageManagerTask == nil {
                stageManagerTask = Task { [weak self] in
                    await self?.modes.engine?.atRest()
                    self?.stageManagerTask = nil
                    self?.updateStageManager()
                }
            }
            return
        }
        stageManager.update(tiling: spaces.contains { $0.visible && modes.turnsStageManagerOff($0.name) })
    }

    private func updateFocusMode() {
        let focused = model.focused?.name
        let mode = engine.mode == .integrated ? focused.map { modes.effectiveMode(for: $0) } : nil
        if model.focusMode != mode { model.focusMode = mode }
    }

    // MARK: - Window behaviour

    private func startWindowModes() {
        places.titles = { [weak self] in
            Dictionary((self?.spaces ?? []).flatMap(\.windows).map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        }
        places.paused = { [weak self] in self.map { $0.model.connection == .paused || $0.model.problem == .accessibility } ?? false }
        modes.changed = { [weak self] in self?.modesChanged() }
        modes.workspaceNames = { [weak self] in self?.model.spaces.map(\.name) ?? [] }
        // Results of CLI bindings and other actions WorkspaceMenu did not start itself.
        modes.announce = { [weak self] outcome in
            self?.feedback.post(outcome.message, symbol: outcome.symbol, kind: outcome.ok ? .success : .warning)
        }
        modes.suppressAutoSnap = { [weak self] in self?.dragSnap.isDragging == true || self?.model.exitingAllFullscreen == true }
        dragSnap.start(
            enabled: { [weak self] in
                guard let self else { return false }
                return self.engine.mode == .integrated && self.ready && self.model.connection == .online && self.model.focusedFullscreen == nil
            },
            onSnap: { [weak self] outcome, workspace in
                guard let self else { return }
                let undo: (() -> Void)? = outcome.ok && outcome.recordedUndo
                    ? { [weak self] in self?.silently(.undoLayout, workspace: workspace) }
                    : nil
                self.feedback.post(outcome.message, symbol: outcome.symbol,
                                   kind: outcome.ok ? .success : .warning, undo: undo)
                self.refresh()
            }
        )
    }

    private func modesChanged() {
        model.modeRevision += 1
        Task { await model.refreshFocusedWindowState() }
        updateFocusMode()
        updateStageManager()
        scheduleRender()
    }

    /// Runs a window behaviour action and reports it with the §6 Undo recipe.
    private func runModeAction(_ action: ModeAction, workspace: String?, hotkey: Bool = false) {
        if workspace == nil, model.focusedFullscreen != nil, !action.changesAllWorkspaces {
            feedback.post(tr("Switch to a desktop workspace first.", "请先切换到桌面工作区。"), kind: .warning)
            return
        }
        let target = workspace ?? model.focused?.name
        // The stored value, nil included, so Undo can make the workspace follow the default again.
        let previous = target.flatMap { modes.settings.workspaces[$0]?.mode }
        // With the unified mode, Undo restores the workspace's whole stored choice: Keep layout and the layout kept.
        let previousChoice = modes.unifiedActive ? target.map { modes.settings.workspaces[$0] } : nil
        // And for the actions that change every workspace, every workspace's state and the restore point.
        let previousStates = modes.unifiedActive ? (modes.settings.states, modes.settings.restorePoint) : nil
        let stageBefore = stageManager.overriding
        Task { @MainActor [weak self] in
            guard let self else { return }
            // The app's own toggle says what happened below, so the engine's report of it stays quiet.
            if action == .toggleFloating { self.model.quietFloatingAll += 1 }
            let outcome = await self.modes.trigger(action, workspace: workspace, hotkey: hotkey)
            if action == .toggleFloating { self.model.quietFloatingAll -= 1 }
            self.updateStageManager()
            let suffix = outcome.ok ? L.stageManagerSuffix(before: stageBefore, after: self.stageManager.overriding) : ""
            var text = outcome.message
            var followUps: [(String, () -> Void)] = []
            var toggledWindow: FocusedWindowInfo?
            var icon: NSImage?
            var keyAction: FeedbackCenter.KeyAction?
            if action == .toggleFloating, outcome.ok {
                let info = await self.modes.focusedWindowState()
                toggledWindow = info
                // In a workspace that keeps its layout, say plainly whether the window now floats.
                if outcome.toggled == .floated || outcome.toggled == .tiled {
                    let message = self.model.floatingMessage(app: info.app ?? "", floating: outcome.toggled == .floated,
                                                             key: self.model.effectiveShortcutDisplay(for: .toggleFloating),
                                                             bundleId: info.bundleId)
                    (text, icon, keyAction) = (message.text, message.icon, message.key)
                }
                if outcome.toggled == .floated || outcome.toggled == .excluded {
                    self.model.recordFloated(info)
                    // The question needs its buttons, which only the Panel and the window show.
                    if self.feedback.surface() != .none {
                        followUps = self.model.floatRuleFollowUps(info)
                        if !followUps.isEmpty {
                            text = outcome.toggled == .floated ? text + tr(". ", "。") + L.doThisEveryTimeShort : L.doThisEveryTime
                        }
                    }
                }
            }
            let undo = outcome.ok
                ? self.undo(for: action, workspace: target, previous: previous, previousChoice: previousChoice,
                            previousStates: previousStates, outcome: outcome, window: toggledWindow)
                : nil
            self.feedback.post(text + suffix, symbol: outcome.symbol, kind: outcome.ok ? .success : .warning,
                               undo: undo, followUps: followUps, icon: icon, keyAction: followUps.isEmpty ? keyAction : nil)
            if action == .toggleFloating { await self.model.refreshFocusedWindowState() }
            self.refresh()
        }
    }

    private func undo(for action: ModeAction, workspace: String?, previous: WindowMode?,
                      previousChoice: WorkspacePreference??, previousStates: (WorkspaceStates, RestorePoint?)?,
                      outcome: WindowModeController.Outcome, window: FocusedWindowInfo?) -> (() -> Void)? {
        switch action {
        case .allKeepLayout, .allLayout, .restorePrevious:
            guard let previousStates else { return nil }
            return { [weak self] in self?.modes.restoreStates(previousStates.0, restorePoint: previousStates.1) }
        case .setMode, .cycleMode, .toggleAutomaticOnDemand, .keepLayout:
            guard let workspace else { return nil }
            if let previousChoice {
                return { [weak self] in self?.modes.restoreChoice(previousChoice, for: workspace) }
            }
            return { [weak self] in self?.model.setOverrideLive(previous, workspace) }
        case .applyLayout, .nextLayout, .previousLayout, .moveSlot, .flipOrientation:
            // Only an action that recorded a step can be undone; otherwise Undo would revert an earlier one.
            guard let workspace, outcome.recordedUndo else { return nil }
            return { [weak self] in self?.silently(.undoLayout, workspace: workspace) }
        case .toggleFloating:
            // The engine toggles the focused window, so Undo runs only while that same window is focused.
            guard let window, let bundleId = window.bundleId, !bundleId.isEmpty else { return nil }
            return { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let now = await self.modes.focusedWindowState()
                    guard now.bundleId == bundleId, now.title == window.title, now.app == window.app else {
                        self.feedback.post(L.toggledWindowNotFocused, kind: .warning)
                        return
                    }
                    self.silently(.toggleFloating, workspace: nil)
                }
            }
        case .undoLayout, .promote, .strip:
            return nil
        }
    }

    /// Runs an action whose result the Undo message already reports. A failure is reported instead.
    private func silently(_ action: ModeAction, workspace: String?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.modes.trigger(action, workspace: workspace)
            if !outcome.ok { self.feedback.post(outcome.message, symbol: outcome.symbol, kind: .warning) }
            if action == .toggleFloating { await self.model.refreshFocusedWindowState() }
            self.refresh()
        }
    }

    // MARK: - Shortcuts

    private func setUpHotkeys() {
        HotkeyCenter.shared.fire = { [weak self] key in self?.hotkey(key) }
        HotkeyCenter.shared.coveredActions = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return [] }
                let bindings: [String: [String]]
                if self.model.config.state == .loading || self.model.config.state == .missing {
                    bindings = ConfigService.read(
                        cli: nil,
                        environment: self.model.config.environment,
                        home: self.model.config.home,
                        fallbackTemplate: self.model.config.fallbackTemplate
                    ).config.bindings
                } else {
                    bindings = self.model.config.config.bindings
                }
                return ConfigActionMap.coveredActionKeys(in: bindings)
            }
        }
        if engine.mode == .companion {
            // Only workspace and panel shortcuts register, and the config's own bindings keep priority.
            model.configureSeparateAppHotkeys()
        } else {
            // Shortcuts for all workspaces exist only with Keep layout; with the three behaviours back they
            // would take the keys for an action that isn't available and isn't listed in Settings.
            let modes = self.modes
            model.hotkeys.isEnabled = { key in
                MainActor.assumeIsolated { !ModeAction.isAllWorkspacesKey(key) || modes.unifiedActive }
            }
        }
        // With built-in tiling the engine starts the center once it registered its bindings (EngineSession).
    }

    private func startHotkeysIfNeeded() {
        guard engine.mode == .companion, !hotkeysStarted else { return }
        hotkeysStarted = true
        HotkeyCenter.shared.start()
    }

    private func hotkey(_ key: String) {
        if key == "panel" {
            // The panel shortcut and a mouse button set to open the panel: on the display under the pointer.
            panel.toggle(relativeTo: item.button, pointer: NSEvent.mouseLocation)
        } else if model.integrated, !canMoveWindows {
            shortcutRefused() // Every other one needs a window
        } else if key.hasPrefix("workspace.go.") {
            go(String(key.dropFirst("workspace.go.".count)))
        } else if key.hasPrefix("workspace.move.") {
            moveWindow(to: String(key.dropFirst("workspace.move.".count)))
        } else if let id = ModeAction.layout(key) {
            runModeAction(.applyLayout(id), workspace: nil, hotkey: true)
        } else if let action = ModeAction.bindable.first(where: { $0.key == key }) {
            runModeAction(action, workspace: nil, hotkey: true)
        }
    }

    // MARK: - Switching

    private func go(_ target: SwitchTarget) {
        switch target {
        case .workspace(let name): go(name)
        case .fullscreen(let id):
            guard ready, model.integrated, !model.exitingAllFullscreen,
                  let space = model.fullscreenSpaces.first(where: { $0.windowId == id }) else { return }
            nativeSpaces.raise(space) { [weak self] ok in
                if !ok {
                    self?.cycle = WorkspaceCycle()
                    self?.feedback.post(tr("Could not enter fullscreen. Try Mission Control.",
                                           "未能进入全屏，请尝试调度中心。"), kind: .warning)
                }
                self?.spaceChanged()
            }
        }
    }

    private func go(_ name: String) {
        nativeSpaces.cancel()
        guard ready, let process = subscription, let cli = process.executableURL else {
            feedback.post(model.problem == .accessibility ? L.accessSentence(model.accessProblem) : L.switchFailed(name), kind: .warning)
            return
        }
        changes += 1
        let then: @MainActor @Sendable (Bool) -> Void = { [weak self] switched in
            guard let self, self.subscription === process else { return }
            if !switched {
                self.cycle = WorkspaceCycle()
                self.feedback.post(L.switchFailed(name), kind: .error)
            }
            self.refresh()
        }
        if model.integrated, let engine = modes.engine {
            // Without a program that has to start first: a swipe or a shortcut shows its workspace that much sooner
            commands.inside { engine.switchWorkspace(["workspace", "--", name], then: then) }
        } else {
            commands.outside({ AeroSpace.run(cli, ["workspace", "--", name]) != nil }, then: then)
        }
    }

    /// A mouse button that stands for keys of the config does what they do: in the engine, or with a separate AeroSpace by
    /// asking it for exactly that.
    private func run(_ chord: ConfigChord) {
        if model.integrated {
            modes.engine?.runBinding(chord)
        } else if let notation = model.catalogue.entry(.config(chord))?.notation {
            command(["trigger-binding", "--mode", chord.mode, "--", notation]) { [weak self] _ in self?.refresh() }
        }
    }

    /// The same for a command without a key.
    private func run(_ command: DirectCommand) {
        if let engine = modes.engine {
            engine.runCommand(command.command)
        } else {
            self.command(ConfigActionMap.tokens(command.command)) { [weak self] _ in self?.refresh() }
        }
    }

    /// The mouse button for the last used workspace: the engine's own command, like ⌥Tab in the starter config.
    private func goBack() {
        nativeSpaces.cancel()
        changes += 1
        let then: @MainActor @Sendable (Bool) -> Void = { [weak self] switched in
            guard let self else { return }
            // Next and Previous start from the workspace this lands on, not from one they asked for before.
            self.cycle = WorkspaceCycle()
            if !switched {
                self.feedback.post(tr("No workspace to go back to", "没有可以回去的工作区"), kind: .warning)
            }
            self.refresh()
        }
        if model.integrated, let engine = modes.engine {
            commands.inside { engine.switchWorkspace(["workspace-back-and-forth"], then: then) }
        } else {
            command(["workspace-back-and-forth"]) { then($0 != nil) }
        }
    }

    /// Floats or tiles one window from the Panel's window list, in place by id, without moving focus. Arrange by
    /// layout would need the window focused first, so the Panel never offers it there (PanelWindowActions).
    private func toggleFloating(_ id: UInt64, workspace: String) {
        guard PanelWindowActions.canFloat(mode: model.mode(of: workspace)) else { return }
        command(["layout", "floating", "tiling", "--window-id", String(id)]) { [weak self] result in
            guard let self else { return }
            if result == nil { self.feedback.post(L.windowGone, kind: .warning) }
            else { self.feedback.post(L.toggledFloating, symbol: "macwindow.on.rectangle", kind: .success) }
            self.refresh()
        }
    }

    /// Floats or returns one window, by id, in a workspace that keeps its layout. The engine announces the change
    /// (`EngineSession.floatingChanged`); the separate AeroSpace app has no such report, so the app says it there.
    private func setFloating(_ id: UInt64, workspace: String, floating: Bool) {
        let app = model.spaces.first { $0.name == workspace }?.windows.first { $0.id == id }?.app ?? ""
        command(WindowCardLabel.floatingCommand(id, floating: floating)) { [weak self] result in
            guard let self else { return }
            if result == nil {
                self.feedback.post(L.windowGone, kind: .warning)
            } else if !self.model.integrated {
                let message = self.model.floatingMessage(app: app, floating: floating, key: nil, window: id)
                self.feedback.post(message.text, symbol: message.symbol, kind: .info, icon: message.icon)
            }
            self.refresh()
        }
    }

    /// "Return all": every window a person floated in the workspace goes back into the layout, with one message.
    private func returnFloating(_ workspace: String) {
        let ids = model.spaces.first { $0.name == workspace }?.handFloatedWindows.map(\.id) ?? []
        guard !ids.isEmpty else { return }
        model.quietFloating.formUnion(ids)
        func next(_ rest: ArraySlice<UInt64>, returned: Int) {
            guard let id = rest.first else {
                model.quietFloating.subtract(ids)
                if returned > 0 { feedback.post(L.returnedAll(returned), symbol: "rectangle.split.2x1", kind: .success) }
                else { feedback.post(L.windowGone, kind: .warning) }
                refresh()
                return
            }
            command(WindowCardLabel.floatingCommand(id, floating: false)) { [weak self] result in
                guard self != nil else { return }
                next(rest.dropFirst(), returned: returned + (result == nil ? 0 : 1))
            }
        }
        next(ids[...], returned: 0)
    }

    private func moveWindow(to name: String) {
        command(["move-node-to-workspace", "--", name]) { [weak self] result in
            guard let self else { return }
            if result == nil {
                self.feedback.post(self.model.problem == .accessibility ? L.accessSentence(self.model.accessProblem)
                                       : tr("Couldn't move the window to workspace \(name)", "无法把窗口移到工作区 \(name)"),
                                   kind: .error)
            } else {
                self.feedback.post(L.movedWindow(name), symbol: "macwindow", kind: .success)
            }
            self.refresh()
        }
    }

    // The status item and the tiling session outlive every window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show()
        return true
    }

    private func command(_ arguments: [String], completion: @escaping @MainActor @Sendable (Data?) -> Void) {
        guard let cli = subscription?.executableURL ?? engine.client else {
            completion(nil)
            return
        }
        commands.outside({ AeroSpace.run(cli, arguments) }, then: completion)
    }

    // MARK: - Clicks

    @objc private func click(_ button: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        // MenuBarAgent may send just the action, without a local mouse-down.
        panel.noteStripClick()
        handle(stripHost.click(event, in: button), at: NSEvent.mouseLocation)
    }

    /// A click on the Strip only opens or closes the Panel, on the display that was clicked; it never switches
    /// workspaces. `point` is the pointer for a real click and nil for VoiceOver.
    private func handle(_ click: StripClick, at point: NSPoint? = nil) {
        switch click {
        case .togglePanel(let select): panel.toggle(relativeTo: item.button, click: point, select: select)
        }
    }

    // MARK: - Actions (§9)

    private func perform(_ action: AppAction) {
        switch action {
        case .switchTo(let target): go(target)
        case .exitAllFullscreen(let name):
            #if INTEGRATED
            guard !model.exitingAllFullscreen else { return }
            guard ready, let screen = model.beginFullscreenExit(name) else {
                feedback.post(tr("Choose a visible desktop workspace.", "请选择可见的桌面工作区。"), kind: .warning)
                return
            }
            collectionTask = Task { @MainActor in
                defer {
                    model.endFullscreenExit()
                    collectionTask = nil
                    spaceChanged()
                }
                guard let result = await nativeSpaces.collect(name: name, screen: screen, modes: modes) else {
                    feedback.post(tr("No fullscreen windows or destination unavailable.", "没有全屏窗口或目标工作区不可用。"), kind: .warning)
                    return
                }
                feedback.post(result.message(name), kind: result.success ? .success : .warning)
            }
            #else
            break
            #endif
        case .exitFullscreen(let id):
            guard ready, model.integrated, !model.exitingAllFullscreen,
                  nativeSpaces.latest.contains(where: { $0.windowId == id }) else { return }
            nativeSpaces.cancel()
            command(["macos-native-fullscreen", "--window-id", String(id), "off"]) { [weak self] data in
                if data == nil { self?.feedback.post(tr("Could not exit fullscreen", "未能退出全屏"), kind: .warning) }
                self?.spaceChanged()
            }
        case .select(let name):
            go(name)
        case .moveWindowById(let id, let name):
            command(["move-node-to-workspace", "--window-id", String(id), "--", name]) { [weak self] result in
                guard let self else { return }
                if result == nil {
                    self.feedback.post(tr("Couldn't move the window to workspace \(name)", "无法把窗口移到工作区 \(name)"),
                                       kind: .error)
                } else {
                    self.feedback.post(L.movedWindow(name), symbol: "macwindow", kind: .success)
                }
                self.refresh()
            }
        case .toggleWindowFloating(let id, let workspace):
            toggleFloating(id, workspace: workspace)
        case .setWindowFloating(let id, let workspace, let floating):
            setFloating(id, workspace: workspace, floating: floating)
        case .returnFloatingWindows(let workspace):
            returnFloating(workspace)
        case .restoreMaximized(let id):
            command(MaximizedWindow.restoreCommand(id)) { [weak self] result in
                if result == nil { self?.feedback.post(L.windowGone, kind: .warning) }
                self?.refresh()
            }
        case .moveWindow(let name):
            moveWindow(to: name)
        case .togglePause:
            togglePause()
        case .reload:
            reloadConfig()
        case .reconnect:
            announceConnection = true
            reconnect()
        case .quit:
            NSLog("WorkspaceMenu: explicit quit action")
            NSApp.terminate(nil)
        case .quitAeroSpace:
            // The surfaces confirm inline before they send this.
            guard engine.mode == .companion else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").first?.terminate()
        case .relaunch:
            EngineSession.relaunch()
        case .openConfigFile:
            openConfigFile()
        case .revealConfigFile:
            revealConfigFile()
        case .createConfigFile:
            createConfigFile()
        case .openAccessibilitySettings:
            let allowed = canMoveWindows
            // Register the app in the privacy pane only after the user asks.
            if model.integrated && !allowed { Permission.request() }
            // From macOS 27.3 this opens System & App Protection Override.
            openURL(GuidedPermission.accessibility.pane)
            if !allowed {
                PermissionGuide.shared.show(.accessibility, allowed: { [weak self] in self?.canMoveWindows ?? true },
                                            offersRestart: { [weak self] in self?.model.accessOffersRestart ?? false },
                                            restart: { [weak self] in self?.model.perform(.relaunch) })
            }
        case .allowWindowPictures:
            // The same guide as for Accessibility. It closes when pictures are allowed or turned off again, and
            // offers a restart through the normal quit, so windows go back to their workspaces.
            model.pictures.allow {
                openURL(GuidedPermission.screenRecording.pane)
                PermissionGuide.shared.show(.screenRecording, wanted: { [weak self] in self?.model.pictures.enabled ?? false },
                                            restart: { [weak self] in self?.model.perform(.relaunch) })
            }
        case .allowSliding:
            model.pictures.askAccess {
                openURL(GuidedPermission.screenRecording.pane)
                PermissionGuide.shared.show(.screenRecording, wanted: { [weak self] in self?.model.switchStyle == .slide },
                                            restart: { [weak self] in self?.model.perform(.relaunch) })
            }
        case .openDisplaysSettings:
            openURL("x-apple.systempreferences:com.apple.Displays-Settings.extension")
        case .launchAeroSpace:
            launchAeroSpace()
        case .setEngine(let selected):
            let previous = model.nextEngine
            guard previous != selected else { return }
            setNextEngine(selected)
            feedback.post(tr("\(selected.title) after a relaunch", "重新启动后使用\(selected.title)"), symbol: "arrow.clockwise",
                          kind: .success, undo: { [weak self] in self?.setNextEngine(previous) })
        case .windowMode(.flipOrientation, _) where !model.integrated:
            flipWithAeroSpace()
        case .windowMode(let action, let workspace):
            runModeAction(action, workspace: workspace)
        case .setDefaultMode(let mode):
            model.setDefaultMode(mode)
        case .openURL(let url):
            RealMac.open(url)
        case .showWindow:
            mainWindow.show(action)
        case .editRule(let draft):
            model.ruleDraft = draft
            mainWindow.show(action)
        case .showPanel:
            panel.show(relativeTo: item.button)
        }
    }

    /// The separate AeroSpace app has no root layout API, so ⇆ does what ⌥\\ does there: flips the focused
    /// window's container with `layout horizontal vertical`.
    private func flipWithAeroSpace() {
        command(["layout", "horizontal", "vertical"]) { [weak self] result in
            guard let self else { return }
            if result == nil {
                self.feedback.post(tr("Couldn't change the direction", "无法切换方向"), kind: .warning)
            } else {
                self.feedback.post(ModeAction.flipOrientation.title, symbol: ModeAction.flipOrientation.symbol, kind: .success)
            }
            self.refresh()
        }
    }

    private func setNextEngine(_ engine: EngineMode) {
        model.nextEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: EngineMode.preference)
    }

    private func togglePause() {
        let enable = !stream.enabled
        let stageBefore = stageManager.overriding
        command(["enable", enable ? "on" : "off"]) { [weak self] result in
            guard let self else { return }
            guard result != nil else {
                self.feedback.post(L.noResponse(self.engine.mode), kind: .error,
                                   details: .showWindow(.health, select: "engine"))
                return
            }
            if enable {
                // Report once the workspaces load, so the message can name the Stage Manager change.
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.resuming != nil else { return }
                    self.resuming = nil
                    self.feedback.post(L.tilingResumed, symbol: "play.circle", kind: .success)
                }
                self.resuming = (stageBefore, timeout)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
                self.refresh()
            } else {
                self.stageManager.update(tiling: nil)
                self.feedback.post(L.tilingPaused + L.stageManagerSuffix(before: stageBefore, after: self.stageManager.overriding),
                                   symbol: "pause.circle", kind: .success)
            }
        }
    }

    private func reloadConfig() {
        // --no-gui: the engine reports problems here, never in a window of its own (P1, P4).
        command(["reload-config", "--no-gui"]) { [weak self] result in
            guard let self else { return }
            self.model.config.load()
            if result == nil {
                self.feedback.post(L.configReloadFailed, kind: .error, details: .showWindow(.health, select: "config"))
            } else {
                self.feedback.post(L.configReloaded, symbol: "arrow.clockwise", kind: .success)
            }
            self.refresh()
        }
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) { RealMac.open(url) }
    }

    private var missingConfigFollowUp: [(String, () -> Void)] {
        [(L.createConfigFile, { [weak self] in self?.createConfigFile() })]
    }

    /// Opens the config file in the app the user picked for it, else in their default text editor.
    private func openConfigFile() {
        guard let url = model.config.configFile else {
            feedback.post(tr("There's no config file yet", "还没有配置文件"), kind: .info, followUps: missingConfigFollowUp)
            return
        }
        openInEditor(url)
    }

    private func openInEditor(_ url: URL) {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(toOpen: url) ?? workspace.urlForApplication(toOpen: .plainText) else {
            workspace.activateFileViewerSelecting([url])
            return
        }
        workspace.open([url], withApplicationAt: app, configuration: .init()) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                self?.feedback.post(tr("Couldn't open the config file: \(error.localizedDescription)",
                                       "无法打开配置文件：\(error.localizedDescription)"), kind: .error)
            }
        }
    }

    private func revealConfigFile() {
        switch model.config.state {
        case .duplicate(let urls):
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        case .ready(let url), .broken(let url, _):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .missing, .loading:
            feedback.post(tr("There's no config file yet", "还没有配置文件"), kind: .info, followUps: missingConfigFollowUp)
        }
    }

    private func createConfigFile() {
        do {
            let url = try model.config.createConfigFile()
            model.config.load()
            feedback.post(tr("Created \(HealthModel.abbreviated(url))", "已创建 \(HealthModel.abbreviated(url))"),
                          symbol: "doc.badge.plus", kind: .success,
                          followUps: [(L.openInEditor, { [weak self] in self?.openInEditor(url) })])
        } catch {
            feedback.post(error.localizedDescription, kind: .error)
        }
    }

    private func launchAeroSpace() {
        if engine.mode == .integrated {
            if !canMoveWindows {
                perform(.openAccessibilitySettings)
            } else {
                announceConnection = true
                reconnect()
            }
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "bobko.aerospace") else {
            feedback.post(L.problemSentence(.aeroSpaceNotInstalled), kind: .warning,
                          followUps: [(L.getAeroSpace, { RealMac.open(PanelView.aeroSpaceURL) })])
            return
        }
        announceConnection = true
        if RealMac.isLeftAlone { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, _ in
            Task { @MainActor in self?.reconnect() }
        }
    }
}
