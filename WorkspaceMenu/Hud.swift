import AppKit

/// A brief, click-through heads-up for shortcut actions and for feedback while no WorkspaceMenu surface is
/// open (spec §2.7). It sits under the pointer, 12% up from the bottom of that screen, shows for 1.6 s, or for 6 s if it
/// needs more than one line, and fades over 0.2 s. It never shows Undo and never captures ⌘Z.
@MainActor
final class Hud {
    static let shared = Hud()
    nonisolated static let visible: TimeInterval = 1.6
    static let fade: TimeInterval = 0.2
    nonisolated static let maxWidth: CGFloat = 640

    /// The room a text needs that doesn't fit on one line between the margins, beside the icon. Nil if it does.
    nonisolated static func wrapped(_ message: String) -> CGSize? {
        let text = NSAttributedString(string: message, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        let room = maxWidth - 2 * DS.Space.xl - 20 - DS.Space.m
        if ceil(text.size().width) + 4 <= room { return nil }
        let box = text.boundingRect(with: CGSize(width: room - 4, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
        return CGSize(width: ceil(box.width) + 4, height: ceil(box.height))
    }

    nonisolated static func duration(_ message: String) -> TimeInterval { wrapped(message) == nil ? visible : 6 }

    private var panel: NSPanel?
    private var image: NSImageView?
    private var label: NSTextField?
    /// "⌥T" in a key cap and what it does, after the text; hidden for other messages.
    private var keyCap: NSTextField?
    private var keyLabel: NSTextField?
    private var stack: NSStackView?
    private var hide: DispatchWorkItem?
    /// Increments on every show, so a fade that started for an older message never hides a newer one.
    private var generation = 0

    func show(_ message: String, symbol: String, failed: Bool = false, icon: NSImage? = nil,
              key: FeedbackCenter.KeyAction? = nil, duration: TimeInterval? = nil) {
        guard !message.isEmpty, let (panel, size) = fill(message, symbol: symbol, failed: failed, icon: icon, key: key) else { return }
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
                             userInfo: [.announcement: key.map { message + ". " + $0.key + " " + $0.label } ?? message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hide?.cancel()
        generation += 1
        let shown = generation
        let work = DispatchWorkItem { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard self?.generation == shown else { return }
                let reduce = DS.Motion.reduceMotion
                NSAnimationContext.runAnimationGroup({ $0.duration = reduce ? 0 : Self.fade; panel?.animator().alphaValue = 0 },
                                                     completionHandler: {
                                                         MainActor.assumeIsolated {
                                                             if self?.generation == shown { panel?.orderOut(nil) }
                                                         }
                                                     })
            }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (duration ?? (key == nil ? Self.duration(message) : Self.visible)), execute: work)
    }

    /// The panel with this message in it, and the size it needs, without showing it.
    func fill(_ message: String, symbol: String, failed: Bool = false, icon: NSImage? = nil,
              key: FeedbackCenter.KeyAction? = nil) -> (panel: NSPanel, size: NSSize)? {
        let panel = self.panel ?? make()
        self.panel = panel
        guard let image, let label, let keyCap, let keyLabel, let stack else { return nil }
        if let icon {
            image.image = icon
            image.contentTintColor = nil
        } else {
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image.contentTintColor = failed ? DS.NS.warn : .labelColor
        }
        let wrapped = key == nil ? Self.wrapped(message) : nil
        label.maximumNumberOfLines = wrapped == nil ? 1 : 0
        label.lineBreakMode = wrapped == nil ? .byTruncatingTail : .byWordWrapping
        label.preferredMaxLayoutWidth = wrapped?.width ?? 0
        label.stringValue = message
        keyCap.stringValue = " \(key?.key ?? "") "
        keyLabel.stringValue = key?.label ?? ""
        keyCap.isHidden = key == nil
        keyLabel.isHidden = key == nil
        stack.layoutSubtreeIfNeeded()
        return (panel, NSSize(width: min(Self.maxWidth, max(180, stack.fittingSize.width + 2 * DS.Space.xl)),
                              height: wrapped.map { $0.height + 2 * DS.Space.l } ?? 44))
    }

    /// A panel above other windows that never takes focus or clicks.
    static func clickThroughPanel(_ size: NSSize) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }

    private func make() -> NSPanel {
        let panel = Self.clickThroughPanel(NSSize(width: 220, height: 44))
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = DS.Radius.card
        effect.layer?.masksToBounds = true
        let image = NSImageView()
        image.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        image.imageScaling = .scaleProportionallyUpOrDown
        image.setContentHuggingPriority(.required, for: .horizontal)
        image.widthAnchor.constraint(lessThanOrEqualToConstant: 20).isActive = true
        image.heightAnchor.constraint(lessThanOrEqualToConstant: 20).isActive = true
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        let keyCap = NSTextField(labelWithString: "")
        keyCap.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        keyCap.textColor = .secondaryLabelColor
        keyCap.wantsLayer = true
        keyCap.drawsBackground = true
        keyCap.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1)
        keyCap.layer?.cornerRadius = DS.Radius.keyCap
        keyCap.layer?.masksToBounds = true
        keyCap.setContentHuggingPriority(.required, for: .horizontal)
        keyCap.setContentCompressionResistancePriority(.required, for: .horizontal)
        let keyLabel = NSTextField(labelWithString: "")
        keyLabel.font = .systemFont(ofSize: 13, weight: .regular)
        keyLabel.textColor = .secondaryLabelColor
        keyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = NSStackView(views: [image, label, keyCap, keyLabel])
        stack.spacing = DS.Space.m
        stack.setCustomSpacing(DS.Space.l, after: label)
        stack.setCustomSpacing(DS.Space.xs, after: keyCap)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: effect.leadingAnchor, constant: DS.Space.xl),
        ])
        panel.contentView = effect
        self.image = image
        self.label = label
        self.keyCap = keyCap
        self.keyLabel = keyLabel
        self.stack = stack
        return panel
    }
}
