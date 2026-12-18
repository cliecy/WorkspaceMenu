import AppKit

/// The same drawing and hit regions are used in the menu bar and in the appearance preview.
@MainActor
struct StatusStrip {
    static let launcher: CGFloat = 24
    static let badge: CGFloat = 26
    let layout: BarLayout
    let image: NSImage
    /// Left edge of the window mode badge, when the focused workspace has a mode.
    let badgeX: CGFloat?

    enum Target: Equatable { case workspace(String), mode }

    func target(at x: CGFloat) -> Target? {
        if let badgeX, x >= badgeX - 2, x < badgeX + Self.badge { return .mode }
        return layout.workspace(at: x - Self.launcher).map(Target.workspace)
    }

    init(_ model: OverviewModel) {
        let spaces = model.spaces.filter { model.density != .current || $0.visible }
        let icons = spaces.map { $0.pids.compactMap { model.icons[$0] } }
        let counts = icons.map { model.density == .full ? $0.count : 0 }
        let mode = model.focusMode
        layout = BarLayout(spaces: spaces, iconCounts: counts,
                           limit: CGFloat(model.width) - Self.launcher - (mode == nil ? 0 : Self.badge))
        badgeX = mode == nil ? nil : Self.launcher + layout.width + 4
        image = NSImage(size: NSSize(width: layout.width + Self.launcher + (mode == nil ? 0 : Self.badge), height: 22))
        image.lockFocus()
        defer { image.unlockFocus() }
        NSGraphicsContext.current?.imageInterpolation = .high
        model.logo.draw(in: NSRect(x: 0, y: 0, width: 22, height: 22))
        if model.mode != "main" {
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: NSRect(x: 15, y: 1, width: 6, height: 6)).fill()
        }
        let rects = layout.rects.map { $0.offsetBy(dx: Self.launcher, dy: 1) }
        var start = 0
        for i in spaces.indices {
            if i + 1 != spaces.count && spaces[i + 1].screen == spaces[i].screen { continue }
            let group = NSBezierPath(roundedRect: rects[start].union(rects[i]), xRadius: 6, yRadius: 6)
            NSColor(srgbRed: 0.058, green: 0.075, blue: 0.14, alpha: 0.81).setFill()
            group.fill()
            NSColor(white: 1, alpha: 0.16).setStroke()
            group.lineWidth = 0.5
            group.stroke()
            start = i + 1
        }

        for (i, space) in spaces.enumerated() {
            let rect = rects[i]
            let count = layout.counts[i]
            if space.visible || space.focus {
                let gradient = space.focus
                    ? NSGradient(starting: NSColor(srgbRed: 0.31, green: 0.45, blue: 1, alpha: 1),
                                 ending: NSColor(srgbRed: 0.23, green: 0.24, blue: 0.90, alpha: 1))
                    : NSGradient(starting: NSColor(srgbRed: 0.03, green: 0.59, blue: 0.54, alpha: 1),
                                 ending: NSColor(srgbRed: 0.01, green: 0.41, blue: 0.40, alpha: 1))
                let pill = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
                gradient?.draw(in: pill, angle: -60)
                NSColor(white: 1, alpha: 0.25).setStroke()
                pill.lineWidth = 0.5
                pill.stroke()
            }
            let labelWidth = rect.width - CGFloat(count) * BarLayout.iconWidth
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byClipping
            let text = String(space.name.prefix(2))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: space.focus ? .bold : .semibold),
                .foregroundColor: NSColor(white: 1, alpha: space.apps.isEmpty && !space.visible ? 0.6 : 1),
                .paragraphStyle: style,
            ]
            (text as NSString).draw(
                in: NSRect(x: rect.minX, y: 4, width: labelWidth, height: 14), withAttributes: attrs)
            for k in 0..<count {
                let x = rect.minX + labelWidth + CGFloat(k) * BarLayout.iconWidth - 1
                icons[i][k].draw(in: NSRect(x: x, y: 4, width: 14, height: 14))
            }
            if model.density == .full && space.apps.count > count {
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.maxX - 5, y: 2, width: 3, height: 3)).fill()
            }
        }

        // The mode badge is a separate control, so mode and workspace changes never share a click target.
        if let mode, let badgeX {
            let pill = NSBezierPath(roundedRect: NSRect(x: badgeX, y: 1, width: Self.badge - 4, height: 20),
                                    xRadius: 6, yRadius: 6)
            NSColor(srgbRed: 0.058, green: 0.075, blue: 0.14, alpha: 0.81).setFill()
            pill.fill()
            NSColor(white: 1, alpha: 0.16).setStroke()
            pill.lineWidth = 0.5
            pill.stroke()
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.title)?
                .withSymbolConfiguration(configuration) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: badgeX + (Self.badge - 4 - size.width) / 2, y: 11 - size.height / 2,
                                       width: size.width, height: size.height))
            }
        }
    }
}
