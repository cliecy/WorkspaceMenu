import AppKit
import SwiftUI

// The Panel (spec §3.2): a popover-style panel under the status item. It does not activate the app, so the
// window the user was working in keeps focus and the per-window controls act on it.

/// State the Panel's view shares with its controller.
@MainActor
final class PanelState: ObservableObject {
    struct Hint: Equatable {
        let index: Int
        let text: String
    }

    /// 75% of the screen's visible height.
    @Published var maxHeight: CGFloat = 600
    /// Where to scroll; the token changes with every request.
    @Published private(set) var scrollTarget: PanelFocus?
    @Published private(set) var scrollToken = 0
    /// The workspace the user just switched to Manual from this Panel, for "Want tiling back?".
    @Published var manualFrom: String?
    /// The idle hint for this showing, if any.
    @Published var hint: Hint?
    /// "Quit AeroSpace…" was picked and waits for its confirmation.
    @Published var confirmingQuitAeroSpace = false
    /// Changes with every showing, so the view can reset its keyboard focus.
    @Published private(set) var showing = 0

    /// Asks the controller for a new height.
    var resize: (CGFloat) -> Void = { _ in }
    /// Runs an app action, closing the Panel first when the action leaves it.
    var perform: (AppAction) -> Void = { _ in }
    var hide: () -> Void = {}

    func scroll(to focus: PanelFocus?) {
        scrollTarget = focus
        scrollToken += 1
    }

    func shown() { showing += 1 }

    /// Whether an action takes the user somewhere else, so the Panel closes first. Without a config file,
    /// opening or revealing it only offers to create one, so the Panel stays to show that offer.
    static func leavesPanel(_ action: AppAction, configExists: Bool = true) -> Bool {
        switch action {
        case .openConfigFile, .revealConfigFile:
            return configExists
        case .switchTo(.fullscreen), .exitFullscreen, .showWindow, .editRule, .quit, .openAccessibilitySettings,
             .openDisplaysSettings, .launchAeroSpace, .openURL, .relaunch:
            return true
        default:
            return false
        }
    }
}

/// The borderless, non-activating panel window.
final class MenuPanelWindow: NSPanel {
    /// Panel-local command keys: ⌘O, ⌘, ⌘R, ⌘Q and ⌘Z. Returns true when handled.
    var command: (String) -> Bool = { _ in false }
    /// Esc. The view gets it first, so an open choice or confirmation cancels before the Panel closes.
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
    private var top: CGFloat = 0
    private var height: CGFloat = 420

    private lazy var panel: MenuPanelWindow = {
        let panel = MenuPanelWindow(contentRect: NSRect(x: 0, y: 0, width: DS.Width.panel, height: height),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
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

        let hosting = NSHostingView(rootView: PanelView(model: model, state: state))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = background.bounds
        background.addSubview(hosting)
        panel.contentView = background

        panel.command = { [weak self] key in self?.command(key) ?? false }
        panel.escape = { [weak self] in self?.escape() }
        return panel
    }()

    init(model: AppModel) {
        self.model = model
        super.init()
        state.resize = { [weak self] height in self?.resize(to: height) }
        state.perform = { [weak self] action in
            guard let self else { return }
            if PanelState.leavesPanel(action, configExists: self.model.config.configFile != nil) { self.hide() }
            self.model.perform(action)
        }
        state.hide = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle(relativeTo button: NSStatusBarButton?, focus: PanelFocus? = nil) {
        if isVisible { hide() } else { show(relativeTo: button, focus: focus) }
    }

    func show(relativeTo button: NSStatusBarButton?, focus: PanelFocus? = nil) {
        if let button { anchor = button }
        if isVisible {
            state.scroll(to: focus)
            return
        }
        if let app = NSWorkspace.shared.frontmostApplication, app != NSRunningApplication.current {
            model.frontmostApp = AppModel.FrontmostApp(name: app.localizedName ?? "", bundleId: app.bundleIdentifier)
        }
        Task { await model.refreshFocusedWindowState() }
        model.health.refresh(after: 0)
        model.config.reloadIfChangedOnDisk()

        state.manualFrom = nil
        state.confirmingQuitAeroSpace = false
        state.hint = nil
        if model.pinRequest?.origin != .panel, model.feedback.current == nil, !canUndoArrangement,
           let hint = L.nextHint() {
            state.hint = PanelState.Hint(index: hint.index, text: hint.text)
            L.hintShown(hint.index)
        }

        let screen = anchorScreen
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        state.maxHeight = floor(visible.height * 0.75)
        height = min(height, state.maxHeight)
        place()
        state.shown()
        panel.makeKeyAndOrderFront(nil)
        startMonitors()
        onVisibilityChange(true)
        state.scroll(to: focus)
    }

    func hide() {
        guard panel.isVisible else { return }
        stopMonitors()
        panel.orderOut(nil)
        model.cancelPin(from: .panel)
        state.confirmingQuitAeroSpace = false
        onVisibilityChange(false)
    }

    // MARK: Placement

    private var anchorFrame: NSRect? {
        guard let anchor, let window = anchor.window else { return nil }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    private var anchorScreen: NSScreen? { anchor?.window?.screen ?? NSScreen.main }

    /// The Panel's frame: 4 pt below the status button, right-aligned to it and kept on the screen.
    static func frame(anchor: NSRect?, screen: NSRect, height: CGFloat, width: CGFloat = DS.Width.panel) -> NSRect {
        let anchor = anchor ?? NSRect(x: screen.maxX - 8, y: screen.maxY, width: 0, height: 0)
        let top = min(anchor.minY - 4, screen.maxY)
        let height = min(height, screen.height)
        var x = anchor.maxX - width
        x = min(max(x, screen.minX + 4), screen.maxX - width - 4)
        let y = max(top - height, screen.minY)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func place() {
        let visible = anchorScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = Self.frame(anchor: anchorFrame, screen: visible, height: height)
        top = frame.maxY
        panel.setFrame(frame, display: true)
    }

    private func resize(to newHeight: CGFloat) {
        let newHeight = ceil(min(max(newHeight, 120), state.maxHeight))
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

    private var canUndoArrangement: Bool {
        guard let name = model.focused?.name, let modes = model.modes, model.integrated else { return false }
        return modes.canUndo(name)
    }

    private func command(_ key: String) -> Bool {
        switch key {
        case "o": state.perform(.showWindow(nil))
        case ",": state.perform(.showWindow(.general))
        case "r": state.perform(.reload)
        case "q": state.perform(.quit)
        case "z": model.feedback.performUndo()
        default: return false
        }
        return true
    }

    private func escape() {
        if model.pinRequest?.origin == .panel {
            model.resolvePin(nil)
        } else if state.confirmingQuitAeroSpace {
            state.confirmingQuitAeroSpace = false
        } else {
            hide()
        }
    }

    private func startMonitors() {
        stopMonitors()
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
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
