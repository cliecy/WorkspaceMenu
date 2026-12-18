import Foundation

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

private func testLayout(_ spaces: [Workspace]) {
    let icons = Array(repeating: 8, count: spaces.count)
    let wide = BarLayout(spaces: spaces, iconCounts: icons, limit: 800)
    check(wide.counts.allSatisfy { $0 == 4 }, "Cap each workspace at four app icons")
    for (rect, space) in zip(wide.rects, spaces) {
        check(wide.workspace(at: rect.midX) == space.name, "Hit-test workspace \(space.name)")
    }
    check(wide.workspace(at: wide.rects[0].maxX) == "3", "Place shared edges in the next workspace")
    check(wide.workspace(at: wide.rects[2].maxX + 1) == nil, "Leave monitor gaps unassigned")
    check(wide.workspace(at: -1) == nil && wide.workspace(at: wide.width) == nil, "Ignore outside clicks")
    let narrow = BarLayout(spaces: spaces, iconCounts: icons, limit: 150)
    check(narrow.counts == spaces.map { $0.visible ? 1 : 0 }, "Prioritize visible workspaces")
    let tiny = BarLayout(spaces: spaces, iconCounts: icons, limit: 70)
    check(tiny.width <= 70 && tiny.counts.allSatisfy { $0 == 0 }, "Fit labels within a narrow menu bar")
    let empty = BarLayout(spaces: [], iconCounts: [])
    check(empty.width == 0 && empty.workspace(at: 0) == nil, "Handle an empty layout")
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
private func testOverview(_ spaces: [Workspace]) {
    check(EngineMode.resolve(preference: nil, externalRunning: false) == nil, "First launch asks for a mode")
    for preference in [nil, EngineMode.companion, EngineMode.integrated] {
        check(EngineMode.resolve(preference: preference, externalRunning: true) == .companion,
              "External AeroSpace wins on launch")
        check(EngineMode.resolve(preference: preference, externalRunning: false) == preference,
              "Honor a saved choice on the next launch")
    }
    let model = OverviewModel()
    model.spaces = spaces
    check(model.screens.map(\.screen) == [1, 2, 3], "One group per display")
    check(model.filtered(" texT|edit ", screen: nil, occupiedOnly: true).map(\.name) == ["1"], "Find apps")
    check(model.filtered("新規", screen: 2, occupiedOnly: false).isEmpty, "Respect the display filter")
    check(model.filtered("Display | 2", screen: nil, occupiedOnly: true).map(\.name) == ["7"], "Hide empty spaces")
    check(model.filtered("1", screen: 3, occupiedOnly: false).map(\.name) == ["10"], "Find workspaces")
    check(model.filtered("", screen: 3, occupiedOnly: false).count == 3, "Reset search")
    model.connection = .paused
    check(!model.connected, "Allow resume while paused")
    model.connection = .online
    check(model.connected, "Offer workspace actions when online")
}

do {
    if CommandLine.arguments.count > 1 {
        try mockCLI(Array(CommandLine.arguments.dropFirst()))
    } else {
        let spaces = try testCLI()
        try testParsing(spaces)
        testCycle(spaces)
        testLayout(spaces)
        MainActor.assumeIsolated { testOverview(spaces) }
        testEvents()
        print("PASS: CLI, workspace parsing, monitor cycling, layout, overview filters and subscription events")
        Task { @MainActor in
            await testModes()
            print("PASS: window modes, layout math, custom layouts, shortcuts and undo")
            exit(0)
        }
        dispatchMain()
    }
} catch {
    fail("Unexpected test error: \(error)")
}
