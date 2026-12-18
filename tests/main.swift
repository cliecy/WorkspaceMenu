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
        ]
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
}

// The Strip as the app builds it from parsed workspaces: one group per display, the level choice with
// hysteresis, short names and the "+N" overflow.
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
    func pills(_ level: Int) -> [(name: String, icons: Int, extra: Int)] {
        MenuBarStrip.layout(content, level: level).compactMap { item in
            if case .pill(let space, let icons, let extra) = item.kind { return (space.name, icons, extra) }
            return nil
        }
    }
    let l0 = pills(0)
    check(!l0.map(\.name).contains("9") && l0.map(\.name).contains("5") && l0.map(\.name).contains("8"),
          "Empty workspaces hide, but focused and shown ones stay")
    check(l0.first { $0.name == "chat-room-long" }.map { $0.icons == 3 && $0.extra == 2 } == true, "3 icons, then +N")
    check(L.shortName("chat-room-long") == "chat-ro…", "Names shorten through L.shortName")
    check(MenuBarStrip.pillWidth("chat-room-long", icons: 0, extra: 0) == MenuBarStrip.pillWidth("chat-ro…", icons: 0, extra: 0),
          "Pills draw the short name")

    let measure = { MenuBarStrip.measure(content, level: $0) }
    check(MenuBarStrip.level(budget: measure(0), current: 0, measure: measure) == 0, "Everything fits at L0")
    check(MenuBarStrip.level(budget: measure(2), current: 0, measure: measure) == 2, "Use the lowest level that fits")
    check(MenuBarStrip.level(budget: measure(1) + 10, current: 2, measure: measure) == 2, "Hysteresis keeps the level")
    check(MenuBarStrip.level(budget: measure(1) + 24, current: 2, measure: measure) == 1, "Step back with 24 pt to spare")
    check(MenuBarStrip.level(model: model, budget: 1, current: 0) == MenuBarStrip.maxLevel, "Nothing fits: the last level")

    let counts = MenuBarStrip.layout(content, level: 4).compactMap { item -> Int? in
        if case .count(let n) = item.kind { return n }
        return nil
    }
    check(pills(4).map(\.name) == ["S", "5", "8"], "L4 keeps each display's shown workspace")
    check(counts == [3, 1, 1], "L4 counts the other occupied workspaces as +N")
    let host = MenuBarStripHost(model: model)
    check(host.level == 0 && host.strip == nil, "The host renders only when asked")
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
    check(Density.allCases.map(\.rawValue) == ["full", "numbers", "current"], "Density keeps its stored values")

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

private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures")

private func testDiagnostics() throws {
    let devices = try InputDevice.parse(Data(contentsOf: fixtures.appendingPathComponent("devices.json")))
    let config = try Data(contentsOf: fixtures.appendingPathComponent("karabiner.json"))
    let profile = try KarabinerProfile(config)
    check(profile.mouseRules.count == 3, "Collect device_if identifiers from enabled mouse-button rules only")
    let reports = DeviceReport.analyze(devices, profile)
    func issues(_ vendor: Int, _ product: Int, keyboard: Bool? = nil) -> [DeviceReport.Issue]? {
        reports.first {
            $0.device.vendor == vendor && $0.device.product == product
                && (keyboard == nil || $0.device.keyboard == keyboard)
        }?.issues
    }
    check(reports.count == 10, "List physical keyboards and pointers, not virtual or consumer-only devices")
    check(reports.filter(\.device.builtIn).allSatisfy(\.issues.isEmpty), "Never flag built-in devices")
    check(issues(14391, 16433, keyboard: false) == [], "A mapped mouse with a devices entry is fine")
    check(issues(14391, 16433, keyboard: true) == [], "Respect a deliberate ignore entry")
    check(issues(14391, 16424) == [.unrecognizedMouse, .ungrabbed],
          "A known mouse in an unmapped connection mode falls through to the fallback")
    check(issues(13652, 62771) == [.ungrabbed], "Flag a keyboard that also reports a pointer")
    check(reports.first { $0.device.product == 62771 }?.role == "keyboard", "LT95PRO is a keyboard, not a mouse")
    check(issues(13652, 62891) == [], "A deliberate ignore entry is not reported as ungrabbed")
    check(issues(1133, 50000) == [.unrecognizedMouse, .ungrabbed], "A disabled rule does not recognize a mouse")
    check(reports.first { $0.device.vendor == 1133 }?.device.name == "Logitech", "Fall back to the manufacturer")
    check(issues(76, 613) == [], "Apple pointers have no side buttons to map")
    check(issues(1241, 41169) == [], "Karabiner grabs plain keyboards without an entry")
    let lt95 = devices.first { $0.product == 62771 }!
    let mouse = devices.first { $0.product == 16424 }!
    let message = InputDiagnostics.message(reports.first { $0.device == mouse }!, .unrecognizedMouse)
    check(message.contains("MCHOSE A7 V3 Pro (14391:16424)"), "Name the device and its IDs")

    // The one-click fix: add a devices entry and touch nothing else.
    let fixed = try KarabinerFix.enable(lt95, in: config)
    let root = try JSONSerialization.jsonObject(with: fixed) as! [String: Any]
    let original = try JSONSerialization.jsonObject(with: config) as! [String: Any]
    let before = (original["profiles"] as! [[String: Any]])[1]
    let after = (root["profiles"] as! [[String: Any]])[1]
    let entries = after["devices"] as! [[String: Any]]
    check(entries.count == 6, "Append exactly one devices entry")
    let added = entries.last!
    check(added["ignore"] as? Bool == false, "The new entry grabs the device")
    check(NSDictionary(dictionary: added["identifiers"] as! [String: Any]).isEqual(to: [
        "vendor_id": 13652, "product_id": 62771, "is_keyboard": true, "is_pointing_device": true,
    ]), "Identify the combo device by both flags")
    check(NSArray(array: Array(entries.prefix(5))).isEqual(to: before["devices"] as! [Any]), "Keep existing entries")
    for key in ["complex_modifications", "virtual_hid_keyboard", "name", "selected"] {
        check((after[key] as! NSObject).isEqual(before[key]), "Preserve \(key)")
    }
    check(NSArray(array: [(root["profiles"] as! [Any])[0]]).isEqual(to: [(original["profiles"] as! [Any])[0]]),
          "Leave other profiles alone")
    let text = String(decoding: fixed, as: UTF8.self)
    check(text.contains("\"mouse_motion_to_scroll.speed\" : 0.25"), "Keep fractional parameters exact")
    check(text.contains("\"selected\" : true") && text.hasSuffix("}\n"), "Write booleans and a final newline")
    let fixedProfile = try KarabinerProfile(fixed)
    check(DeviceReport.analyze([lt95], fixedProfile)[0].issues.isEmpty, "The fix resolves the issue")
    check(try KarabinerFix.enable(lt95, in: fixed) == KarabinerFix.enable(lt95, in: fixed)
          && (try KarabinerProfile(KarabinerFix.enable(lt95, in: fixed))).devices.count == 6, "Idempotent")
    let mpanda = devices.first { $0.product == 62891 }!
    let reenabled = try KarabinerProfile(KarabinerFix.enable(mpanda, in: config))
    check(reenabled.devices.count == 5, "Re-enable an existing entry instead of adding a duplicate")
    check(reenabled.entry(for: mpanda)?["ignore"] as? Bool == false
          && reenabled.entry(for: mpanda)?["simple_modifications"] != nil, "Keep the entry's other settings")
    let bare = try KarabinerProfile(KarabinerFix.enable(lt95, in: Data(#"{"profiles":[{"name":"P"}]}"#.utf8)))
    check(bare.devices.count == 1, "Create the devices list when missing")
    for bad in ["[]", "{\"profiles\":[]}", "not json"] {
        do {
            _ = try KarabinerFix.enable(lt95, in: Data(bad.utf8))
            fail("Reject \(bad)")
        } catch is KarabinerFix.Failure {}
    }

    // Backup and write on a temporary copy, through a symlink like a dotfiles checkout.
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("Diagnostics \(UUID().uuidString)")
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let real = folder.appendingPathComponent("karabiner.json")
    let link = folder.appendingPathComponent("link.json")
    try config.write(to: real)
    try files.createSymbolicLink(at: link, withDestinationURL: real)
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 12, 18, 13, 7, 9)
    let date = Calendar.current.date(from: parts)!
    let backup = try KarabinerFix.apply(lt95, to: link, now: date)
    check(backup.lastPathComponent == "karabiner.json.bak-20261218-130709", "Use the owner's backup naming")
    check(try Data(contentsOf: backup) == config, "Back up the original bytes")
    check(try Data(contentsOf: real) == fixed, "Write the fixed JSON to the real file")
    check((try? files.destinationOfSymbolicLink(atPath: link.path)) != nil, "Keep the symlink")
    do {
        try KarabinerFix.apply(lt95, to: link, now: date)
        fail("Never overwrite an existing backup")
    } catch is KarabinerFix.Failure { fail("Wrong error") } catch {}

    // Side-button mode.
    let lock = folder.appendingPathComponent("sync.lock")
    check(!MouseMode.syncRunning(lock: lock), "No lock file means no sync script")
    try "\(getpid())\n".write(to: lock, atomically: true, encoding: .utf8)
    check(MouseMode.syncRunning(lock: lock), "A live lock holder means the sync script runs")
    try "999999\n".write(to: lock, atomically: true, encoding: .utf8)
    check(!MouseMode.syncRunning(lock: lock), "Ignore a stale lock")
    check(MouseMode.resolve(karabiner: true, sync: true, aerospaceEnabled: true) == .workspaceMenu, "Mapping")
    for (k, s, a) in [(false, true, true), (true, false, true), (true, true, false)] {
        guard case .fallback = MouseMode.resolve(karabiner: k, sync: s, aerospaceEnabled: a) else {
            fail("Fallback when any link is missing")
        }
    }
    check(InputDiagnostics.collect(cli: nil) == InputDiagnostics(karabinerInstalled: false),
          "Handle Karabiner not being installed")
}

do {
    if CommandLine.arguments.count > 1 {
        try mockCLI(Array(CommandLine.arguments.dropFirst()))
    } else {
        let spaces = try testCLI()
        try testParsing(spaces)
        testCycle(spaces)
        MainActor.assumeIsolated {
            testStrip(spaces)
            testAppModel(spaces)
        }
        testEvents()
        try testDiagnostics()
        testArrangement()
        try testConfigEditor()
        print("PASS: CLI, workspace parsing, monitor cycling, the Strip, the app model, subscription events, input diagnostics, monitor arrangement and config editing")
        Task { @MainActor in
            await testModes()
            await testModeEdges()
            await testModeGaps()
            testHotkeyEdges()
            testHotkeyGaps()
            testStageManager()
            do {
                try await testModelEdits()
                try await testFoundation()
                try await testReviewFixes()
                try await testUsabilityFixes()
            } catch {
                fail("Unexpected test error: \(error)")
            }
            testMenuBar()
            testSettingsPages()
            testMainWindow()
            await testSnapAndFixes()
            print("PASS: window modes, layout math, custom layouts, shortcuts, hotkeys, Stage Manager, edge cases, undo, pinning, drag-snap and the UI 2.0 surfaces")
            exit(0)
        }
        dispatchMain()
    }
} catch {
    fail("Unexpected test error: \(error)")
}
