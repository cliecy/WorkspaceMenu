import AppKit

private func fail(_ message: String, line: UInt = #line) -> Never {
    FileHandle.standardError.write(Data("tests/main.swift:\(line): \(message)\n".utf8))
    exit(1)
}

private func check(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result { fail(message, line: line) }
}

// The test binary doubles as the CLI. Give only this executable to AeroSpace.run,
// even on a machine with AeroSpace and Karabiner installed.
private func mockCLI(_ args: [String]) throws {
    if args == ["workspace", "--", "--name with spaces"] { return }
    guard args.count == 5, args[1...3] == ["--all", "--json", "--format"] else { exit(2) }
    let fields = args[4].split(separator: " ").map(String.init)
    let rows: [[String: Any]]
    switch args[0] {
    case "list-workspaces":
        // Deliberately unsorted. Screen 1 shows a named workspace and screen 2 has focus.
        func row(_ screen: Int, _ name: String, visible: Bool = false) -> [String: Any] {
            [
                "monitor-appkit-nsscreen-screens-id": screen,
                "monitor-name": "Display | \(screen)",
                "workspace": name,
                "workspace-is-visible": visible,
                "workspace-is-focused": visible && screen == 2,
            ]
        }
        rows = [
            row(3, "10"), row(1, "3"), row(1, "S", visible: true), row(2, "5", visible: true),
            row(2, "7"), row(3, "9"), row(1, "1"), row(3, "8", visible: true),
        ]
    case "list-windows":
        rows = [
            ["workspace": "1", "app-name": "Text|Edit", "app-pid": 1001],
            ["workspace": "1", "app-name": "Text|Edit", "app-pid": 1002],
            ["workspace": "1", "app-name": "新規\n\"Test\"", "app-pid": 1003],
            ["workspace": "3", "app-name": "Notes", "app-pid": 1004],
            ["workspace": "S", "app-name": "Notes", "app-pid": 1004],
            ["workspace": "10", "app-name": "Notes", "app-pid": 1004],
            ["workspace": "7", "app-name": "Notes", "app-pid": 1004],
            ["workspace": "NULL-WORKSPACE", "app-name": "Ignored", "app-pid": 1005],
        ].enumerated().map { index, row in
            var row = row
            row["window-id"] = 500 + index
            row["app-bundle-id"] = index == 2 ? "" : index == 1 ? "NULL-APP-BUNDLE-ID" : "test.app.\(row["app-pid"] ?? 0)"
            row["window-title"] = "Window \(index)"
            row["window-layout"] = index == 1 ? "floating" : "h_tiles"
            return row
        }
    default:
        exit(2)
    }
    guard fields.sorted() == rows[0].keys.map({ "%{\($0)}" }).sorted() else { exit(2) }
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: rows))
}

private func testCLI() throws -> [Workspace] {
    let files = FileManager.default
    let binary = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let folder = files.temporaryDirectory.appendingPathComponent("Menu tests \(UUID().uuidString)")
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let cli = folder.appendingPathComponent("aerospace")
    try files.createSymbolicLink(at: cli, withDestinationURL: binary)
    let path = ["PATH": "relative:\(folder.path)"]
    check(AeroSpace.executable(environment: path) == cli, "Find an executable in PATH")
    var environment = path
    for invalid in ["aerospace", folder.path, cli.path + ".missing"] {
        environment["AEROSPACE_CLI"] = invalid
        check(AeroSpace.executable(environment: environment) == nil, "Reject invalid override \(invalid)")
    }
    environment["AEROSPACE_CLI"] = binary.path
    check(AeroSpace.executable(environment: environment) == binary, "Prefer the explicit CLI over PATH")
    check(AeroSpace.run(cli, ["workspace", "--", "--name with spaces"]) != nil, "Preserve argv")
    check(AeroSpace.run(cli, ["unsupported"]) == nil, "Propagate a nonzero CLI exit")
    guard let spaces = AeroSpace.snapshot(cli) else { fail("Read both JSON responses from the mock CLI") }
    return spaces
}

private func testParsing(_ spaces: [Workspace]) throws {
    check(spaces.map(\.name) == ["1", "3", "S", "5", "7", "8", "9", "10"], "Sort by screen and number")
    check(spaces.filter(\.visible).map(\.name) == ["S", "5", "8"], "Keep one visible workspace per screen")
    check(spaces.filter(\.focus).map(\.name) == ["5"], "Preserve global focus separately")
    check(spaces[0].display == "Display | 1", "Preserve monitor names")
    check(spaces[0].windows.map(\.id) == [500, 501, 502], "Keep every window of a workspace for the Panel")
    check(spaces[0].windows.map(\.title) == ["Window 0", "Window 1", "Window 2"], "Keep window titles in memory")
    check(spaces[0].windows[0].bundleId == "test.app.1001", "Keep the bundle id for rules")
    check(spaces[0].windows[2].bundleId == nil, "Read an empty bundle id as none")
    check(spaces[0].windows[1].bundleId == nil, "Read the engine's NULL-APP-BUNDLE-ID as none")
    check(Workspace.bundleId("NULL-APP-BUNDLE-ID") == nil && Workspace.bundleId("") == nil && Workspace.bundleId(nil) == nil
          && Workspace.bundleId("com.example.app") == "com.example.app", "Only real bundle ids are kept")
    check(spaces[0].apps == ["Text|Edit", "新規\n\"Test\""], "Group app names and preserve special characters")
    check(spaces[0].pids == [1001, 1003], "Keep the first PID for each app")
    check(spaces[1].apps == ["Notes"] && spaces[2].apps == ["Notes"], "Group apps per workspace")
    check(spaces[3].apps.isEmpty, "Keep empty workspaces")
    let empty = Data("[]".utf8)
    check(try Workspace.parse(workspaces: empty, windows: empty).isEmpty, "Accept empty arrays")
    for (workspaces, windows) in [(Data("[{}]".utf8), empty), (empty, Data("invalid".utf8))] {
        do {
            _ = try Workspace.parse(workspaces: workspaces, windows: windows)
            fail("Reject malformed snapshots")
        } catch is DecodingError {}
    }
}

private func testCycle(_ spaces: [Workspace]) {
    var cycle = WorkspaceCycle()
    func next(_ screen: Int, _ time: TimeInterval) -> String? {
        cycle.next(in: spaces, screen: screen, now: time)
    }
    check(next(1, 0) == "1", "Start at the first occupied number on the pointer's screen")
    check(next(2, 0.05) == "7", "Skip the empty focused workspace")
    check(next(1, 0.1) == "3", "Track rapid clicks independently on each monitor")
    check(next(2, 0.15) == nil, "Avoid switching to the same workspace twice")
    check(next(1, 0.2) == "1", "Wrap around and skip an occupied named workspace")
    check(next(1, 1) == "1", "Use actual visibility after a stale pending request expires")
    check(next(3, 1) == "10", "Skip empty numbered workspaces")
    check(next(4, 1) == nil, "Ignore an unknown monitor")
    check(
        cycle.next(in: spaces.filter { $0.name == "S" }, screen: 1, now: 2) == nil, "Ignore named-only groups"
    )

    // Backward stepping mirrors next(): wraps cleanly, skips empty/named workspaces, and tracks rapid clicks.
    var backCycle = WorkspaceCycle()
    check(backCycle.previous(in: spaces, screen: 1, now: 0) == "3", "From non-numeric S, previous lands on last occupied number")
    check(backCycle.previous(in: spaces, screen: 1, now: 0.1) == "1", "Rapid previous steps to lower occupied number")
    check(backCycle.previous(in: spaces, screen: 1, now: 0.2) == "3", "Previous wraps around from first to last")
    check(backCycle.previous(in: spaces, screen: 2, now: 0.05) == "7", "Previous skips empty focused workspace")
    check(backCycle.previous(in: spaces, screen: 3, now: 1) == "10", "Previous wraps from 8 to 10 on display 3")
    check(backCycle.previous(in: spaces, screen: 4, now: 1) == nil, "Previous ignores unknown monitor")

    // Alternating next then previous within 0.45s reverses cleanly off the pending request.
    var altCycle = WorkspaceCycle()
    check(altCycle.next(in: spaces, screen: 1, now: 0) == "1", "Alt cycle step 1 -> 1")
    check(altCycle.next(in: spaces, screen: 1, now: 0.1) == "3", "Alt cycle step 2 -> 3")
    check(altCycle.previous(in: spaces, screen: 1, now: 0.2) == "1", "Alt cycle immediate previous steps back to 1")
}

// The Strip as the app builds it from parsed workspaces: one group per display, short names and the chosen icon count.
@MainActor
private func testStrip(_ spaces: [Workspace]) {
    let suite = "MainTests.strip.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .companion
    model.screens = {
        (0..<3).map { ScreenSnapshot(number: UInt32($0 + 1), index: $0, name: "Display | \($0 + 1)",
                                     frame: CGRect(x: CGFloat($0) * 2000, y: 0, width: 1920, height: 1080), builtIn: false) }
    }
    let icon = NSImage(size: NSSize(width: 14, height: 14))
    var crowded = Workspace(screen: 1, name: "chat-room-long", visible: false, focus: false, display: "Display | 1")
    crowded.apps = ["A", "B", "C", "D", "E"]
    crowded.pids = [2001, 2002, 2003, 2004, 2005]
    model.icons = Dictionary((spaces.flatMap(\.pids) + crowded.pids).map { ($0, icon) }, uniquingKeysWith: { first, _ in first })
    model.spaces = spaces + [crowded]
    model.connection = .online

    let content = MenuBarStrip.content(model)
    check(content.groups.map(\.display) == ["Display | 1", "Display | 2", "Display | 3"], "One Strip group per display")
    let full = MenuBarStrip.layout(content).compactMap { item -> String? in
        if case .pill(let space) = item.kind { return space.name }
        return nil
    }
    check(!full.contains("9") && full.contains("5") && full.contains("8"),
          "Empty workspaces hide, but focused and shown ones stay")
    check(full.contains("chat-room-long") && L.stripName("chat-room-long") == "ch", "Names shorten to 2 characters")

    // App icons: two per workspace by default, then +n; none in the numbers-only form.
    check(model.stripIcons == 2 && content.icons == 2, "Two app icons per workspace by default")
    let chat = content.groups[0].spaces.first { $0.name == "chat-room-long" }
    check(chat?.iconPids == [2001, 2002] && chat?.moreApps == 3, "Two icons, then +3 for the other apps")
    let one = content.groups[0].spaces.first { $0.name == "1" }
    check(one?.iconPids == [1001, 1003] && one?.moreApps == 0, "Icons are per app, not per window")
    check(content.groups[1].spaces.first { $0.name == "5" }?.iconPids == [], "An empty workspace has no icons")
    let chatSpace = chat ?? StripContent.Space(name: "", state: .empty)
    check(MenuBarStrip.pillWidth(chatSpace) > MenuBarStrip.pillWidth + MenuBarStrip.iconSize,
          "Icons widen the workspace")
    model.setStripIcons(0)
    let bare = MenuBarStrip.content(model)
    check(bare.groups.flatMap(\.spaces).allSatisfy { $0.iconPids.isEmpty && $0.moreApps == 0 },
          "Icons off draws numbers only")
    check(MenuBarStrip.measure(bare) < MenuBarStrip.measure(content), "Turning icons off narrows the strip")
    model.setStripIcons(3)
    check(MenuBarStrip.content(model).groups[0].spaces.first { $0.name == "chat-room-long" }?.iconPids.count == 3,
          "Up to three icons when chosen")
    model.setStripIcons(2)

    // The app last focused on a workspace is its top icon, remembered until that app leaves the workspace.
    func chatRoom(focus: Bool, pids: [Int32] = crowded.pids) -> Workspace {
        Workspace(screen: 1, name: crowded.name, visible: focus, focus: focus, display: crowded.display,
                  apps: Array(crowded.apps.prefix(pids.count)), pids: pids)
    }
    func top() -> [Int32]? {
        MenuBarStrip.content(model).groups.flatMap(\.spaces).first { $0.name == crowded.name }?.iconPids
    }
    let elsewhere = Workspace(screen: 1, name: "2", visible: false, focus: false, display: crowded.display)
    model.spaces = [chatRoom(focus: true), elsewhere]
    model.noteFrontmost(2003)
    check(top() == [2003, 2001], "The focused app is the top icon")
    model.noteFrontmost(getpid())
    check(top() == [2003, 2001], "An app without a window on the focused workspace changes nothing")
    model.spaces = [chatRoom(focus: false), Workspace(screen: 1, name: "2", visible: true, focus: true, display: crowded.display)]
    model.noteFrontmost(nil)
    check(top() == [2003, 2001], "The last focused app stays on top after focus moves to another workspace")
    model.spaces = [chatRoom(focus: false, pids: [2001, 2002]), elsewhere]
    model.noteFrontmost(nil)
    check(model.recentApps.isEmpty && top() == [2001, 2002], "An app that leaves the workspace is forgotten")

    // A strip wider than the former 460 pt limit must keep every workspace and the chosen icons.
    model.spaces = (1...16).map { number in
        Workspace(screen: 1, name: String(number), visible: number == 1, focus: number == 1,
                  display: crowded.display, apps: crowded.apps, pids: crowded.pids)
    }
    let host = MenuBarStripHost(model: model)
    check(host.strip == nil, "The host renders only when asked")
    for cap in [3, 2, 1, 0, 3] {
        model.setStripIcons(cap)
        for hidden in [false, true, false] {
            model.stripMayBeHidden = hidden
            let wide = MenuBarStrip.content(model)
            let strip = MenuBarStrip(content: wide, appearance: NSAppearance(named: .aqua)!, icons: model.icons)
            let pills = strip.items.compactMap { item -> StripContent.Space? in
                if case .pill(let space) = item.kind { return space }
                return nil
            }
            check(cap == 0 || strip.width > 460, "Exercise a wide strip")
            check(pills.count == 16 && pills.allSatisfy {
                $0.iconPids == Array(crowded.pids.prefix(cap)) && $0.moreApps == (cap == 0 ? 0 : 5 - cap)
            }, "Visibility never overrides the icon count or hides workspaces")
        }
    }
}

private func testEvents() {
    var stream = SubscriptionEvents()
    check(stream.receive(Data(#"{"_event":"mode-"#.utf8)) == 0 && stream.enabled, "Buffer incomplete lines")
    check(stream.receive(Data("changed\"}\n".utf8)) == 1 && !stream.enabled, "Detect a disabled mode")
    let ignored = "invalid\n{}\n\n{\"_event\":\"focus-changed\"}\n"
    check(
        stream.receive(Data(ignored.utf8)) == 1 && !stream.enabled, "Ignore invalid lines and stay disabled")
    let batch = "{\"_event\":\"focus-changed\"}\n{\"_event\":\"mode-changed\",\"mode\":\"main\"}\n"
    check(stream.receive(Data(batch.utf8)) == 2 && stream.enabled, "Read batched events and resume")
}

@MainActor
private func testAppModel(_ spaces: [Workspace]) {
    check(EngineMode.launchMode(preference: nil, externalRunning: false) == .integrated,
          "A first launch uses built-in tiling without asking")
    for preference in [nil, EngineMode.companion, EngineMode.integrated] {
        check(EngineMode.resolve(preference: preference, externalRunning: true) == .companion,
              "External AeroSpace wins on launch")
        check(EngineMode.resolve(preference: preference, externalRunning: false) == preference,
              "Honor a saved choice on the next launch")
    }
    let suite = "MainTests.model.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.screens = {
        (0..<3).map { ScreenSnapshot(number: UInt32($0 + 1), index: $0, name: "Display | \($0 + 1)",
                                     frame: CGRect(x: CGFloat($0) * 2000, y: 0, width: 1920, height: 1080), builtIn: false) }
    }
    model.spaces = spaces
    check(model.displays.map(\.screen) == [1, 2, 3], "One display per screen")
    check(model.displays.map { model.spaces(on: $0).count } == [3, 2, 3], "Workspaces sit on their display")
    check(model.focused?.name == "5", "The focused workspace")
    check(model.filtered(" texT|edit ", occupiedOnly: true).map(\.name) == ["1"], "Find apps")
    check(model.filtered("新規", screen: 2).isEmpty, "Respect the display filter")
    check(model.filtered("Display | 2", occupiedOnly: true).map(\.name) == ["7"], "Hide empty spaces")
    check(model.filtered("1", screen: 3).map(\.name) == ["10"], "Find workspaces")
    check(model.filtered("", screen: 3).count == 3, "Reset search")
    model.connection = .paused
    check(!model.connected, "Allow resume while paused")
    model.connection = .online
    check(model.connected, "Offer workspace actions when online")

    // The shortcut key of an action, for KeyHints.
    check(AppAction.windowMode(.nextLayout, workspace: nil).modeKey == "next", "Bindable actions have a key")
    check(AppAction.windowMode(.setMode(.native), workspace: "3").modeKey == "native", "Mode picks have a key")
    check(AppAction.windowMode(.applyLayout("columns"), workspace: nil).modeKey == nil, "A named layout has no shortcut")
    check(AppAction.select("1").modeKey == nil, "Other actions have no key")
}

// Explicit choices, Use default and the pin rule [R3], end to end against a temporary config.
@MainActor
private func testModelEdits() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("Main model \(UUID().uuidString)")
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let template = home.appendingPathComponent("default-config.toml")
    try Data("# defaults\n".utf8).write(to: template)
    let suite = "MainTests.edits.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let config = ConfigService()
    config.environment = [:]
    config.home = home
    config.template = template
    config.coalesce = 0.01
    config.validate = { _ in nil }
    config.loadNow()
    let feedback = FeedbackCenter()
    feedback.surface = { .window }
    let model = AppModel(config: config, health: HealthModel(), feedback: feedback, defaults: defaults)
    model.modes = WindowModeController(defaults: defaults, layoutsFile: home.appendingPathComponent("layouts.json"))
    model.screens = {
        [ScreenSnapshot(number: 1, index: 0, name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                        builtIn: true),
         ScreenSnapshot(number: 2, index: 1, name: "DELL U2723QE", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                        builtIn: false)]
    }
    func settle() async {
        try? await Task.sleep(nanoseconds: 150_000_000)
    }
    func choice(_ pattern: String) -> MonitorChoice { MonitorChoice(patterns: [pattern], title: pattern, detail: "") }

    // An explicit pick equal to the default is stored; Use default clears it; Undo restores it.
    let defaultMode = model.defaultMode
    model.setOverride(defaultMode, "4")
    check(model.storedMode("4") == defaultMode && !model.followsDefault("4"), "A pick equal to the default is stored")
    model.useDefault("4")
    check(model.storedMode("4") == nil && model.followsDefault("4"), "Use default clears the stored behaviour")
    check(feedback.performUndo() && model.storedMode("4") == defaultMode, "Undo restores the stored behaviour")

    // An empty pin applies at once.
    model.requestPin("chat", choice("DELL U2723QE"))
    check(model.pinRequest == nil && model.pinnedPatterns("chat") == ["DELL U2723QE"], "An empty pin applies at once")
    await settle()
    // A single connected pin moves at once.
    model.requestPin("chat", choice("Built-in Retina Display"))
    check(model.pinRequest == nil && model.pinnedPatterns("chat") == ["Built-in Retina Display"],
          "A single connected pin moves at once")
    await settle()
    // A single pin to a display that is not connected asks, with Add as a fallback first.
    model.assign("lab", patterns: ["LG ULTRAFINE"])
    await settle()
    model.requestPin("lab", choice("DELL U2723QE"))
    guard let request = model.pinRequest else { fail("A pin to an unplugged display asks first") }
    check(request.options.first == .addFallback && request.options[request.defaultIndex] == .addFallback,
          "The fallback is the default when the first display is not connected")
    check(model.pinnedPatterns("lab") == ["LG ULTRAFINE"], "Nothing is written before a choice")
    model.resolvePin(.addFallback)
    check(model.pinnedPatterns("lab") == ["LG ULTRAFINE", "DELL U2723QE"], "Add as a fallback appends")
    await settle()
    check(feedback.performUndo() && model.pinnedPatterns("lab") == ["LG ULTRAFINE"], "Undo restores the previous order")
    await settle()

    // Two or more entries ask, with Make first as the default when the first display is connected.
    model.assign("mail", patterns: ["Built-in Retina Display", "LG ULTRAFINE"])
    await settle()
    model.requestPin("mail", choice("DELL U2723QE"))
    guard let several = model.pinRequest else { fail("Two entries ask first") }
    check(several.options[several.defaultIndex] == .makeFirst, "Make first is the default with a connected first display")
    model.resolvePin(.makeFirst)
    check(model.pinnedPatterns("mail") == ["DELL U2723QE", "Built-in Retina Display", "LG ULTRAFINE"], "Make first")
    await settle()
    model.requestPin("mail", choice("LG ULTRAFINE"))
    model.resolvePin(.only)
    check(model.pinnedPatterns("mail") == ["LG ULTRAFINE"], "Only keeps one display")
    await settle()
    model.requestPin("mail", MonitorChoice(patterns: [], title: L.anyDisplay, detail: ""))
    check(model.pinRequest?.options == [.removeAll], "Any display with an unplugged pin asks")
    model.resolvePin(.removeAll)
    check(model.pinnedPatterns("mail").isEmpty, "Remove all")
    await settle()
    check(feedback.performUndo() && model.pinnedPatterns("mail") == ["LG ULTRAFINE"], "Undo restores the pins")
    await settle()
    check(AppModel.pinResult(.makeFirst, current: ["A", "B", "C"], target: ["B"]) == ["B", "A", "C"],
          "Make first moves an existing entry to the front")
}

private func testArrangement() {
    func d(_ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Display {
        Display(name: name, frame: CGRect(x: x, y: y, width: w, height: h))
    }
    // The owner's case: the built-in display outside the main monitor's bottom-left and a
    // portrait monitor outside its bottom-right.
    let main = d("LG ULTRAFINE (2)", 0, 0, 1920, 1080)
    let portrait = d("LG ULTRAFINE (1)", 1920, -473, 1080, 1920)
    let builtIn = d("Built-in Retina Display", -1512, -500, 1512, 982)
    let warnings = Arrangement.check([main, portrait, builtIn])
    check(warnings.count == 1 && warnings[0].display == main.name, "Flag only the main monitor")
    check(warnings[0].left == [builtIn.name] && warnings[0].right == [portrait.name], "Name both neighbours")
    check(warnings[0].suggestion == .init(neighbour: portrait.name, raise: 582), "Suggest the smallest raise")
    check(warnings[0].message.contains(main.name) && warnings[0].advice.contains("582"), "Explain the fix")
    check(ArrangementWarning.guide.fragment == "proper-monitor-arrangement", "Link AeroSpace's guide")
    // Applying the suggestion clears the warning.
    check(Arrangement.check([main, d(portrait.name, 1920, 109, 1080, 1920), builtIn]).isEmpty, "Raised enough")
    check(!Arrangement.check([main, d(portrait.name, 1920, 108, 1080, 1920), builtIn]).isEmpty, "One point short")
    // The current two-monitor setup and a single monitor are fine.
    check(Arrangement.check([main, portrait]).isEmpty, "One free corner is enough")
    check(Arrangement.check([main]).isEmpty && Arrangement.check([]).isEmpty, "Nothing to collide with")
    // Three bottom-aligned monitors in a row: the middle one has no free corner (AeroSpace figure 5).
    let row = [d("A", -1920, 0, 1920, 1080), d("B", 0, 0, 1920, 1080), d("C", 1920, 0, 1920, 1080)]
    check(Arrangement.check(row).map(\.display) == ["B"], "Middle of a bottom-aligned row")
    // Neighbours above the bottom-corner probes do not count.
    check(Arrangement.check([main, d("L", -1920, 200, 1920, 1080), d("R", 1920, 200, 1920, 1080)]).isEmpty,
          "Side monitors raised above the corners")
    // A wide monitor directly below covers both corners; raising it cannot help.
    let below = Arrangement.check([main, d("Wide", -500, -1440, 3440, 1440)])
    check(below.count == 1 && below[0].suggestion == nil && below[0].left == ["Wide"], "Monitor underneath")
    check(below[0].advice.contains(main.name), "Generic advice still names the monitor")
    // Stacked exactly on top, the upper monitor has the lower one under both corners
    // (AeroSpace figure 7); shifting it sideways by more than 10% frees a corner.
    let stacked = Arrangement.check([main, d("Top", 0, 1080, 1920, 1080)])
    check(stacked.map(\.display) == ["Top"] && stacked[0].suggestion == nil, "Stacked vertically")
    check(Arrangement.check([main, d("Top", 200, 1080, 1920, 1080)]).isEmpty, "Offset stack")
}

private func testMouseSideButtons() {
    // Back (3) and Forward (4) in `.workspaces` mode step previous / next.
    check(MouseSideButtons.action(buttonNumber: 3, mode: .workspaces, modifiers: [], enabled: true) == .previous,
          "Back button steps previous in workspaces mode")
    check(MouseSideButtons.action(buttonNumber: 4, mode: .workspaces, modifiers: [], enabled: true) == .next,
          "Forward button steps next in workspaces mode")

    // `.forwardOnly` leaves Back untouched and maps Forward to next.
    check(MouseSideButtons.action(buttonNumber: 3, mode: .forwardOnly, modifiers: [], enabled: true) == nil,
          "Back button passes through in forwardOnly mode")
    check(MouseSideButtons.action(buttonNumber: 4, mode: .forwardOnly, modifiers: [], enabled: true) == .next,
          "Forward button steps next in forwardOnly mode")

    // `.off` passes everything through.
    check(MouseSideButtons.action(buttonNumber: 3, mode: .off, modifiers: [], enabled: true) == nil
          && MouseSideButtons.action(buttonNumber: 4, mode: .off, modifiers: [], enabled: true) == nil,
          "Off mode never intercepts side buttons")

    // Holding ⌘ passes through to browsers/apps.
    check(MouseSideButtons.action(buttonNumber: 3, mode: .workspaces, modifiers: .maskCommand, enabled: true) == nil
          && MouseSideButtons.action(buttonNumber: 4, mode: .workspaces, modifiers: .maskCommand, enabled: true) == nil,
          "Command modifier passes side buttons through")

    // Paused / offline (`enabled: false`) passes everything through.
    check(MouseSideButtons.action(buttonNumber: 3, mode: .workspaces, modifiers: [], enabled: false) == nil
          && MouseSideButtons.action(buttonNumber: 4, mode: .workspaces, modifiers: [], enabled: false) == nil,
          "Paused or offline never intercepts side buttons")

    // Left (0), Right (1), Middle (2), and extra buttons (5) are never intercepted.
    for button: Int64 in [0, 1, 2, 5] {
        check(MouseSideButtons.action(buttonNumber: button, mode: .workspaces, modifiers: [], enabled: true) == nil,
              "Button \(button) is never intercepted")
    }

    // Custom bindings: each of Back, Forward and Middle runs its own action; left, right and extra buttons never.
    let custom = MouseButtonBindings(back: .shortcut("undo"), forward: .previousWorkspace, middle: .shortcut("panel"))
    check(MouseSideButtons.action(buttonNumber: 3, bindings: custom, modifiers: [], enabled: true) == .shortcut("undo")
          && MouseSideButtons.action(buttonNumber: 4, bindings: custom, modifiers: [], enabled: true) == .previousWorkspace
          && MouseSideButtons.action(buttonNumber: 2, bindings: custom, modifiers: [], enabled: true) == .shortcut("panel"),
          "Custom bindings route each button")
    check([0, 1, 5].allSatisfy { MouseSideButtons.action(buttonNumber: $0, bindings: custom, modifiers: [], enabled: true) == nil }
          && MouseSideButtons.action(buttonNumber: 2, bindings: custom, modifiers: .maskCommand, enabled: true) == nil
          && MouseSideButtons.action(buttonNumber: 2, bindings: custom, modifiers: [], enabled: false) == nil,
          "Custom bindings keep the ⌘ and paused pass-through")
    // A button left on Normal click inside Custom, and the middle button in every preset, keep their click.
    let sideOnly = MouseButtonBindings(back: .shortcut("panel"), forward: .nextWorkspace)
    check(sideOnly.mode == .custom && sideOnly[.middle] == .passThrough
          && MouseSideButtons.action(buttonNumber: 2, bindings: sideOnly, modifiers: [], enabled: true) == nil
          && MouseSideButtons.action(buttonNumber: 3, bindings: sideOnly, modifiers: [], enabled: true) == .shortcut("panel"),
          "A button on Normal click passes through while the others act")
    check(MouseSideButtonsMode.allCases.compactMap { MouseButtonBindings.preset($0) }.allSatisfy {
              MouseSideButtons.action(buttonNumber: 2, bindings: $0, modifiers: [], enabled: true) == nil
          }, "No preset takes the middle click")

    // Presets and bindings agree, and the stored form round-trips.
    check(MouseSideButtonsMode.allCases.allSatisfy { MouseButtonBindings.preset($0).map { $0.mode } ?? .custom == $0 },
          "Each preset is recognised from its bindings")
    check(custom.mode == .custom && MouseButtonBindings.off.allPassThrough && !custom.allPassThrough,
          "Custom bindings are not a preset")
    let data = try! JSONEncoder().encode(custom)
    check((try? JSONDecoder().decode(MouseButtonBindings.self, from: data)) == custom, "Bindings round-trip")
    check((try? JSONDecoder().decode(MouseButtonBindings.self, from: Data(#"{"back":"bogus"}"#.utf8))) == .off,
          "Unknown or missing buttons keep their normal click")
    check(MouseButtonAction(rawValue: "key:next") == .shortcut("next") && MouseButtonAction(rawValue: "next") == .nextWorkspace
          && MouseButtonAction(rawValue: "key:") == nil, "Workspace steps and shortcut keys stay distinct")
    check(!MouseButtonAction.shortcut(ModeAction.undoLayout.key).isAvailable(integrated: false)
          && MouseButtonAction.shortcut(ModeAction.undoLayout.key).isAvailable(integrated: true),
          "Window behaviour actions need built-in tiling")
    check((try? JSONDecoder().decode(MouseButtonBindings.self, from: Data(#"{"middle":"key:bogus","back":"key:panel"}"#.utf8)))
          == MouseButtonBindings(back: .shortcut("panel")),
          "A stored shortcut key that no longer exists keeps the normal click")
    let layoutOnly = MouseButtonBindings(back: .shortcut("undo"), middle: .shortcut("panel"))
    check(layoutOnly.usable(integrated: true) == layoutOnly
          && layoutOnly.usable(integrated: false) == MouseButtonBindings(middle: .shortcut("panel"))
          && MouseButtonBindings(back: .shortcut("undo")).usable(integrated: false).allPassThrough,
          "With a separate AeroSpace, layout actions pass the click to the app instead of swallowing it")
}

do {
    // `-AppleLanguages (en)` chooses the language of the interface, see scripts/test.sh
    if CommandLine.arguments.count > 1, CommandLine.arguments[1] != "-AppleLanguages" {
        try mockCLI(Array(CommandLine.arguments.dropFirst()))
    } else {
        // The unified window mode is on by default. Most tests cover the three behaviours, which stay available
        // for this release with the flag off, so they run with it off; the unified tests set it on in their own
        // defaults, which wins over this registration.
        UserDefaults.standard.register(defaults: [UnifiedMode.key: false])
        // As the app does at launch: some tests below run off the main thread and read the key labels it makes.
        MainActor.assumeIsolated { KeyboardLabels.refresh() }
        let spaces = try testCLI()
        try testParsing(spaces)
        testCycle(spaces)
        MainActor.assumeIsolated {
            testStrip(spaces)
            testAppModel(spaces)
            testPanelCapturesOnlyWhileOpen()
            testEmptyDesktopWindow()
        }
        testEvents()
        testMouseSideButtons()
        MainActor.assumeIsolated { testMouseShortcuts() }
        testArrangement()
        try testConfigEditor()
        print("PASS: CLI, workspace parsing, monitor cycling, the Strip, the app model, subscription events, built-in mouse buttons, monitor arrangement and config editing")
        Task { @MainActor in
            await testModes()
            await testModeEdges()
            await testModeGaps()
            await testFollowScreen()
            await testLayoutDirection()
            testLayoutShapes()
            testHotkeyEdges()
            testHotkeyGaps()
            testStageManager()
            await testUnifiedModeMigration()
            await testUnifiedHost()
            await testUnifiedPanel()
            await testLayoutFamilies()
            await testKeepLayoutWords()
            testPermissionGuide()
            testFloatingHint()
            testMaximizedHint()
            testPanelTexts()
            do {
                try await testModelEdits()
                try await testCleanInstall()
                try await testFullscreenSpaces()
                try await testUpdates()
                try await testFoundation()
                try await testReviewFixes()
                try await testUsabilityFixes()
                try await testConfigReadOffMain()
                try await testKeyMapping()
            } catch {
                fail("Unexpected test error: \(error)")
            }
            testLanguage()
            testMenuBar()
            await testWindowCards()
            testSettingsPages()
            testHoldShortcuts()
            testCommandNames()
            await testMouseGestures()
            testTrackpadSwipes()
            testTrackpadChance()
            await testTrackpadGestures()
            testTrackpadSettings()
            testMainWindow()
            await testSnapAndFixes()
            await testMoveBetweenSlots()
            await testWindowPlaces()
            print("PASS: window modes, layout math, custom layouts, shortcuts, hotkeys, Stage Manager, edge cases, undo, pinning, drag-snap and the UI 2.0 surfaces")
            exit(0)
        }
        dispatchMain()
    }
} catch {
    fail("Unexpected test error: \(error)")
}
