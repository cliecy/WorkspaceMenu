import AppKit

// Tests for the menu bar unit: the Strip's layout and clicks, the Panel's body and problem row,
// the direction toggle, placement and which actions close it.

private func checkMenuBar(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MenuBarTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testMenuBar() {
    testStripLayout()
    testStripClicks()
    testPanelSelection()
    testPanelBody()
    testPanelProblem()
    testDirectionToggle()
    testPanelNeverActivates()
    testMenuClickPointer()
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

    // Drop routing: the innermost target gets a drop, so a chip must take a workspace too.
    checkMenuBar(PanelDrop.action(.workspace("4"), onChip: nil) == .keepOnDisplay("4"), "Workspace on a display box")
    checkMenuBar(PanelDrop.action(.workspace("4"), onChip: "6") == .keepOnDisplay("4"),
                 "Workspace on another workspace's chip keeps it on that chip's display")
    checkMenuBar(PanelDrop.action(.workspace("4"), onChip: "4") == .ignore, "Workspace on its own chip")
    checkMenuBar(PanelDrop.action(.window(7), onChip: "6") == .moveWindow(7, to: "6"), "Window on a chip")
    checkMenuBar(PanelDrop.action(.window(7), onChip: nil) == .ignore, "Window on a display box")

    // Issue 40: while something is dragged, the line under the overview says what letting go would do.
    let words = AppLanguage.current
    defer { AppLanguage.current = words }
    AppLanguage.current = .english
    checkMenuBar(PanelDrop.hint(workspace: nil, chip: "3", display: "DELL") == "Move this window to workspace 3", "A window over a chip")
    checkMenuBar(PanelDrop.hint(workspace: "2", chip: "3", display: "DELL") == "Keep workspace 2 on DELL", "A workspace over a chip pins it")
    checkMenuBar(PanelDrop.hint(workspace: "2", chip: nil, display: "DELL") == "Keep workspace 2 on DELL", "A workspace over a display")
    checkMenuBar(PanelDrop.hint(workspace: "2", chip: "2", display: "DELL") == nil && PanelDrop.hint(workspace: nil, chip: nil, display: "DELL") == nil,
                 "Nothing is promised where a drop does nothing")

    // Issue 25: the strip never gets narrower by itself, but the settings say where it can't fit.
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: UserDefaults(suiteName: "WorkspaceMenuTests.stripRoom")!)
    AppLanguage.current = .english // The model reads the stored one
    model.screens = { [
        ScreenSnapshot(number: 1, index: 0, name: "Wide", frame: CGRect(x: 0, y: 0, width: 3840, height: 1600), builtIn: false),
        ScreenSnapshot(number: 2, index: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), builtIn: true, besideNotch: 663),
        ScreenSnapshot(number: 3, index: 2, name: "Upright", frame: CGRect(x: 0, y: 0, width: 2160, height: 3840), builtIn: false),
    ] }
    checkMenuBar(model.stripTooWide(663) == nil, "It fits everywhere")
    let notch = model.stripTooWide(664) ?? "", both = model.stripTooWide(1081) ?? ""
    checkMenuBar(notch.contains("Built-in") && notch.contains("663") && !notch.contains("Upright"), "Not beside the notch: \(notch)")
    checkMenuBar(both.contains("Built-in") && both.contains("Upright") && !both.contains("Wide"), "Nor on the upright display: \(both)")
    // Without a notch it can reach further left while the app in front has few menus.
    model.screens = { [ScreenSnapshot(number: 3, index: 0, name: "Upright", frame: CGRect(x: 0, y: 0, width: 2160, height: 3840), builtIn: false)] }
    let maybe = model.stripTooWide(1081) ?? ""
    checkMenuBar(notch.contains("macOS hides it there") && both.contains("macOS hides it there") && both.contains("may")
                 && maybe.contains("Upright") && maybe.contains("may") && !maybe.contains("hides") && !maybe.contains("at most"),
                 "Only a notch makes it certain: \(maybe)")
    checkMenuBar(PanelDrop.action(nil, onChip: "6") == .ignore && PanelDrop.action(nil, onChip: nil) == .ignore,
                 "Unreadable payloads")
    testPanelControls()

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
private func testStripLayout() {
    var content = StripContent()
    content.groups = [
        StripContent.Group(display: "Built-in Retina Display", spaces: [
            StripContent.Space(name: "1", state: .focused, apps: ["Safari"], tooltip: "Workspace 1"),
            StripContent.Space(name: "2", state: .occupied, apps: ["Mail"]),
            StripContent.Space(name: "3", state: .empty),
        ]),
        StripContent.Group(display: "LG ULTRAFINE", spaces: [
            StripContent.Space(name: "chat-room-long", state: .shown, apps: ["Slack"]),
            StripContent.Space(name: "5", state: .occupied, apps: ["Notes"]),
            StripContent.Space(name: "6", state: .occupied, apps: ["Music"]),
        ]),
    ]

    func pills() -> [String] {
        MenuBarStrip.layout(content).compactMap { item in
            if case .pill(let space) = item.kind { return space.name }
            return nil
        }
    }
    func kinds() -> [StripItem.Kind] { MenuBarStrip.layout(content).map(\.kind) }

    checkMenuBar(pills() == ["1", "2", "chat-room-long", "5", "6"], "The strip hides empty workspaces by default")
    content.showEmpty = true
    checkMenuBar(pills().contains("3"), "Show empty draws empty workspaces")
    content.showEmpty = false

    // Every number is the same width. Without icons, only the number of workspaces changes the width.
    let numbers = MenuBarStrip.layout(content).filter { if case .pill = $0.kind { return true } else { return false } }
    checkMenuBar(numbers.allSatisfy { $0.width == MenuBarStrip.pillWidth }, "Every number is the same width")
    let before = MenuBarStrip.measure(content)
    content.groups[0].spaces[1].apps = ["Mail", "Safari", "Notes", "Music", "Xcode"]
    checkMenuBar(MenuBarStrip.measure(content) == before, "More windows do not change the width")
    // With icons, the width depends on apps only up to the cap: more apps just change the "+n".
    content.groups[0].spaces[1].iconPids = [1, 2]
    content.groups[0].spaces[1].moreApps = 3
    let withIcons = MenuBarStrip.measure(content)
    checkMenuBar(withIcons > before, "Icons widen the full form")
    content.groups[0].spaces[1].moreApps = 4
    checkMenuBar(MenuBarStrip.measure(content) == withIcons, "+3 and +4 are the same width")
    content.groups[0].spaces[1].iconPids = []
    content.groups[0].spaces[1].moreApps = 0
    content.groups[0].spaces[2].state = .occupied
    checkMenuBar(MenuBarStrip.measure(content) == before + MenuBarStrip.pillWidth + MenuBarStrip.gap,
                 "A workspace gaining its first window adds one number")
    content.groups[0].spaces[2].state = .empty
    checkMenuBar(L.stripName("chat-room-long") == "ch" && L.stripName("7") == "7", "Names shorten to 2 characters")

    // Current only.
    content.currentOnly = true
    checkMenuBar(pills() == ["1", "chat-room-long"],
                 "Current only shows each display's current workspace")
    content.currentOnly = false

    let dividers = kinds().filter { if case .divider = $0 { return true } else { return false } }.count
    checkMenuBar(dividers == 1 && kinds().count == 6, "Only workspaces and one divider between displays")
    let items = MenuBarStrip.layout(content)
    checkMenuBar(zip(items, items.dropFirst()).allSatisfy { $0.x + $0.width <= $1.x }, "Items are placed left to right")

    // Paused or connecting only dims; a warning mark appears only when something needs fixing.
    let normal = MenuBarStrip.measure(content)
    content.condition = .dimmed
    checkMenuBar(MenuBarStrip.measure(content) == normal, "Dimming keeps the width")
    content.condition = .warning
    content.status = "Needs Accessibility"
    checkMenuBar(MenuBarStrip.layout(content).last.map { item in
        if case .warning = item.kind { return item.target == .panel && item.tooltip == "Needs Accessibility" }
        return false
    } == true, "The warning mark comes last, opens the Panel and tells the status")
    let saved = content.groups
    content.groups = []
    content.condition = .dimmed
    checkMenuBar(MenuBarStrip.layout(content).map(\.target) == [.panel],
                 "With no workspace to show, one symbol keeps the strip clickable")
    content.groups = saved
    content.condition = .normal
    content.keyMode = "service"
    let marked = MenuBarStrip.layout(content)
    checkMenuBar(marked.contains { item in
        if case .keyChip("service") = item.kind { return item.tooltip == L.keysExplanation("service") }
        return false
    }, "The key chip explains the key mode")

    // Drawing works in both appearances.
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        guard let appearance = NSAppearance(named: name) else { continue }
        let strip = MenuBarStrip(content: content, appearance: appearance)
        checkMenuBar(strip.width == MenuBarStrip.measure(content), "The image is as wide as measured")
        checkMenuBar(strip.image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil, "The strip draws")
        checkMenuBar(strip.accessibilityItems.contains { $0.2 == .workspace("1") }, "Each number is an accessibility item")
    }
}

@MainActor
private func testStripClicks() {
    // Every click on the Strip opens or closes the Panel. By default it selects the clicked display's workspace.
    for target in [StripTarget.workspace("3"), .panel, nil] {
        for secondary in [false, true] {
            checkMenuBar(MenuBarStrip.click(target, secondary: secondary, selects: .display) == .togglePanel(select: .display),
                         "Left or right, anywhere on the Strip: this display's workspace")
        }
    }
    // With "The workspace you click", a click on a workspace selects it.
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: false, selects: .clicked) == .togglePanel(select: .workspace("3")),
                 "A number opens the Panel with that workspace selected")
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: true, selects: .clicked) == .togglePanel(select: .workspace("3")),
                 "Right-click does the same as a left click")
    checkMenuBar(MenuBarStrip.click(.panel, secondary: false, selects: .clicked) == .togglePanel(select: .focused)
                 && MenuBarStrip.click(.panel, secondary: true, selects: .clicked) == .togglePanel(select: .focused),
                 "The warning mark toggles the Panel")
    checkMenuBar(MenuBarStrip.click(nil, secondary: false, selects: .clicked) == .togglePanel(select: .focused),
                 "Anywhere else toggles the Panel")
    // VoiceOver hears what a press selects, which by default is not the workspace the element names.
    let language = AppLanguage.current
    AppLanguage.current = .english
    defer { AppLanguage.current = language }
    checkMenuBar(MenuBarStrip.pressHelp(.workspace("3"), selects: .display).contains("this display's workspace")
                 && MenuBarStrip.pressHelp(.workspace("3"), selects: .clicked).contains("this workspace")
                 && MenuBarStrip.pressHelp(.panel, selects: .clicked) == "Opens the panel",
                 "The accessibility help is true in both settings")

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
    guard case .togglePanel(let select) = MenuBarStrip.click(.workspace("6"), secondary: false, selects: .clicked) else { return }
    state.shown(select: select)
    checkMenuBar(state.selected == "6" && state.showing == 1, "The Panel opens with workspace 6 selected")
    checkMenuBar(actions.isEmpty && commands.isEmpty, "Opening from the Strip sends no commands")
    state.shown()
    checkMenuBar(state.selected == nil, "A plain opening shows the focused workspace")

    // Chips, window rows and keyboard navigation share the same panel-local selection.
    for name in ["2", "6", "6", "1"] {
        state.pick(name)
        checkMenuBar(state.selected == name && state.showing == 2, "Browsing updates the open panel")
        checkMenuBar(actions.isEmpty && commands.isEmpty, "Browsing must never dispatch an app action or command")
    }
    checkMenuBar(MenuPanelController.closedByThisClick(hiddenAt: 10, now: 10.2)
                 && !MenuPanelController.closedByThisClick(hiddenAt: 10, now: 11)
                 && !MenuPanelController.closedByThisClick(hiddenAt: nil, now: 10),
                 "A click whose mouse-down closed the Panel does not reopen it on mouse-up")
}

/// Which workspace the Panel opens with: a 1920 × 1080 main display with the focus, a smaller one above it and a
/// portrait one on the right.
@MainActor
private func testPanelSelection() {
    let suite = "MenuBarTests.selection.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    // An earlier version's settings, without this one
    defaults.set(1, forKey: AppModel.stripIconsKey)
    let feedback = FeedbackCenter()
    feedback.hud = { _, _, _ in }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    checkMenuBar(model.stripSelects == .display, "This display's workspace by default, for upgrades too")
    model.setStripSelects(.clicked)
    checkMenuBar(defaults.string(forKey: AppModel.stripSelectsKey) == "clicked", "The choice is stored")
    checkMenuBar(AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults).stripSelects == .clicked,
                 "And read back")
    defaults.set("something", forKey: AppModel.stripSelectsKey)
    checkMenuBar(AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults).stripSelects == .display,
                 "An unknown value is the default")

    let screens = [NSRect(x: 0, y: 0, width: 1920, height: 1080), NSRect(x: 204, y: 1080, width: 1512, height: 982),
                   NSRect(x: 1920, y: -473, width: 1080, height: 1920)]
        .map { PanelPlacement.Screen(frame: $0, visible: $0.insetBy(dx: 0, dy: 12)) }
    let button = NSRect(x: 1500, y: 1058, width: 200, height: 22)
    func clicked(_ point: NSPoint?) -> Int? {
        PanelPlacement.number(of: PanelPlacement.place(click: point, button: button, home: screens[0], screens: screens).screen,
                              in: screens)
    }
    checkMenuBar(clicked(NSPoint(x: 1600, y: 1070)) == 1 && clicked(NSPoint(x: 1500, y: 2050)) == 2
                 && clicked(NSPoint(x: 2800, y: 1440)) == 3, "The display is the one whose menu bar was clicked")
    checkMenuBar(clicked(nil) == 1, "Without a pointer (VoiceOver) it is the button's display")
    checkMenuBar(PanelPlacement.number(of: nil, in: screens) == nil, "No screen, no number")

    func space(_ name: String, _ screen: Int, visible: Bool = false, focus: Bool = false) -> Workspace {
        Workspace(screen: screen, name: name, visible: visible, focus: focus, display: "Display \(screen)")
    }
    model.engine = .integrated
    model.spaces = [space("1", 1, visible: true, focus: true), space("2", 1), space("4", 2, visible: true),
                    space("7", 3), space("8", 3, visible: true)]
    let state = PanelState()
    func shows(_ select: PanelSelection, on display: Int?) -> String? {
        state.shown(select: select, display: display)
        return state.workspace(in: model)?.name
    }
    checkMenuBar(shows(.display, on: 1) == "1" && shows(.display, on: 2) == "4" && shows(.display, on: 3) == "8",
                 "Each display's visible workspace, not the focused one")
    checkMenuBar(shows(.workspace("7"), on: 1) == "7", "The clicked workspace, wherever it is")
    checkMenuBar(shows(.focused, on: 3) == "1", "The panel shortcut shows the focused workspace on any display")
    checkMenuBar(shows(.display, on: nil) == "1" && shows(.display, on: 9) == "1" && shows(.workspace("gone"), on: 3) == "1",
                 "An unknown display or workspace falls back to the focused one")

    // It follows a switch made with a shortcut while the Panel is open; a pick stays.
    _ = shows(.display, on: 3)
    model.spaces = [space("1", 1, visible: true, focus: true), space("4", 2, visible: true), space("7", 3, visible: true), space("8", 3)]
    checkMenuBar(state.workspace(in: model)?.name == "7", "The Panel follows that display's workspace")
    state.pick("4")
    checkMenuBar(state.workspace(in: model)?.name == "4", "Other workspaces are one click away")
    checkMenuBar(shows(.display, on: 3) == "7", "A new showing forgets the pick")

    // A native fullscreen window covers the display's workspace, so none is selected there.
    model.fullscreenSpaces = [FullscreenSpace(windowId: 5, nativeWindowId: 50, originWorkspace: "7", title: "Film", screen: 3,
                                              appName: "Player", pid: 9, visible: true, focused: false)]
    checkMenuBar(shows(.display, on: 3) == nil && shows(.display, on: 2) == "4", "Not a workspace hidden behind a fullscreen window")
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
    checkMenuBar(!PanelState.leavesPanel(.moveWindowById(7, to: "2"))
                 && !PanelState.leavesPanel(.toggleWindowFloating(7, workspace: "2"))
                 && !PanelState.leavesPanel(.setDefaultMode(.onDemand)),
                 "Moving a window and changing behaviour keep the Panel open")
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

/// Both Panel drags start on a view with a tap gesture, never inside a Button: a macOS Button keeps the mouse
/// for itself, so neither dragging a workspace chip nor dragging a window's app icon could begin.
private func testPanelControls() {
    guard let panel = try? String(contentsOfFile: "WorkspaceMenu/UI/PanelView.swift", encoding: .utf8),
          let cards = try? String(contentsOfFile: "WorkspaceMenu/UI/WindowCards.swift", encoding: .utf8) else {
        return checkMenuBar(false, "Read PanelView.swift and WindowCards.swift")
    }
    let source = panel + cards
    func code(from start: String, to end: String) -> String? {
        guard let lower = source.range(of: start), let upper = source.range(of: end, range: lower.upperBound..<source.endIndex)
        else { return nil }
        return source[lower.upperBound..<upper.lowerBound].split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    }
    let modes = code(from: "private struct ModeSection", to: "enum PanelWindowActions")
    checkMenuBar(modes?.contains("WindowMode.progressiveOrder.map") == true,
                 "The panel uses the same mode order as setup and settings")
    let windows = code(from: "struct WindowCards", to: "struct WindowCard:")
    checkMenuBar(windows?.contains("ScrollView") == true && windows?.contains("windows.dropFirst(row.first)") == true,
                 "Scroll the complete window list instead of dropping windows")
    guard let chip = code(from: "private struct SpaceChip", to: "private struct ChipDropDelegate"),
          let row = code(from: "struct WindowCard:", to: "            .accessibilityElement(") else {
        return checkMenuBar(false, "Find the chip and the window card")
    }
    checkMenuBar(chip.contains(".workspaceDraggable(") && chip.contains(".onTapGesture"), "The chip drags and taps")
    checkMenuBar(row.contains(".onDrag") && row.contains("preview:") && row.contains(".onTapGesture"),
                 "The whole window card drags, with a picture, and taps")
    for (name, text) in [("chip", chip), ("window card", row)] {
        checkMenuBar(!text.contains("Button {") && !text.contains("Button("), "The \(name)'s drag source is not inside a Button")
    }
}

private func testMenuClickPointer() {
    var click = MenuClick()
    func protected(_ now: TimeInterval, key: TimeInterval = 10, side: TimeInterval = 10) -> Bool {
        click.active(at: now, sinceKey: key, sinceSideButton: side)
    }
    checkMenuBar(!protected(10), "Hovering does not suppress pointer following")
    click.record(inside: true, at: 10)
    checkMenuBar(protected(10.1) && protected(10.4), "Cover delayed activation and AX callbacks")
    checkMenuBar(!protected(10.1, key: 0.05) && !protected(10.1, side: 0.05),
                 "A keyboard or side button switch takes priority immediately")
    checkMenuBar(!protected(10.5), "Leaving the panel open does not keep pointer following disabled")
    click.record(inside: false, at: 10.1)
    checkMenuBar(!protected(10.2), "Clicking a different window ends the menu interaction immediately")
}
