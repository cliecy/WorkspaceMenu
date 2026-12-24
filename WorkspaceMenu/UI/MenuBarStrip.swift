import AppKit

// The menu bar Strip (spec §3.1). It is drawn in AppKit with the label colour of the menu bar's own
// appearance: one group of workspaces per display in physical order, separated by a divider. Each workspace
// with windows shows its number and up to `icons` app icons (2 by default, 0 to 3 in Settings), stacked with
// the app last focused there on top, then "+n" for the other apps. Every number is the same width and every
// icon too, so the width depends only on the workspaces shown and how many apps each has, up to that cap.
// Screen width never overrides the user’s choice. A warning mark appears only when something needs fixing;
// paused or connecting dims the whole strip.

/// What a click on part of the Strip reaches.
enum StripTarget: Equatable {
    case workspace(String)
    case panel
}

/// What a click on the Strip should do. Every click opens or closes the Panel and never switches
/// workspaces; what it selects there neither shows nor goes.
enum StripClick: Equatable {
    case togglePanel(select: PanelSelection)
}

/// Settings → Menu bar: which workspace the Panel shows after a click on the Strip.
enum StripSelects: String, CaseIterable {
    /// The workspace visible on the display whose menu bar was clicked, wherever on the Strip the click landed.
    case display
    /// The workspace clicked; the focused one when the click was on none.
    case clicked

    var title: String {
        switch self {
        case .display: return tr("This display's workspace", "当前显示器的工作区")
        case .clicked: return tr("The workspace you click", "点到的工作区")
        }
    }
}

/// Plain values the Strip draws, read from the model once per render. Kept separate from the model so the
/// layout and the icon count can be tested.
struct StripContent: Equatable {
    /// normal; dimmed while paused or connecting; warning when Accessibility is missing or the engine is offline.
    enum Condition: Equatable { case normal, dimmed, warning }

    struct Space: Equatable {
        var name: String
        var state: WorkspacePill.State
        var apps: [String] = []
        /// The apps whose icons are drawn, by pid, at most `StripContent.icons`. The first is the app last
        /// focused on this workspace and is drawn on top.
        var iconPids: [Int32] = []
        /// Apps beyond those, shown as "+n".
        var moreApps = 0
        /// "Workspace 6 · Built-in Retina Display · Claude, Safari".
        var tooltip: String = ""
    }

    struct Group: Equatable {
        var display: String
        var spaces: [Space]
    }

    var condition: Condition = .normal
    /// The status sentence: the tooltip of the warning mark and of the empty strip.
    var status: String = ""
    /// The AeroSpace binding mode when it is not main.
    var keyMode: String?
    var groups: [Group] = []
    var showEmpty = false
    var currentOnly = false
    /// App icons per workspace, 0 to 3.
    var icons = 0
    /// "WorkspaceMenu, workspace 6 focused".
    var accessibilityLabel: String = ""
}

/// One drawn part of the Strip, with its place, click target and tooltip.
struct StripItem {
    enum Kind {
        case keyChip(String)
        case pill(StripContent.Space)
        case divider
        /// Something needs fixing; the Panel's problem row says what.
        case warning
        /// No workspace to show yet, so the strip stays clickable.
        case placeholder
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
    let image: NSImage
    let items: [StripItem]
    let width: CGFloat
    let accessibilityLabel: String

    var targets: [(NSRect, StripTarget)] { items.compactMap { item in item.target.map { (item.rect, $0) } } }
    var tooltips: [(NSRect, String)] { items.compactMap { item in item.tooltip.map { (item.rect, $0) } } }
    var accessibilityItems: [(NSRect, String, StripTarget)] {
        items.compactMap { item in
            guard let label = item.accessibility ?? item.tooltip, let target = item.target else { return nil }
            return (item.rect, label, target)
        }
    }

    init(content: StripContent, appearance: NSAppearance, icons: [Int32: NSImage] = [:]) {
        let items = Self.layout(content)
        self.items = items
        width = ceil(items.last.map { $0.x + $0.width } ?? 0)
        accessibilityLabel = content.accessibilityLabel
        let dimmed = content.condition == .dimmed
        image = NSImage(size: NSSize(width: max(width, 1), height: Self.height), flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                let context = NSGraphicsContext.current?.cgContext
                if dimmed {
                    context?.setAlpha(0.45)
                    context?.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                for item in items { Self.draw(item, icons: icons) }
                if dimmed { context?.endTransparencyLayer() }
            }
            return true
        }
        image.accessibilityDescription = content.accessibilityLabel
    }

    // MARK: Measurement

    static func measure(_ content: StripContent) -> CGFloat {
        layout(content).last.map { ceil($0.x + $0.width) } ?? 0
    }

    /// What a click does: left, right and control-click all toggle the Panel. It opens with the clicked display's
    /// workspace selected, or with the clicked workspace if the user chose that. Nothing in the menu bar (strip or
    /// Panel) switches workspaces or moves focus; switching is for shortcuts and mouse buttons.
    static func click(_ target: StripTarget?, secondary: Bool, selects: StripSelects) -> StripClick {
        switch selects {
        case .display: return .togglePanel(select: .display)
        case .clicked:
            if case .workspace(let name)? = target { return .togglePanel(select: .workspace(name)) }
            return .togglePanel(select: .focused)
        }
    }

    /// What VoiceOver says pressing a part of the Strip does. The label names the part, which with `.display` is
    /// not what the Panel selects.
    static func pressHelp(_ target: StripTarget, selects: StripSelects) -> String {
        switch (selects, target) {
        case (.display, _):
            return tr("Opens the panel with this display's workspace selected", "打开面板，选中当前显示器的工作区")
        case (.clicked, .workspace):
            return tr("Opens the panel with this workspace selected", "打开面板，选中这个工作区")
        case (.clicked, .panel):
            return tr("Opens the panel", "打开面板")
        }
    }

    // MARK: Content

    @MainActor
    static func content(_ model: AppModel) -> StripContent {
        var content = StripContent()
        content.status = model.liveStatus
        if model.integrated && (!model.axTrusted || model.problem == .accessibility) {
            content.condition = .warning
        } else {
            switch model.connection {
            case .online: content.condition = .normal
            case .paused, .connecting: content.condition = .dimmed
            case .offline: content.condition = .warning
            }
        }
        content.keyMode = model.keyMode == "main" || model.keyMode.isEmpty ? nil : model.keyMode
        content.showEmpty = model.showEmpty
        content.currentOnly = model.currentOnly
        content.icons = model.stripIcons

        let displays = model.displays.filter(\.connected)
        var placed: Set<String> = []
        func space(_ workspace: Workspace, display: String) -> StripContent.Space {
            let state: WorkspacePill.State = workspace.focus ? .focused : workspace.visible ? .shown
                : workspace.apps.isEmpty ? .empty : .occupied
            var parts = [L.workspace(workspace.name), display]
            if !workspace.apps.isEmpty { parts.append(workspace.apps.joined(separator: ", ")) }
            var seen: Set<Int32> = []
            var pids = workspace.pids.filter { seen.insert($0).inserted }
            if let recent = model.recentApps[workspace.name], let index = pids.firstIndex(of: recent) {
                pids.insert(pids.remove(at: index), at: 0)
            }
            let drawn = Array(pids.filter { model.icons[$0] != nil }.prefix(content.icons))
            return StripContent.Space(name: workspace.name, state: state, apps: workspace.apps, iconPids: drawn,
                                      moreApps: drawn.isEmpty ? 0 : pids.count - drawn.count,
                                      tooltip: parts.joined(separator: " · "))
        }
        for display in displays {
            let spaces = model.spaces(on: display)
            placed.formUnion(spaces.map(\.name))
            content.groups.append(StripContent.Group(display: display.name,
                                                     spaces: spaces.map { space($0, display: display.name) }))
        }
        // Workspaces on a screen the display list does not know yet, so nothing goes missing.
        var orphans: [String: [Workspace]] = [:]
        var order: [String] = []
        for workspace in model.spaces where !placed.contains(workspace.name) {
            if orphans[workspace.display] == nil { order.append(workspace.display) }
            orphans[workspace.display, default: []].append(workspace)
        }
        for name in order {
            content.groups.append(StripContent.Group(display: name,
                                                     spaces: (orphans[name] ?? []).map { space($0, display: name) }))
        }

        if let full = model.focusedFullscreen {
            content.accessibilityLabel = "WorkspaceMenu, " + full.label
        } else if let focused = model.focused {
            content.accessibilityLabel = tr("WorkspaceMenu, workspace \(focused.name) focused",
                                            "WorkspaceMenu，当前工作区 \(focused.name)")
        } else {
            content.accessibilityLabel = "WorkspaceMenu, " + content.status
        }
        return content
    }

    // MARK: Layout

    static let pillHeight: CGFloat = 18
    /// Every number is this wide, whatever its name.
    static let pillWidth: CGFloat = 20
    static let pillRadius: CGFloat = 5
    static let gap: CGFloat = 3
    /// Space on each side of a display divider, and before the warning mark.
    static let groupGap: CGFloat = 6
    /// The warning mark and the empty-strip symbol.
    static let markWidth: CGFloat = 18
    /// App icons: this size, each tucked `iconOverlap` under the one before, with an `iconRing` gap cut around it.
    static let iconSize: CGFloat = 16
    static let iconOverlap: CGFloat = 7
    static let iconRing: CGFloat = 1.25

    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let markFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func layout(_ content: StripContent) -> [StripItem] {
        var items: [StripItem] = []
        var x: CGFloat = 0
        func add(_ item: StripItem, before: CGFloat = gap) {
            var item = item
            if !items.isEmpty { x += before }
            item.x = x
            x += item.width
            items.append(item)
        }

        if let mode = content.keyMode {
            add(StripItem(kind: .keyChip(mode), width: 6 + 13 + 3 + textWidth(mode, markFont) + 6, target: .panel,
                          tooltip: L.keysExplanation(mode), accessibility: L.keys(mode)))
        }

        var groups = 0
        for group in content.groups {
            let groupItems = parts(group, content: content)
            guard !groupItems.isEmpty else { continue }
            if groups > 0 { add(StripItem(kind: .divider, width: 1), before: groupGap) }
            for (index, item) in groupItems.enumerated() { add(item, before: index == 0 ? groupGap : gap) }
            groups += 1
        }
        if content.condition == .warning {
            add(StripItem(kind: .warning, width: markWidth, target: .panel, tooltip: content.status), before: groupGap)
        } else if groups == 0 {
            add(StripItem(kind: .placeholder, width: markWidth, target: .panel, tooltip: content.status))
        }
        return items
    }

    /// The "+n" after the icons.
    static func moreText(_ count: Int) -> String { "+\(count)" }

    /// A workspace's width: the number, then its icons and "+n".
    static func pillWidth(_ space: StripContent.Space) -> CGFloat {
        guard !space.iconPids.isEmpty else { return pillWidth }
        let icons = CGFloat(space.iconPids.count)
        var width = pillWidth + icons * iconSize - (icons - 1) * iconOverlap + 3
        if space.moreApps > 0 { width += 2 + textWidth(moreText(space.moreApps), markFont) }
        return width
    }

    private static func pill(_ space: StripContent.Space) -> StripItem {
        StripItem(kind: .pill(space), width: pillWidth(space), target: .workspace(space.name),
                  tooltip: space.tooltip)
    }

    private static func parts(_ group: StripContent.Group, content: StripContent) -> [StripItem] {
        group.spaces.filter { space in
            if content.currentOnly { return space.state == .focused || space.state == .shown }
            return space.state != .empty || content.showEmpty
        }.map(pill)
    }

    // MARK: Drawing (inside the menu bar appearance)

    private static func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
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

    /// The label font, shrunk so two wide characters still fit the fixed pill.
    private static func font(for name: String, weight: NSFont.Weight) -> NSFont {
        let width = textWidth(name, labelFont)
        let size = width > pillWidth - 4 ? max(8, 11 * (pillWidth - 4) / width) : 11
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    private static func draw(_ item: StripItem, icons: [Int32: NSImage]) {
        let label = NSColor.labelColor
        let rect = item.rect
        let pillRect = NSRect(x: rect.minX, y: (height - pillHeight) / 2, width: rect.width, height: pillHeight)
        switch item.kind {
        case .warning:
            if let image = symbol("exclamationmark.triangle", size: 12, color: DS.NS.warn) { drawCentered(image, in: rect) }
        case .placeholder:
            if let image = symbol("square.grid.2x2", size: 12, color: label) { drawCentered(image, in: rect) }
        case .keyChip(let mode):
            let chip = NSRect(x: rect.minX, y: (height - 16) / 2, width: rect.width, height: 16)
            label.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: chip, xRadius: 8, yRadius: 8).fill()
            if let image = symbol("keyboard", size: 10, color: label) {
                drawCentered(image, in: NSRect(x: chip.minX + 6, y: chip.minY, width: 13, height: chip.height))
            }
            drawText(mode, font: markFont, color: label,
                     centeredIn: NSRect(x: chip.minX + 22, y: chip.minY, width: chip.width - 28, height: chip.height))
        case .divider:
            label.withAlphaComponent(0.25).setFill()
            NSRect(x: rect.minX, y: (height - 12) / 2, width: 1, height: 12).fill()
        case .pill(let space):
            drawPill(space, in: pillRect, icons: icons)
        }
    }

    /// A workspace as one tab: the number, then its icon stack and "+n". Focused: a filled tab and a bold
    /// number. Shown on another display: an outlined tab. Empty: a faint number.
    private static func drawPill(_ space: StripContent.Space, in unit: NSRect, icons: [Int32: NSImage]) {
        let label = NSColor.labelColor
        switch space.state {
        case .focused:
            label.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: unit, xRadius: pillRadius, yRadius: pillRadius).fill()
        case .shown:
            let outline = NSBezierPath(roundedRect: unit.insetBy(dx: 0.5, dy: 0.5), xRadius: pillRadius - 0.5,
                                       yRadius: pillRadius - 0.5)
            label.withAlphaComponent(0.45).setStroke()
            outline.lineWidth = 1
            outline.stroke()
        case .occupied, .empty: break
        }
        let number = NSRect(x: unit.minX, y: unit.minY, width: pillWidth, height: unit.height)
        let name = L.stripName(space.name)
        drawText(name, font: font(for: name, weight: space.state == .focused ? .bold : .semibold),
                 color: space.state == .empty ? label.withAlphaComponent(0.45) : label, centeredIn: number)

        let images = space.iconPids.compactMap { icons[$0] }
        guard !images.isEmpty else { return }
        drawStack(images, from: number.maxX, midY: unit.midY)
        if space.moreApps > 0 {
            let more = moreText(space.moreApps)
            let x = number.maxX + CGFloat(images.count) * (iconSize - iconOverlap) + iconOverlap + 2
            drawText(more, font: markFont, color: label.withAlphaComponent(0.7),
                     centeredIn: NSRect(x: x, y: unit.minY, width: textWidth(more, markFont), height: unit.height))
        }
    }

    /// App icons as layers: the first on top, each next one tucked under the one before. Drawn back to front,
    /// each icon first clears a thin ring in the ones behind it; the transparency layer keeps that cut off the tab.
    private static func drawStack(_ images: [NSImage], from x: CGFloat, midY: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        for (index, image) in images.enumerated().reversed() {
            let rect = NSRect(x: x + CGFloat(index) * (iconSize - iconOverlap), y: midY - iconSize / 2,
                              width: iconSize, height: iconSize)
            drawIcon(image, in: rect.insetBy(dx: -iconRing, dy: -iconRing), operation: .destinationOut)
            drawIcon(image, in: rect, operation: .sourceOver)
        }
        context.endTransparencyLayer()
    }

    /// An app icon without the transparent margin macOS leaves around its artwork, so icons fill their slot.
    private static func drawIcon(_ image: NSImage, in rect: NSRect, operation: NSCompositingOperation) {
        let size = image.size
        image.draw(in: rect, from: NSRect(x: size.width * 0.09, y: size.height * 0.09,
                                          width: size.width * 0.82, height: size.height * 0.82),
                   operation: operation, fraction: 1)
    }
}

// MARK: - Accessibility

/// One clickable part of the Strip as an accessibility button.
final class StripElement: NSAccessibilityElement {
    private var press: () -> Void = {}

    static func make(label: String, help: String, frame: NSRect, parent: NSView, press: @escaping () -> Void) -> StripElement {
        let element = StripElement()
        element.setAccessibilityRole(.button)
        element.setAccessibilityLabel(label)
        element.setAccessibilityHelp(help)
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

/// Renders the same strip as the settings preview and routes clicks to the panel.
@MainActor
final class MenuBarStripHost {
    static let debugStatusKey = "workspaceMenu.debugStatusFile"

    let model: AppModel
    /// Runs a click or an accessibility press.
    var handle: (StripClick) -> Void = { _ in }
    /// Extra text for the debug status file, such as event counts.
    var debugExtra: () -> String = { "" }
    private(set) var strip: MenuBarStrip?
    private var tooltips: [NSString] = []
    private var lastRenderKey: RenderKey?

    private struct RenderKey: Equatable {
        var content: StripContent
        var dark: Bool
        var selects: StripSelects
    }

    init(model: AppModel) {
        self.model = model
    }

    func render(button: NSStatusBarButton) {
        let content = MenuBarStrip.content(model)
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let selects = model.stripSelects
        let key = RenderKey(content: content, dark: dark, selects: selects)
        if key == lastRenderKey, strip != nil { return }
        lastRenderKey = key
        let strip = MenuBarStrip(content: content, appearance: button.effectiveAppearance,
                                 icons: model.icons)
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
            StripElement.make(label: label, help: MenuBarStrip.pressHelp(target, selects: selects),
                              frame: Self.frame(rect, offset: offset, in: button), parent: button) { [weak self] in
                guard let self else { return }
                self.handle(MenuBarStrip.click(target, secondary: false, selects: self.model.stripSelects))
            }
        })
        if UserDefaults.standard.bool(forKey: Self.debugStatusKey) {
            let rightInset = button.window.flatMap { window in window.screen.map { $0.frame.maxX - window.frame.maxX } } ?? -1
            let status = "screens=\(NSScreen.screens.count) workspaces=\(model.spaces.count) "
                + "width=\(strip.width) rightInset=\(rightInset) " + debugExtra()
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
        return MenuBarStrip.click(target(at: point, in: button), secondary: secondary, selects: model.stripSelects)
    }

    private func offset(of strip: MenuBarStrip, in button: NSStatusBarButton) -> CGFloat {
        (button.bounds.width - strip.width) / 2
    }

    private static func frame(_ rect: NSRect, offset: CGFloat, in button: NSStatusBarButton) -> NSRect {
        NSRect(x: rect.minX + offset, y: 0, width: rect.width, height: button.bounds.height)
    }
}
