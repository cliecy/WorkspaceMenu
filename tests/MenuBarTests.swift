import AppKit

// Tests for the menu bar unit: the Strip's levels, layout and clicks, the Panel's body states, placement and
// which actions close it.

private func checkMenuBar(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/MenuBarTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testMenuBar() {
    testStripLevelChoice()
    testStripLayout()
    testStripClicks()
    testPanelBody()
    testPanelPlacement()
}

@MainActor
private func testStripLevelChoice() {
    let widths: [CGFloat] = [400, 330, 260, 200, 120]
    let measure = { (level: Int) in widths[level] }
    checkMenuBar(MenuBarStrip.level(budget: 500, current: 0, measure: measure) == 0, "Everything fits at L0")
    checkMenuBar(MenuBarStrip.level(budget: 340, current: 0, measure: measure) == 1, "Step up to the first level that fits")
    checkMenuBar(MenuBarStrip.level(budget: 100, current: 0, measure: measure) == 4, "Nothing fits: stay at L4")
    // Hysteresis: stepping down needs 24 pt to spare.
    checkMenuBar(MenuBarStrip.level(budget: 410, current: 1, measure: measure) == 1, "Do not step down without room to spare")
    checkMenuBar(MenuBarStrip.level(budget: 424, current: 1, measure: measure) == 0, "Step down with 24 pt to spare")
    checkMenuBar(MenuBarStrip.level(budget: 340, current: 4, measure: measure) == 2,
                 "Step down only as far as the spare room allows")
    checkMenuBar(MenuBarStrip.level(budget: 250, current: 2, measure: measure) == 3, "Step up at once when it no longer fits")
    checkMenuBar(MenuBarStrip.occludedLevel(0) == 3 && MenuBarStrip.occludedLevel(3) == 4
                 && MenuBarStrip.occludedLevel(4) == 4, "Hold a narrower level when hidden")
}

@MainActor
private func testStripLayout() {
    let icon = NSImage(size: NSSize(width: 14, height: 14))
    let icons = Array(repeating: icon, count: 5)
    var content = StripContent()
    content.groups = [
        StripContent.Group(display: "Built-in Retina Display", glyph: "laptopcomputer", spaces: [
            StripContent.Space(name: "1", state: .focused, icons: icons, apps: ["Safari"], tooltip: "Workspace 1"),
            StripContent.Space(name: "2", state: .occupied, icons: [icon], apps: ["Mail"]),
            StripContent.Space(name: "3", state: .empty),
        ]),
        StripContent.Group(display: "LG ULTRAFINE", glyph: "display", spaces: [
            StripContent.Space(name: "chat-room-long", state: .shown, icons: [icon, icon], apps: ["Slack"]),
            StripContent.Space(name: "5", state: .occupied, icons: [icon], apps: ["Notes"]),
            StripContent.Space(name: "6", state: .occupied, icons: [icon], apps: ["Music"]),
        ]),
    ]
    content.tag = .automatic

    func pills(_ level: Int) -> [(String, Int, Int)] {
        MenuBarStrip.layout(content, level: level).compactMap { item in
            if case .pill(let space, let icons, let extra) = item.kind { return (space.name, icons, extra) }
            return nil
        }
    }
    func kinds(_ level: Int) -> [StripItem.Kind] { MenuBarStrip.layout(content, level: level).map(\.kind) }

    let l0 = pills(0)
    checkMenuBar(l0.map(\.0) == ["1", "2", "chat-room-long", "5", "6"], "L0 hides empty workspaces by default")
    checkMenuBar(l0[0].1 == 3 && l0[0].2 == 2, "Up to 3 icons, then +N")
    content.showEmpty = true
    checkMenuBar(pills(0).map(\.0).contains("3"), "Show empty draws empty workspaces")
    checkMenuBar(!pills(3).map(\.0).contains("3"), "L3 hides empty workspaces")
    content.showEmpty = false

    let l1 = pills(1)
    checkMenuBar(l1.first { $0.0 == "1" }?.1 == 3 && l1.first { $0.0 == "2" }?.1 == 0
                 && l1.first { $0.0 == "chat-room-long" }?.1 == 2, "L1 keeps icons on shown and focused only")
    checkMenuBar(pills(2).allSatisfy { $0.1 == 0 && $0.2 == 0 }, "L2 has no icons")

    let measures = (0...4).map { MenuBarStrip.measure(content, level: $0) }
    checkMenuBar(zip(measures, measures.dropFirst()).allSatisfy { $0 >= $1 }, "Each level is no wider than the one before")

    let l4 = MenuBarStrip.layout(content, level: 4)
    checkMenuBar(pills(4).map(\.0) == ["1", "chat-room-long"], "L4 keeps the shown workspace of each display")
    let counts = l4.compactMap { item -> (Int, String?, StripTarget?)? in
        if case .count(let n) = item.kind { return (n, item.tooltip, item.target) }
        return nil
    }
    checkMenuBar(counts.count == 2 && counts[0].0 == 1 && counts[1].0 == 2, "L4 counts the other occupied workspaces")
    checkMenuBar(counts[1].2 == .panel(nil), "The count pill opens the Panel")
    checkMenuBar(counts[1].1 == L.alsoOn("LG ULTRAFINE", names: ["5", "6"]), "The count pill lists the names")

    let tag3 = l4.last
    if case .tag(let mode, let glyphOnly)? = tag3?.kind {
        checkMenuBar(mode == .automatic && glyphOnly, "From L3 the tag shows its glyph only")
    } else {
        checkMenuBar(false, "The tag comes last")
    }
    checkMenuBar(tag3?.target == .panel(.thisWorkspace), "The tag opens This workspace")
    if case .tag(_, let glyphOnly)? = MenuBarStrip.layout(content, level: 0).last?.kind {
        checkMenuBar(!glyphOnly, "At L0 the tag shows its short title")
    }
    let dividers = kinds(0).filter { if case .divider = $0 { return true } else { return false } }.count
    let glyphs = kinds(0).filter { if case .glyph = $0 { return true } else { return false } }.count
    checkMenuBar(dividers == 1 && glyphs == 2, "One glyph per display and a divider between displays")

    // Items never overlap and the pills keep the short names.
    let items = MenuBarStrip.layout(content, level: 0)
    checkMenuBar(zip(items, items.dropFirst()).allSatisfy { $0.x + $0.width <= $1.x }, "Items are placed left to right")
    let long = MenuBarStrip.pillWidth("chat-room-long", icons: 0, extra: 0)
    checkMenuBar(long == MenuBarStrip.pillWidth("chat-ro…", icons: 0, extra: 0), "Pills use the short name")
    checkMenuBar(MenuBarStrip.pillWidth("1", icons: 0, extra: 0) >= MenuBarStrip.pillHeight, "Pills are at least square")

    // Visible only.
    content.density = .current
    checkMenuBar(pills(0).map(\.0) == ["1", "chat-room-long"], "Visible only shows shown workspaces")
    checkMenuBar(pills(0).allSatisfy { $0.1 == 0 }, "Visible only draws no icons")

    // Logo marks and the key chip.
    content.density = .full
    content.logo = .paused
    content.keyMode = "service"
    let marked = MenuBarStrip.layout(content, level: 0)
    if case .logoMark(let text) = marked[1].kind {
        checkMenuBar(text == L.paused, "Paused shows after the logo")
    } else {
        checkMenuBar(false, "A mark follows the logo")
    }
    checkMenuBar(marked.contains { item in
        if case .keyChip("service") = item.kind { return item.tooltip == L.keysExplanation("service") }
        return false
    }, "The key chip explains the key mode")

    // Drawing works in both appearances.
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        guard let appearance = NSAppearance(named: name) else { continue }
        let strip = MenuBarStrip(content: content, appearance: appearance, level: 0)
        checkMenuBar(strip.width == MenuBarStrip.measure(content, level: 0), "The image is as wide as measured")
        checkMenuBar(strip.image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil, "The strip draws")
        checkMenuBar(strip.accessibilityItems.contains { $0.2 == .workspace("1") }, "Each pill is an accessibility item")
    }
}

@MainActor
private func testStripClicks() {
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: false, numberClick: .switchWorkspace) == .select("3"),
                 "A pill switches")
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: false, numberClick: .openPanel) == .togglePanel(nil),
                 "A pill can open the Panel instead")
    checkMenuBar(MenuBarStrip.click(.workspace("3"), secondary: true, numberClick: .switchWorkspace) == .togglePanel(nil),
                 "Right-click toggles the Panel")
    checkMenuBar(MenuBarStrip.click(.panel(.thisWorkspace), secondary: false, numberClick: .switchWorkspace)
                 == .togglePanel(.thisWorkspace), "The tag opens This workspace and never cycles the mode")
    checkMenuBar(MenuBarStrip.click(nil, secondary: false, numberClick: .switchWorkspace) == .togglePanel(nil),
                 "Anywhere else toggles the Panel")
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
    checkMenuBar(!PanelState.leavesPanel(.select("2")) && !PanelState.leavesPanel(.reload)
                 && !PanelState.leavesPanel(.windowMode(.nextLayout, workspace: nil))
                 && PanelState.leavesPanel(.openConfigFile) && !PanelState.leavesPanel(.openConfigFile, configExists: false)
                 && !PanelState.leavesPanel(.revealConfigFile, configExists: false),
                 "Switching and arranging keep the Panel open")
}

@MainActor
private func testPanelPlacement() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let button = NSRect(x: 1200, y: 875, width: 120, height: 24)
    let frame = MenuPanelController.frame(anchor: button, screen: screen, height: 500)
    checkMenuBar(frame.maxX == button.maxX && frame.maxY == button.minY - 4 && frame.width == 360,
                 "4 pt below the button, right-aligned to it")
    let edge = MenuPanelController.frame(anchor: NSRect(x: 100, y: 875, width: 80, height: 24), screen: screen, height: 500)
    checkMenuBar(edge.minX == 4, "Kept on the screen at the left edge")
    let right = MenuPanelController.frame(anchor: NSRect(x: 1430, y: 875, width: 40, height: 24), screen: screen, height: 500)
    checkMenuBar(right.maxX == screen.maxX - 4, "Kept on the screen at the right edge")
    let tall = MenuPanelController.frame(anchor: button, screen: screen, height: 5000)
    checkMenuBar(tall.minY >= screen.minY && tall.height <= screen.height, "Never taller than the screen")
}
