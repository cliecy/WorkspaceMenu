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

/// A small panel beside System Settings with WorkspaceMenu's icon. Before macOS 27.3 the user drags it into the
/// Accessibility list. The 27.3 list takes no drops, so the user drags it into the app picker that + opens.
@MainActor
final class PermissionGuide {
    static let shared = PermissionGuide()

    private var panel: NSPanel?
    private var label: NSTextField?
    /// Increments on every show, so a placement retry for an older show never moves the panel.
    private var generation = 0

    func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        label?.stringValue = Permission.protectionOverride
            ? tr("1. Click + below the list (then Choose App… if a menu opens).\n2. Drag this icon into the window that opens, then click Add.\n3. Choose Override System Protections, confirm each item and enter your password. Tiling has to reach every app's windows.",
                 "1. 点击列表下方的 +（如弹出菜单，再选「选取App…」）。\n2. 把这个图标拖进打开的窗口，然后点「添加」。\n3. 选择「覆盖系统保护」，逐项确认并输入密码。平铺需要控制所有 App 的窗口。")
            : tr("Drag this icon into the Accessibility list, then turn WorkspaceMenu on.",
                 "把这个图标拖进「辅助功能」列表，然后打开 WorkspaceMenu 的开关。")
        panel.setContentSize(panel.contentView?.fittingSize ?? panel.frame.size)
        generation += 1
        place(panel, generation: generation, attempts: 10)
        panel.orderFrontRegardless()
    }

    func close() {
        panel?.orderOut(nil)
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
        let icon = AppIconDragView()
        icon.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.toolTip = tr("Drag into the list in System Settings", "拖进系统设置里的列表")
        icon.setAccessibilityLabel("WorkspaceMenu")
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = .systemFont(ofSize: 13)
        label.preferredMaxLayoutWidth = 320
        let stack = NSStackView(views: [icon, label])
        stack.spacing = DS.Space.l
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            label.widthAnchor.constraint(equalToConstant: 320),
        ])
        panel.contentView = stack
        self.label = label
        return panel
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
