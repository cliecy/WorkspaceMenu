import AppKit
import Combine

// MARK: - Places and states (spec §7)

/// A place in the main window. Settings pages are places too; commands never are.
enum Page: Hashable {
    case workspaces(display: String?)
    case general, menuBar, behaviour, displays, layouts, rules, shortcuts, health, advanced, guide
}

/// Why WorkspaceMenu is not connected to a tiling engine.
enum Problem: Equatable {
    case none, accessibility, aeroSpaceNotRunning, aeroSpaceNotInstalled, cliMissing, cliFailed, unreadable
}

/// A display as the UI shows it. Connected displays are keyed by CGDirectDisplayID ("cg:<id>"); displays
/// that are only named by a pin in the config are keyed by that name ("name:<title>").
struct DisplayInfo: Identifiable, Hashable {
    let id: String
    /// AeroSpace's monitor number (NSScreen.screens index + 1), or nil when not connected.
    let screen: Int?
    let name: String
    let builtIn: Bool
    let portrait: Bool
    let main: Bool
    let connected: Bool
    let frame: CGRect?
    /// The config pattern that keeps a workspace on this display.
    let pattern: String

    /// The pin choice for this display.
    var choice: MonitorChoice { MonitorChoice(patterns: [pattern], title: name, detail: connected ? "" : L.notConnectedLabel) }

    /// The name where width is tight (sidebar, Inspector caption): "Built-in display" for the built-in one,
    /// whose long system name otherwise gets cut. The full name goes in the tooltip.
    var label: String { builtIn ? L.builtInDisplay : name }

    /// The glyph the strip, the Panel and the sidebar show for this display.
    var glyph: String { builtIn ? "laptopcomputer" : portrait ? "rectangle.portrait" : "display" }
}

/// A connected screen, as read from NSScreen. Injectable so the display logic can be tested.
struct ScreenSnapshot: Equatable {
    /// CGDirectDisplayID.
    let number: UInt32
    /// Index in NSScreen.screens. Index 0 is the main display.
    let index: Int
    let name: String
    let frame: CGRect
    let builtIn: Bool
    /// The most a status item can get in this menu bar: what is right of the notch. Without a notch this is a guess, the right half:
    /// it can get more while the app in front has few menus. The other status items take some of it as well.
    var menuBarRoom: CGFloat { besideNotch ?? frame.width / 2 }
    var besideNotch: CGFloat?
}

// MARK: - Pinning [R3]

/// A pin change that would drop or reorder an existing display entry, waiting for the user to choose.
struct PinRequest: Identifiable {
    let id = UUID()
    let workspace: String
    let target: MonitorChoice
    /// The workspace's current patterns, in order.
    let current: [String]
    let options: [PinOption]
    let defaultIndex: Int
    /// The surface that asked; the request is cancelled when that surface closes.
    let origin: PinOrigin
}

enum PinOption: Equatable {
    case addFallback, makeFirst, only, removeAll
    /// A drop that moves a workspace kept on one connected display to another one.
    case replace
}

enum PinOrigin: Equatable {
    case panel, window
}

/// An app rule the App rules form opens with, for "Edit in App rules…".
struct RuleDraft: Equatable {
    var appId: String
    var appName: String
    var title: String?
    var action: WindowRule.Action
}

// MARK: - Actions

/// Everything a surface can ask the app to do. The app controller performs these.
enum AppAction {
    case switchTo(SwitchTarget), exitFullscreen(UInt64)
    case exitAllFullscreen(targetWorkspace: String)
    case select(String), moveWindow(to: String), togglePause, reload, reconnect, quit, quitAeroSpace, relaunch
    /// Window-list actions in the Panel, by window id.
    case moveWindowById(UInt64, to: String), toggleWindowFloating(UInt64, workspace: String)
    /// Floats or returns one window in a workspace that keeps its layout: never a toggle, so the button says what it does.
    case setWindowFloating(UInt64, workspace: String, floating: Bool)
    /// Puts back every window a person floated in the workspace; dialogs and rule-floated windows stay.
    case returnFloatingWindows(String)
    /// Puts a maximized window back; never maximizes it.
    case restoreMaximized(UInt64)
    case openConfigFile, revealConfigFile, createConfigFile, openAccessibilitySettings, openDisplaysSettings, launchAeroSpace
    /// Turns window pictures on and brings up the Screen Recording prompt or its privacy pane.
    case allowWindowPictures
    /// Brings up the same for windows that slide between workspaces.
    case allowSliding
    case setEngine(EngineMode)
    case windowMode(ModeAction, workspace: String?), setDefaultMode(WindowMode)
    case openURL(URL)
    case showWindow(Page?, select: String? = nil, record: String? = nil), showPanel
    /// Opens App rules with the add form prefilled.
    case editRule(RuleDraft)

    /// The shortcut key of a bindable window behaviour action, if any.
    var modeKey: String? {
        if case .windowMode(let action, _) = self, ModeAction.bindable.contains(action) { return action.key }
        return nil
    }
}

// MARK: - The app model

/// The state every surface reads, and the edits they make. Each edit applies at once, reports one feedback
/// line and offers Undo (spec §6). The app controller owns the model, fills in the published state and the
/// `perform` and `runCommand` closures.
@MainActor
final class AppModel: ObservableObject {
    enum Connection: Equatable { case connecting, online, paused, offline }

    struct FrontmostApp: Equatable {
        var name: String
        var bundleId: String?
    }

    /// A window the user stopped arranging in this session, offered as a rule suggestion.
    struct FloatedWindow: Equatable, Identifiable {
        var name: String
        var bundleId: String
        var title: String
        var id: String { bundleId + "\u{0}" + title }
    }

    static let showEmptyKey = "workspaceMenu.strip.showEmpty"
    static let currentOnlyKey = "workspaceMenu.strip.currentOnly"
    static let stripIconsKey = "workspaceMenu.strip.icons"
    static let stripSelectsKey = "workspaceMenu.strip.selects"
    /// App icons per workspace in the Strip: 0 (numbers only) to 3.
    static let stripIconChoices = [0, 1, 2, 3]
    static let mouseSideButtonsKey = "workspaceMenu.mouseSideButtons"
    /// The Custom choice for each mouse button, kept while a preset is selected.
    static let mouseButtonsKey = "workspaceMenu.mouseButtons"

    static let holdShortcutsKey = "workspaceMenu.holdShortcuts"
    static let holdModifierKey = "workspaceMenu.holdShortcuts.modifier"
    static let holdDelayKey = "workspaceMenu.holdShortcuts.delay"

    @Published var engine = EngineMode.integrated
    /// The engine the next launch uses.
    @Published var nextEngine = EngineMode.integrated
    // Only desktops participate in configuration, pins, setup and layout history.
    @Published var spaces: [Workspace] = []
    /// The app last focused on each workspace, by workspace name: the top icon in the Strip.
    @Published private(set) var recentApps: [String: Int32] = [:]
    @Published var fullscreenSpaces: [FullscreenSpace] = []
    @Published var revealUpdates = false
    @Published private(set) var exitingAllFullscreen = false
    func beginFullscreenExit(_ name: String) -> Int? {
        guard integrated, connected, !exitingAllFullscreen,
              let screen = spaces.first(where: { $0.name == name })?.screen,
              desktopTarget(screen: screen) == name else { return nil }
        exitingAllFullscreen = true
        return screen
    }
    func endFullscreenExit() { exitingAllFullscreen = false }

    /// Records the frontmost app as the focused workspace's latest app. Entries whose app has left their
    /// workspace go, so the map holds at most one pid per workspace with windows.
    func noteFrontmost(_ pid: Int32?) {
        var recent = recentApps.filter { name, pid in spaces.contains { $0.name == name && $0.pids.contains(pid) } }
        if let pid, let focused, focused.pids.contains(pid) { recent[focused.name] = pid }
        if recent != recentApps { recentApps = recent }
    }

    func desktopTarget(screen: Int) -> String? {
        let matches = spaces.filter { $0.visible && $0.screen == screen }
        return matches.count == 1 ? matches[0].name : nil
    }
    func fullscreenTitle(_ id: UInt64) async -> String {
        guard integrated && fullscreenSpaces.contains(where: { $0.windowId == id }) else { return "" }
        return await NativeSpaces.title(id)
    }
    @Published var connection: Connection = .connecting
    @Published var problem: Problem = .none
    /// When the next connection attempt runs, for "Retrying in 8 s".
    @Published var retryAt: Date?
    /// The AeroSpace binding mode, shown as "Keys: …" when it is not main.
    @Published var keyMode = "main"
    /// The focused workspace's window behaviour, nil with the separate AeroSpace app.
    @Published var focusMode: WindowMode?
    /// Changes whenever window behaviour settings change, so views reading `modes` refresh.
    @Published var modeRevision = 0
    /// Set by `noteAccess`, and by the image tool (tools/render-panel).
    @Published var axTrusted = Permission.trusted
    /// Why not, while `axTrusted` is false.
    @Published private(set) var accessProblem = AccessProblem.notAllowed
    /// That has been so for a while (`PermissionWait`).
    @Published var accessOffersRestart = false
    /// Apps whose windows macOS keeps from WorkspaceMenu although it has the permission, by name.
    @Published var refusedApps: [String] = []
    /// True while the built-in CGEventTap for mouse side buttons is active.
    @Published var mouseButtonsActive = false
    /// The same for trackpad gestures, and that macOS doesn't let WorkspaceMenu listen for them.
    @Published var trackpadActive = false
    @Published var trackpadRefused = false

    @Published var stripMayBeHidden = false
    @Published var showEmpty: Bool { didSet { defaults.set(showEmpty, forKey: Self.showEmptyKey) } }
    /// The Strip shows only each display's current workspace.
    @Published var currentOnly: Bool { didSet { defaults.set(currentOnly, forKey: Self.currentOnlyKey) } }
    /// App icons next to each number in the Strip, 0 to 3. Default 2.
    @Published var stripIcons: Int { didSet { defaults.set(stripIcons, forKey: Self.stripIconsKey) } }
    /// Which workspace a click on the Strip selects in the Panel. The clicked display's by default, for upgrades too.
    @Published var stripSelects: StripSelects { didSet { defaults.set(stripSelects.rawValue, forKey: Self.stripSelectsKey) } }
    @Published var mouseSideButtons: MouseSideButtonsMode {
        didSet { defaults.set(mouseSideButtons.rawValue, forKey: Self.mouseSideButtonsKey) }
    }
    /// The Custom bindings. What the buttons do right now is `mouseBindings`.
    @Published var customMouseButtons: MouseButtonBindings {
        didSet { defaults.set(try? JSONEncoder().encode(customMouseButtons), forKey: Self.mouseButtonsKey) }
    }
    static let trackpadModeKey = "workspaceMenu.trackpad"
    static let trackpadGesturesKey = "workspaceMenu.trackpadGestures"
    /// Trackpad gestures, off until someone switches them on.
    @Published var trackpadMode: TrackpadMode { didSet { defaults.set(trackpadMode.rawValue, forKey: Self.trackpadModeKey) } }
    /// The Custom gestures, kept while a preset is selected.
    @Published var customTrackpad: TrackpadBindings {
        didSet { defaults.set(try? JSONEncoder().encode(customTrackpad), forKey: Self.trackpadGesturesKey) }
    }
    var trackpadBindings: TrackpadBindings { TrackpadBindings.preset(trackpadMode) ?? customTrackpad }
    var activeTrackpad: TrackpadBindings { trackpadBindings.usable(integrated: integrated) }
    /// Settings waits for the gesture to use.
    @Published var recordingGesture = false
    var gestureMade: (TrackpadGesture) -> Void = { _ in }
    /// Settings waits for the mouse button to use, so every click goes through to its window.
    @Published var recordingMouse = false
    /// What the mouse buttons do now: the preset's buttons, or the Custom ones.
    var mouseBindings: MouseButtonBindings { MouseButtonBindings.preset(mouseSideButtons) ?? customMouseButtons }
    /// What the buttons actually do with the current engine. Layout actions need built-in tiling.
    var activeMouseBindings: MouseButtonBindings { mouseBindings.usable(integrated: integrated) }
    /// Holding a modifier shows its shortcuts. On by default, for upgrades too.
    @Published var holdShortcuts: Bool { didSet { defaults.set(holdShortcuts, forKey: Self.holdShortcutsKey) } }
    @Published var holdModifier: HoldModifier { didSet { defaults.set(holdModifier.rawValue, forKey: Self.holdModifierKey) } }
    @Published var holdDelay: HoldDelay { didSet { defaults.set(holdDelay.rawValue, forKey: Self.holdDelayKey) } }
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: EngineMode.onboardedKey) } }
    /// The interface language (Settings → General). Views below `FollowsLanguage` rebuild when it changes.
    @Published private(set) var language: AppLanguage

    @Published var page: Page = .workspaces(display: nil)
    /// The selected workspace in the main window.
    @Published var selection: String?
    var presentedFullscreen: [FullscreenSpace] { integrated ? fullscreenSpaces : [] }
    var focusedFullscreen: FullscreenSpace? { presentedFullscreen.first(where: \.focused) }

    @Published var inspectorVisible = true
    /// The app that was in front when the Panel opened.
    @Published var frontmostApp: FrontmostApp?
    @Published var focusedWindowState: FocusedWindowInfo?
    /// The focused workspace's root layout ("h_tiles", "v_accordion", …), read with the focused window.
    @Published var focusedRootLayout: String?
    /// The shortcut recorder to focus and start, from "Set shortcut…".
    @Published var recordingKey: String?
    /// The rule the App rules form opens with. The page clears it once used.
    @Published var ruleDraft: RuleDraft?
    /// The last three windows the user stopped arranging, newest last.
    @Published var floatedThisSession: [FloatedWindow] = []
    @Published var pinRequest: PinRequest?

    var icons: [Int32: NSImage] = [:]
    var logo: NSImage = NSApp?.applicationIconImage ?? NSImage(size: NSSize(width: 22, height: 22))
    var modes: WindowModeController? {
        didSet { modes?.displayPortrait = { [weak self] in self?.isOnPortraitDisplay($0) } }
    }
    /// Whether the display AeroSpace has a workspace on is portrait; nil when the workspace or display is unknown.
    func isOnPortraitDisplay(_ workspace: String) -> Bool? {
        guard let screen = spaces.first(where: { $0.name == workspace })?.screen,
              let frame = screens().first(where: { $0.index + 1 == screen })?.frame else { return nil }
        return frame.height > frame.width
    }
    var stageManager: StageManagerGuard?
    let config: ConfigService
    let health: HealthModel
    let updates: UpdateChecker
    /// Not forwarded to `objectWillChange`: only the window cards redraw when a picture arrives.
    let pictures: WindowPictures
    let feedback: FeedbackCenter
    let defaults: UserDefaults
    var hotkeys: HotkeyCenter = .shared

    var perform: (AppAction) -> Void = { _ in }
    /// Runs an AeroSpace command and calls back on the main thread with its output, or nil when it failed.
    var runCommand: ([String], @escaping (Data?) -> Void) -> Void = { _, done in done(nil) }
    /// Tells the engine.
    var switchStyleChanged: (SwitchStyle?) -> Void = { _ in }
    var pointerStaysChanged: (Bool) -> Void = { _ in }
    /// The configuration in use moves the pointer with the focus. Only then is there something to choose.
    var pointerFollowsFocus: () -> Bool = { false }
    var wallpaperClick: WallpaperClickSwitch = SystemWallpaperClick()
    /// The connected screens. Replaced in tests.
    var screens: () -> [ScreenSnapshot] = AppModel.systemScreens

    private var observers: Set<AnyCancellable> = []

    init(config: ConfigService, health: HealthModel, feedback: FeedbackCenter, defaults: UserDefaults = .standard) {
        self.config = config
        self.health = health
        updates = UpdateChecker(defaults: defaults)
        pictures = WindowPictures(defaults: defaults)
        self.feedback = feedback
        self.defaults = defaults
        // The old density, width, mode tag and number click preferences are ignored.
        showEmpty = defaults.object(forKey: Self.showEmptyKey) as? Bool ?? false
        currentOnly = defaults.object(forKey: Self.currentOnlyKey) as? Bool ?? false
        stripIcons = min(3, max(0, defaults.object(forKey: Self.stripIconsKey) as? Int ?? 2))
        stripSelects = defaults.string(forKey: Self.stripSelectsKey).flatMap(StripSelects.init(rawValue:)) ?? .display
        mouseSideButtons = defaults.string(forKey: Self.mouseSideButtonsKey)
            .flatMap(MouseSideButtonsMode.init(rawValue:)) ?? .workspaces
        customMouseButtons = defaults.data(forKey: Self.mouseButtonsKey)
            .flatMap { try? JSONDecoder().decode(MouseButtonBindings.self, from: $0) } ?? .workspaces
        trackpadMode = defaults.string(forKey: Self.trackpadModeKey).flatMap(TrackpadMode.init(rawValue:)) ?? .off
        customTrackpad = defaults.data(forKey: Self.trackpadGesturesKey)
            .flatMap { try? JSONDecoder().decode(TrackpadBindings.self, from: $0) } ?? .workspaces
        holdShortcuts = defaults.object(forKey: Self.holdShortcutsKey) as? Bool ?? true
        holdModifier = defaults.string(forKey: Self.holdModifierKey).flatMap(HoldModifier.init(rawValue:)) ?? .option
        holdDelay = defaults.string(forKey: Self.holdDelayKey).flatMap(HoldDelay.init(rawValue:)) ?? .normal
        // Missing means an install from before the setup card, which needs no setup.
        onboarded = defaults.object(forKey: EngineMode.onboardedKey) as? Bool ?? true
        language = AppLanguage.load(defaults)
        AppLanguage.current = language
        // Views observe the model only; changes in its services refresh them too.
        for publisher in [updates.objectWillChange.eraseToAnyPublisher(), config.objectWillChange.eraseToAnyPublisher(), health.objectWillChange.eraseToAnyPublisher(),
                          feedback.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }.store(in: &observers)
        }
        config.undoCompletion = { [weak self] result in self?.configSaved(result) }
    }

    convenience init() {
        self.init(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter())
    }

    static func systemScreens() -> [ScreenSnapshot] {
        NSScreen.screens.enumerated().map { index, screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return ScreenSnapshot(number: number, index: index, name: screen.localizedName, frame: screen.frame,
                                  builtIn: number != 0 && CGDisplayIsBuiltin(number) != 0,
                                  besideNotch: screen.auxiliaryTopRightArea?.width)
        }
    }

    // MARK: Derived state

    /// Why the strip can't be seen on some display, or not always, in words, or nil. It only says so: the strip never gets narrower by itself.
    func stripTooWide(_ width: CGFloat) -> String? {
        let small = screens().filter { $0.menuBarRoom < width }
        if small.isEmpty { return nil }
        return L.stripTooWide(Int(width.rounded(.up)), room: Int(small.compactMap(\.besideNotch).min() ?? 0),
                              besideNotch: small.filter { $0.besideNotch != nil }.map(\.name), elsewhere: small.filter { $0.besideNotch == nil }.map(\.name))
    }
    var stripTooWide: String? { stripTooWide(MenuBarStrip(content: MenuBarStrip.content(self), appearance: NSAppearance.currentDrawing(), icons: icons).width) }

    var connected: Bool { connection == .online }
    var integrated: Bool { engine == .integrated }
    var focused: Workspace? {
        focusedFullscreen == nil ? spaces.first(where: \.focus) : nil
    }
    var defaultMode: WindowMode { modes?.settings.defaultMode ?? .automatic }

    /// Connected displays in physical order (left to right, then top to bottom), then displays that only a
    /// pin names.
    var displays: [DisplayInfo] {
        let screens = screens()
        let patterns = assignedPatterns
        let ordered = screens.sorted {
            $0.frame.minX != $1.frame.minX ? $0.frame.minX < $1.frame.minX : $0.frame.maxY > $1.frame.maxY
        }
        var result: [DisplayInfo] = ordered.map { screen in
            let pattern = patterns.first { !MonitorChoice.keywords.contains($0) && MonitorChoice.matches($0, screen.name) }
                ?? NSRegularExpression.escapedPattern(for: screen.name)
            return DisplayInfo(id: "cg:\(screen.number)", screen: screen.index + 1, name: screen.name,
                               builtIn: screen.builtIn, portrait: screen.frame.height > screen.frame.width,
                               main: screen.index == 0, connected: true, frame: screen.frame, pattern: pattern)
        }
        var seen: Set<String> = []
        for pattern in patterns where !MonitorChoice.keywords.contains(pattern) && !Self.isConnected(pattern, screens) {
            let name = displayName(forPattern: pattern)
            guard seen.insert(name).inserted else { continue }
            result.append(DisplayInfo(id: "name:\(name)", screen: nil, name: name, builtIn: pattern == "built-in",
                                      portrait: false, main: false, connected: false, frame: nil, pattern: pattern))
        }
        return result
    }

    /// Every pattern the config pins a workspace to, in workspace order.
    private var assignedPatterns: [String] {
        let assignments = config.config.assignments
        var result: [String] = []
        for name in assignments.keys.sorted(by: WorkspaceConfig.workspaceOrder) {
            for pattern in assignments[name] ?? [] where !result.contains(pattern) { result.append(pattern) }
        }
        return result
    }

    func spaces(on display: DisplayInfo) -> [Workspace] {
        guard let screen = display.screen else { return [] }
        return spaces.filter { $0.screen == screen }
    }

    /// The display a running workspace is on.
    func display(of workspace: String) -> DisplayInfo? {
        guard let screen = spaces.first(where: { $0.name == workspace })?.screen else { return nil }
        return displays.first { $0.screen == screen }
    }

    /// Whether the engine knows the workspace right now.
    func isRunning(_ workspace: String) -> Bool { spaces.contains { $0.name == workspace } }

    /// The effective window behaviour, or nil with the separate AeroSpace app.
    func mode(of workspace: String) -> WindowMode? {
        guard integrated, let modes else { return nil }
        return modes.effectiveMode(for: workspace)
    }

    /// The explicitly stored behaviour, or nil when the workspace follows the default.
    func storedMode(_ workspace: String) -> WindowMode? { modes?.storedMode(workspace) }

    func followsDefault(_ workspace: String) -> Bool { modes?.followsDefault(workspace) ?? true }

    /// The follow line for a workspace (§1).
    func followLine(_ workspace: String) -> String {
        L.followLine(stored: storedMode(workspace), default: defaultMode)
    }

    func pinnedPatterns(_ workspace: String) -> [String] { config.config.assignments[workspace] ?? [] }

    /// A pattern as a display name: a connected display's name, a keyword's title, or the unescaped text.
    func displayName(forPattern pattern: String) -> String {
        switch pattern {
        case "main": return L.mainDisplay
        case "secondary": return L.secondaryDisplay
        default: break
        }
        if let screen = screens().first(where: { MonitorChoice.matches(pattern, $0.name) }) { return screen.name }
        if pattern == "built-in" { return L.builtInDisplay }
        return WindowRule.unescapeTitle(pattern) ?? pattern
    }

    /// The order sentence for a workspace's pins: "Workspace chat opens on LG ULTRAFINE, then Main display."
    func orderSentence(_ workspace: String) -> String {
        L.orderSentence(workspace, names: pinnedPatterns(workspace).map(displayName(forPattern:)))
    }

    /// The display a pin list prefers but cannot use right now: the first entry, when it names a display that
    /// is not connected. Nil when the first usable entry is connected (or the list is empty). Keywords that
    /// cannot match ("secondary" with one display) are skipped, as AeroSpace skips them.
    nonisolated static func firstChoice(_ patterns: [String], connected: (String) -> Bool) -> String? {
        for pattern in patterns {
            if connected(pattern) { return nil }
            if MonitorChoice.keywords.contains(pattern) { continue }
            return pattern
        }
        return nil
    }

    /// The not-connected display a workspace prefers, or nil when it is on its first choice.
    func firstChoice(for workspace: String) -> String? {
        let screens = screens()
        return Self.firstChoice(pinnedPatterns(workspace)) { Self.isConnected($0, screens) }
    }

    /// Whether a pattern names this display (by pattern, or by the name the pattern resolves to).
    func names(_ display: DisplayInfo, _ pattern: String) -> Bool {
        pattern == display.pattern || displayName(forPattern: pattern) == display.name
    }

    /// Workspaces that prefer a display which is not connected: only those whose first choice it is, so a
    /// workspace pinned to several unplugged displays is listed once.
    func kept(for display: DisplayInfo) -> [String] {
        guard !display.connected else { return [] }
        return config.config.assignments.keys
            .filter { name in firstChoice(for: name).map { names(display, $0) } ?? false }
            .sorted(by: WorkspaceConfig.workspaceOrder)
    }

    /// Whether a running workspace is on a display only because its first choice is not connected.
    func isFallback(_ workspace: String) -> Bool { firstChoice(for: workspace) != nil }

    /// The sentence under an unplugged display: "1–5 prefer EV3895, then LG ULTRAFINE (2); now on Built-in
    /// Retina Display." Workspaces with the same order and the same current display share one sentence.
    func unpluggedNote(for display: DisplayInfo) -> String {
        let connected = displays.filter(\.connected)
        var groups: [(names: [String], rest: [String], now: String?, running: Bool)] = []
        for name in kept(for: display) {
            let patterns = pinnedPatterns(name)
            let rest = patterns.dropFirst().map(displayName(forPattern:))
            let running = isRunning(name)
            let now = running ? self.display(of: name)?.name
                : DisplaysPage.effectiveDisplay(patterns, displays: connected)?.name
            if let index = groups.firstIndex(where: { $0.rest == rest && $0.now == now && $0.running == running }) {
                groups[index].names.append(name)
            } else {
                groups.append(([name], rest, now, running))
            }
        }
        return groups.map {
            L.preferenceSentence(L.nameList($0.names), first: display.name, then: $0.rest, now: $0.now, running: $0.running)
        }.joined(separator: " ")
    }

    /// The tooltip of a workspace that is on a display only as a fallback.
    func fallbackTooltip(_ workspace: String) -> String {
        let patterns = pinnedPatterns(workspace)
        let now = display(of: workspace)?.name
            ?? DisplaysPage.effectiveDisplay(patterns, displays: displays.filter(\.connected))?.name
        return L.preferenceSentence(workspace, first: patterns.first.map(displayName(forPattern:)) ?? "",
                                    then: patterns.dropFirst().map(displayName(forPattern:)), now: now,
                                    running: isRunning(workspace))
    }

    /// Whether a pattern points to a connected display. "main" always does; "secondary" needs two displays.
    func isConnected(_ pattern: String) -> Bool { Self.isConnected(pattern, screens()) }

    nonisolated static func isConnected(_ pattern: String, _ screens: [ScreenSnapshot]) -> Bool {
        switch pattern {
        case "main": return !screens.isEmpty
        case "secondary": return screens.count > 1
        default: return screens.contains { MonitorChoice.matches(pattern, $0.name) }
        }
    }

    /// The single-option pin choices, in the order the pickers list them: Any, Main, Secondary, Built-in,
    /// each connected display, then each display that is not connected.
    var pinChoices: [MonitorChoice] {
        let displays = displays
        var choices = [
            MonitorChoice(patterns: [], title: L.anyDisplay, detail: ""),
            MonitorChoice(patterns: ["main"], title: L.mainDisplay, detail: ""),
            MonitorChoice(patterns: ["secondary"], title: L.secondaryDisplay, detail: L.secondaryCaption),
        ]
        if let builtIn = displays.first(where: { $0.builtIn && $0.connected }) {
            choices.append(MonitorChoice(patterns: [builtIn.pattern], title: L.builtInDisplay, detail: builtIn.name))
        }
        for display in displays where display.connected && !display.builtIn { choices.append(display.choice) }
        for display in displays where !display.connected {
            choices.append(MonitorChoice(patterns: [display.pattern], title: L.notConnected(display.name), detail: ""))
        }
        return choices
    }

    /// Health rows that need the user, most important first: accessibility, the engine, config,
    /// display arrangement, then devices.
    var attention: [HealthCheck] {
        func rank(_ check: HealthCheck) -> Int {
            if check.id == "accessibility" { return 0 }
            if check.id == "engine" { return 1 }
            if check.id == "config" { return 2 }
            if check.id.hasPrefix("arrangement") { return 3 }
            return 4
        }
        return health.checks(healthContext()).filter(\.status.isIssue).enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    var issueCount: Int { health.issueCount(healthContext()) }

    /// The status sentence for the Panel header, the logo tooltip and the status bar.
    /// While running with built-in tiling it says what the workspaces on screen actually do,
    /// so "running" is never read as "tiling" when every visible workspace is Manual.
    var liveStatus: String { liveStatus(stageManager: true) }

    /// `stageManager: false` leaves out the Stage Manager part for surfaces that show it separately.
    func liveStatus(stageManager: Bool) -> String {
        guard connection == .online, integrated else { return L.status(connection, engine: engine, problem: problem, access: accessProblem) }
        if let full = focusedFullscreen { return full.label }
        let visible = spaces.filter(\.visible).sorted { $0.focus && !$1.focus }
        guard !visible.isEmpty else { return L.status(connection, engine: engine, problem: problem) }
        let title: (String) -> String = { [self] name in
            unified ? L.keepLayoutTitle(keepLayout(name)) : (mode(of: name) ?? defaultMode).title
        }
        return L.liveStatus(titles: visible.map { ($0.name, title($0.name)) },
                            stageManagerOff: stageManager && stageManagerReason != nil)
    }

    /// The tiling workspace that keeps Stage Manager off, or nil when the user's own setting applies.
    var stageManagerReason: String? {
        guard integrated, let stageManager, stageManager.overriding else { return nil }
        let visible = spaces.filter(\.visible).sorted { $0.focus && !$1.focus }
        return visible.first { modes?.turnsStageManagerOff($0.name) ?? (mode(of: $0.name) != .native) }?.name
    }

    /// Every workspace WorkspaceMenu knows: running, configured and with stored settings.
    var knownWorkspaces: [String] {
        var names = spaces.map(\.name)
        for name in config.workspaces + (modes.map { Array($0.settings.workspaces.keys) } ?? []) where !names.contains(name) {
            names.append(name)
        }
        return names.sorted(by: WorkspaceConfig.workspaceOrder)
    }

    /// How many known workspaces follow the default.
    var followingCount: Int { modes?.followingWorkspaces(known: knownWorkspaces).count ?? 0 }

    /// How many workspaces have their own stored behaviour, including values equal to the default.
    var overrideCount: Int { modes?.settings.workspaces.values.filter { $0.mode != nil }.count ?? 0 }

    /// Workspaces with their own stored behaviour, in workspace order.
    var overrides: [(workspace: String, mode: WindowMode)] {
        (modes?.settings.overrides ?? [:]).sorted { WorkspaceConfig.workspaceOrder($0.key, $1.key) }
            .map { (workspace: $0.key, mode: $0.value) }
    }

    /// Workspaces matching a search, optionally on one display (AeroSpace monitor number) and occupied only.
    func filtered(_ query: String, screen: Int? = nil, occupiedOnly: Bool = false) -> [Workspace] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return spaces.filter { space in
            (screen == nil || screen == space.screen) && (!occupiedOnly || !space.apps.isEmpty)
                && (term.isEmpty || ([space.name, space.display] + space.apps).contains {
                    $0.localizedCaseInsensitiveContains(term)
                })
        }
    }

    // MARK: Window behaviour edits

    /// Runs a settings change and returns the Stage Manager suffix it caused (§6).
    func stageManagerSuffix(around change: () -> Void) -> String {
        let before = stageManager?.overriding ?? false
        change()
        return L.stageManagerSuffix(before: before, after: stageManager?.overriding ?? false)
    }

    /// Stores a behaviour exactly as given; nil makes the workspace follow the default again [R3]. Used for
    /// workspaces that are not running (a running one goes through perform(.windowMode(.setMode))).
    func setOverride(_ mode: WindowMode?, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.storedMode(workspace)
        // With the unified mode Undo puts back the whole choice (Keep layout and the layout kept), not a behaviour.
        let previousChoice: WorkspacePreference?? = modes.unifiedActive ? .some(modes.settings.workspaces[workspace]) : .none
        let suffix = stageManagerSuffix { modes.setOverride(mode, for: workspace) }
        let text: String
        if let mode {
            text = isRunning(workspace) ? L.modeChanged(workspace, mode) : L.willUse(workspace, mode)
        } else {
            text = L.nowFollowsDefault(workspace, modes.settings.defaultMode)
        }
        feedback.post(text + suffix, symbol: (mode ?? modes.settings.defaultMode).symbol, kind: .success,
                      undo: { [weak self] in
                          if let previousChoice { self?.modes?.restoreChoice(previousChoice, for: workspace) }
                          else { self?.modes?.setOverride(previous, for: workspace) }
                      })
    }

    /// Makes a workspace follow the default again. Undo restores the stored value.
    func useDefault(_ workspace: String) { setOverride(nil, workspace) }

    /// The Undo of a mode change: stores the previous value, nil included, and arranges a running
    /// By layout workspace again.
    func setOverrideLive(_ mode: WindowMode?, _ workspace: String) {
        guard let modes else { return }
        modes.setOverride(mode, for: workspace)
        if isRunning(workspace), modes.settings.mode(for: workspace) == .onDemand {
            Task { @MainActor in _ = await modes.trigger(.applyLayout(nil), workspace: workspace) }
        }
    }

    /// Changes the default behaviour and says how many workspaces it affects [R3].
    func setDefaultMode(_ mode: WindowMode) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.defaultMode
        guard previous != mode else { return }
        let suffix = stageManagerSuffix { modes.setDefault(mode) }
        feedback.post(L.defaultChanged(mode, following: followingCount, own: overrideCount) + suffix, symbol: mode.symbol,
                      kind: .success, undo: { [weak self] in self?.modes?.setDefault(previous) })
    }

    /// Stores a By layout layout for a workspace; nil returns it to the default layout [R3].
    func setPreferredLayout(_ id: String?, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.workspaces[workspace]?.layout
        modes.setPreferredLayout(id, for: workspace)
        let title = id.flatMap { modes.layout($0)?.title }
            ?? L.defaultLayoutChip(modes.defaultLayoutTitle)
        feedback.post(L.layoutChosen(workspace, title), symbol: "rectangle.3.group", kind: .success,
                      undo: { [weak self] in self?.modes?.setPreferredLayout(previous, for: workspace) })
    }

    /// Stores an Auto-tile shape for a workspace; nil returns it to the config's default shape.
    func setPreferredTiling(_ layout: String?, _ workspace: String) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.tiling(for: workspace)
        modes.setPreferredTiling(layout, for: workspace)
        feedback.post(L.layoutChosen(workspace, layout.map(LayoutSpec.tilingTitle) ?? L.configDefault),
                      symbol: layout.map(LayoutSpec.tilingSymbol) ?? "rectangle.split.2x1", kind: .success,
                      undo: { [weak self] in self?.modes?.setPreferredTiling(previous, for: workspace) })
    }

    func setDefaultLayout(_ id: String) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.defaultLayout
        guard previous != id else { return }
        let title: String, symbol: String
        if id == LayoutSpec.followScreen {
            (title, symbol) = (LayoutSpec.followScreenShortTitle, "rectangle.landscape.rotate")
        } else if let layout = modes.layout(id) {
            (title, symbol) = (layout.title, layout.symbol)
        } else { return }
        modes.setDefaultLayout(id)
        feedback.post(L.defaultLayoutChanged(title), symbol: symbol, kind: .success,
                      undo: { [weak self] in self?.modes?.setDefaultLayout(previous) })
    }

    func setDragSnap(_ on: Bool) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.dragSnap
        guard previous != on else { return }
        modes.setDragSnap(on)
        feedback.post(L.settingNow(tr("Snap windows while dragging", "拖动窗口时自动吸附"), L.onOff(on)),
                      symbol: "rectangle.3.group", kind: .success,
                      undo: { [weak self] in self?.modes?.setDragSnap(previous) })
    }

    func setDefaultAutoSnap(_ on: Bool) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.autoSnap
        guard previous != on else { return }
        modes.setDefaultAutoSnap(on)
        feedback.post(L.settingNow(tr("Auto-snap new windows to layout", "新窗口自动按布局吸附"), L.onOff(on)),
                      symbol: "rectangle.3.group", kind: .success,
                      undo: { [weak self] in self?.modes?.setDefaultAutoSnap(previous) })
    }

    func setAutoSnap(_ on: Bool, for workspace: String) {
        guard let modes else { return needsBuiltIn() }
        let previous = modes.settings.workspaces[workspace]?.autoSnap
        let current = modes.settings.autoSnap(for: workspace)
        guard current != on else { return }
        modes.setAutoSnap(on, for: workspace)
        feedback.post(L.settingNow(tr("Workspace \(workspace) auto-snap", "工作区 \(workspace) 自动吸附"), L.onOff(on)),
                      symbol: "rectangle.3.group", kind: .success,
                      undo: { [weak self] in self?.modes?.setAutoSnap(previous, for: workspace) })
    }

    /// Clears a workspace's behaviour, layouts and display pins. Undo restores both.
    func reset(_ workspace: String) {
        let preference = modes?.settings.workspaces[workspace]
        let pins = pinnedPatterns(workspace)
        var configUndo: () -> Void = {}
        var suffix = ""
        if !pins.isEmpty {
            guard let change = editConfig({ $0.assignments[workspace] = nil }) else { return }
            configUndo = change.undo
            suffix = change.created
        }
        let stage = stageManagerSuffix { modes?.forget(workspace) }
        feedback.post((unified ? L.workspaceResetUnified(workspace) : L.workspaceReset(workspace)) + suffix + stage, symbol: "arrow.counterclockwise", kind: .success,
                      undo: { [weak self] in
                          configUndo()
                          guard let self, let preference, let modes = self.modes else { return }
                          if modes.unifiedActive { return modes.restoreChoice(preference, for: workspace) }
                          modes.setOverride(preference.mode, for: workspace)
                          modes.setPreferredLayout(preference.layout, for: workspace)
                          modes.setPreferredTiling(preference.tiling, for: workspace)
                      })
    }

    func needsBuiltIn() {
        feedback.post(L.needsBuiltInTiling, kind: .warning)
    }

    // MARK: Layouts

    /// Saves the focused workspace's arrangement as a layout. Undo removes it.
    func captureLayout(name: String, workspace: String) async {
        guard let modes else { return needsBuiltIn() }
        do {
            let id = try await modes.captureLayout(name: name, workspace: workspace)
            let title = modes.layout(id)?.title ?? name
            feedback.post(tr("Saved “\(title)”", "已保存“\(title)”"), symbol: "rectangle.3.group", kind: .success,
                          undo: { [weak self] in try? self?.modes?.removeCustomLayout(id) })
        } catch {
            feedback.post(error.localizedDescription, kind: .error)
        }
    }

    /// Deletes a custom layout. Workspaces using it switch to the default; Undo adds it back.
    func removeLayout(_ id: String) {
        guard let modes, let entry = modes.customEntry(id) else { return }
        let title = modes.layout(id)?.title ?? id
        // Deleting clears the workspaces and the default that used it; Undo puts those back too.
        let users = modes.usage(of: id)
        let wasDefault = modes.settings.defaultLayout == id
        do {
            try modes.removeCustomLayout(id)
            feedback.post(tr("Deleted “\(title)”", "已删除“\(title)”"), symbol: "trash", kind: .success,
                          undo: { [weak self] in
                              guard let modes = self?.modes else { return }
                              do {
                                  try modes.addCustomLayout(entry)
                              } catch {
                                  self?.feedback.post(error.localizedDescription, kind: .error)
                                  return
                              }
                              for workspace in users { modes.setPreferredLayout(id, for: workspace) }
                              if wasDefault { modes.setDefaultLayout(id) }
                          })
        } catch {
            feedback.post(error.localizedDescription, kind: .error)
        }
    }

    // MARK: Config edits

    /// Runs one config change. On success returns its Undo and the "created" suffix when the change created
    /// the config file. A failure is reported here, including one that happens when the change is saved.
    func editConfig(path: Bool = true, _ edit: (inout WorkspaceConfig) -> Void) -> (undo: () -> Void, created: String)? {
        let creates = config.state == .missing
        var immediate: Error?
        var returned = false
        let undo = config.change(edit) { [weak self] result in
            if case .failure(let error) = result, !returned { immediate = error } else { self?.configSaved(result) }
        }
        returned = true
        if let immediate {
            saveFailed(immediate)
            return nil
        }
        let created = creates ? (path ? L.createdSuffix(HealthModel.abbreviated(config.newConfigFile)) : L.createdSettingsFileSuffix) : ""
        return (undo, created)
    }

    /// Reports a saved change that went wrong: a failed save, or a file the engine would not reload.
    private func configSaved(_ result: Result<ConfigService.Change, Error>) {
        switch result {
        case .failure(let error):
            saveFailed(error)
        case .success(let change):
            guard change.reloadError != nil else { return }
            feedback.post(L.savedButNotReloaded, kind: .warning, details: .showWindow(.health, select: "config"))
        }
    }

    private func saveFailed(_ error: Error) {
        feedback.post(L.saveFailed(error.localizedDescription), kind: .error, details: .showWindow(.health, select: "config"))
    }

    /// Sets a workspace's display patterns, reports the resulting order, and offers Undo.
    func assign(_ workspace: String, patterns: [String]) {
        guard let change = editConfig({ $0.assignments[workspace] = patterns.isEmpty ? nil : patterns }) else { return }
        let names = patterns.map(displayName(forPattern:))
        feedback.post(L.orderSentence(workspace, names: names) + change.created, symbol: "display", kind: .success,
                      undo: change.undo)
    }

    /// Pins a workspace to a display, or asks first when the pin would drop or reorder an entry [R3].
    /// `dropped` is true for a drag onto a display: then even a single pin asks whether to replace it or add
    /// the display as a fallback, since a drop cannot say which the user meant.
    func requestPin(_ workspace: String, _ choice: MonitorChoice, origin: PinOrigin = .window, dropped: Bool = false) {
        let current = pinnedPatterns(workspace)
        let screens = screens()
        switch Self.pinDecision(current: current, target: choice.patterns, connected: { Self.isConnected($0, screens) },
                                dropped: dropped) {
        case .nothing:
            break
        case .already:
            feedback.post(L.alreadyKeptThere, symbol: "lock", kind: .info)
        case .apply(let patterns):
            pinRequest = nil
            assign(workspace, patterns: patterns)
        case .ask(let options, let defaultIndex):
            pinRequest = PinRequest(workspace: workspace, target: choice, current: current, options: options,
                                    defaultIndex: defaultIndex, origin: origin)
        }
    }

    /// Applies the chosen option of the pending pin request. nil cancels it; nothing is written until then.
    func resolvePin(_ option: PinOption?) {
        guard let request = pinRequest else { return }
        pinRequest = nil
        guard let option else { return }
        assign(request.workspace, patterns: Self.pinResult(option, current: request.current, target: request.target.patterns))
    }

    /// A workspace dropped on a display in the Panel: that display goes first and the others stay as fallbacks.
    /// It asks first, with the same inline question, only when a current entry points to a display that is not
    /// connected, since the user may not remember it is there.
    func requestPanelPin(_ workspace: String, _ display: DisplayInfo) {
        let current = pinnedPatterns(workspace)
        let target = [display.pattern]
        if current.first == display.pattern {
            feedback.post(L.alreadyKeptThere, symbol: "lock", kind: .info)
            return
        }
        let screens = screens()
        let result = Self.pinResult(.makeFirst, current: current, target: target)
        if current.contains(where: { !Self.isConnected($0, screens) }) {
            pinRequest = PinRequest(workspace: workspace, target: display.choice, current: current,
                                    options: [.makeFirst, .only], defaultIndex: 0, origin: .panel)
            return
        }
        pinRequest = nil
        assign(workspace, patterns: result)
    }

    /// "Put it here from now on": an app rule that moves this app's new windows to the workspace.
    func ruleForWindow(_ window: Workspace.WindowEntry, workspace: String) {
        guard let bundleId = window.bundleId, !bundleId.isEmpty else {
            feedback.post(L.noBundleForRule(window.app), kind: .warning)
            return
        }
        var rule = WindowRule()
        rule.appId = bundleId
        rule.action = .workspace(workspace)
        addRule(rule, applyNow: false)
    }

    /// Cancels a pending pin request that started on the given surface, when that surface closes.
    func cancelPin(from origin: PinOrigin) {
        if pinRequest?.origin == origin { pinRequest = nil }
    }

    enum PinDecision: Equatable {
        case nothing, already
        case apply([String])
        case ask([PinOption], defaultIndex: Int)
    }

    /// The §7 rule. Applies at once only for an empty pin, or a single connected pin being replaced; asks
    /// whenever there are two or more entries or any entry points to a display that is not connected.
    /// A drop (`dropped`) onto another display with a single connected pin asks Replace / Add as a fallback.
    nonisolated static func pinDecision(current: [String], target: [String], connected: (String) -> Bool,
                                        dropped: Bool = false) -> PinDecision {
        let single = current.count == 1 && connected(current[0])
        if target.isEmpty {
            if current.isEmpty { return .nothing }
            return single ? .apply([]) : .ask([.removeAll], defaultIndex: 0)
        }
        if current == target { return .already }
        if single && dropped { return .ask([.replace, .addFallback], defaultIndex: 0) }
        if current.isEmpty || single { return .apply(target) }
        // Offer only options that change something; adding a fallback that is already there does not.
        let options = [PinOption.addFallback, .makeFirst, .only].filter {
            pinResult($0, current: current, target: target) != current
        }
        guard !options.isEmpty else { return .already }
        let preferred: PinOption = connected(current[0]) ? .makeFirst : .addFallback
        return .ask(options, defaultIndex: options.firstIndex(of: preferred) ?? 0)
    }

    nonisolated static func pinResult(_ option: PinOption, current: [String], target: [String]) -> [String] {
        switch option {
        case .addFallback: return current + target.filter { !current.contains($0) }
        case .makeFirst: return target + current.filter { !target.contains($0) }
        case .only, .replace: return target
        case .removeAll: return []
        }
    }

    /// The name of a pin target as a choice shows it.
    func targetName(_ target: MonitorChoice) -> String {
        target.patterns.isEmpty ? L.anyDisplay : target.patterns.map(displayName(forPattern:)).joined(separator: ", ")
    }

    /// The question, caption and options a surface shows for a pin request.
    func choice(for request: PinRequest) -> (title: String, caption: String, options: [ChoiceOption], defaultIndex: Int) {
        let target = targetName(request.target)
        let current = request.current.map(displayName(forPattern:))
        let options = request.options.map { option in
            ChoiceOption(title: L.pinTitle(option, target: target),
                         detail: L.pinDetail(option, target: target, current: current),
                         role: option == .only || option == .removeAll ? .destructive : .normal) { [weak self] in
                self?.resolvePin(option)
            }
        }
        return (L.pinQuestion(request.workspace, target: request.target.patterns.isEmpty ? nil : target),
                L.orderSentence(request.workspace, names: current), options, request.defaultIndex)
    }

    // MARK: App rules

    /// The name of an app from its bundle id: the running app's name, else the installed app's.
    func appName(_ bundleId: String) -> String {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.localizedName {
            return running
        }
        var rule = WindowRule()
        rule.appId = bundleId
        return rule.appName
    }

    /// Adds a rule in front of every other rule, so it takes effect, and optionally applies it to the
    /// matching open windows. Undo removes the rule and leaves the windows as they are.
    func addRule(_ rule: WindowRule, applyNow: Bool) {
        var rule = rule
        rule.id = -1
        guard let change = editConfig(path: false, { $0.rules.insert(rule, at: 0) }) else { return }
        let summary = L.ruleSummary(app: rule.appId.map(appName) ?? L.anyApp, title: rule.title, action: rule.action)
        let post: (Int?) -> Void = { [weak self] applied in
            self?.feedback.post(L.ruleAdded(summary, applied: applied) + change.created, symbol: "checkmark.circle",
                                kind: .success, undo: change.undo, undoMessage: L.ruleRemovedNote)
        }
        if applyNow { applyRuleNow(rule, completion: post) } else { post(nil) }
    }

    /// Replaces the rule as it was when the form opened. Rule ids are file offsets that change with every
    /// save, so the original is found by its content; the id only breaks ties between identical rules.
    func updateRule(original: WindowRule, with rule: WindowRule) {
        guard let index = Self.ruleIndex(of: original, in: config.config.rules) else {
            feedback.post(L.ruleChangedMeanwhile, kind: .error)
            return
        }
        var rule = rule
        rule.id = config.config.rules[index].id
        guard let change = editConfig({ $0.rules[index] = rule }) else { return }
        feedback.post(L.ruleUpdated + change.created, symbol: "checkmark.circle", kind: .success, undo: change.undo)
    }

    /// Moves a rule before another one, or to the end with nil.
    func moveRule(_ rule: WindowRule, before other: WindowRule?) {
        guard let from = index(of: rule) else { return }
        let target = other.flatMap(index(of:))
        guard let change = editConfig({ rules in
            let moved = rules.rules.remove(at: from)
            let at = target.map { $0 > from ? $0 - 1 : $0 } ?? rules.rules.count
            rules.rules.insert(moved, at: at)
        }) else { return }
        feedback.post(L.ruleMoved, symbol: "arrow.up.arrow.down", kind: .success, undo: change.undo)
    }

    func removeRule(_ rule: WindowRule) {
        guard let index = index(of: rule) else { return }
        guard let change = editConfig({ $0.rules.remove(at: index) }) else { return }
        feedback.post(L.ruleRemovedNote, symbol: "trash", kind: .success, undo: change.undo)
    }

    /// The rule with the same content, preferring the one at the same id when several match.
    nonisolated static func ruleIndex(of rule: WindowRule, in rules: [WindowRule]) -> Int? {
        let matches = rules.indices.filter { rules[$0].content == rule.content }
        return matches.first { rules[$0].id == rule.id } ?? matches.first
    }

    private func index(of rule: WindowRule) -> Int? {
        let rules = config.config.rules
        if rule.id >= 0, let index = rules.firstIndex(where: { $0.id == rule.id }) { return index }
        return rules.firstIndex { $0.content == rule.content }
    }

    /// Applies a rule to the app's open windows that match it. Calls back with how many windows it changed.
    func applyRuleNow(_ rule: WindowRule, completion: @escaping (Int) -> Void = { _ in }) {
        guard let action = rule.action, rule.appId != nil || rule.title != nil else { return completion(0) }
        let app = rule.appId.map { ["--app-bundle-id", $0] } ?? []
        runCommand(["list-windows", "--all"] + app + ["--format", "%{window-id}%{tab}%{window-title}"]) {
            [weak self] data in
            let ids = Self.matchingWindows(data.map { String(decoding: $0, as: UTF8.self) } ?? "", title: rule.title)
            guard let self else { return completion(0) }
            // An app rule moves these windows, not a person: no message, and they float by rule from now on.
            let numbers = Set(ids.compactMap(UInt64.init))
            self.quietFloating.formUnion(numbers)
            self.run(ids.map { Self.ruleCommand(action, window: $0) }, applied: 0) { [weak self] count in
                if let self {
                    if case .float = action { numbers.forEach { self.modes?.engine?.noteRuleFloated($0) } }
                    self.quietFloating.subtract(numbers)
                }
                completion(count)
            }
        }
    }

    private func run(_ commands: [[String]], applied: Int, completion: @escaping (Int) -> Void) {
        guard let command = commands.first else { return completion(applied) }
        runCommand(command) { [weak self] data in
            guard let self else { return completion(applied) }
            self.run(Array(commands.dropFirst()), applied: applied + (data == nil ? 0 : 1), completion: completion)
        }
    }

    /// Window ids from `list-windows --format %{window-id}%{tab}%{window-title}` whose title contains the text,
    /// ignoring case as the engine's title match does. No text matches every window.
    nonisolated static func matchingWindows(_ output: String, title: String?) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let id = parts[0].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, id.allSatisfy(\.isNumber) else { return nil }
            guard let title, !title.isEmpty else { return id }
            let windowTitle = parts.count > 1 ? String(parts[1]) : ""
            return windowTitle.range(of: title, options: .caseInsensitive) == nil ? nil : id
        }
    }

    nonisolated static func ruleCommand(_ action: WindowRule.Action, window: String) -> [String] {
        switch action {
        case .float: return ["layout", "floating", "--window-id", window]
        case .tile: return ["layout", "tiling", "--window-id", window]
        case .workspace(let name): return ["move-node-to-workspace", "--window-id", window, name]
        }
    }

    /// The titles of an app's open windows, for "Pick from open windows" [R3].
    func openWindowTitles(appId: String) async -> [String] {
        await withCheckedContinuation { continuation in
            runCommand(["list-windows", "--all", "--app-bundle-id", appId, "--format", "%{window-title}"]) { data in
                continuation.resume(returning: Self.windowTitles(data.map { String(decoding: $0, as: UTF8.self) } ?? ""))
            }
        }
    }

    /// Lines of window titles, deduplicated, without empty titles, at most 20.
    nonisolated static func windowTitles(_ output: String) -> [String] {
        var titles: [String] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let title = line.trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, !titles.contains(title) { titles.append(title) }
            if titles.count == 20 { break }
        }
        return titles
    }

    /// Windows whose float or return the app announces itself, or moves for an app rule: the engine's own message
    /// is skipped for them. `quietFloatingAll` covers every window while the app's toggle runs.
    var quietFloating: Set<UInt64> = []
    var quietFloatingAll = 0

    /// The engine reports that a person floated a window or returned it to the layout in a workspace that keeps
    /// its layout (never for a rule, a dialog, a mode change or at launch). Says so briefly, in the Panel or the Hud,
    /// with the toggle key when it would act on that window.
    func windowFloatingChanged(_ id: UInt64, app: String, floating: Bool, focused: Bool) {
        guard quietFloatingAll == 0, !quietFloating.contains(id) else { return }
        let message = floatingMessage(app: app, floating: floating, key: focused ? effectiveShortcutDisplay(for: .toggleFloating) : nil,
                                      window: id)
        feedback.post(message.text, symbol: message.symbol, kind: .info, icon: message.icon, keyAction: message.key)
    }

    /// Which workspaces the user came back to, and the clock it uses. Injectable for tests.
    var returnWatch = ReturnWatch()
    var clock: () -> TimeInterval = ReturnWatch.now

    /// Runs on every snapshot. When the user comes back to a workspace where a maximized window covers others, says
    /// so once: on the focused workspace first, one message even if several displays have one.
    func noteReturns() {
        guard integrated, connection == .online else { return }
        // A native fullscreen Space in front hides its display's workspace.
        let behind = Set(fullscreenSpaces.filter(\.visible).map(\.screen))
        let seen = spaces.filter { $0.visible && !behind.contains($0.screen) }
        let back = returnWatch.observe(all: Set(spaces.map(\.name)), visible: Set(seen.map(\.name)), now: clock())
        let covered = seen.filter { back.contains($0.name) && $0.maximized != nil }
        guard let window = (covered.first(where: \.focus) ?? covered.first)?.maximized else { return }
        returnWatch.settled()
        postMaximized(L.maximizedCovers(Self.windowName(window.app), window.covered), window: window.id,
                      focused: window.focused, hudDuration: 4)
    }

    /// The engine reports that `fullscreen` maximized or restored a window. Only maximizing is announced: going back
    /// is visible by itself.
    func windowMaximizedChanged(_ id: UInt64, app: String, maximized: Bool, focused: Bool) {
        guard maximized else { return }
        returnWatch.settled()
        postMaximized(L.windowMaximized(Self.windowName(app)), window: id, focused: focused)
    }

    private func postMaximized(_ text: String, window: UInt64, focused: Bool, hudDuration: TimeInterval? = nil) {
        // The key acts on the focused window, and the main mode's keys don't work in another mode.
        let key = focused && keyMode == "main" ? MaximizedWindow.key(in: config.config.bindings) : nil
        feedback.post(text, symbol: "arrow.up.left.and.arrow.down.right", kind: .info, icon: icon(window: window),
                      keyAction: key.map { FeedbackCenter.KeyAction(key: $0, label: L.restoreWindow) }, hudDuration: hudDuration)
    }

    private func icon(window: UInt64) -> NSImage? {
        spaces.lazy.flatMap(\.windows).first { $0.id == window }.flatMap { icons[$0.pid] }
    }

    private static func windowName(_ app: String) -> String { app.isEmpty ? tr("The window", "窗口") : app }

    /// "YouTube is floating" with the app's icon, then the key that undoes it as a key cap ("⌥T Return").
    func floatingMessage(app: String, floating: Bool, key: String?, window: UInt64? = nil, bundleId: String? = nil)
        -> (text: String, symbol: String, icon: NSImage?, key: FeedbackCenter.KeyAction?) {
        let name = Self.windowName(app)
        var icon = window.flatMap { self.icon(window: $0) }
        if icon == nil, let bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        }
        return (floating ? L.windowFloated(name) : L.windowReturned(name),
                floating ? "macwindow.on.rectangle" : "rectangle.split.2x1", icon,
                key.map { FeedbackCenter.KeyAction(key: $0, label: floating ? L.keyReturns : L.keyFloats) })
    }

    /// Remembers a window the user stopped arranging, for the Suggested section. Keeps the last three.
    func recordFloated(_ info: FocusedWindowInfo) {
        guard let bundleId = info.bundleId, !bundleId.isEmpty else { return }
        let window = FloatedWindow(name: info.app ?? appName(bundleId), bundleId: bundleId, title: info.title ?? "")
        floatedThisSession.removeAll { $0.id == window.id }
        floatedThisSession.append(window)
        if floatedThisSession.count > 3 { floatedThisSession.removeFirst(floatedThisSession.count - 3) }
    }

    /// The two rule follow-ups for a window that is no longer arranged [R3]. `applyNow` is false after a
    /// toggle, because that window is already done.
    func floatRuleFollowUps(_ info: FocusedWindowInfo, applyNow: Bool = false) -> [(String, () -> Void)] {
        guard let bundleId = info.bundleId, !bundleId.isEmpty else { return [] }
        var result: [(String, () -> Void)] = []
        if let title = info.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            result.append((L.windowsLikeThis, { [weak self] in
                self?.addRule(.make(.float, appId: bundleId, title: title), applyNow: applyNow)
            }))
        }
        let name = info.app ?? appName(bundleId)
        result.append((L.everyAppWindow(name), { [weak self] in
            self?.addRule(.make(.float, appId: bundleId), applyNow: applyNow)
        }))
        return result
    }

    // MARK: Spacing and Auto-tile defaults

    /// Sets the gaps between windows and at screen edges. nil leaves a value as it is.
    func setGap(inner: Int? = nil, outer: Int? = nil) {
        guard inner != nil || outer != nil else { return }
        // Different values per side or display read as nil. One number replaces them, and Undo could not
        // write them back, so it is not offered; the backup keeps them.
        let mixed = (inner != nil && config.config.innerGap == nil) || (outer != nil && config.config.outerGap == nil)
        guard let change = editConfig({ config in
            if let inner { config.innerGap = inner }
            if let outer { config.outerGap = outer }
        }) else { return }
        feedback.post(L.spacingChanged(inner ?? outer ?? 0) + (mixed ? L.mixedGapsReplaced : "") + change.created,
                      symbol: "square.dashed", kind: .success, undo: mixed ? nil : change.undo)
    }

    /// Sets the Auto-tile shape ("tiles" or "accordion") and direction ("auto", "horizontal", "vertical")
    /// for new workspaces. nil leaves a value as it is.
    func setAutoTile(layout: String? = nil, orientation: String? = nil) {
        guard layout != nil || orientation != nil else { return }
        guard let change = editConfig({ config in
            if let layout { config.layout = layout }
            if let orientation { config.orientation = orientation }
        }) else { return }
        feedback.post(L.autoTileChanged + change.created, symbol: "square.grid.2x2", kind: .success, undo: change.undo)
    }

    // MARK: Shortcuts

    var availableShortcuts: [String: Shortcut] {
        hotkeys.shortcuts.filter { !hotkeys.failed.contains($0.key) && hotkeys.isEnabled($0.key) }
    }

    /// What the shortcuts with these modifiers do, or every shortcut with nil.
    func shortcutSheet(held: NSEvent.ModifierFlags?) -> ShortcutSheet {
        ShortcutSheet(catalogue, mouse: activeMouseBindings, trackpad: activeTrackpad,
                      mode: config.config.otherModes[keyMode] == nil ? "main" : keyMode, held: held)
    }

    /// Everything a shortcut can do now, by the names it has everywhere.
    var catalogue: ShortcutCatalogue {
        ShortcutCatalogue(bindings: config.config.bindings, otherModes: config.config.otherModes, notes: config.config.notes,
                          app: availableShortcuts, actions: ShortcutCatalogue.actions(integrated: integrated, workspaces: config.workspaces),
                          layouts: layoutChoices, unified: unified)
    }

    /// Every layout by name, as the panel lists them.
    private var layoutChoices: [(id: String, title: String)] {
        guard integrated, let modes else { return [] }
        return (LayoutFamily.allCases.map(\.id) + LayoutFamily.moreIds(modes.layouts)).map { ($0, modes.keptLayoutTitle($0)) }
    }

    /// Whether holding the chosen modifier would show anything, for lines that teach it. Watching the modifiers needs
    /// Accessibility with the separate AeroSpace app too.
    var holdShortcutsWorks: Bool {
        holdShortcuts && axTrusted && shortcutFlags.contains { $0.isSuperset(of: holdModifier.flags) }
    }

    /// The modifiers of every active shortcut, from the config and from WorkspaceMenu.
    var shortcutFlags: [NSEvent.ModifierFlags] {
        config.config.bindings.keys.map(Shortcut.modifiers(aerospace:)) + availableShortcuts.values.map(\.flags)
    }

    /// Stores a shortcut, or clears it with nil. A combination another action held moves here; Undo restores
    /// both.
    func setShortcut(key: String, shortcut: Shortcut?) {
        let previous = hotkeys.shortcuts
        let registered = hotkeys.set(key, shortcut)
        let undo = restoreShortcuts(previous)
        if shortcut != nil, !registered {
            feedback.post(tr("macOS or another app uses this", "系统或其他应用已占用"), symbol: "keyboard", kind: .warning,
                          undo: undo)
        } else {
            feedback.post(shortcut == nil ? L.shortcutRemoved : L.shortcutSaved, symbol: "keyboard", kind: .success,
                          undo: undo)
        }
    }

    var fillableWorkspaceBindings: [(String, Shortcut)] {
        let bindings = config.config.bindings
        let reserved = Set(hotkeys.reserved()).union(bindings.keys.compactMap(Shortcut.init(aerospace:)))
        return (1...9).compactMap { number in
            let key = "workspace.go.\(number)"
            guard hotkeys.shortcuts[key] == nil,
                  ShortcutsPage.configKeys(verb: "workspace", workspace: String(number), in: bindings).isEmpty,
                  let combo = Shortcut(aerospace: "alt-\(number)"),
                  hotkeys.owner(of: combo) == nil, !reserved.contains(combo) else { return nil }
            return (key, combo)
        }
    }

    /// Fill ⌥1–⌥9: gives "Go to workspace 1…9" the shortcuts ⌥1…⌥9 where the workspace has none and the
    /// combination is free. Returns how many it set.
    @discardableResult
    func addWorkspaceBindings() -> Int {
        let previous = hotkeys.shortcuts
        let fillable = fillableWorkspaceBindings
        let count = fillable.count
        for (key, combo) in fillable { hotkeys.set(key, combo) }
        if count == 0 {
            feedback.post(L.noFreeShortcuts, symbol: "keyboard", kind: .info)
        } else {
            feedback.post(L.shortcutsFilled(count), symbol: "keyboard", kind: .success, undo: restoreShortcuts(previous))
        }
        return count
    }

    /// Single active shortcut label for `action` (explicit app shortcut if set, else matching config binding).
    func effectiveShortcutDisplay(for action: ModeAction) -> String? {
        ConfigActionMap.effectiveKeys(
            for: action,
            appShortcuts: hotkeys.shortcuts,
            configBindings: config.config.bindings
        ).first
    }

    /// Restores default shortcuts only for actions not already covered by `aerospace.toml` bindings,
    /// removing any redundant built-in duplicates, with Undo.
    @discardableResult
    func restoreDefaultLayoutShortcuts() -> Int {
        let previous = hotkeys.shortcuts
        let count = hotkeys.applyDefaults(overwriteExisting: true)
        if count == 0 {
            feedback.post(tr("Default shortcuts are already set (or covered by your config)",
                             "默认快捷键已设置（或已复用配置文件按键）"), symbol: "keyboard", kind: .info)
        } else {
            objectWillChange.send()
            feedback.post(L.shortcutsFilled(count), symbol: "keyboard", kind: .success, undo: restoreShortcuts(previous))
        }
        return count
    }

    /// With the separate AeroSpace app, only workspace and panel shortcuts register, and the config's own
    /// bindings keep priority. Registration follows binding changes. The app starts the center when ready.
    func configureSeparateAppHotkeys() {
        hotkeys.isEnabled = { HotkeyCenter.worksWithSeparateApp($0) }
        hotkeys.reserved = { [weak self] in
            MainActor.assumeIsolated { self?.config.config.bindings.keys.compactMap(Shortcut.init(aerospace:)) ?? [] }
        }
        config.$config.map(\.boundKeys).removeDuplicates().dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.hotkeys.refresh() }
        }.store(in: &observers)
    }

    private func restoreShortcuts(_ previous: [String: Shortcut]) -> () -> Void {
        { [weak self] in
            guard let hotkeys = self?.hotkeys else { return }
            for key in Set(previous.keys).union(hotkeys.shortcuts.keys) where hotkeys.shortcuts[key] != previous[key] {
                hotkeys.set(key, previous[key])
            }
        }
    }

    // MARK: The focused window

    func refreshFocusedWindowState() async {
        focusedWindowState = await modes?.focusedWindowState() ?? FocusedWindowInfo.none
        if let name = focused?.name, let modes { focusedRootLayout = await modes.rootLayout(name) } else { focusedRootLayout = nil }
    }

    // MARK: Preferences

    func setShowEmpty(_ value: Bool) {
        setPreference(\.showEmpty, value, L.settingNow(tr("Show empty workspaces", "显示空工作区"), L.onOff(value)))
    }

    func setCurrentOnly(_ value: Bool) {
        setPreference(\.currentOnly, value, L.settingNow(L.currentWorkspaceOnly, L.onOff(value)))
    }

    func setStripIcons(_ value: Int) {
        let value = min(3, max(0, value))
        setPreference(\.stripIcons, value, L.settingNow(L.stripIconsTitle, L.stripIconsValue(value)))
    }

    func setStripSelects(_ value: StripSelects) {
        setPreference(\.stripSelects, value, L.settingNow(L.stripSelectsTitle, value.title))
    }

    func setHoldShortcuts(_ value: Bool) {
        setPreference(\.holdShortcuts, value, L.settingNow(HoldShortcutsText.title, L.onOff(value)))
    }

    func setHoldModifier(_ value: HoldModifier) {
        setPreference(\.holdModifier, value, L.settingNow(HoldShortcutsText.modifier, value.title))
    }

    func setHoldDelay(_ value: HoldDelay) {
        setPreference(\.holdDelay, value, L.settingNow(HoldShortcutsText.delay, value.title))
    }

    func setMouseSideButtons(_ value: MouseSideButtonsMode) {
        setPreference(\.mouseSideButtons, value, L.settingNow(tr("Mouse buttons", "鼠标按键"), value.title))
    }

    func setTrackpadMode(_ value: TrackpadMode) {
        setPreference(\.trackpadMode, value, L.settingNow(tr("Trackpad", "触控板"), value.title))
    }

    func setGesture(_ gesture: TrackpadGesture, _ action: MouseButtonAction) {
        let place = ActionPlace.trackpad(gesture)
        changeTrackpad(L.settingNow(gesture.title, action == .passThrough ? place.title(action) : catalogue.title(action) ?? "")) { $0[gesture] = action }
    }

    func addGesture(_ gesture: TrackpadGesture) {
        changeTrackpad(tr("Added: \(gesture.title)", "已添加：\(gesture.title)")) { $0.add(gesture) }
    }

    func removeGesture(_ gesture: TrackpadGesture) {
        changeTrackpad(tr("Removed: \(gesture.title)", "已移除：\(gesture.title)")) { $0.remove(gesture) }
    }

    /// As `changeMouse`.
    private func changeTrackpad(_ summary: String, _ change: (inout TrackpadBindings) -> Void) {
        let bindings = Self.changed(trackpadBindings, stored: customTrackpad, isOff: trackpadMode == .off, change)
        guard let bindings else { return }
        let previous = (trackpadMode, customTrackpad)
        if bindings.mode == .custom { customTrackpad = bindings }
        trackpadMode = bindings.mode
        feedback.post(summary, symbol: "hand.draw", kind: .success, undo: { [weak self] in
            self?.customTrackpad = previous.1
            self?.trackpadMode = previous.0
        })
    }

    /// Changes what a click or a direction does.
    func setMouse(_ slot: MouseSlot, _ action: MouseButtonAction) {
        let title = catalogue.title(action).map { action == .passThrough ? action.title(for: slot) : $0 } ?? ""
        changeMouse(L.settingNow(slot.title, title)) { $0[slot] = action }
    }

    func setMouseButton(_ button: MouseButton, _ action: MouseButtonAction) { setMouse(MouseSlot(MouseTrigger(button: button)), action) }

    /// Switches the four directions of a button on, with the config's keys for the next window in each, or off.
    func setMouseDirections(_ trigger: MouseTrigger, _ on: Bool) {
        let directions = on ? catalogue.focusDirections : nil
        changeMouse(L.settingNow("\(trigger.title) · \(L.mouseDirections)", L.onOff(on))) { $0.setDirections(trigger, directions) }
    }

    func addMouse(_ trigger: MouseTrigger) {
        changeMouse(tr("Added: \(trigger.title)", "已添加：\(trigger.title)")) { $0.add(trigger) }
    }

    func removeMouse(_ trigger: MouseTrigger) {
        changeMouse(tr("Removed: \(trigger.title)", "已移除：\(trigger.title)")) { $0.remove(trigger) }
    }

    /// What a change leads to while a preset is selected: Custom, with everything that was set up there before. `Off` is only a pause
    /// for it. Another preset goes before, and what it doesn't show stays. Nil if nothing changes.
    static func changed<Bindings: CustomBindings>(_ shown: Bindings, stored: Bindings, isOff: Bool, _ change: (inout Bindings) -> Void) -> Bindings? {
        var result = shown
        change(&result)
        guard result != shown else { return nil }
        // A stored preset means that nobody has set anything up yet
        guard stored.isCustom, shown != stored else { return result }
        result = isOff ? stored : shown
        if !isOff { result.addHidden(from: stored) }
        change(&result)
        return result
    }

    /// Starts from what the buttons do now. Choices that equal a preset select that preset; anything else is Custom.
    /// One Undo restores both.
    private func changeMouse(_ summary: String, _ change: (inout MouseButtonBindings) -> Void) {
        let bindings = Self.changed(mouseBindings, stored: customMouseButtons, isOff: mouseSideButtons == .off, change)
        guard let bindings else { return }
        let previous = (mouseSideButtons, customMouseButtons)
        if bindings.mode == .custom { customMouseButtons = bindings }
        mouseSideButtons = bindings.mode
        feedback.post(summary, symbol: "computermouse", kind: .success,
                      undo: { [weak self] in
                          self?.customMouseButtons = previous.1
                          self?.mouseSideButtons = previous.0
                      })
    }

    /// Changes one stored preference and reports it in one line with Undo (P3).
    private func setPreference<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T, _ summary: String) {
        let previous = self[keyPath: path]
        guard previous != value else { return }
        self[keyPath: path] = value
        feedback.post(summary, symbol: "slider.horizontal.3", kind: .success,
                      undo: { [weak self] in self?[keyPath: path] = previous })
    }

    /// Changes an on/off preference that views read with @AppStorage, and reports it with Undo.
    func setFlag(_ key: String, _ value: Bool, default fallback: Bool, title: String) {
        let previous = defaults.object(forKey: key) as? Bool ?? fallback
        guard previous != value else { return }
        defaults.set(value, forKey: key)
        feedback.post(L.settingNow(title, L.onOff(value)), symbol: "slider.horizontal.3", kind: .success,
                      undo: { [weak self] in self?.defaults.set(previous, forKey: key) })
    }
    func setOnboarded(_ value: Bool) { onboarded = value }

    func openSetup() {
        setOnboarded(false)
        perform(.showWindow(.workspaces(display: nil)))
    }

    /// Posted after the interface language changes, for text AppKit holds itself (the main menu, the
    /// Health rows).
    static let languageChanged = Notification.Name("workspaceMenu.languageChanged")

    /// Switches the interface language at once and reports it, in the new language, with Undo.
    func setLanguage(_ value: AppLanguage) {
        let previous = language
        guard previous != value else { return }
        applyLanguage(value)
        feedback.post(L.settingNow(L.languageTitle, value.title), symbol: "globe", kind: .success,
                      undo: { [weak self] in self?.applyLanguage(previous) })
    }

    /// Nil until the user chooses.
    var switchStyle: SwitchStyle? { SwitchStyle.load(defaults) }

    func setSwitchStyle(_ style: SwitchStyle) {
        let previous = switchStyle
        guard previous != style else { return }
        applySwitchStyle(style)
        feedback.post(L.settingNow(SwitchStyle.settingTitle, style.title), symbol: "rectangle.on.rectangle", kind: .success,
                      undo: { [weak self] in self?.applySwitchStyle(previous) })
    }

    private func applySwitchStyle(_ style: SwitchStyle?) {
        objectWillChange.send()
        SwitchStyle.save(style, defaults)
        switchStyleChanged(style)
    }

    static let pointerStaysKey = "workspaceMenu.pointerStaysOnSwitch"
    var pointerStaysOnSwitch: Bool { defaults.object(forKey: Self.pointerStaysKey) as? Bool ?? true }

    func setPointerStaysOnSwitch(_ stays: Bool) {
        guard pointerStaysOnSwitch != stays else { return }
        objectWillChange.send()
        defaults.set(stays, forKey: Self.pointerStaysKey)
        pointerStaysChanged(stays)
        feedback.post(L.settingNow(L.pointerStays, L.onOff(stays)), symbol: "cursorarrow", kind: .success,
                      undo: { [weak self] in self?.setPointerStaysOnSwitch(!stays) })
    }

    /// A setting of macOS, and only the user changes it.
    func setWallpaperClick(_ on: Bool) {
        guard wallpaperClick.isOn != on else { return }
        objectWillChange.send()
        wallpaperClick.set(on)
        feedback.post(L.settingNow(L.wallpaperClick, L.onOff(on)), symbol: "menubar.dock.rectangle", kind: .success,
                      undo: { [weak self] in self?.setWallpaperClick(!on) })
    }

    private func applyLanguage(_ value: AppLanguage) {
        value.save(defaults)
        AppLanguage.current = value
        language = value
        NotificationCenter.default.post(name: Self.languageChanged, object: self)
    }

    /// Notes what macOS allows now. It can still say yes when no app lets WorkspaceMenu in any more, for example once
    /// WorkspaceMenu was removed from the list. The engine finds that out, and `problem` says so.
    func noteAccess(_ access: Permission.Access = Permission.access, isReplaced: Bool = AppFiles.replaced) {
        let trusted = access == .all && problem != .accessibility
        let reason = AccessProblem.of(access, isReplaced: isReplaced)
        if axTrusted != trusted { axTrusted = trusted }
        if accessProblem != reason { accessProblem = reason }
    }

    /// What helps when the permission is missing.
    var accessFix: (title: String, action: AppAction) {
        accessProblem == .replaced ? (GuidedPermission.restartButton, .relaunch) : (L.openAccessibilitySettings, .openAccessibilitySettings)
    }

    // MARK: Health

    func healthContext() -> HealthContext {
        let engineState: HealthContext.Engine
        switch connection {
        case .online: engineState = .running
        case .paused: engineState = .paused
        case .connecting: engineState = problem == .none ? .connecting : .problem(L.problemSentence(problem, access: accessProblem))
        case .offline: engineState = .problem(L.status(.offline, engine: engine, problem: problem, access: accessProblem))
        }
        return HealthContext(integrated: integrated, accessibility: axTrusted, accessProblem: accessProblem,
                             offersRestart: accessOffersRestart, refusedApps: refusedApps, engine: engineState, config: config.state,
                             configChangedOutside: config.changedOutside, stageManagerWorkspace: stageManagerReason,
                             mouseSideButtons: mouseSideButtons, mouseButtonsActive: mouseButtonsActive,
                             fullscreenCount: presentedFullscreen.count, autoUpdates: updates.autoCheckUpdates,
                             mouseBindings: activeMouseBindings, mouseSummary: activeMouseBindings.summary(catalogue),
                             trackpad: trackpadMode == .off ? nil : activeTrackpad.report, trackpadSummary: activeTrackpad.summary(catalogue),
                             trackpadActive: trackpadActive, trackpadRefused: trackpadRefused, unified: unified)
    }

    /// The action behind a health row's fix. "Load changes" reloads the config, which also rereads the file.
    func action(for fix: HealthFix) -> AppAction? {
        switch fix {
        case .openAccessibility: return .openAccessibilitySettings
        case .restart: return .relaunch
        case .reconnect: return .reconnect
        case .resume: return .togglePause
        case .createConfig: return .createConfigFile
        case .revealConfigs: return .revealConfigFile
        case .openConfig: return .openConfigFile
        case .loadConfigChanges: return .reload
        case .openDisplays: return .openDisplaysSettings
        case .openGuide: return .openURL(ArrangementWarning.guide)
        case .openGeneral: return .showWindow(.general)
        case .openShortcuts: return .showWindow(.shortcuts)
        case .openInputMonitoring: return TrackpadSettings.listening.map(AppAction.openURL)
        case .bringWindowsBack: return nil // The page does it: it ends the app
        }
    }
}
