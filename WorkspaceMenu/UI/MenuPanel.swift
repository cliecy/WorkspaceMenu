import AppKit
import SwiftUI

// The Panel (spec §3.2): a popover-style panel under the status item. It does not activate the app, so the
// window the user was working in keeps focus and the direction toggle acts on its workspace.

/// The workspace the Panel opens with.
enum PanelSelection: Equatable {
    /// The focused one: the panel shortcut, mouse buttons and `.showPanel`.
    case focused
    /// The one visible on the display the Panel opens on.
    case display
    case workspace(String)
}

/// State the Panel's view shares with its controller.
@MainActor
final class PanelState: ObservableObject {
    /// Changes with every showing, so the view can reset its keyboard focus.
    @Published private(set) var showing = 0
    /// The workspace picked in the overview or clicked in the Strip; nil shows the one `workspace(in:)` falls back to.
    @Published var selected: String?
    /// The display whose workspace shows until one is picked (NSScreen.screens index + 1); nil follows the focus.
    @Published private(set) var display: Int?

    /// Whether the Panel is on screen.
    @Published private(set) var open = false
    /// Whether the text about window pictures and their permission is unfolded.
    @Published var explainingPictures = false
    /// Whether More is open under the layouts. Closes with the Panel and when another workspace is selected.
    @Published var moreLayoutsOpen = false
    /// What letting go here would do, while something is dragged over the overview. It stands in the line under it.
    @Published var dropHint: String?
    /// The workspace that a dragged window is over.
    @Published var dropChip: String?

    /// Height below the menu bar on the display where the panel opened.
    @Published var availableHeight: CGFloat = .infinity

    /// The Panel's width, set for the connected displays each time it opens.
    @Published var width: CGFloat = DS.Width.panel

    /// Asks the controller for a new height.
    var resize: (CGFloat) -> Void = { _ in }
    /// Runs an app action, closing the Panel first when the action leaves it.
    var perform: (AppAction) -> Void = { _ in }
    var hide: () -> Void = {}

    /// Browsing details never sends an action to the window manager, even on another display.
    func pick(_ name: String) {
        selected = name
    }

    /// The workspace the details show: the picked one, else the one visible on `display`, else the focused one.
    /// Read live, so it follows a switch made while the Panel is open. Nil where a native fullscreen window covers
    /// the display, as when one is focused.
    func workspace(in model: AppModel) -> Workspace? {
        if let selected, let space = model.spaces.first(where: { $0.name == selected }) { return space }
        if let display {
            if model.presentedFullscreen.contains(where: { $0.visible && $0.screen == display }) { return nil }
            if let space = model.spaces.first(where: { $0.visible && $0.screen == display }) { return space }
        }
        return model.focused
    }

    /// A new showing. `display` is the number of the display the Panel opens on.
    func shown(select: PanelSelection = .focused, display: Int? = nil) {
        switch select {
        case .focused: (selected, self.display) = (nil, nil)
        case .display: (selected, self.display) = (nil, display)
        case .workspace(let name): (selected, self.display) = (name, nil)
        }
        explainingPictures = false
        moreLayoutsOpen = false
        dropHint = nil
        dropChip = nil
        places = [:]
        open = true
        showing += 1
    }

    func hidden() {
        open = false
    }

    /// Where each window's card stands, from its first showing until the Panel closes.
    private var places: [UInt64: Int] = [:]

    /// The engine sorts windows by title, which changes while the Panel is open; the cards stay where they are.
    func steady(_ windows: [Workspace.WindowEntry]) -> [Workspace.WindowEntry] {
        for window in windows where places[window.id] == nil { places[window.id] = places.count }
        return windows.sorted { places[$0.id, default: 0] < places[$1.id, default: 0] }
    }

    /// Whether an action takes the user somewhere else, so the Panel closes first. Without a config file,
    /// opening or revealing it only offers to create one, so the Panel stays to show that offer.
    static func leavesPanel(_ action: AppAction, configExists: Bool = true) -> Bool {
        switch action {
        case .openConfigFile, .revealConfigFile:
            return configExists
        case .switchTo(.fullscreen), .exitFullscreen, .showWindow, .editRule, .quit, .openAccessibilitySettings, .allowWindowPictures, .allowSliding,
             .openDisplaysSettings, .launchAeroSpace, .openURL, .relaunch, .select:
            return true
        default:
            return false
        }
    }
}

/// Focus notifications can arrive just after mouse-up, even after the panel has closed.
/// A new click elsewhere ends the interaction immediately. Hovering alone never starts one.
struct MenuClick {
    private var last: TimeInterval?

    mutating func record(inside: Bool, at time: TimeInterval) {
        last = inside ? time : nil
    }

    func active(at time: TimeInterval, sinceKey: TimeInterval, sinceSideButton: TimeInterval) -> Bool {
        guard let last else { return false }
        let age = time - last
        return age >= 0 && age < 0.5 && age < sinceKey && age < sinceSideButton
    }
}

/// The borderless, non-activating panel window.
final class MenuPanelWindow: NSPanel {
    /// Panel-local command keys: ⌘, ⌘Q and ⌘Z. Returns true when handled.
    var command: (String) -> Bool = { _ in false }
    /// Esc. The view gets it first, so an open choice cancels before the Panel closes.
    var escape: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased(), command(key) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        escape()
    }
}

@MainActor
final class MenuPanelController: NSObject {
    let model: AppModel
    let state = PanelState()
    /// Called with true when the Panel shows and false when it hides.
    var onVisibilityChange: (Bool) -> Void = { _ in }

    private weak var anchor: NSStatusBarButton?
    private var monitors: [Any] = []
    private var hideObserver: Any?
    private var top: CGFloat = 0
    /// When a mouse-down outside the Panel (in another app's window) last closed it.
    private var hiddenByOutsideClick: TimeInterval?
    /// The visible frame of the display the Panel opened on.
    private var visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private var height: CGFloat = 420

    private lazy var panel: MenuPanelWindow = {
        let panel = MenuPanelWindow(contentRect: NSRect(x: 0, y: 0, width: state.width, height: height),
                                    styleMask: Self.styleMask, backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.becomesKeyOnlyIfNeeded = false

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.mask(radius: DS.Radius.card)
        background.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: FollowsLanguage(model: model, content: PanelView(model: model, state: state)))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = background.bounds
        background.addSubview(hosting)
        panel.contentView = background

        panel.command = { [weak self] key in self?.command(key) ?? false }
        panel.escape = { [weak self] in self?.escape() }
        return panel
    }()

    /// Non-activating: opening, using and closing the Panel never makes WorkspaceMenu the frontmost app, so the
    /// the current window keeps focus. Nothing here activates this app or reactivates another one either.
    static let styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]

    init(model: AppModel) {
        self.model = model
        super.init()
        state.resize = { [weak self] height in self?.resize(to: height) }
        hideObserver = NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification, object: nil,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        state.perform = { [weak self] action in
            guard let self else { return }
            if PanelState.leavesPanel(action, configExists: self.model.config.configFile != nil) { self.hide() }
            self.model.perform(action)
        }
        state.hide = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel.isVisible }

    /// `click` is the pointer location of the click that asked for the Panel (screen coordinates), so it
    /// opens on that display; `select` is the workspace it opens with.
    /// `click` is where a click on the status item happened; `pointer` is the mouse location for the panel
    /// shortcut and mouse buttons. Without either (VoiceOver, .showPanel) the Panel opens under the button.
    func toggle(relativeTo button: NSStatusBarButton?, click: NSPoint? = nil, pointer: NSPoint? = nil,
                select: PanelSelection = .focused) {
        if isVisible {
            hide()
        } else if click != nil, Self.closedByThisClick(hiddenAt: hiddenByOutsideClick, now: ProcessInfo.processInfo.systemUptime) {
            // The mouse-down of this same click, on another display's copy of the status item, already closed
            // the Panel as a click outside it; its mouse-up must not open it again.
            hiddenByOutsideClick = nil
        } else {
            show(relativeTo: button, click: click, pointer: pointer, select: select)
        }
    }

    /// Whether a toggle comes from the click whose mouse-down just closed the Panel.
    static func closedByThisClick(hiddenAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let hiddenAt else { return false }
        return now - hiddenAt < 0.5
    }

    func show(relativeTo button: NSStatusBarButton?, click: NSPoint? = nil, pointer: NSPoint? = nil,
              select: PanelSelection = .focused) {
        if let button { anchor = button }
        if isVisible { return }
        if let app = NSWorkspace.shared.frontmostApplication, app != NSRunningApplication.current {
            model.frontmostApp = AppModel.FrontmostApp(name: app.localizedName ?? "", bundleId: app.bundleIdentifier)
        }
        Task { await model.refreshFocusedWindowState() }
        model.health.refresh(after: 0)
        model.config.reloadIfChangedOnDisk()

        let display = place(click: click, pointer: pointer)
        model.pictures.stop()
        state.shown(select: select, display: display)
        panel.makeKeyAndOrderFront(nil)
        startMonitors()
        onVisibilityChange(true)
    }

    func hide() {
        // Hiding the app (⌘H) takes the window away first.
        guard panel.isVisible || state.open else { return }
        stopMonitors()
        panel.orderOut(nil)
        state.hidden()
        model.pictures.stop()
        model.cancelPin(from: .panel)
        onVisibilityChange(false)
    }

    // MARK: Placement

    private var anchorFrame: NSRect? {
        guard let anchor, let window = anchor.window else { return nil }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    /// The Panel's frame: 4 pt below the anchor, right-aligned to it and kept on the screen (`screen` is the
    /// visible frame, below the menu bar).
    static func frame(anchor: NSRect?, screen: NSRect, height: CGFloat, width: CGFloat = DS.Width.panel) -> NSRect {
        let anchor = anchor ?? NSRect(x: screen.maxX - 8, y: screen.maxY, width: 0, height: 0)
        let top = min(anchor.minY - 4, screen.maxY)
        let height = min(height, top - screen.minY)
        var x = anchor.maxX - width
        x = min(max(x, screen.minX + 4), screen.maxX - width - 4)
        let y = max(top - height, screen.minY)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Puts the Panel in place and returns the number of the display it is on.
    private func place(click: NSPoint?, pointer: NSPoint?) -> Int? {
        let screens = NSScreen.screens.map { PanelPlacement.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let home = anchor?.window?.screen.map { PanelPlacement.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let placed = click != nil
            ? PanelPlacement.place(click: click, button: anchorFrame, home: home, screens: screens)
            : PanelPlacement.place(pointer: pointer, button: anchorFrame, home: home, screens: screens)
        visible = placed.screen?.visible ?? NSScreen.main?.visibleFrame ?? visible
        state.width = Overview.panelWidth(frames: NSScreen.screens.map(\.frame), visible: visible.width)
        let frame = Self.frame(anchor: placed.anchor, screen: visible, height: height, width: state.width)
        top = frame.maxY
        state.availableHeight = max(40, top - visible.minY)
        panel.setFrame(frame, display: true)
        return PanelPlacement.number(of: placed.screen, in: screens)
    }

    private func resize(to newHeight: CGFloat) {
        let newHeight = ceil(min(max(newHeight, 40), top - visible.minY))
        guard abs(newHeight - height) > 0.5 else { return }
        height = newHeight
        guard panel.isVisible else { return }
        var frame = panel.frame
        frame.origin.y = top - newHeight
        frame.size.height = newHeight
        panel.setFrame(frame, display: true)
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Keys and closing

    private func command(_ key: String) -> Bool {
        switch key {
        case ",": state.perform(.showWindow(.general))
        case "q": state.perform(.quit)
        case "z": model.feedback.performUndo()
        default: return false
        }
        return true
    }

    private func escape() {
        if model.pinRequest?.origin == .panel {
            model.resolvePin(nil)
        } else {
            hide()
        }
    }

    private var menuClick = MenuClick()
    private var clickObservers: [Any] = []

    var handlingMenuClick: Bool {
        menuClick.active(at: ProcessInfo.processInfo.systemUptime,
                         sinceKey: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
                         sinceSideButton: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .otherMouseDown))
    }

    func noteStripClick() {
        menuClick.record(inside: true, at: ProcessInfo.processInfo.systemUptime)
    }

    func observeMenuClicks(_ button: NSStatusBarButton) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self, weak button] event in
            MainActor.assumeIsolated {
                guard let self, let window = event.window else { return }
                self.menuClick.record(inside: window === button?.window || window is MenuPanelWindow, at: event.timestamp)
            }
            return event
        }) { clickObservers.append(local) }
        // A secondary display's copy may receive the physical press in MenuBarAgent before our action.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: {
            [weak self, weak button] event in
            MainActor.assumeIsolated {
                guard let self, let button, let window = button.window, let home = window.screen else { return }
                let point = NSEvent.mouseLocation
                let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
                let inside = NSScreen.screens.contains { screen in
                    PanelPlacement.replicant(of: rect, home: home.frame, on: screen.frame).contains(point)
                }
                self.menuClick.record(inside: inside, at: event.timestamp)
            }
        }) { clickObservers.append(global) }
    }

    func stopObservingMenuClicks() {
        for observer in clickObservers { NSEvent.removeMonitor(observer) }
        clickObservers.removeAll()
    }

    private func startMonitors() {
        stopMonitors()
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible else { return }
                self.hide()
                self.hiddenByOutsideClick = ProcessInfo.processInfo.systemUptime
            }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Clicks in the Panel, in its menus and on the status button (which toggles) keep it open.
                if let window = event.window,
                   window === self.panel || window === self.anchor?.window || window.level.rawValue > NSWindow.Level.statusBar.rawValue {
                    return
                }
                self.hide()
            }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func stopMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }
}

/// Where the Panel opens: on the display that was clicked, under the status item there.
///
/// macOS draws the status item in the menu bar of every display, but the NSStatusBarButton lives in one window
/// on one display (its "home"). A click on another display's copy reaches the same button, so the button's own
/// frame says nothing about where the user clicked. The copy sits at the same distance from its display's right
/// edge (status items are laid out from the clock leftwards), which gives its frame; when the pointer is not on
/// it, the Panel goes under the pointer in that display's menu bar.
enum PanelPlacement {
    struct Screen: Equatable {
        var frame: NSRect
        /// The frame minus the menu bar and the Dock.
        var visible: NSRect
    }

    /// A display's number as the engine counts them: its place in `NSScreen.screens`, from 1.
    static func number(of screen: Screen?, in screens: [Screen]) -> Int? {
        screens.firstIndex { $0.frame == screen?.frame }.map { $0 + 1 }
    }

    /// The status item's copy on another display: same distance from the right and top edges.
    static func replicant(of button: NSRect, home: NSRect, on screen: NSRect) -> NSRect {
        NSRect(x: screen.maxX - (home.maxX - button.minX), y: screen.maxY - (home.maxY - button.minY),
               width: button.width, height: button.height)
    }

    /// The anchor (the status item the Panel hangs from) and the display for a click. Without a click (a
    /// shortcut or VoiceOver), the button on its own display. On the button's display, the button. On another
    /// display, its copy there when the pointer is on it, otherwise a point under the pointer in that menu bar.
    static func place(click: NSPoint?, button: NSRect?, home: Screen?, screens: [Screen]) -> (anchor: NSRect?, screen: Screen?) {
        guard let click, let clicked = screens.first(where: { NSPointInRect(click, $0.frame) })
                ?? screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(click) }) else {
            return (button, home ?? screens.first)
        }
        if let button, let home {
            if home.frame == clicked.frame { return (button, clicked) }
            let copy = replicant(of: button, home: home.frame, on: clicked.frame)
            if copy.insetBy(dx: -4, dy: -4).contains(click) { return (copy, clicked) }
        }
        // Under the pointer: the Panel's right edge a little to the right of it, its top under the menu bar.
        return (NSRect(x: click.x - 10, y: clicked.visible.maxY, width: 20, height: 0), clicked)
    }

    /// For the panel shortcut and mouse buttons: the screen under the pointer, under its copy of the status
    /// item (the button itself on its home screen). Without a pointer position (VoiceOver), the button's screen.
    static func place(pointer: NSPoint?, button: NSRect?, home: Screen?, screens: [Screen]) -> (anchor: NSRect?, screen: Screen?) {
        guard let pointer, let under = screens.first(where: { NSPointInRect(pointer, $0.frame) })
                ?? screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }) else {
            return (button, home ?? screens.first)
        }
        if let button, let home {
            if home.frame == under.frame { return (button, under) }
            return (replicant(of: button, home: home.frame, on: under.frame), under)
        }
        return (NSRect(x: pointer.x - 10, y: under.visible.maxY, width: 20, height: 0), under)
    }
}
