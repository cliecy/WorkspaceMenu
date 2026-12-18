import AppKit

/// A brief, click-through confirmation for shortcut actions, shown on the display under the pointer.
@MainActor
final class Hud {
    static let shared = Hud()
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?
    /// Increments on every show, so a fade that started for an older message never hides a newer one.
    private var generation = 0

    func show(_ message: String, symbol: String, failed: Bool = false) {
        guard !message.isEmpty else { return }
        let panel = self.panel ?? make()
        self.panel = panel
        guard let effect = panel.contentView as? NSVisualEffectView,
            let stack = effect.subviews.first as? NSStackView,
            let image = stack.arrangedSubviews.first as? NSImageView,
            let label = stack.arrangedSubviews.last as? NSTextField
        else { return }
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image.contentTintColor = failed ? .systemOrange : .labelColor
        label.stringValue = message
        let size = NSSize(width: min(520, max(200, label.intrinsicContentSize.width + 72)), height: 52)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + frame.height * 0.12,
                                  width: size.width, height: size.height), display: true)
        }
        // Animating to full opacity replaces a fade that may still be running for the previous message.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hide?.cancel()
        generation += 1
        let shown = generation
        let work = DispatchWorkItem { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard self?.generation == shown else { return }
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel?.animator().alphaValue = 0 },
                                                     completionHandler: {
                                                         MainActor.assumeIsolated {
                                                             if self?.generation == shown { panel?.orderOut(nil) }
                                                         }
                                                     })
            }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 52),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        let image = NSImageView()
        image.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [image, label])
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: effect.leadingAnchor, constant: 18),
        ])
        panel.contentView = effect
        return panel
    }
}
