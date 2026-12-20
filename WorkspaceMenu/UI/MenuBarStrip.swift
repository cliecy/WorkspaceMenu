import AppKit

// The menu bar Strip (spec §3.1). It is drawn in AppKit with the label colour of the menu bar's own
// appearance: a logo with a state badge, then one glyph-labelled group of workspaces per display in physical
// order. Each workspace with windows shows its number and up to `icons` app icons (2 by default, 0 to 3 in
// Settings), then "+n" for the other apps. Every number is the same width and every icon too, so the width
// depends only on the workspaces shown and how many apps each has, up to that cap. When it does not fit it
// steps down: first numbers only, then compact (each display's current number and a dot for every other
// workspace with windows).

/// What a click on part of the Strip reaches.
enum StripTarget: Equatable {
    case workspace(String)
    case panel
}

/// What a click on the Strip should do. Every click opens or closes the Panel and never switches
/// workspaces; a click on a workspace selects it in the Panel (only selects: it neither shows nor goes).
enum StripClick: Equatable {
    case togglePanel(select: String?)
}

/// The Strip's forms, widest first.
enum StripForm: Equatable, CaseIterable {
    /// Every workspace with windows, each display's current one and, if asked, the empty ones, with app icons.
    case full
    /// The same workspaces as numbers only.
    case numbers
    /// Each display's current workspace and one dot per other workspace with windows.
    case compact
}

/// Plain values the Strip draws, read from the model once per render. Kept separate from the model so the
/// layout and the form choice can be tested.
struct StripContent: Equatable {
    enum Logo: Equatable { case normal, paused, connecting, needsAccess }

    struct Space: Equatable {
        var name: String
        var state: WorkspacePill.State
        var apps: [String] = []
        /// The apps whose icons are drawn, by pid, at most `StripContent.icons`.
        var iconPids: [Int32] = []
        /// Apps beyond those, shown as "+n".
        var moreApps = 0
        /// "Workspace 6 · Built-in Retina Display · Claude, Safari".
        var tooltip: String = ""
    }

    struct Group: Equatable {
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
    var showEmpty = false
    var currentOnly = false
    /// App icons per workspace in the full form, 0 to 3.
    var icons = 0
    /// "WorkspaceMenu, workspace 6 focused".
    var accessibilityLabel: String = ""
}

/// One drawn part of the Strip, with its place, click target and tooltip.
struct StripItem {
    enum Kind {
        case logo
        case keyChip(String)
        case glyph(String)
        case pill(StripContent.Space)
        case divider
        /// Other workspaces with windows in the compact form, drawn as dots.
        case dots(Int)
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
    /// How much room the full form must leave before the Strip goes back to it.
    static let hysteresis: CGFloat = 24
    /// The most room the Strip takes in the menu bar, whatever the display.
    static let maxWidth: CGFloat = 460

    let image: NSImage
    let items: [StripItem]
    let width: CGFloat
    let form: StripForm
    let accessibilityLabel: String

    var targets: [(NSRect, StripTarget)] { items.compactMap { item in item.target.map { (item.rect, $0) } } }
    var tooltips: [(NSRect, String)] { items.compactMap { item in item.tooltip.map { (item.rect, $0) } } }
    var accessibilityItems: [(NSRect, String, StripTarget)] {
        items.compactMap { item in
            guard let label = item.accessibility ?? item.tooltip, let target = item.target else { return nil }
            return (item.rect, label, target)
        }
    }

    init(content: StripContent, appearance: NSAppearance, form: StripForm, icons: [Int32: NSImage] = [:]) {
        let items = Self.layout(content, form: form)
        self.items = items
        self.form = form
        width = ceil(items.last.map { $0.x + $0.width } ?? 0)
        accessibilityLabel = content.accessibilityLabel
        let logo = content.logo
        image = NSImage(size: NSSize(width: max(width, 1), height: Self.height), flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                for item in items { Self.draw(item, logo: logo, icons: icons, form: form) }
            }
            return true
        }
        image.accessibilityDescription = content.accessibilityLabel
    }

    // MARK: Fit

    static func measure(_ content: StripContent, form: StripForm) -> CGFloat {
        layout(content, form: form).last.map { ceil($0.x + $0.width) } ?? 0
    }

    /// The width the Strip may use: at most `maxWidth`, and on a display with a notch what fits to its right.
    @MainActor
    static func budget(for screen: NSScreen?) -> CGFloat {
        let notch = screen?.auxiliaryTopRightArea.map { $0.width - 160 } ?? .infinity
        return min(maxWidth, notch)
    }

    /// The widest form that fits. A form wider than the current one must leave 24 pt to spare, so the Strip
    /// does not flip back and forth at the edge.
    static func form(budget: CGFloat, current: StripForm, measure: (StripForm) -> CGFloat) -> StripForm {
        let order = StripForm.allCases
        let currentIndex = order.firstIndex(of: current) ?? 0
        for (index, form) in order.enumerated() where form != .compact {
            let spare = index < currentIndex ? hysteresis : 0
            if measure(form) <= budget - spare { return form }
        }
        return .compact
    }

    /// What a click does: left, right and control-click all toggle the Panel. On a workspace, the Panel opens
    /// with that workspace selected. Nothing in the menu bar (strip or Panel) switches workspaces or moves focus;
    /// switching is for shortcuts and mouse buttons.
    static func click(_ target: StripTarget?, secondary: Bool) -> StripClick {
        if case .workspace(let name)? = target { return .togglePanel(select: name) }
        return .togglePanel(select: nil)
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
            let pids = workspace.pids.filter { seen.insert($0).inserted }
            let drawn = Array(pids.filter { model.icons[$0] != nil }.prefix(content.icons))
            return StripContent.Space(name: workspace.name, state: state, apps: workspace.apps, iconPids: drawn,
                                      moreApps: drawn.isEmpty ? 0 : pids.count - drawn.count,
                                      tooltip: parts.joined(separator: " · "))
        }
        for display in displays {
            let spaces = model.spaces(on: display)
            placed.formUnion(spaces.map(\.name))
            content.groups.append(StripContent.Group(display: display.name, glyph: display.glyph,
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
            content.groups.append(StripContent.Group(display: name, glyph: "display",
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
    /// The logo with room for its badge; the same width in every state.
    static let logoWidth: CGFloat = 26
    static let maxDots = 5
    /// App icons in the full form: this size, overlapping by `iconOverlap`.
    static let iconSize: CGFloat = 15
    static let iconOverlap: CGFloat = 2

    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let markFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let badgeFont = NSFont.systemFont(ofSize: 10, weight: .heavy)

    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func dotsWidth(_ count: Int) -> CGFloat {
        let shown = CGFloat(min(count, maxDots))
        return shown * 4 + max(0, shown - 1) * 2 + 6
    }

    /// The parts of the Strip in a form, placed left to right.
    static func layout(_ content: StripContent, form: StripForm) -> [StripItem] {
        var items: [StripItem] = []
        var x: CGFloat = 0
        func add(_ item: StripItem, before: CGFloat = gap) {
            var item = item
            if !items.isEmpty { x += before }
            item.x = x
            x += item.width
            items.append(item)
        }

        add(StripItem(kind: .logo, width: logoWidth, target: .panel, tooltip: content.status))
        if let mode = content.keyMode {
            add(StripItem(kind: .keyChip(mode), width: 6 + 13 + 3 + textWidth(mode, markFont) + 6, target: .panel,
                          tooltip: L.keysExplanation(mode), accessibility: L.keys(mode)))
        }

        var firstGroup = true
        for group in content.groups {
            let groupItems = parts(group, content: content, form: form)
            guard !groupItems.isEmpty else { continue }
            if !firstGroup { add(StripItem(kind: .divider, width: 1), before: 6) }
            add(StripItem(kind: .glyph(group.glyph), width: 14, tooltip: group.display, accessibility: group.display),
                before: 6)
            firstGroup = false
            for item in groupItems { add(item) }
        }
        return items
    }

    /// The "+n" after the icons.
    static func moreText(_ count: Int) -> String { "+\(count)" }

    /// A workspace's width: the number, then in the full form its icons and "+n".
    static func pillWidth(_ space: StripContent.Space, form: StripForm) -> CGFloat {
        guard form == .full, !space.iconPids.isEmpty else { return pillWidth }
        let icons = CGFloat(space.iconPids.count)
        var width = pillWidth + icons * iconSize - (icons - 1) * iconOverlap + 3
        if space.moreApps > 0 { width += 2 + textWidth(moreText(space.moreApps), markFont) }
        return width
    }

    private static func pill(_ space: StripContent.Space, form: StripForm) -> StripItem {
        StripItem(kind: .pill(space), width: pillWidth(space, form: form), target: .workspace(space.name),
                  tooltip: space.tooltip)
    }

    /// The numbers (and in the compact form the dots) of one display.
    private static func parts(_ group: StripContent.Group, content: StripContent, form: StripForm) -> [StripItem] {
        let current = group.spaces.filter { $0.state == .focused || $0.state == .shown }
        let pill = { (space: StripContent.Space) in Self.pill(space, form: form) }
        if content.currentOnly { return current.map(pill) }
        switch form {
        case .full, .numbers:
            return group.spaces.filter { $0.state != .empty || content.showEmpty }.map(pill)
        case .compact:
            var items = current.map(pill)
            let others = group.spaces.filter { $0.state == .occupied }
            if !others.isEmpty {
                items.append(StripItem(kind: .dots(others.count), width: dotsWidth(others.count), target: .panel,
                                       tooltip: L.alsoOn(group.display, names: others.map(\.name))))
            }
            return items
        }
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

    /// The label font, shrunk so two wide characters still fit the fixed pill.
    private static func font(for name: String) -> NSFont {
        let width = textWidth(name, labelFont)
        guard width > pillWidth - 4 else { return labelFont }
        return NSFont.monospacedDigitSystemFont(ofSize: max(8, 11 * (pillWidth - 4) / width), weight: .semibold)
    }

    private static func draw(_ item: StripItem, logo: StripContent.Logo, icons: [Int32: NSImage], form: StripForm) {
        let label = NSColor.labelColor
        let rect = item.rect
        let pillRect = NSRect(x: rect.minX, y: (height - pillHeight) / 2, width: rect.width, height: pillHeight)
        switch item.kind {
        case .logo:
            let symbolRect = NSRect(x: rect.minX, y: rect.minY, width: 20, height: rect.height)
            let badgeRect = NSRect(x: rect.minX + 17, y: rect.minY + 1, width: 9, height: 10)
            let color = logo == .connecting ? label.withAlphaComponent(0.35) : label
            if let image = symbol("paperplane.fill", size: 13, color: color) { drawCentered(image, in: symbolRect) }
            switch logo {
            case .normal: break
            case .paused:
                if let image = symbol("pause.fill", size: 7, weight: .bold, color: label) { drawCentered(image, in: badgeRect) }
            case .connecting:
                drawText("…", font: markFont, color: label.withAlphaComponent(0.6), centeredIn: badgeRect)
            case .needsAccess:
                drawText("!", font: badgeFont, color: DS.NS.warn, centeredIn: badgeRect)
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
        case .pill(let space):
            drawPill(space, in: pillRect, icons: form == .full ? icons : [:])
        case .dots(let count):
            label.withAlphaComponent(0.6).setFill()
            for index in 0..<min(count, maxDots) {
                let dot = NSRect(x: rect.minX + 3 + CGFloat(index) * 6, y: rect.midY - 2, width: 4, height: 4)
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }

    /// A workspace: the number in its fixed pill, then any icons and "+n". Focused: the number is knocked
    /// out of a solid pill and the whole unit gets a faint background. Shown on another display: an outline
    /// around the whole unit.
    private static func drawPill(_ space: StripContent.Space, in unit: NSRect, icons: [Int32: NSImage]) {
        let label = NSColor.labelColor
        let images = space.iconPids.compactMap { icons[$0] }
        let rect = NSRect(x: unit.minX, y: unit.minY, width: pillWidth, height: unit.height)
        let path = NSBezierPath(roundedRect: rect, xRadius: pillRadius, yRadius: pillRadius)
        let name = L.stripName(space.name)
        if !images.isEmpty {
            if space.state == .focused {
                label.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: unit, xRadius: pillRadius, yRadius: pillRadius).fill()
            }
            var x = rect.maxX + 1
            for image in images {
                image.draw(in: NSRect(x: x, y: unit.midY - iconSize / 2, width: iconSize, height: iconSize),
                           from: .zero, operation: .sourceOver, fraction: space.state == .empty ? 0.45 : 1)
                x += iconSize - iconOverlap
            }
            if space.moreApps > 0 {
                let more = moreText(space.moreApps)
                drawText(more, font: markFont, color: label.withAlphaComponent(0.7),
                         centeredIn: NSRect(x: x + iconOverlap + 2, y: unit.minY, width: textWidth(more, markFont),
                                            height: unit.height))
            }
        }
        let font = font(for: name)
        switch space.state {
        case .focused:
            // Knocked out: a solid pill with the name cut out of it.
            label.setFill()
            path.fill()
            if let context = NSGraphicsContext.current {
                let previous = context.compositingOperation
                context.compositingOperation = .destinationOut
                drawText(name, font: font, color: .black, centeredIn: rect)
                context.compositingOperation = previous
            }
        case .shown:
            let inset = NSBezierPath(roundedRect: (images.isEmpty ? rect : unit).insetBy(dx: 0.5, dy: 0.5),
                                     xRadius: pillRadius - 0.5,
                                     yRadius: pillRadius - 0.5)
            label.setStroke()
            inset.lineWidth = 1
            inset.stroke()
            drawText(name, font: font, color: label, centeredIn: rect)
        case .occupied:
            drawText(name, font: font, color: label, centeredIn: rect)
        case .empty:
            drawText(name, font: font, color: label.withAlphaComponent(0.45), centeredIn: rect)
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

/// Renders the Strip into the status button: picks the form, sets the image, tooltips and accessibility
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
    private(set) var form = StripForm.full
    /// The compact form held for one screen configuration after the Strip was found hidden.
    private var heldCompact: String?
    private var tooltips: [NSString] = []
    private var occlusionCheck: DispatchWorkItem?
    private var lastRenderKey: RenderKey?

    private struct RenderKey: Equatable {
        var content: StripContent
        var form: StripForm
        var dark: Bool
    }

    init(model: AppModel) {
        self.model = model
    }

    private static var screenKey: String {
        NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: ";")
    }

    func render(button: NSStatusBarButton) {
        let budget = MenuBarStrip.budget(for: button.window?.screen ?? NSScreen.main)
        let content = MenuBarStrip.content(model)
        var form = MenuBarStrip.form(budget: budget, current: self.form) { MenuBarStrip.measure(content, form: $0) }
        if heldCompact == Self.screenKey { form = .compact }
        self.form = form
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = RenderKey(content: content, form: form, dark: dark)
        if key == lastRenderKey, strip != nil { return }
        lastRenderKey = key
        let strip = MenuBarStrip(content: content, appearance: button.effectiveAppearance, form: form,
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
            StripElement.make(label: label, frame: Self.frame(rect, offset: offset, in: button), parent: button) {
                [weak self] in
                guard let self else { return }
                self.handle(MenuBarStrip.click(target, secondary: false))
            }
        })
        if UserDefaults.standard.bool(forKey: Self.debugStatusKey) {
            let rightInset = button.window.flatMap { window in window.screen.map { $0.frame.maxX - window.frame.maxX } } ?? -1
            let status = "screens=\(NSScreen.screens.count) workspaces=\(model.spaces.count) form=\(form) "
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
        return MenuBarStrip.click(target(at: point, in: button), secondary: secondary)
    }

    /// After the screens change, checks once whether the Strip is still visible. If the menu bar hid it,
    /// holds the compact form for this screen configuration.
    func screenParametersChanged(button: NSStatusBarButton) {
        occlusionCheck?.cancel()
        let work = DispatchWorkItem { [weak self, weak button] in
            MainActor.assumeIsolated {
                guard let self, let button, let window = button.window else { return }
                if window.occlusionState.contains(.visible) {
                    if self.heldCompact != Self.screenKey { self.heldCompact = nil }
                } else {
                    self.heldCompact = Self.screenKey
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
