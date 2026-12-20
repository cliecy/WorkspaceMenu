import AppKit

// Tests for the menu bar unit: the Strip's three forms, layout and clicks, the Panel's body and problem row,
// the direction toggle, placement and which actions close it.

private func checkMenuBar(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MenuBarTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testMenuBar() {
    testStripFormChoice()
    testStripLayout()
    testStripClicks()
    testPanelBody()
    testPanelProblem()
    testDirectionToggle()
    testPanelNeverActivates()
    testPanelPlacement()
    testPanelOverview()
}

@MainActor
private func testPanelOverview() {
    // Drag payloads: a window carries a prefix, so a workspace named "12" is never read as a window.
    checkMenuBar(PanelDrag(text: PanelDrag.window(42).text) == .window(42), "A window drag round-trips")
    checkMenuBar(PanelDrag(text: "12") == .workspace("12") && PanelDrag(text: " web \n") == .workspace("web"),
                 "A workspace drag is its name")
    checkMenuBar(PanelDrag(text: "window:x") == nil && PanelDrag(text: "  ") == nil, "Bad payloads are ignored")

    // The owner-like arrangement: a landscape main display and a portrait one to its right, raised.
    let landscape = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let portrait = CGRect(x: 1920, y: -473, width: 1080, height: 1920)
    let width: CGFloat = 368
    let layout = Overview.boxes(frames: [("a", landscape), ("b", portrait)], chips: ["a": 6, "b": 5], width: width)
    checkMenuBar(layout.boxes.count == 2, "One box per display")
    let a = layout.boxes[0].rect, b = layout.boxes[1].rect
    checkMenuBar(a.minX == 0 && b.minX > a.maxX && b.maxX <= width, "Boxes keep their left-to-right order inside the width")
    checkMenuBar(a.width > a.height && b.height > b.width, "Landscape stays wide and portrait stays tall")
    checkMenuBar(b.minY == 0 && a.minY > 0, "The portrait display sits higher, as it really does")
    checkMenuBar(layout.boxes[0].columns >= 2 && layout.boxes[1].columns == 1, "Chips get columns by box width")
    checkMenuBar(layout.height >= max(a.maxY, b.maxY), "The overview is tall enough for every box")

    // A short box grows every box by the same factor rather than clipping its chips.
    let crowded = Overview.boxes(frames: [("a", landscape), ("b", portrait)], chips: ["a": 30, "b": 1], width: width)
    let grown = crowded.boxes[0].rect
    checkMenuBar(grown.width == a.width && grown.height > a.height, "A crowded box grows taller, not wider")
    checkMenuBar(crowded.height > layout.height, "The overview grows with it")
    checkMenuBar(Overview.boxes(frames: [], chips: [:], width: width).boxes.isEmpty, "No frames, no boxes")

    // The Settings preview is display only, and the Panel's fullscreen rows have no Go.
    checkMenuBar(StripPreview.action(for: .workspace("2")) == nil && StripPreview.action(for: .panel) == nil,
                 "Clicking the Settings → Menu bar preview does nothing")
    checkMenuBar(FullscreenEscapeBar.rowButtons(inPanel: true) == [.exit],
                 "The Panel's fullscreen row offers Exit fullscreen but no Go")
    checkMenuBar(FullscreenEscapeBar.rowButtons(inPanel: false) == [.go, .exit], "The main window keeps Go")

    // Float in Arrange by layout would focus the window first, so the Panel never offers it there.
    checkMenuBar(!PanelWindowActions.canFloat(mode: .onDemand),
                 "Arrange by layout: no Float in the Panel, not even on the focused workspace")
    checkMenuBar(PanelWindowActions.canFloat(mode: .automatic) && PanelWindowActions.canFloat(mode: .native)
                 && PanelWindowActions.canFloat(mode: nil),
                 "Auto-tile, Manual and the separate app float by window id anywhere")
}

@MainActor
private func testStripFormChoice() {
    let widths: [StripForm: CGFloat] = [.full: 300, .numbers: 200, .compact: 120]
    let measure = { (form: StripForm) in widths[form]! }
    checkMenuBar(MenuBarStrip.form(budget: 460, current: .full, measure: measure) == .full, "Full when it fits")
    checkMenuBar(MenuBarStrip.form(budget: 300, current: .full, measure: measure) == .full, "Full when it just fits")
    checkMenuBar(MenuBarStrip.form(budget: 299, current: .full, measure: measure) == .numbers, "Numbers only when it does not")
    checkMenuBar(MenuBarStrip.form(budget: 199, current: .full, measure: measure) == .compact, "Compact when numbers do not fit")
    // Hysteresis: a wider form comes back only with 24 pt to spare.
    checkMenuBar(MenuBarStrip.form(budget: 310, current: .compact, measure: measure) == .numbers,
                 "Do not go back to full without room to spare")
    checkMenuBar(MenuBarStrip.form(budget: 324, current: .compact, measure: measure) == .full, "Back to full with 24 pt to spare")
    checkMenuBar(MenuBarStrip.form(budget: 210, current: .compact, measure: measure) == .compact,
                 "Do not go back to numbers without room to spare")
    checkMenuBar(MenuBarStrip.form(budget: 310, current: .numbers, measure: measure) == .numbers,
                 "Numbers only stays without room to spare")
    checkMenuBar(MenuBarStrip.maxWidth == 460, "One fixed maximum, no width setting")
}

@MainActor
private func testStripLayout() {
    var content = StripContent()
    content.groups = [
        StripContent.Group(display: "Built-in Retina Display", glyph: "laptopcomputer", spaces: [
            StripContent.Space(name: "1", state: .focused, apps: ["Safari"], tooltip: "Workspace 1"),
            StripContent.Space(name: "2", state: .occupied, apps: ["Mail"]),
            StripContent.Space(name: "3", state: .empty),
        ]),
        StripContent.Group(display: "LG ULTRAFINE", glyph: "display", spaces: [
            StripContent.Space(name: "chat-room-long", state: .shown, apps: ["Slack"]),
            StripContent.Space(name: "5", state: .occupied, apps: ["Notes"]),
            StripContent.Space(name: "6", state: .occupied, apps: ["Music"]),
        ]),
    ]

    func pills(_ form: StripForm) -> [String] {
        MenuBarStrip.layout(content, form: form).compactMap { item in
            if case .pill(let space) = item.kind { return space.name }
            return nil
        }
    }
    func dots(_ form: StripForm) -> [(Int, String?, StripTarget?)] {
        MenuBarStrip.layout(content, form: form).compactMap { item in
            if case .dots(let n) = item.kind { return (n, item.tooltip, item.target) }
            return nil
        }
    }
    func kinds(_ form: StripForm) -> [StripItem.Kind] { MenuBarStrip.layout(content, form: form).map(\.kind) }

    checkMenuBar(pills(.full) == ["1", "2", "chat-room-long", "5", "6"], "Full hides empty workspaces by default")
    checkMenuBar(dots(.full).isEmpty, "Full has no dots")
    content.showEmpty = true
    checkMenuBar(pills(.full).contains("3"), "Show empty draws empty workspaces")
    checkMenuBar(!pills(.compact).contains("3"), "Compact never draws empty workspaces")
    content.showEmpty = false

    // Every number is the same width. Without icons, only the number of workspaces changes the width.
    let numbers = MenuBarStrip.layout(content, form: .full).filter { if case .pill = $0.kind { return true } else { return false } }
    checkMenuBar(numbers.allSatisfy { $0.width == MenuBarStrip.pillWidth }, "Every number is the same width")
    let before = MenuBarStrip.measure(content, form: .full)
    content.groups[0].spaces[1].apps = ["Mail", "Safari", "Notes", "Music", "Xcode"]
    checkMenuBar(MenuBarStrip.measure(content, form: .full) == before, "More windows do not change the width")
    // With icons, the width depends on apps only up to the cap: more apps just change the "+n".
    content.groups[0].spaces[1].iconPids = [1, 2]
    content.groups[0].spaces[1].moreApps = 3
    let withIcons = MenuBarStrip.measure(content, form: .full)
    checkMenuBar(withIcons > before, "Icons widen the full form")
    checkMenuBar(MenuBarStrip.measure(content, form: .numbers) == before, "Numbers only ignores the icons")
    content.groups[0].spaces[1].moreApps = 4
    checkMenuBar(MenuBarStrip.measure(content, form: .full) == withIcons, "+3 and +4 are the same width")
    content.groups[0].spaces[1].iconPids = []
    content.groups[0].spaces[1].moreApps = 0
    content.groups[0].spaces[2].state = .occupied
    checkMenuBar(MenuBarStrip.measure(content, form: .full) == before + MenuBarStrip.pillWidth + MenuBarStrip.gap,
                 "A workspace gaining its first window adds one number")
    content.groups[0].spaces[2].state = .empty
    checkMenuBar(L.stripName("chat-room-long") == "ch" && L.stripName("7") == "7", "Names shorten to 2 characters")

    // Compact: each display's current number and a dot per other workspace with windows.
    checkMenuBar(pills(.compact) == ["1", "chat-room-long"], "Compact keeps each display's current workspace")
    let compactDots = dots(.compact)
    checkMenuBar(compactDots.map(\.0) == [1, 2], "Compact counts the other workspaces with windows")
    checkMenuBar(compactDots[1].2 == .panel, "The dots open the Panel")
    checkMenuBar(compactDots[1].1 == L.alsoOn("LG ULTRAFINE", names: ["5", "6"]), "The dots' tooltip lists the names")
    checkMenuBar(MenuBarStrip.measure(content, form: .compact) < MenuBarStrip.measure(content, form: .full),
                 "Compact is narrower")
    checkMenuBar(MenuBarStrip.dotsWidth(9) == MenuBarStrip.dotsWidth(MenuBarStrip.maxDots), "At most 5 dots")

    // Current only.
    content.currentOnly = true
    checkMenuBar(pills(.full) == ["1", "chat-room-long"] && dots(.full).isEmpty && dots(.compact).isEmpty,
                 "Current only shows each display's current workspace and no dots")
    content.currentOnly = false

    let dividers = kinds(.full).filter { if case .divider = $0 { return true } else { return false } }.count
    let glyphs = kinds(.full).filter { if case .glyph = $0 { return true } else { return false } }.count
    checkMenuBar(dividers == 1 && glyphs == 2, "One glyph per display and a divider between displays")
    let items = MenuBarStrip.layout(content, form: .full)
    checkMenuBar(zip(items, items.dropFirst()).allSatisfy { $0.x + $0.width <= $1.x }, "Items are placed left to right")

    // The state is a badge on the logo, so the width never changes with it.
    let normal = MenuBarStrip.measure(content, form: .full)
    for logo in [StripContent.Logo.paused, .connecting, .needsAccess] {
        content.logo = logo
        checkMenuBar(MenuBarStrip.measure(content, form: .full) == normal, "A state badge keeps the width (\(logo))")
    }
    content.keyMode = "service"
    let marked = MenuBarStrip.layout(content, form: .full)
    checkMenuBar(marked.contains { item in
        if case .keyChip("service") = item.kind { return item.tooltip == L.keysExplanation("service") }
        return false
    }, "The key chip explains the key mode")

    // Drawing works in both appearances.
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        guard let appearance = NSAppearance(named: name) else { continue }
        for form in [StripForm.full, .compact] {
            let strip = MenuBarStrip(content: content, appearance: appearance, form: form)
            checkMenuBar(strip.width == MenuBarStrip.measure(content, form: form), "The image is as wide as measured")
            checkMenuBar(strip.image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil, "The strip draws")
            checkMenuBar(strip.accessibilityItems.contains { $0.2 == .workspace("1") }, "Each number is an accessibility item")
        }
    }
}

@MainActor
private func testStripClicks() {
    // Every click on the Strip opens or closes the Panel; a click on a workspace only selects it there.
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: false) == .togglePanel(select: "3"),
                 "A number opens the Panel with that workspace selected")
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: true) == .togglePanel(select: "3"),
                 "Right-click does the same as a left click")
    checkMenuBar(MenuBarStrip.click(.panel, secondary: false) == .togglePanel(select: nil)
                 && MenuBarStrip.click(.panel, secondary: true) == .togglePanel(select: nil), "The logo toggles the Panel")
    checkMenuBar(MenuBarStrip.click(nil, secondary: false) == .togglePanel(select: nil), "Anywhere else toggles the Panel")

    // Opening from a number selects the workspace and sends nothing to the engine: no workspace, no focus.
    let suite = "MenuBarTests.click.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    var actions: [AppAction] = []
    var commands: [[String]] = []
    model.perform = { actions.append($0) }
    model.runCommand = { args, done in commands.append(args); done(nil) }
    let state = PanelState()
    state.perform = { model.perform($0) }
    guard case .togglePanel(let select) = MenuBarStrip.click(.workspace("6"), secondary: false) else { return }
    state.shown(select: select)
    checkMenuBar(state.selected == "6" && state.showing == 1, "The Panel opens with workspace 6 selected")
    checkMenuBar(actions.isEmpty && commands.isEmpty, "Opening from the Strip neither looks nor goes")
    state.shown()
    checkMenuBar(state.selected == nil, "A plain opening shows the focused workspace")

    // Clicks inside the Panel only look; nothing there switches or focuses.
    for action in [PanelClicks.chip("6"), PanelClicks.window(in: "6")] {
        switch action {
        case .look("6"): break
        default: checkMenuBar(false, "A Panel click must only look")
        }
    }
    checkMenuBar(MenuPanelController.closedByThisClick(hiddenAt: 10, now: 10.2)
                 && !MenuPanelController.closedByThisClick(hiddenAt: 10, now: 11)
                 && !MenuPanelController.closedByThisClick(hiddenAt: nil, now: 10),
                 "A click whose mouse-down closed the Panel does not reopen it on mouse-up")
}

@MainActor
private func testPanelBody() {
    checkMenuBar(PanelBody.of(connection: .online, problem: .none, integrated: true, axTrusted: true) == .normal, "Online")
    checkMenuBar(PanelBody.of(connection: .paused, problem: .none, integrated: true, axTrusted: true) == .normal,
                 "Paused keeps the displays")
    checkMenuBar(PanelBody.of(connection: .connecting, problem: .none, integrated: true, axTrusted: true) == .connecting,
                 "Connecting")
    checkMenuBar(PanelBody.of(connection: .connecting, problem: .none, integrated: true, axTrusted: false) == .accessibility,
                 "Built-in tiling without permission")
    checkMenuBar(PanelBody.of(connection: .online, problem: .none, integrated: false, axTrusted: false) == .normal,
                 "The separate app does not need our permission")
    checkMenuBar(PanelBody.of(connection: .offline, problem: .aeroSpaceNotRunning, integrated: false, axTrusted: true)
                 == .notRunning, "AeroSpace not running")
    checkMenuBar(PanelBody.of(connection: .connecting, problem: .aeroSpaceNotInstalled, integrated: false, axTrusted: true)
                 == .notInstalled, "AeroSpace not installed")
    checkMenuBar(PanelBody.of(connection: .offline, problem: .cliMissing, integrated: false, axTrusted: true)
                 == .failed(.cliMissing), "CLI missing")
    checkMenuBar(PanelBody.of(connection: .offline, problem: .none, integrated: true, axTrusted: true)
                 == .failed(.unreadable), "Offline without a reason reads as unreadable")

    checkMenuBar(PanelState.leavesPanel(.showWindow(.general)) && PanelState.leavesPanel(.quit)
                 && PanelState.leavesPanel(.editRule(RuleDraft(appId: "a", appName: "A", title: nil, action: .float))),
                 "Opening the window or quitting closes the Panel")
    checkMenuBar(!PanelState.leavesPanel(.look("2")) && !PanelState.leavesPanel(.moveWindowById(7, to: "2"))
                 && !PanelState.leavesPanel(.toggleWindowFloating(7, workspace: "2"))
                 && !PanelState.leavesPanel(.setDefaultMode(.onDemand)),
                 "Looking, moving a window and changing behaviour keep the Panel open")
    checkMenuBar(!PanelState.leavesPanel(.reload)
                 && !PanelState.leavesPanel(.windowMode(.nextLayout, workspace: nil))
                 && PanelState.leavesPanel(.openConfigFile) && !PanelState.leavesPanel(.openConfigFile, configExists: false)
                 && !PanelState.leavesPanel(.revealConfigFile, configExists: false),
                 "Arranging keeps the Panel open")
}

@MainActor
private func testPanelProblem() {
    let suite = "MenuBarTests.problem.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .companion
    model.connection = .online
    model.problem = .none
    checkMenuBar(PanelProblem.of(model) == nil || {
        if case .attention = PanelProblem.of(model)! { return true } else { return false }
    }(), "Online shows no engine row")
    model.connection = .paused
    if case .body = PanelProblem.of(model) { checkMenuBar(false, "Paused is not an engine problem") }
    checkMenuBar(PanelProblem.of(model) == .paused, "Paused shows the Resume row")
    model.connection = .offline
    model.problem = .aeroSpaceNotRunning
    checkMenuBar(PanelProblem.of(model) == .body(.notRunning), "An engine problem comes first")
}

@MainActor
private func testPanelNeverActivates() {
    checkMenuBar(MenuPanelController.styleMask.contains(.nonactivatingPanel), "The Panel is a non-activating panel")
    // Opening and closing the Panel must not activate WorkspaceMenu or reactivate another app: either would change
    // native focus and run the engine's focus callbacks.
    let source = (try? String(contentsOfFile: "WorkspaceMenu/UI/MenuPanel.swift", encoding: .utf8)) ?? ""
    checkMenuBar(!source.isEmpty, "Read MenuPanel.swift")
    for call in ["NSApp.activate", ".activate(", "activateIgnoringOtherApps", "setActivationPolicy"] {
        checkMenuBar(!source.contains(call), "MenuPanel.swift never calls \(call)")
    }
}

private func testDirectionToggle() {
    typealias T = DirectionToggle
    checkMenuBar(T.look(integrated: true, mode: .automatic, rootLayout: "h_tiles", layout: nil)
                 == .shown(stacked: false, enabled: true), "Auto-tile side by side")
    checkMenuBar(T.look(integrated: true, mode: .automatic, rootLayout: "v_accordion", layout: nil)
                 == .shown(stacked: true, enabled: true), "Auto-tile stacked focus")
    checkMenuBar(T.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: LayoutSpec.builtIn.first { $0.id == "main-left" })
                 == .shown(stacked: false, enabled: true), "Main and stack flips to Main on top")
    checkMenuBar(T.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: LayoutSpec.builtIn.first { $0.id == "rows" })
                 == .shown(stacked: true, enabled: true), "Rows is stacked")
    checkMenuBar(T.look(integrated: true, mode: .onDemand, rootLayout: nil, layout: LayoutSpec.builtIn.first { $0.id == "grid" })
                 == .shown(stacked: false, enabled: true), "Grid flips in place now")
    checkMenuBar(T.look(integrated: true, mode: .native, rootLayout: nil, layout: nil) == .hidden, "Manual has no direction")
    checkMenuBar(T.look(integrated: false, mode: nil, rootLayout: nil, layout: nil) == .shown(stacked: nil, enabled: true),
                 "The separate AeroSpace app always offers the flip")
    checkMenuBar(LayoutSpec.flipped("h_tiles") == "v_tiles" && LayoutSpec.flipped("v_accordion") == "h_accordion",
                 "Root layouts flip and keep tiles or focus")
    checkMenuBar(LayoutSpec.counterpart("columns") == "rows" && LayoutSpec.counterpart("main-top") == "main-left"
                 && LayoutSpec.counterpart("grid") == nil && LayoutSpec.counterpart("centered") == nil,
                 "Layout direction pairs")
    checkMenuBar(LayoutSpec.builtIn.contains { $0.id == "main-top" } && LayoutSpec.reserved.contains("flip"),
                 "Main on top is built in and flip is reserved")
    let top = LayoutMath.slots(LayoutSpec.builtIn.first { $0.id == "main-top" }!, count: 3)
    checkMenuBar(top.count == 3 && top[0] == CGRect(x: 0, y: 0, width: 1, height: 0.6) && top[1].minY == 0.6
                 && top[1].maxX == top[2].minX, "Main on top: main above, the rest side by side below")
    checkMenuBar(ModeAction.parse(command: "arrange", action: "flip") == .flipOrientation && ModeAction.flipOrientation.key == "flip",
                 "arrange flip")
}

@MainActor
private func testPanelPlacement() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let button = NSRect(x: 1200, y: 875, width: 120, height: 24)
    let frame = MenuPanelController.frame(anchor: button, screen: screen, height: 500)
    checkMenuBar(frame.maxX == button.maxX && frame.maxY == button.minY - 4 && frame.width == DS.Width.panel,
                 "4 pt below the button, right-aligned to it")
    let edge = MenuPanelController.frame(anchor: NSRect(x: 100, y: 875, width: 80, height: 24), screen: screen, height: 500)
    checkMenuBar(edge.minX == 4, "Kept on the screen at the left edge")
    let right = MenuPanelController.frame(anchor: NSRect(x: 1430, y: 875, width: 40, height: 24), screen: screen, height: 500)
    checkMenuBar(right.maxX == screen.maxX - 4, "Kept on the screen at the right edge")
    let tall = MenuPanelController.frame(anchor: button, screen: screen, height: 5000)
    checkMenuBar(tall.minY >= screen.minY && tall.maxY <= screen.maxY - 4, "Never taller than the screen below the menu bar")

    // Two displays: a landscape main one and a portrait one to its right, raised. The status button lives on
    // the main display; macOS draws a copy in the portrait display's menu bar too.
    let main = PanelPlacement.Screen(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080),
                                     visible: NSRect(x: 0, y: 0, width: 1920, height: 1055))
    let portrait = PanelPlacement.Screen(frame: NSRect(x: 1920, y: -473, width: 1080, height: 1920),
                                         visible: NSRect(x: 1920, y: -473, width: 1080, height: 1895))
    let screens = [main, portrait]
    let home = NSRect(x: 1500, y: 1055, width: 200, height: 25)
    func place(_ click: NSPoint?) -> (NSRect, PanelPlacement.Screen?) {
        let placed = PanelPlacement.place(click: click, button: home, home: main, screens: screens)
        let visible = placed.screen?.visible ?? main.visible
        return (MenuPanelController.frame(anchor: placed.anchor, screen: visible, height: 700), placed.screen)
    }
    let onMain = place(NSPoint(x: 1600, y: 1070))
    checkMenuBar(onMain.1 == main && onMain.0.maxX == home.maxX && onMain.0.maxY == home.minY - 4,
                 "A click on the main display opens under the button there")
    let copy = PanelPlacement.replicant(of: home, home: main.frame, on: portrait.frame)
    checkMenuBar(copy.maxX == portrait.frame.maxX - (main.frame.maxX - home.maxX) && copy.maxY == portrait.frame.maxY,
                 "The copy keeps its distance from the right and top edges")
    let onPortrait = place(NSPoint(x: copy.midX, y: copy.midY))
    checkMenuBar(onPortrait.1 == portrait && onPortrait.0.maxX == copy.maxX && onPortrait.0.maxY == portrait.visible.maxY - 4,
                 "A click on the portrait display's copy opens under that copy, on that display")
    checkMenuBar(portrait.frame.contains(onPortrait.0) && onPortrait.0.height == 700, "700 pt fit on the portrait display")
    let elsewhere = place(NSPoint(x: 2100, y: 1440))
    checkMenuBar(elsewhere.1 == portrait && elsewhere.0.minX >= portrait.visible.minX + 4
                 && elsewhere.0.maxX <= portrait.visible.maxX - 4 && elsewhere.0.maxY == portrait.visible.maxY - 4,
                 "Off the copy, it opens under the pointer in that menu bar, kept on the display")
    let noClick = place(nil)
    checkMenuBar(noClick.1 == main && noClick.0.maxX == home.maxX, "Without a click (VoiceOver) it opens under the button")

    // The panel shortcut and mouse buttons: the display under the pointer, under its copy of the status item.
    func placeByPointer(_ pointer: NSPoint?) -> (NSRect, PanelPlacement.Screen?) {
        let placed = PanelPlacement.place(pointer: pointer, button: home, home: main, screens: screens)
        let visible = placed.screen?.visible ?? main.visible
        return (MenuPanelController.frame(anchor: placed.anchor, screen: visible, height: 700), placed.screen)
    }
    let keyOnPortrait = placeByPointer(NSPoint(x: 2400, y: 0))
    checkMenuBar(keyOnPortrait.1 == portrait && keyOnPortrait.0.maxX == copy.maxX
                 && keyOnPortrait.0.maxY == portrait.visible.maxY - 4 && portrait.visible.contains(keyOnPortrait.0),
                 "The panel shortcut with the pointer on the portrait display opens under that display's copy")
    let keyOnMain = placeByPointer(NSPoint(x: 300, y: 300))
    checkMenuBar(keyOnMain.1 == main && keyOnMain.0.maxX == home.maxX && keyOnMain.0.maxY == home.minY - 4,
                 "The panel shortcut with the pointer on the main display opens under the button")
    let keyNoPointer = placeByPointer(nil)
    checkMenuBar(keyNoPointer.1 == main && keyNoPointer.0.maxX == home.maxX,
                 "Without a pointer position (VoiceOver) the shortcut uses the button's display")
    let keyNoButton = PanelPlacement.place(pointer: NSPoint(x: 2400, y: 0), button: nil, home: nil, screens: screens)
    checkMenuBar(keyNoButton.screen == portrait, "Without a button frame it still picks the pointer's display")
    let small = PanelPlacement.Screen(frame: NSRect(x: -1280, y: 0, width: 1280, height: 720),
                                      visible: NSRect(x: -1280, y: 0, width: 1280, height: 695))
    let placedSmall = PanelPlacement.place(click: NSPoint(x: -600, y: 710), button: home, home: main, screens: screens + [small])
    let smallFrame = MenuPanelController.frame(anchor: placedSmall.anchor, screen: small.visible, height: 700)
    checkMenuBar(placedSmall.screen == small && small.visible.contains(smallFrame) && smallFrame.height == 691,
                 "On a small display the Panel is cut to fit below the menu bar")
}
