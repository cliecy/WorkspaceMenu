import AppKit
import ApplicationServices

/// Whether WorkspaceMenu may move every app's windows.
///
/// macOS 27.3 moved this permission from Accessibility to System & App Protection Override, which can also be
/// limited to chosen apps. `AXIsProcessTrusted()` is already true when one app is allowed, but a tiling window
/// manager has to reach every app's windows, so the check asks for all of them.
enum Permission {
    static var trusted: Bool { AXIsProcessTrustedWithOptions(options(prompt: false)) }

    /// Puts WorkspaceMenu in the permission list. macOS 27.3 shows no dialog for this; the app only appears
    /// under "Recently Requested".
    static func request() { _ = AXIsProcessTrustedWithOptions(options(prompt: true)) }

    /// System Settings names the pane System & App Protection Override from macOS 27.3.
    static var protectionOverride: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    private static func options(prompt: Bool) -> CFDictionary {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        if let key = allApplications.key, let value = allApplications.value { options[key] = value }
        return options as CFDictionary
    }

    /// `kAXTrustedCheckOptionTargetBundleIdentifier` and `kAXTrustedCheckTargetAllApplications`, read at run time
    /// because they are missing from SDKs before macOS 27.3. Both are nil on earlier systems.
    private static let allApplications: (key: String?, value: String?) = {
        guard protectionOverride,
              let bundle = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString)
        else { return (nil, nil) }
        func constant(_ name: String) -> String? {
            guard let address = CFBundleGetDataPointerForName(bundle, name as CFString) else { return nil }
            return address.load(as: CFString.self) as String
        }
        return (constant("kAXTrustedCheckOptionTargetBundleIdentifier"), constant("kAXTrustedCheckTargetAllApplications"))
    }()
}

/// A permission the guide helps with: where it lives in System Settings, what to do there, and how to tell it is on.
enum GuidedPermission: Equatable {
    case accessibility
    /// Window pictures in the Panel.
    case screenRecording

    /// The privacy pane. From macOS 27.3 the Accessibility one opens System & App Protection Override.
    var pane: String {
        switch self {
        case .accessibility: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording: return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        }
    }

    /// Whether macOS allows it. Never asks the user.
    @MainActor var allowed: Bool {
        switch self {
        case .accessibility: return Permission.trusted
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        }
    }

    /// Screen Recording may only work after WorkspaceMenu starts again; Apple doesn't say when, so the guide offers it.
    var offersRestart: Bool { self == .screenRecording }

    /// What to do in the pane. Asking for the permission already puts WorkspaceMenu in the list, switched off, so
    /// turning it on comes first; from macOS 27.3 the Accessibility request only lists it under Recently Requested,
    /// so there it has to be added. Both panes add an app with + below the list, which opens a file picker; before
    /// macOS 27.3 the Accessibility list also takes a dropped app.
    static func steps(_ permission: GuidedPermission, protectionOverride: Bool) -> String {
        switch permission {
        case .accessibility where protectionOverride:
            return tr("1. Click + below the list (then Choose App… if a menu opens).\n2. Drag this icon into the window that opens, then click Add.\n3. Choose Override System Protections, confirm each item and enter your password. Tiling has to reach every app's windows.",
                      "1. 点击列表下方的 +（如弹出菜单，再选「选取App…」）。\n2. 把这个图标拖进打开的窗口，然后点「添加」。\n3. 选择「覆盖系统保护」，逐项确认并输入密码。平铺需要控制所有 App 的窗口。")
        case .accessibility:
            return tr("Turn WorkspaceMenu on in the Accessibility list. If it isn't there, drag this icon into the list and turn it on.",
                      "在「辅助功能」列表里打开 WorkspaceMenu 的开关。如果列表里没有，把这个图标拖进列表再打开开关。")
        case .screenRecording:
            return tr("1. If WorkspaceMenu is in the list, turn it on.\n2. If it isn't, click + below the list, drag this icon into the window that opens, click Open and turn it on.",
                      "1. 如果列表里有 WorkspaceMenu，打开它的开关。\n2. 如果没有，点击列表下方的 +，把这个图标拖进打开的窗口，点「打开」后打开开关。")
        }
    }

    /// After moving from another copy (a local build, an older release) its entry stays in the list and its switch can
    /// look on without working for this one. Only then does it need removing and adding again.
    static func oldEntry(_ permission: GuidedPermission) -> String {
        switch permission {
        case .accessibility:
            return tr("If its switch was already on but tiling doesn't work, select WorkspaceMenu, click − to remove it, then add it again.",
                      "如果开关本来就开着，平铺却不起作用，选中 WorkspaceMenu 点 − 删掉，再重新添加。")
        case .screenRecording:
            return tr("If its switch was already on but pictures don't show, select WorkspaceMenu, click − to remove it, then add it again with +.",
                      "如果开关本来就开着，却看不到画面，选中 WorkspaceMenu 点 − 删掉，再用 + 重新添加。")
        }
    }

    static var restartCaption: String {
        tr("If pictures don't show right after you turn it on, restart WorkspaceMenu. Windows go back to their workspaces.",
           "刚打开开关后如果看不到画面，请重新启动 WorkspaceMenu。窗口会回到原来的工作区。")
    }

    static var restartButton: String { tr("Restart WorkspaceMenu", "重新启动 WorkspaceMenu") }

    enum Row: Equatable {
        case text(String, secondary: Bool)
        case button(String)
    }

    /// What the guide shows beside the icon: the steps, the line about an old entry and, where it helps, a restart.
    func rows(protectionOverride: Bool) -> [Row] {
        var rows: [Row] = [.text(Self.steps(self, protectionOverride: protectionOverride), secondary: false),
                           .text(Self.oldEntry(self), secondary: true)]
        if offersRestart { rows += [.text(Self.restartCaption, secondary: true), .button(Self.restartButton)] }
        return rows
    }
}

/// A small panel beside System Settings with WorkspaceMenu's icon, which the user drags into the list or into the
/// app picker that + opens. One panel for every permission; it closes by itself when the permission is on, when
/// System Settings quits, or when the user no longer wants what needs it.
@MainActor
final class PermissionGuide {
    static let shared = PermissionGuide()

    private var panel: NSPanel?
    private(set) var shown: GuidedPermission?
    private var wanted: () -> Bool = { true }
    private var restart: (() -> Void)?
    private var timer: Timer?
    /// System Settings was seen running since the guide opened, so its quitting closes the guide.
    private var settingsSeen = false
    /// Increments on every show, so a placement retry for an older show never moves the panel.
    private var generation = 0

    /// `wanted` false closes the guide (pictures turned off); `restart` backs the restart button where there is one.
    func show(_ permission: GuidedPermission, wanted: @escaping () -> Bool = { true }, restart: (() -> Void)? = nil) {
        let panel = self.panel ?? make()
        self.panel = panel
        shown = permission
        self.wanted = wanted
        self.restart = restart
        settingsSeen = false
        panel.contentView = Self.content(for: permission, target: self, action: #selector(restartPressed))
        panel.setContentSize(panel.contentView?.fittingSize ?? panel.frame.size)
        generation += 1
        place(panel, generation: generation, attempts: 10)
        panel.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// Closes the guide, or only when it shows this permission.
    func close(_ permission: GuidedPermission? = nil) {
        guard permission == nil || permission == shown else { return }
        timer?.invalidate()
        timer = nil
        shown = nil
        panel?.orderOut(nil)
    }

    static func shouldClose(allowed: Bool, wanted: Bool, settingsRunning: Bool, settingsSeen: Bool) -> Bool {
        allowed || !wanted || (settingsSeen && !settingsRunning)
    }

    private func check() {
        guard let shown, panel?.isVisible == true else { return close() }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty
        settingsSeen = settingsSeen || running
        if Self.shouldClose(allowed: shown.allowed, wanted: wanted(), settingsRunning: running, settingsSeen: settingsSeen) {
            close()
        }
    }

    @objc private func restartPressed() {
        close()
        restart?()
    }

    /// Sits under System Settings, or beside it when there is no room below. System Settings opens
    /// asynchronously, so this retries for up to 3 s before settling at the bottom of the screen.
    private func place(_ panel: NSPanel, generation shown: Int, attempts: Int) {
        guard shown == generation, panel.isVisible || attempts == 10 else { return }
        let size = panel.frame.size
        guard let settings = settingsFrame(),
              let screen = NSScreen.screens.first(where: { $0.frame.intersects(settings) })?.visibleFrame
        else {
            if attempts > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.place(panel, generation: shown, attempts: attempts - 1)
                }
            }
            if attempts == 10 || attempts == 0, let screen = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 40))
            }
            return
        }
        let gap: CGFloat = 12
        var origin = NSPoint(x: settings.midX - size.width / 2, y: settings.minY - gap - size.height)
        if origin.y < screen.minY {
            origin.y = settings.minY
            origin.x = settings.maxX + gap + size.width <= screen.maxX ? settings.maxX + gap : settings.minX - gap - size.width
        }
        origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        panel.setFrameOrigin(origin)
    }

    /// The largest on-screen System Settings window, in AppKit coordinates. Window bounds need no permission.
    private func settingsFrame() -> NSRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .first?.processIdentifier,
            let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let rects = infos.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard let rect = rects.max(by: { $0.width * $0.height < $1.width * $1.height }),
              let primary = NSScreen.screens.first?.frame
        else { return nil }
        return NSRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 100),
                            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.title = "WorkspaceMenu"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    /// The icon to drag, the steps, the line about an old entry and, where it helps, a restart.
    static func content(for permission: GuidedPermission, target: AnyObject?, action: Selector?,
                        protectionOverride: Bool = Permission.protectionOverride) -> NSView {
        let icon = AppIconDragView()
        icon.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.toolTip = tr("Drag into the list in System Settings", "拖进系统设置里的列表")
        icon.setAccessibilityLabel("WorkspaceMenu")
        func text(_ string: String, secondary: Bool = false) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: string)
            label.font = .systemFont(ofSize: secondary ? 12 : 13)
            if secondary { label.textColor = .secondaryLabelColor }
            label.preferredMaxLayoutWidth = 320
            label.widthAnchor.constraint(equalToConstant: 320).isActive = true
            return label
        }
        let rows: [NSView] = permission.rows(protectionOverride: protectionOverride).map { row in
            switch row {
            case .text(let string, let secondary): return text(string, secondary: secondary)
            case .button(let title):
                let button = NSButton(title: title, target: target, action: action)
                button.bezelStyle = .rounded
                return button
            }
        }
        let column = NSStackView(views: rows)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = DS.Space.s
        let stack = NSStackView(views: [icon, column])
        stack.spacing = DS.Space.l
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            // A stack aligned on centre lines doesn't keep its top and bottom insets for views taller than the icon.
            column.topAnchor.constraint(greaterThanOrEqualTo: stack.topAnchor, constant: 12),
            column.bottomAnchor.constraint(lessThanOrEqualTo: stack.bottomAnchor, constant: -12),
        ])
        return stack
    }
}

/// The app icon as a drag source for WorkspaceMenu.app's file URL. A file dropped on an open panel gets selected.
private final class AppIconDragView: NSImageView, NSDraggingSource {
    /// The panel never becomes key, so the first press has to start the drag.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}
