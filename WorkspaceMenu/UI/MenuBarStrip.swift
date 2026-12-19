import AppKit

// The menu bar Strip (spec §3.1). It is drawn in AppKit with the label colour of the menu bar's own
// appearance: a logo with state marks, one glyph-labelled group of workspace pills per display in physical
// order, and the behaviour tag. When space runs out it steps through levels L0–L4 instead of scaling or
// shortening names. The level is recomputed from measurements on every render; there are no timers.

/// What a click on part of the Strip reaches.
enum StripTarget: Equatable {
    case workspace(String)
    case fullscreen(UInt64)
    case panel(PanelFocus?)
}

/// What a click on the Strip should do.
enum StripClick: Equatable {
    case select(String)
    case fullscreen(UInt64)
    case togglePanel(PanelFocus?)
}

/// Plain values the Strip draws, read from the model once per render. Kept separate from the model so the
/// layout and the level choice can be tested.
struct StripContent {
    enum Logo: Equatable { case normal, paused, connecting, needsAccess }

    struct Space {
        var name: String
        var state: WorkspacePill.State
        var icons: [NSImage] = []
        var apps: [String] = []
        /// "Workspace 6 · Built-in Retina Display · Claude, Safari · Auto-tile".
        var tooltip: String = ""
        var fullscreenID: UInt64?
    }

    struct Group {
        var display: String
        var glyph: String
        var spaces: [Space]
    }

    var logo: Logo = .normal
    /// The logo tooltip: the status sentence.
    var status: String = ""
    /// The AeroSpace binding mode when it is not main.
    var keyMode: String?
    var groups: [Group] = []
    /// The focused workspace's effective behaviour, when the tag shows.
    var tag: WindowMode?
    var density: Density = .full
    var showEmpty = false
    /// "WorkspaceMenu, workspace 6 focused, Auto-tile".
    var accessibilityLabel: String = ""
}

/// One drawn part of the Strip, with its place, click target and tooltip.
struct StripItem {
    enum Kind {
        case logo
        /// "Paused", "…" or "!" after the logo.
        case logoMark(String)
        case keyChip(String)
        case glyph(String)
        case pill(StripContent.Space, icons: Int, extra: Int)
        case divider
        case tag(WindowMode, glyphOnly: Bool)
        case count(Int)
    }

    var kind: Kind
    var x: CGFloat = 0
    var width: CGFloat
    var target: StripTarget?
    var tooltip: String?
    var accessibility: String?

    var rect: NSRect { NSRect(x: x, y: 0, width: width, height: MenuBarStrip.height) }
}

struct MenuBarStrip {
    static let height: CGFloat = 22
    static let maxLevel = 4
    /// How much room a lower level must leave before the Strip steps back down.
    static let hysteresis: CGFloat = 24

    let image: NSImage
    let items: [StripItem]
    let width: CGFloat
    let level: Int
    let accessibilityLabel: String

    var targets: [(NSRect, StripTarget)] { items.compactMap { item in item.target.map { (item.rect, $0) } } }
    var tooltips: [(NSRect, String)] { items.compactMap { item in item.tooltip.map { (item.rect, $0) } } }
    var accessibilityItems: [(NSRect, String, StripTarget)] {
        items.compactMap { item in
            guard let label = item.accessibility ?? item.tooltip, let target = item.target else { return nil }
            return (item.rect, label, target)
        }
    }

    @MainActor
    init(model: AppModel, appearance: NSAppearance, budget: CGFloat, level: Int) {
        self.init(content: Self.content(model), appearance: appearance, level: level)
    }

    init(content: StripContent, appearance: NSAppearance, level: Int) {
        let items = Self.layout(content, level: level)
        self.items = items
        self.level = level
        width = ceil(items.last.map { $0.x + $0.width } ?? 0)
        accessibilityLabel = content.accessibilityLabel
        let logo = content.logo
        image = NSImage(size: NSSize(width: max(width, 1), height: Self.height), flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                for item in items { Self.draw(item, logo: logo) }
            }
            return true
        }
        image.accessibilityDescription = content.accessibilityLabel
    }

    // MARK: Fit

    @MainActor
    static func measure(model: AppModel, level: Int) -> CGFloat { measure(content(model), level: level) }

    static func measure(_ content: StripContent, level: Int) -> CGFloat {
        layout(content, level: level).last.map { ceil($0.x + $0.width) } ?? 0
    }

    /// The width the Strip may use: the chosen width, and on a display with a notch what fits to its right.
    @MainActor
    static func budget(for screen: NSScreen?, width: Int) -> CGFloat {
        let notch = screen?.auxiliaryTopRightArea.map { $0.width - 160 } ?? .infinity
        return min(CGFloat(width), notch)
    }

    @MainActor
    static func level(model: AppModel, budget: CGFloat, current: Int) -> Int {
        let content = content(model)
        return level(budget: budget, current: current) { measure(content, level: $0) }
    }

    /// The lowest level that fits the budget. From the current level the Strip only steps down while the
    /// lower level leaves 24 pt to spare, so it does not flip back and forth at the edge.
    static func level(budget: CGFloat, current: Int, measure: (Int) -> CGFloat) -> Int {
        let current = min(max(current, 0), maxLevel)
        let lowest = (0...maxLevel).first { measure($0) <= budget } ?? maxLevel
        guard lowest < current else { return lowest }
        var level = current
        while level > lowest, measure(level - 1) <= budget - hysteresis { level -= 1 }
        return level
    }

    /// The level to hold after a screen change left the Strip hidden.
    static func occludedLevel(_ level: Int) -> Int { min(maxLevel, max(level + 1, 3)) }

    /// What a click does. Pills switch when the number click is set to switch; everything else, and every
    /// right-click or control-click, toggles the Panel.
    static func click(_ target: StripTarget?, secondary: Bool, numberClick: NumberClick) -> StripClick {
        if secondary { return .togglePanel(nil) }
        switch target {
        case .fullscreen(let id)?:
            return numberClick == .switchWorkspace ? .fullscreen(id) : .togglePanel(nil)
        case .workspace(let name)?:
            return numberClick == .switchWorkspace ? .select(name) : .togglePanel(nil)
        case .panel(let focus)?:
            return .togglePanel(focus)
        case nil:
            return .togglePanel(nil)
        }
    }

    // MARK: Content

    @MainActor
    static func content(_ model: AppModel) -> StripContent {
        var content = StripContent()
        content.status = model.liveStatus
        if model.integrated && (!model.axTrusted || model.problem == .accessibility) {
            content.logo = .needsAccess
        } else {
            switch model.connection {
            case .online: content.logo = .normal
            case .paused: content.logo = .paused
            case .connecting, .offline: content.logo = .connecting
            }
        }
        content.keyMode = model.keyMode == "main" || model.keyMode.isEmpty ? nil : model.keyMode
        content.density = model.density
        content.showEmpty = model.showEmpty

        let displays = model.displays.filter(\.connected)
        var placed: Set<SwitchTarget> = []
        func space(_ workspace: Workspace, display: String) -> StripContent.Space {
            let state: WorkspacePill.State = workspace.focus ? .focused : workspace.visible ? .shown
                : workspace.apps.isEmpty ? .empty : .occupied
            if case .fullscreen(let full) = workspace.kind {
                return StripContent.Space(name: "⛶", state: state, icons: workspace.pids.compactMap { model.icons[$0] },
                                          apps: workspace.apps, tooltip: full.label + " · " + display, fullscreenID: full.windowId)
            }
            var parts = [L.workspace(workspace.name), display]
            if !workspace.apps.isEmpty { parts.append(workspace.apps.joined(separator: ", ")) }
            if let mode = model.mode(of: workspace.name) { parts.append(mode.title) }
            var seen: Set<Int32> = []
            let icons = workspace.pids.filter { seen.insert($0).inserted }.compactMap { model.icons[$0] }
            return StripContent.Space(name: workspace.name, state: state, icons: icons, apps: workspace.apps,
                                      tooltip: parts.joined(separator: " · "))
        }
        for display in displays {
            let spaces = model.entries(on: display)
            placed.formUnion(spaces.map(\.target))
            content.groups.append(StripContent.Group(display: display.name, glyph: display.glyph,
                                                     spaces: spaces.map { space($0, display: display.name) }))
        }
        // Workspaces on a screen the display list does not know yet, so nothing goes missing.
        var orphans: [String: [Workspace]] = [:]
        var order: [String] = []
        for workspace in model.entries where !placed.contains(workspace.target) {
            if orphans[workspace.display] == nil { order.append(workspace.display) }
            orphans[workspace.display, default: []].append(workspace)
        }
        for name in order {
            content.groups.append(StripContent.Group(display: name, glyph: "display",
                                                     spaces: (orphans[name] ?? []).map { space($0, display: name) }))
        }

        let focused = model.focused
        if model.integrated, model.showModeTag, let focused, let mode = model.mode(of: focused.name) {
            content.tag = mode
        }
        if let full = model.focusedFullscreen {
            content.accessibilityLabel = "WorkspaceMenu, " + full.label
        } else if let focused {
            content.accessibilityLabel = model.mode(of: focused.name).map {
                tr("WorkspaceMenu, workspace \(focused.name) focused, \($0.title)",
                   "WorkspaceMenu，当前工作区 \(focused.name)，\($0.title)")
            } ?? tr("WorkspaceMenu, workspace \(focused.name) focused", "WorkspaceMenu，当前工作区 \(focused.name)")
        } else {
            content.accessibilityLabel = "WorkspaceMenu, " + content.status
        }
        return content
    }

    // MARK: Layout

    static let pillHeight: CGFloat = 18
    static let pillRadius: CGFloat = 5
    static let gap: CGFloat = 4
    static let iconSize: CGFloat = 14
    static let maxIcons = 3

    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let markFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let warnFont = NSFont.systemFont(ofSize: 11, weight: .bold)
    static let extraFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)

    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func pillWidth(_ name: String, icons: Int, extra: Int) -> CGFloat {
        var width = textWidth(L.shortName(name), labelFont) + 10
        if icons > 0 { width += 2 + CGFloat(icons) * iconSize + CGFloat(icons - 1) }
        if extra > 0 { width += 2 + textWidth("+\(extra)", extraFont) }
        return max(pillHeight, width)
    }

    /// The parts of the Strip at a level, placed left to right.
    static func layout(_ content: StripContent, level: Int) -> [StripItem] {
        var items: [StripItem] = []
        var x: CGFloat = 0
        func add(_ item: StripItem, before: CGFloat = gap) {
            var item = item
            if !items.isEmpty { x += before }
            item.x = x
            x += item.width
            items.append(item)
        }

        add(StripItem(kind: .logo, width: 22, target: .panel(nil), tooltip: content.status))
        switch content.logo {
        case .normal: break
        case .paused:
            add(StripItem(kind: .logoMark(L.paused), width: textWidth(L.paused, markFont) + 2, target: .panel(nil),
                          tooltip: content.status), before: 0)
        case .connecting:
            add(StripItem(kind: .logoMark("…"), width: textWidth("…", markFont) + 2, target: .panel(nil),
                          tooltip: content.status), before: 0)
        case .needsAccess:
            add(StripItem(kind: .logoMark("!"), width: textWidth("!", warnFont) + 4, target: .panel(.attention),
                          tooltip: content.status), before: 0)
        }
        if let mode = content.keyMode {
            add(StripItem(kind: .keyChip(mode), width: 6 + 13 + 3 + textWidth(mode, markFont) + 6, target: .panel(nil),
                          tooltip: L.keysExplanation(mode), accessibility: L.keys(mode)))
        }

        var firstGroup = true
        for group in content.groups {
            let groupItems = pills(group, content: content, level: level)
            guard !groupItems.isEmpty else { continue }
            if firstGroup {
                add(StripItem(kind: .glyph(group.glyph), width: 14, tooltip: group.display, accessibility: group.display),
                    before: 6)
            } else {
                add(StripItem(kind: .divider, width: 1), before: 6)
                add(StripItem(kind: .glyph(group.glyph), width: 14, tooltip: group.display, accessibility: group.display),
                    before: 6)
            }
            firstGroup = false
            for item in groupItems { add(item) }
        }

        if let mode = content.tag {
            let glyphOnly = level >= 3
            let width = glyphOnly ? 22 : 6 + 12 + 3 + textWidth(mode.shortTitle, markFont) + 7
            add(StripItem(kind: .tag(mode, glyphOnly: glyphOnly), width: width, target: .panel(.thisWorkspace),
                          tooltip: L.tagTooltip(mode)), before: 6)
        }
        return items
    }

    /// The pills of one display at a level.
    private static func pills(_ group: StripContent.Group, content: StripContent, level: Int) -> [StripItem] {
        func pill(_ space: StripContent.Space) -> StripItem {
            let iconsAllowed: Bool
            switch level {
            case 0: iconsAllowed = content.density == .full
            case 1: iconsAllowed = content.density == .full && (space.state == .focused || space.state == .shown)
            default: iconsAllowed = false
            }
            let count = iconsAllowed ? min(maxIcons, space.icons.count) : 0
            let extra = iconsAllowed ? max(0, space.icons.count - maxIcons) : 0
            return StripItem(kind: .pill(space, icons: count, extra: extra),
                             width: pillWidth(space.name, icons: count, extra: extra),
                             target: space.fullscreenID.map(StripTarget.fullscreen) ?? .workspace(space.name), tooltip: space.tooltip)
        }

        if level >= 4 {
            let shown = group.spaces.filter { $0.state == .focused || $0.state == .shown }
            let others = group.spaces.filter { $0.state == .occupied }
            var items = shown.map(pill)
            if !others.isEmpty {
                let text = "+\(others.count)"
                items.append(StripItem(kind: .count(others.count), width: max(pillHeight, textWidth(text, labelFont) + 10),
                                       target: .panel(nil),
                                       tooltip: L.alsoOn(group.display, names: others.map { $0.fullscreenID == nil ? $0.name : $0.tooltip })))
            }
            return items
        }
        let visible = group.spaces.filter { space in
            if content.density == .current { return space.state == .focused || space.state == .shown }
            if space.state != .empty { return true }
            return level < 3 && content.showEmpty
        }
        return visible.map(pill)
    }

    // MARK: Drawing (inside the menu bar appearance)

    private static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }

    private static func drawCentered(_ image: NSImage, in rect: NSRect) {
        let size = image.size
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
    }

    private static func drawText(_ text: String, font: NSFont, color: NSColor, centeredIn rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + 0.5),
                                withAttributes: attributes)
    }

    private static func draw(_ item: StripItem, logo: StripContent.Logo) {
        let label = NSColor.labelColor
        let rect = item.rect
        let pillRect = NSRect(x: rect.minX, y: (height - pillHeight) / 2, width: rect.width, height: pillHeight)
        switch item.kind {
        case .logo:
            let color = logo == .connecting ? label.withAlphaComponent(0.35) : label
            if let image = symbol("paperplane.fill", size: 13, color: color) { drawCentered(image, in: rect) }
        case .logoMark(let text):
            switch logo {
            case .needsAccess: drawText(text, font: warnFont, color: DS.NS.warn, centeredIn: rect)
            case .connecting: drawText(text, font: markFont, color: label.withAlphaComponent(0.55), centeredIn: rect)
            default: drawText(text, font: markFont, color: label, centeredIn: rect)
            }
        case .keyChip(let mode):
            let chip = NSRect(x: rect.minX, y: (height - 16) / 2, width: rect.width, height: 16)
            label.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: chip, xRadius: 8, yRadius: 8).fill()
            if let image = symbol("keyboard", size: 10, color: label) {
                drawCentered(image, in: NSRect(x: chip.minX + 6, y: chip.minY, width: 13, height: chip.height))
            }
            drawText(mode, font: markFont, color: label,
                     centeredIn: NSRect(x: chip.minX + 22, y: chip.minY, width: chip.width - 28, height: chip.height))
        case .glyph(let name):
            if let image = symbol(name, size: 11, color: label.withAlphaComponent(0.55)) { drawCentered(image, in: rect) }
        case .divider:
            label.withAlphaComponent(0.25).setFill()
            NSRect(x: rect.minX, y: (height - 12) / 2, width: 1, height: 12).fill()
        case .pill(let space, let icons, let extra):
            drawPill(space, icons: icons, extra: extra, in: pillRect)
        case .count(let count):
            label.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: pillRadius, yRadius: pillRadius).fill()
            drawText("+\(count)", font: labelFont, color: label.withAlphaComponent(0.8), centeredIn: pillRect)
        case .tag(let mode, let glyphOnly):
            let capsule = NSRect(x: rect.minX, y: (height - pillHeight) / 2, width: rect.width, height: pillHeight)
                .insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2)
            label.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
            if glyphOnly {
                if let image = symbol(mode.symbol, size: 10, weight: .semibold, color: label) { drawCentered(image, in: capsule) }
            } else {
                if let image = symbol(mode.symbol, size: 10, weight: .semibold, color: label) {
                    drawCentered(image, in: NSRect(x: capsule.minX + 5, y: capsule.minY, width: 13, height: capsule.height))
                }
                drawText(mode.shortTitle, font: markFont, color: label,
                         centeredIn: NSRect(x: capsule.minX + 20, y: capsule.minY, width: capsule.width - 26,
                                            height: capsule.height))
            }
        }
    }

    private static func drawPill(_ space: StripContent.Space, icons: Int, extra: Int, in rect: NSRect) {
        let label = NSColor.labelColor
        let path = NSBezierPath(roundedRect: rect, xRadius: pillRadius, yRadius: pillRadius)
        let name = L.shortName(space.name)
        let labelRect = NSRect(x: rect.minX + 5, y: rect.minY, width: textWidth(name, labelFont), height: rect.height)
        func drawLabel(_ color: NSColor) {
            if space.fullscreenID != nil, let glyph = symbol(FullscreenSpace.symbol, size: 10, weight: .semibold, color: color) {
                drawCentered(glyph, in: labelRect)
            } else {
                drawText(name, font: labelFont, color: color, centeredIn: labelRect)
            }
        }
        switch space.state {
        case .focused:
            // Knocked out: a solid pill with the name cut out of it.
            label.setFill()
            path.fill()
            if let context = NSGraphicsContext.current {
                let previous = context.compositingOperation
                context.compositingOperation = .destinationOut
                drawLabel(.black)
                context.compositingOperation = previous
            }
        case .shown:
            let inset = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: pillRadius - 0.5,
                                     yRadius: pillRadius - 0.5)
            label.setStroke()
            inset.lineWidth = 1
            inset.stroke()
            drawLabel(label)
        case .occupied:
            drawLabel(label)
        case .empty:
            drawText(name, font: labelFont, color: label.withAlphaComponent(0.45), centeredIn: labelRect)
        }
        var x = labelRect.maxX + 2
        for icon in space.icons.prefix(icons) {
            icon.draw(in: NSRect(x: x, y: rect.midY - iconSize / 2, width: iconSize, height: iconSize))
            x += iconSize + 1
        }
        if extra > 0 {
            let text = "+\(extra)"
            let color = space.state == .focused ? NSColor.white : label.withAlphaComponent(0.7)
            if space.state == .focused, let context = NSGraphicsContext.current {
                let previous = context.compositingOperation
                context.compositingOperation = .destinationOut
                drawText(text, font: extraFont, color: color,
                         centeredIn: NSRect(x: x + 1, y: rect.minY, width: textWidth(text, extraFont), height: rect.height))
                context.compositingOperation = previous
            } else {
                drawText(text, font: extraFont, color: color,
                         centeredIn: NSRect(x: x + 1, y: rect.minY, width: textWidth(text, extraFont), height: rect.height))
            }
        }
    }
}

// MARK: - Accessibility

/// One clickable part of the Strip as an accessibility button.
final class StripElement: NSAccessibilityElement {
    private var press: () -> Void = {}

    static func make(label: String, frame: NSRect, parent: NSView, press: @escaping () -> Void) -> StripElement {
        let element = StripElement()
        element.setAccessibilityRole(.button)
        element.setAccessibilityLabel(label)
        element.setAccessibilityParent(parent)
        element.setAccessibilityFrameInParentSpace(frame)
        element.press = press
        return element
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

// MARK: - The status item host

/// Renders the Strip into the status button: fits the level, sets the image, tooltips and accessibility
/// children, and turns clicks into actions. The app controller owns one and calls `render` whenever the
/// model changes, and `screenParametersChanged` from applicationDidChangeScreenParameters.
@MainActor
final class MenuBarStripHost {
    static let debugStatusKey = "workspaceMenu.debugStatusFile"

    let model: AppModel
    /// Runs a click or an accessibility press.
    var handle: (StripClick) -> Void = { _ in }
    /// Extra text for the debug status file, such as event counts.
    var debugExtra: () -> String = { "" }
    private(set) var strip: MenuBarStrip?
    private(set) var level = 0
    /// A level held for one screen configuration after the Strip was found hidden.
    private var held: (screens: String, level: Int)?
    private var tooltips: [NSString] = []
    private var occlusionCheck: DispatchWorkItem?
    private var lastRenderKey: RenderKey?

    private struct RenderKey: Equatable {
        struct SpaceKey: Equatable {
            var name: String
            var state: WorkspacePill.State
            var apps: [String]
            var tooltip: String
            var iconCount: Int
            var fullscreenID: UInt64?
        }
        struct GroupKey: Equatable {
            var display: String
            var glyph: String
            var spaces: [SpaceKey]
        }
        var logo: StripContent.Logo
        var status: String
        var keyMode: String?
        var groups: [GroupKey]
        var tag: WindowMode?
        var density: Density
        var showEmpty: Bool
        var level: Int
        var dark: Bool
    }

    init(model: AppModel) {
        self.model = model
    }

    private static var screenKey: String {
        NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: ";")
    }

    func render(button: NSStatusBarButton) {
        let budget = MenuBarStrip.budget(for: button.window?.screen ?? NSScreen.main, width: model.width)
        let content = MenuBarStrip.content(model)
        var level = MenuBarStrip.level(budget: budget, current: self.level) { MenuBarStrip.measure(content, level: $0) }
        if let held, held.screens == Self.screenKey { level = max(level, held.level) }
        self.level = level
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = RenderKey(
            logo: content.logo,
            status: content.status,
            keyMode: content.keyMode,
            groups: content.groups.map { group in
                RenderKey.GroupKey(display: group.display, glyph: group.glyph, spaces: group.spaces.map {
                    RenderKey.SpaceKey(name: $0.name, state: $0.state, apps: $0.apps, tooltip: $0.tooltip,
                                       iconCount: $0.icons.count, fullscreenID: $0.fullscreenID)
                })
            },
            tag: content.tag,
            density: content.density,
            showEmpty: content.showEmpty,
            level: level,
            dark: dark
        )
        if key == lastRenderKey, strip != nil { return }
        lastRenderKey = key
        let strip = MenuBarStrip(content: content, appearance: button.effectiveAppearance, level: level)
        self.strip = strip
        button.title = ""
        button.image = strip.image
        button.imagePosition = .imageOnly
        button.toolTip = nil
        button.removeAllToolTips()
        let offset = self.offset(of: strip, in: button)
        tooltips = strip.tooltips.map { $0.1 as NSString }
        for (index, (rect, _)) in strip.tooltips.enumerated() {
            button.addToolTip(button.bounds.intersection(Self.frame(rect, offset: offset, in: button)),
                              owner: tooltips[index], userData: nil)
        }
        button.setAccessibilityLabel(strip.accessibilityLabel)
        button.setAccessibilityChildren(strip.accessibilityItems.map { rect, label, target in
            StripElement.make(label: label, frame: Self.frame(rect, offset: offset, in: button), parent: button) {
                [weak self] in
                guard let self else { return }
                self.handle(MenuBarStrip.click(target, secondary: false, numberClick: self.model.numberClick))
            }
        })
        if UserDefaults.standard.bool(forKey: Self.debugStatusKey) {
            let rightInset = button.window.flatMap { window in window.screen.map { $0.frame.maxX - window.frame.maxX } } ?? -1
            let status = "screens=\(NSScreen.screens.count) workspaces=\(model.spaces.count) level=\(level) "
                + "width=\(strip.width) budget=\(budget) rightInset=\(rightInset) " + debugExtra()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenu-status.txt")
            try? status.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// The part of the Strip under a point in the button's coordinates.
    func target(at point: NSPoint, in button: NSStatusBarButton) -> StripTarget? {
        guard let strip else { return nil }
        let x = point.x - offset(of: strip, in: button)
        return strip.targets.first { $0.0.minX - 2 <= x && x < $0.0.maxX + 2 }?.1
    }

    /// Resolves the click location in button coordinates. On macOS 27, MenuBarAgent delivers status-item
    /// clicks via a synthetic one-shot event whose locationInWindow sits at the button's midpoint rather than
    /// the real pointer position. Prefer NSEvent.mouseLocation whenever it falls inside the button's screen
    /// rect, and fall back to event.locationInWindow for replicant windows or synthetic test events.
    static func clickPoint(eventLocation: NSPoint, mouseLocation: NSPoint, buttonScreenRect: NSRect?,
                           convertEvent: (NSPoint) -> NSPoint, convertScreen: (NSPoint) -> NSPoint) -> NSPoint {
        if let rect = buttonScreenRect, rect.width > 0, rect.height > 0,
           rect.insetBy(dx: -4, dy: -4).contains(mouseLocation) {
            return convertScreen(mouseLocation)
        }
        return convertEvent(eventLocation)
    }

    /// What the current click on the button does.
    func click(_ event: NSEvent, in button: NSStatusBarButton) -> StripClick {
        let secondary = event.type == .rightMouseUp || event.type == .rightMouseDown || event.modifierFlags.contains(.control)
        let screenRect = button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) }
        let point = Self.clickPoint(
            eventLocation: event.locationInWindow,
            mouseLocation: NSEvent.mouseLocation,
            buttonScreenRect: screenRect,
            convertEvent: { button.convert($0, from: nil) },
            convertScreen: { mouse in
                guard let window = button.window else { return button.convert(event.locationInWindow, from: nil) }
                return button.convert(window.convertPoint(fromScreen: mouse), from: nil)
            }
        )
        return MenuBarStrip.click(target(at: point, in: button), secondary: secondary, numberClick: model.numberClick)
    }

    /// After the screens change, checks once whether the Strip is still visible. If the menu bar hid it,
    /// holds a narrower level for this screen configuration.
    func screenParametersChanged(button: NSStatusBarButton) {
        occlusionCheck?.cancel()
        let work = DispatchWorkItem { [weak self, weak button] in
            MainActor.assumeIsolated {
                guard let self, let button, let window = button.window else { return }
                if window.occlusionState.contains(.visible) {
                    if self.held?.screens != Self.screenKey { self.held = nil }
                } else {
                    self.held = (Self.screenKey, MenuBarStrip.occludedLevel(self.level))
                    self.render(button: button)
                }
            }
        }
        occlusionCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func offset(of strip: MenuBarStrip, in button: NSStatusBarButton) -> CGFloat {
        (button.bounds.width - strip.width) / 2
    }

    private static func frame(_ rect: NSRect, offset: CGFloat, in button: NSStatusBarButton) -> NSRect {
        NSRect(x: rect.minX + offset, y: 0, width: rect.width, height: button.bounds.height)
    }
}
