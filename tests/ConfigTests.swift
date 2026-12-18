import Foundation

// Tests for the aerospace.toml editor. Everything runs on temporary copies.

private func fail(_ message: String, line: UInt = #line) -> Never {
    FileHandle.standardError.write(Data("tests/ConfigTests.swift:\(line): \(message)\n".utf8))
    exit(1)
}

private func check(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result { fail(message, line: line) }
}

/// A real TOML parser checks every edited file: Python's tomllib, which the test suite already needs.
private func tomllib(_ url: URL) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["python3", "-I", "-c", "import sys, tomllib; tomllib.load(open(sys.argv[1], 'rb'))", url.path]
    let errors = Pipe()
    process.standardError = errors
    process.standardOutput = FileHandle.nullDevice
    do { try process.run() } catch { return "python3 unavailable" }
    let data = (try? errors.fileHandleForReading.readToEnd()) ?? Data()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? nil : String(decoding: data, as: UTF8.self)
}

private func parses(_ text: String) -> Bool {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("toml-check-\(UUID().uuidString).toml")
    defer { try? FileManager.default.removeItem(at: url) }
    guard (try? Data(text.utf8).write(to: url)) != nil else { return false }
    return tomllib(url) == nil
}

/// Lines removed from `old` and added in `new`, ignoring order-preserving unchanged lines.
private func changes(_ old: String, _ new: String) -> (removed: [String], added: [String]) {
    let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
    let diff = b.difference(from: a)
    var removed: [String] = [], added: [String] = []
    for change in diff {
        switch change {
        case .remove(_, let line, _): removed.append(line)
        case .insert(_, let line, _): added.append(line)
        }
    }
    return (removed, added)
}

private func edit(_ text: String, _ change: (inout WorkspaceConfig) -> Void) throws -> String {
    var document = try TOMLDocument(text)
    let old = WorkspaceConfig(document)
    var new = old
    change(&new)
    try WorkspaceConfig.apply(from: old, to: new, in: &document)
    check(parses(document.text), "Edited file parses as TOML:\n\(document.text)")
    var expected = new, actual = WorkspaceConfig(try TOMLDocument(document.text))
    expected.workspaces = []
    actual.workspaces = []
    for (name, patterns) in expected.assignments where patterns.isEmpty { expected.assignments[name] = nil }
    check(actual == expected, "Edited file reads back as requested: \(actual) vs \(expected)")
    return document.text
}

private let sample = #"""
# AeroSpace 配置 · comments must survive
start-at-login = false
persistent-workspaces = ['1', '2', '3', 'S']   # trailing comment
default-root-container-layout = 'tiles'
default-root-container-orientation = 'auto'
after-startup-command = [
    'exec-and-forget echo "[gaps] # not a table"',  # comment inside an array
]
notes = """
multi-line string with [workspace-to-monitor-force-assignment]
1 = 'not a key'
"""

[key-mapping]
preset = 'qwerty'

# Omarchy gaps
[gaps]
inner.horizontal = 5
inner.vertical = 5
outer.left = 10
outer.right = 10
outer.top = 10
outer.bottom = 10

# 工作区固定：each list tries displays in order
[workspace-to-monitor-force-assignment]
1 = ['EV3895', 'LG ULTRAFINE \(2\)', 'main']
2 = ['EV3895', 'LG ULTRAFINE \(2\)', 'main']
3 = 'U2718Q'   # keep me

[mode.main.binding]
alt-i = "exec-and-forget a=/x; msg=$(\"$a\" list --format '%{workspace}') # not a comment"
alt-1 = 'workspace 1'
"""#

func testConfigEditor() throws {
    check(parses(sample), "The sample config is valid TOML")
    let document = try TOMLDocument(sample)
    let config = WorkspaceConfig(document)
    check(config.workspaces == ["1", "2", "3", "S"], "List assigned, then persistent workspaces")
    check(config.assignments["1"] == ["EV3895", #"LG ULTRAFINE \(2\)"#, "main"], "Read fallback lists verbatim")
    check(config.assignments["3"] == ["U2718Q"] && config.assignments["S"] == nil, "Read single patterns")
    check(config.layout == "tiles" && config.orientation == "auto", "Read layout defaults")
    check(config.innerGap == 5 && config.outerGap == 10, "Read uniform gaps")
    check(document.value(["mode", "main", "binding", "alt-1"]) == .string("workspace 1"), "Track tables")
    check(document.value(["workspace-to-monitor-force-assignment", "1"]) != .string("not a key"),
          "Ignore table-like text inside multi-line strings")

    // Change one assignment: exactly that line changes, its neighbours and comments stay.
    var text = try edit(sample) { $0.assignments["3"] = ["built-in"] }
    var diff = changes(sample, text)
    check(diff.removed == ["3 = 'U2718Q'   # keep me"] && diff.added == ["3 = 'built-in'   # keep me"],
          "Replace only the value of a changed assignment: \(diff)")

    // Add an assignment for a workspace that had none: it joins the existing table.
    text = try edit(sample) { $0.assignments["S"] = ["main"] }
    diff = changes(sample, text)
    check(diff.removed.isEmpty && diff.added == ["S = 'main'"], "Insert one new assignment: \(diff)")
    check(text.contains("3 = 'U2718Q'   # keep me\nS = 'main'\n\n[mode.main.binding]"),
          "Insert after the table's last entry")

    // A list stays a list; a regex in a connected monitor's name is written literally.
    text = try edit(sample) { $0.assignments["2"] = [#"LG ULTRAFINE \(1\)"#, "secondary"] }
    check(changes(sample, text).added == [#"2 = ['LG ULTRAFINE \(1\)', 'secondary']"#], "Write a fallback list")

    // Remove an assignment: its line goes, the comment above the table stays.
    text = try edit(sample) { $0.assignments["1"] = [] }
    diff = changes(sample, text)
    check(diff.removed == [#"1 = ['EV3895', 'LG ULTRAFINE \(2\)', 'main']"#] && diff.added.isEmpty,
          "Remove only the assignment line: \(diff)")
    check(text.contains("# 工作区固定：each list tries displays in order\n[workspace-to-monitor-force-assignment]\n2 = "),
          "Keep the comment and header when removing an entry")

    // Gaps and defaults.
    text = try edit(sample) {
        $0.innerGap = 8
        $0.outerGap = 0
        $0.layout = "accordion"
        $0.orientation = "vertical"
    }
    diff = changes(sample, text)
    check(diff.removed.count == 8 && diff.added.count == 8, "Change exactly eight lines: \(diff)")
    for line in ["inner.horizontal = 8", "inner.vertical = 8", "outer.left = 0", "outer.bottom = 0",
                 "default-root-container-layout = 'accordion'", "default-root-container-orientation = 'vertical'"] {
        check(diff.added.contains(line), "Write \(line)")
    }
    for line in sample.components(separatedBy: "\n") where line.hasPrefix("#") || line.contains("# ") {
        check(text.contains(line), "Preserve comment line: \(line)")
    }
    check(try edit(sample) { _ in } == sample, "An unchanged config is byte-for-byte identical")

    // The default-config style: dotted gaps at the top level and no assignment table.
    let plain = """
    # defaults
    default-root-container-layout = 'tiles'
    gaps.inner.horizontal = 0
    gaps.inner.vertical =   0
    gaps.outer.left =       0
    gaps.outer.bottom =     0
    gaps.outer.top =        0
    gaps.outer.right =      0

    [mode.main.binding]
    alt-1 = 'workspace 1'
    """
    text = try edit(plain) {
        $0.assignments["1"] = ["built-in"]
        $0.assignments["web dev"] = ["main"]
        $0.outerGap = 12
        $0.orientation = "horizontal"
    }
    check(text.contains("gaps.inner.vertical =   0\n"), "Keep alignment of untouched dotted keys")
    check(text.contains("gaps.outer.left =       12\n"), "Edit dotted top-level gaps in place")
    check(text.hasSuffix("\n[workspace-to-monitor-force-assignment]\n1 = 'built-in'\n\"web dev\" = 'main'\n"),
          "Create the missing table at the end, quoting unusual names:\n\(text)")
    check(text.contains("default-root-container-layout = 'tiles'\ndefault-root-container-orientation = 'horizontal'\n"),
          "Add a missing top-level key after the existing ones")

    // No gaps at all, no top-level keys: new keys go before the first table, gaps get a table.
    let bare = "[mode.main.binding]\nalt-1 = 'workspace 1'"
    text = try edit(bare) {
        $0.innerGap = 4
        $0.layout = "accordion"
    }
    check(text.hasPrefix("default-root-container-layout = 'accordion'\n\n[mode.main.binding]\n"),
          "Insert a top-level key before the first table:\n\(text)")
    check(text.hasSuffix("alt-1 = 'workspace 1'\n\n[gaps]\ninner.horizontal = 4\ninner.vertical = 4\n"),
          "Create a gaps table when none exists:\n\(text)")
    check(try edit("") { $0.assignments["1"] = ["main"] } == "\n[workspace-to-monitor-force-assignment]\n1 = 'main'\n",
          "Handle an empty file")

    // Per-display gaps are kept unless the user picks one value.
    let custom = "[gaps]\ninner.horizontal = [{ monitor.main = 16 }, 8]\ninner.vertical = 8\n"
    check(WorkspaceConfig(try TOMLDocument(custom)).innerGap == nil, "Show per-display gaps as custom")
    check(try edit(custom) { $0.layout = "tiles"; $0.outerGap = 0 } == custom, "Leave custom gaps alone")
    text = try edit(custom) { $0.innerGap = 3 }
    check(text == "[gaps]\ninner.horizontal = 3\ninner.vertical = 3\n", "Replace custom gaps when asked")

    // Quoting and line endings.
    check(TOMLDocument.quote("it's") == #""it's""# && TOMLDocument.quote(#"a\(b)"#) == #"'a\(b)'"#, "Quote values")
    text = try edit("[workspace-to-monitor-force-assignment]\r\n1 = 'main'\r\n") { $0.assignments["2"] = ["it's"] }
    check(text == "[workspace-to-monitor-force-assignment]\r\n1 = 'main'\r\n2 = \"it's\"\r\n", "Keep CRLF line endings")

    // Inline tables cannot be edited line by line, so refuse rather than guess.
    do {
        var inline = try TOMLDocument("gaps = { inner = { horizontal = 1 } }\n")
        try inline.set(["gaps", "inner", "vertical"], .integer(2))
        fail("Refuse to edit inside inline tables")
    } catch is TOMLEditError {}

    // Invalid files are refused before anything is touched.
    for invalid in ["a = 'unclosed\n", "a = 1\na = 2\n", "[x]\n[x]\n", "a = [1, 2\n", "a = \"\"\"never closed\n",
                    "just words\n", "a = 1 b = 2\n"] {
        check(!parses(invalid), "Python agrees the sample is invalid: \(invalid)")
        do {
            _ = try TOMLDocument(invalid)
            fail("Reject invalid TOML: \(invalid)")
        } catch is TOMLEditError {}
    }

    try testConfigStore()
    try testMonitorChoices()
}

private func testConfigStore() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("Config tests \(UUID().uuidString)")
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("aerospace.toml")
    try Data(sample.utf8).write(to: file)
    try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
    let date = DateComponents(calendar: Calendar.current, year: 2026, month: 12, day: 18, hour: 13, minute: 4, second: 33).date!
    check(ConfigStore.backupName(for: file, at: date) == "aerospace.toml.bak-20261218-130433", "Name backups as before")

    var store = ConfigStore(file: file, validate: tomllib, now: { date })
    let (original, config) = try store.load()
    var changed = config
    changed.assignments["S"] = ["built-in"]
    changed.innerGap = 6

    // A config that fails validation is never written, and no backup or temp file is left behind.
    var rejecting = store
    rejecting.validate = { _ in "engine says no" }
    do {
        _ = try rejecting.save(original: original, from: config, to: changed)
        fail("Stop when validation fails")
    } catch let error as TOMLEditError {
        check(error.message.contains("engine says no"), "Report the validation error")
    }
    check(try String(contentsOf: file, encoding: .utf8) == sample, "Leave the file untouched after a failed check")
    check(try files.contentsOfDirectory(atPath: folder.path) == ["aerospace.toml"], "Clean up after a failed check")

    // A file edited elsewhere since loading is not overwritten.
    do {
        _ = try store.save(original: original + "# stale", from: config, to: changed)
        fail("Detect a file changed on disk")
    } catch is TOMLEditError {}

    // Saving through a symlink edits the real file, keeps permissions and backs up the original.
    let link = folder.appendingPathComponent("linked.toml")
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    store = ConfigStore(file: link, validate: tomllib, now: { date })
    let saved = try store.save(original: original, from: config, to: changed)
    check(saved.file.path == file.resolvingSymlinksInPath().path, "Write through the symlink")
    check(try files.destinationOfSymbolicLink(atPath: link.path) == file.path, "Keep the symlink")
    check(saved.backup?.lastPathComponent == "aerospace.toml.bak-20261218-130433", "Back up with the timestamp")
    check(try String(contentsOf: saved.backup!, encoding: .utf8) == sample, "Back up the original bytes")
    let written = try String(contentsOf: file, encoding: .utf8)
    check(written.contains("S = 'built-in'") && written.contains("inner.vertical = 6"), "Write the edits")
    check((try files.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o640,
          "Keep file permissions")
    check(tomllib(file) == nil, "The saved file parses")

    // A second save in the same second gets a distinct backup.
    var again = WorkspaceConfig(try TOMLDocument(written))
    let before = again
    again.layout = "accordion"
    let second = try store.save(original: written, from: before, to: again)
    check(second.backup?.lastPathComponent == "aerospace.toml.bak-20261218-130433-1", "Never overwrite a backup")
    check(try store.save(original: try String(contentsOf: file, encoding: .utf8), from: again, to: again).backup == nil,
          "Skip the backup when nothing changes")

    // An invalid file on disk is refused and left exactly as it was.
    let broken = "start-at-login = false\n[gaps\ninner.horizontal = 1\n"
    try Data(broken.utf8).write(to: file)
    store = ConfigStore(file: file, validate: tomllib, now: { date.addingTimeInterval(60) })
    do {
        _ = try store.load()
        fail("Refuse to load an invalid file")
    } catch is TOMLEditError {}
    do {
        _ = try store.save(original: broken, from: WorkspaceConfig(), to: changed)
        fail("Refuse to save over an invalid file")
    } catch is TOMLEditError {}
    check(try String(contentsOf: file, encoding: .utf8) == broken, "Leave an invalid file untouched")
    check(!files.fileExists(atPath: folder.appendingPathComponent("aerospace.toml.bak-20261218-130533").path),
          "Do not back up when nothing is written")

    // Locate the config the way the engine does.
    let home = folder.appendingPathComponent("home")
    let xdg = home.appendingPathComponent(".config/aerospace")
    try files.createDirectory(at: xdg, withIntermediateDirectories: true)
    if case .success = ConfigLocation.find(environment: [:], home: home) { fail("Report a missing config") }
    try Data().write(to: xdg.appendingPathComponent("aerospace.toml"))
    check((try? ConfigLocation.find(environment: [:], home: home).get())?.lastPathComponent == "aerospace.toml",
          "Find ~/.config/aerospace/aerospace.toml")
    if case .success = ConfigLocation.find(environment: ["XDG_CONFIG_HOME": "/nonexistent"], home: home) {
        fail("Honor XDG_CONFIG_HOME")
    }
    try Data().write(to: home.appendingPathComponent(".aerospace.toml"))
    if case .success = ConfigLocation.find(environment: [:], home: home) { fail("Report two configs as a conflict") }
}

private func testMonitorChoices() throws {
    let config = WorkspaceConfig(try TOMLDocument(sample))
    let choices = MonitorChoice.options(
        connected: ["EIZO EV3895", "LG ULTRAFINE (1)", "Built-in Retina Display"],
        builtIn: ["Built-in Retina Display"], config: config)
    let patterns = choices.map(\.patterns)
    check(patterns.prefix(4) == [[], ["main"], ["secondary"], ["built-in"]], "Offer none, main, secondary, built-in")
    let chinese = MonitorChoice.options(connected: ["内建视网膜显示器"], builtIn: ["内建视网膜显示器"], config: config)
    check(chinese[3].patterns == ["内建视网膜显示器"], "Match the localized built-in display name")
    var withBuiltIn = config
    withBuiltIn.assignments["S"] = ["built-in"]
    withBuiltIn.workspaces.append("S")
    let clamshell = MonitorChoice.options(connected: ["EIZO EV3895"], config: withBuiltIn).map(\.patterns)
    check(clamshell.filter { $0 == ["built-in"] }.count == 1, "Keep a built-in assignment while the lid is closed")
    check(!MonitorChoice.options(connected: ["EIZO EV3895"], config: config).contains { $0.patterns == ["built-in"] },
          "Hide the built-in option without a built-in display")
    check(choices.contains { $0.patterns == ["EV3895"] && $0.title == "EIZO EV3895" },
          "Reuse the config's pattern for a connected display")
    check(choices.contains { $0.patterns == [#"LG ULTRAFINE \(1\)"#] && $0.title == "LG ULTRAFINE (1)" },
          "Escape a new display name as a pattern")
    check(choices.contains { $0.patterns == [#"LG ULTRAFINE \(2\)"#] && $0.detail == tr("Not connected", "未连接") },
          "Keep a disconnected display from the config")
    check(choices.contains { $0.patterns == ["U2718Q"] }, "Keep a disconnected single assignment")
    check(!patterns.contains(["Built-in Retina Display"]), "Use the built-in keyword for the internal display")
    check(patterns.filter { $0 == ["EV3895", #"LG ULTRAFINE \(2\)"#, "main"] }.count == 1, "Offer each fallback list once")
    check(Set(patterns).count == patterns.count, "No duplicate choices")
    check(MonitorChoice.matches("dell", "DELL U2718Q") && !MonitorChoice.matches("[", "x"), "Match like AeroSpace")
}
