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
    try testRules()
    try testBackupPruning()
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

    check(saved.written, "Report the write")

    // Within the backup interval a save writes but keeps the earlier backup as the restore point.
    var again = WorkspaceConfig(try TOMLDocument(written))
    let before = again
    again.layout = "accordion"
    let throttled = try store.save(original: written, from: before, to: again)
    check(throttled.written && throttled.backup == nil, "Throttle backups within the interval")
    check(ConfigStore.backups(for: link).map(\.lastPathComponent) == ["aerospace.toml.bak-20261218-130433"],
          "Only the first backup exists")

    // A second save in the same second, with no throttle, gets a distinct backup.
    store.backupInterval = 0
    var third = WorkspaceConfig(try TOMLDocument(try String(contentsOf: file, encoding: .utf8)))
    let beforeThird = third
    third.orientation = "vertical"
    let second = try store.save(original: try String(contentsOf: file, encoding: .utf8), from: beforeThird, to: third)
    check(second.backup?.lastPathComponent == "aerospace.toml.bak-20261218-130433-1", "Never overwrite a backup")
    let unchanged = try store.save(original: try String(contentsOf: file, encoding: .utf8), from: third, to: third)
    check(unchanged.backup == nil && !unchanged.written, "Skip the backup when nothing changes")
    check(ConfigStore.backups(for: file).map(\.lastPathComponent)
          == ["aerospace.toml.bak-20261218-130433-1", "aerospace.toml.bak-20261218-130433"], "List backups newest first")
    check(ConfigStore.backupDate(second.backup!) == date, "Read a backup's date from its name")

    // After the interval a new backup is made again.
    var later = store
    later.backupInterval = 600
    later.now = { date.addingTimeInterval(601) }
    var fourth = third
    fourth.innerGap = 2
    let afterInterval = try later.save(original: try String(contentsOf: file, encoding: .utf8), from: third, to: fourth)
    check(afterInterval.backup?.lastPathComponent == "aerospace.toml.bak-20261218-131434", "Back up again after the interval")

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

// MARK: - Window rules, bindings and key notation

private let rulesSample = #"""
# rules: comments must survive
start-at-login = false

[mode.main.binding]
alt-1 = 'workspace 1'   # go to 1
alt-shift-1 = ['move-node-to-workspace 1', 'workspace 1']

# Steam floats
[[on-window-detected]]
if.app-id = 'com.valvesoftware.steam'
run = 'layout floating'   # keep me

[[on-window-detected]]
if.app-id = 'com.apple.Safari'
if.window-title-regex-substring = 'Picture in Picture'
check-further-callbacks = true
run = ['layout floating']

# custom: kept as written
[[on-window-detected]]
if.app-name-regex-substring = 'zoom'
run = ['layout floating', 'move-node-to-workspace Z']

[[on-window-detected]]
if.app-id = 'com.tinyspeck.slackmacgap'
run = 'move-node-to-workspace S'
"""#

private func editRules(_ text: String, _ change: (inout [WindowRule]) -> Void) throws -> String {
    var document = try TOMLDocument(text)
    let old = WorkspaceConfig(document)
    var new = old
    change(&new.rules)
    try WorkspaceConfig.apply(from: old, to: new, in: &document)
    check(parses(document.text), "Edited rules parse as TOML:\n\(document.text)")
    let actual = WorkspaceConfig(try TOMLDocument(document.text)).comparable
    let expected = old.merging(old, new).comparable
    check(actual == expected, "Rules read back as requested:\n\(document.text)")
    return document.text
}

private func testRules() throws {
    check(parses(rulesSample), "The rules sample is valid TOML")
    let config = WorkspaceConfig(try TOMLDocument(rulesSample))
    let rules = config.rules
    check(rules.count == 4, "Read every [[on-window-detected]]")
    check(rules[0].editable && rules[0].appId == "com.valvesoftware.steam" && rules[0].action == .float,
          "An app rule is editable")
    check(rules[1].editable && rules[1].title == "Picture in Picture" && rules[1].checkFurther,
          "Read a title condition and check-further-callbacks")
    check(!rules[2].editable && rules[2].otherConditions == ["if.app-name-regex-substring = 'zoom'"]
          && rules[2].summary.contains("zoom"), "An app-name pattern rule is custom and read-only")
    check(rules[3].action == .workspace("S"), "Read a workspace rule")
    check(config.bindings == ["alt-1": ["workspace 1"], "alt-shift-1": ["move-node-to-workspace 1", "workspace 1"]],
          "Read main-mode bindings")

    // Insert first: the new rule goes above the first rule and its comment, everything else stays.
    let pip = WindowRule.make(.float, appId: "com.google.Chrome", title: "Picture in Picture (1)")
    var text = try editRules(rulesSample) { $0.insert(pip, at: 0) }
    var diff = changes(rulesSample, text)
    check(diff.removed.isEmpty, "Inserting removes nothing: \(diff)")
    check(diff.added == ["[[on-window-detected]]", "if.app-id = 'com.google.Chrome'",
                         #"if.window-title-regex-substring = 'Picture in Picture \(1\)'"#, "run = 'layout floating'", ""],
          "Insert one rule with an escaped title: \(diff)")
    check(text.contains("run = 'layout floating'\n\n# Steam floats\n[[on-window-detected]]\nif.app-id = 'com.valvesoftware.steam'"),
          "The new rule sits above the first rule's comment:\n\(text)")
    let readBack = WorkspaceConfig(try TOMLDocument(text)).rules[0]
    check(readBack.title == "Picture in Picture (1)" && readBack.editable, "An escaped title reads back as plain text")

    // A title that is a real pattern is not editable.
    let pattern = WorkspaceConfig(try TOMLDocument("[[on-window-detected]]\nif.app-id = 'a'\nif.window-title-regex-substring = 'a.*b'\nrun = 'layout floating'\n")).rules[0]
    check(!pattern.editable && pattern.titlePattern == "a.*b" && pattern.title == nil, "A regex title is read-only")
    check(WindowRule.unescapeTitle(#"x \(y\)"#) == "x (y)" && WindowRule.unescapeTitle("a.b") == nil
          && WindowRule.unescapeTitle(#"a\"#) == nil, "Un-escape only clean titles")

    // Move: the moved table keeps its bytes, including its comment line.
    text = try editRules(rulesSample) { $0.insert($0.remove(at: 0), at: 2) }
    check(text.contains("run = 'layout floating'   # keep me"), "A moved rule keeps its inline comment")
    var reread = WorkspaceConfig(try TOMLDocument(text)).rules
    check(reread.map(\.appId) == ["com.apple.Safari", nil, "com.valvesoftware.steam", "com.tinyspeck.slackmacgap"],
          "Move a rule down:\n\(text)")
    check(text.contains("# rules: comments must survive") && text.contains("# custom: kept as written")
          && text.contains("# Steam floats"), "Comments stay")
    // Move to the end.
    text = try editRules(rulesSample) { $0.append($0.remove(at: 0)) }
    reread = WorkspaceConfig(try TOMLDocument(text)).rules
    check(reread.last?.appId == "com.valvesoftware.steam" && reread.count == 4, "Move a rule to the end:\n\(text)")
    // Moving the custom rule is allowed; it is copied byte for byte.
    text = try editRules(rulesSample) { $0.insert($0.remove(at: 2), at: 0) }
    check(text.contains("if.app-name-regex-substring = 'zoom'\nrun = ['layout floating', 'move-node-to-workspace Z']"),
          "A custom rule moves verbatim")

    // Remove: only that table goes.
    text = try editRules(rulesSample) { $0.remove(at: 1) }
    diff = changes(rulesSample, text)
    check(diff.added.isEmpty && diff.removed.count == 6 && !text.contains("Safari"), "Remove one rule: \(diff)")
    check(text.contains("# custom: kept as written"), "Removing keeps the next rule's comment")
    text = try editRules(rulesSample) { $0.removeLast() }
    check(!text.contains("slackmacgap") && text.hasSuffix("move-node-to-workspace Z']\n"), "Remove the last rule:\n\(text)")

    // Edit in place: same keys, only the value changes and the comment stays.
    text = try editRules(rulesSample) { $0[0].action = .tile }
    diff = changes(rulesSample, text)
    check(diff.removed == ["run = 'layout floating'   # keep me"] && diff.added == ["run = 'layout tiling'   # keep me"],
          "Edit a rule's action in place: \(diff)")
    // Edit with a new key: the table is written again in place.
    text = try editRules(rulesSample) { $0[3].title = "Huddle" }
    check(text.contains("[[on-window-detected]]\nif.app-id = 'com.tinyspeck.slackmacgap'\nif.window-title-regex-substring = 'Huddle'\nrun = 'move-node-to-workspace S'\n"),
          "Add a title to a rule:\n\(text)")
    // A custom rule cannot be edited.
    do {
        _ = try editRules(rulesSample) { $0[2].commands = ["layout tiling"] }
        fail("Refuse to rewrite a custom rule")
    } catch is TOMLEditError {}

    // No rules yet: a new rule is appended at the end.
    text = try editRules("start-at-login = false\n") { $0.append(.make(.workspace("web dev"), appId: "com.x")) }
    check(text == "start-at-login = false\n\n[[on-window-detected]]\nif.app-id = 'com.x'\nrun = 'move-node-to-workspace \"web dev\"'\n",
          "Append the first rule:\n\(text)")
    check(WorkspaceConfig(try TOMLDocument(text)).rules[0].action == .workspace("web dev"), "Quoted workspace names read back")
    check(try editRules(rulesSample) { _ in } == rulesSample, "Unchanged rules are byte-for-byte identical")

    // Low-level array table operations.
    var document = try TOMLDocument(rulesSample)
    let tables = document.arrayTables
    check(tables.count == 4 && tables.allSatisfy { $0.path == WindowRule.table }, "List array tables")
    try document.moveArrayTable(startingAt: tables[3].lineStart, before: tables[0].lineStart)
    check(WindowRule.parse(document).first?.appId == "com.tinyspeck.slackmacgap", "moveArrayTable before another")
    try document.moveArrayTable(startingAt: document.arrayTables[0].lineStart, before: nil)
    check(WindowRule.parse(document).last?.appId == "com.tinyspeck.slackmacgap", "moveArrayTable to the end")
    try document.insertArrayTable(WindowRule.table, entries: [(["if", "app-id"], .string("first")), (["run"], .string("layout tiling"))],
                                  before: document.arrayTables[0].lineStart)
    try document.appendArrayTable(WindowRule.table, entries: [(["if", "app-id"], .string("last")), (["run"], .string("layout tiling"))])
    check(WindowRule.parse(document).map(\.appId).first == "first" && WindowRule.parse(document).last?.appId == "last",
          "insertArrayTable and appendArrayTable")
    try document.removeArrayTable(startingAt: document.arrayTables[0].lineStart)
    check(document.arrayTables.count == 5 && parses(document.text), "removeArrayTable")
    do {
        try document.removeArrayTable(startingAt: 1)
        fail("Refuse an unknown table")
    } catch let error as TOMLEditError {
        check(error.changedOnDisk, "An unknown table means the file changed")
    }

    // Shadowing.
    let steam = WindowRule.make(.float, appId: "com.valvesoftware.steam")
    let steamTile = WindowRule.make(.tile, appId: "com.valvesoftware.steam")
    let steamTitled = WindowRule.make(.tile, appId: "com.valvesoftware.steam", title: "Friends")
    var everything = WindowRule()
    everything.commands = ["layout floating"]
    var further = steam
    further.checkFurther = true
    check(steamTile.shadowed(by: steam) && steamTitled.shadowed(by: steam), "Same app without a title shadows")
    check(!steamTile.shadowed(by: steamTitled), "A title condition does not catch every window")
    check(!steamTile.shadowed(by: further), "check-further-callbacks lets later rules run")
    check(steamTile.shadowed(by: everything), "A rule without conditions shadows everything")
    check(!steamTile.shadowed(by: .make(.float, appId: "other")), "Another app does not shadow")
    check(!steamTile.shadowed(by: rules[2]), "A custom condition does not catch every window")

    // Merging rules by content after positions changed, as undo does.
    let before = config
    var after = config
    after.rules.insert(pip, at: 0)
    let saved = WorkspaceConfig(try TOMLDocument(try editRules(rulesSample) { $0.insert(pip, at: 0) }))
    let undone = saved.merging(after, before)
    check(undone.rules.map(\.content) == before.rules.map(\.content), "Undo removes the added rule by content")
    let redone = undone.merging(before, after)
    check(redone.rules.map(\.content) == after.rules.map(\.content), "Redo inserts it again in place")
    var moved = config
    moved.rules.swapAt(0, 1)
    check(saved.merging(config, moved).rules.map(\.appId)
          == ["com.google.Chrome", "com.apple.Safari", "com.valvesoftware.steam", nil, "com.tinyspeck.slackmacgap"],
          "A reorder carries over to a newer file")

    // Bindings: change, add, remove; written through mode.main.binding.
    var bindingsDocument = try TOMLDocument(rulesSample)
    var newBindings = config
    newBindings.bindings["alt-1"] = ["workspace one"]
    newBindings.bindings["alt-2"] = ["workspace 2"]
    newBindings.bindings["alt-shift-1"] = nil
    try WorkspaceConfig.apply(from: config, to: newBindings, in: &bindingsDocument)
    diff = changes(rulesSample, bindingsDocument.text)
    check(Set(diff.removed) == ["alt-1 = 'workspace 1'   # go to 1", "alt-shift-1 = ['move-node-to-workspace 1', 'workspace 1']"]
          && Set(diff.added) == ["alt-1 = 'workspace one'   # go to 1", "alt-2 = 'workspace 2'"], "Edit bindings in place: \(diff)")
    check(WorkspaceConfig(bindingsDocument).bindings == newBindings.bindings, "Bindings read back")
    var fresh = try TOMLDocument("start-at-login = false\n")
    var withBinding = WorkspaceConfig(fresh)
    withBinding.bindings["alt-3"] = ["workspace 3"]
    try WorkspaceConfig.apply(from: WorkspaceConfig(fresh), to: withBinding, in: &fresh)
    check(fresh.text == "start-at-login = false\n\n[mode.main.binding]\nalt-3 = 'workspace 3'\n", "Create the binding table:\n\(fresh.text)")

    // AeroSpace key notation.
    check(Shortcut(aerospace: "alt-1") == Shortcut(keyCode: 0x12, modifiers: .option), "alt-1")
    check(Shortcut(aerospace: "cmd-alt-ctrl-shift-leftSquareBracket")
          == Shortcut(keyCode: 0x21, modifiers: [.command, .option, .control, .shift]), "All modifiers and a named key")
    check(Shortcut(aerospace: "alt-f5")?.keyCode == 0x60 && Shortcut(aerospace: "ctrl-enter")?.keyCode == 0x24, "Function keys")
    check(Shortcut(aerospace: "hyper-1") == nil && Shortcut(aerospace: "alt-") == nil && Shortcut(aerospace: "alt-nope") == nil,
          "Reject unknown notation")
    check(Shortcut(keyCode: 0x12, modifiers: [.shift, .option]).aerospace == "alt-shift-1", "Write AeroSpace notation")
    for notation in ["alt-1", "ctrl-cmd-slash", "alt-shift-tab", "f12", "alt-keypadPlus"] {
        check(Shortcut(aerospace: notation)?.aerospace.flatMap { Shortcut(aerospace: $0) } == Shortcut(aerospace: notation),
              "Round-trip \(notation)")
    }
}

private func testBackupPruning() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("Backup tests \(UUID().uuidString)")
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("aerospace.toml")
    try Data("a = 1\n".utf8).write(to: file)
    for minute in 0..<25 {
        try Data().write(to: folder.appendingPathComponent(String(format: "aerospace.toml.bak-20260101-10%02d00", minute)))
    }
    try Data().write(to: folder.appendingPathComponent("other.toml.bak-20260101-100000"))
    var discarded: [String] = []
    var store = ConfigStore(file: file, validate: { _ in nil }, now: {
        DateComponents(calendar: Calendar.current, year: 2026, month: 12, day: 18, hour: 9).date!
    })
    store.discard = { url in
        discarded.append(url.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
    }
    let saved = try store.save(original: "a = 1\n", from: WorkspaceConfig(), to: WorkspaceConfig().with { $0.layout = "accordion" })
    check(saved.backup?.lastPathComponent == "aerospace.toml.bak-20261218-090000", "Back up after a long pause")
    let kept = ConfigStore.backups(for: file)
    check(kept.count == 20 && kept.first == saved.backup, "Keep the 20 newest backups")
    check(discarded.count == 6 && discarded.contains("aerospace.toml.bak-20260101-100000")
          && !discarded.contains("other.toml.bak-20260101-100000"), "Discard the oldest backups of this file only")
}

private extension WorkspaceConfig {
    func with(_ change: (inout WorkspaceConfig) -> Void) -> WorkspaceConfig {
        var copy = self
        change(&copy)
        return copy
    }
}

// MARK: - ConfigService

@MainActor
private func changed(_ service: ConfigService, _ edit: (inout WorkspaceConfig) -> Void) async
    -> (Result<ConfigService.Change, Error>, () -> Void)
{
    var undo: () -> Void = {}
    let result = await withCheckedContinuation { continuation in
        undo = service.change(edit) { continuation.resume(returning: $0) }
    }
    return (result, undo)
}

@MainActor
func testConfigService() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("ConfigService \(UUID().uuidString)")
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let template = home.appendingPathComponent("default-config.toml")
    try Data("# defaults\nstart-at-login = false\n".utf8).write(to: template)

    let service = ConfigService()
    service.environment = [:]
    service.home = home
    service.template = template
    service.coalesce = 0.05
    service.validate = { url in (try? TOMLDocument(String(contentsOf: url, encoding: .utf8))) == nil ? "invalid" : nil }
    service.loadNow()
    check(service.state == .missing && service.editable, "No config file: missing, still editable")

    // The first change creates the file from the defaults and says so.
    let file = home.appendingPathComponent(".config/aerospace/aerospace.toml")
    var (result, undo) = await changed(service) { $0.assignments["1"] = ["main"] }
    guard case .success(let first) = result else { fail("First change failed: \(result)") }
    check(first.created && first.written && service.state == .ready(file), "Create the config on the first change")
    var text = try String(contentsOf: file, encoding: .utf8)
    check(text.hasPrefix("# defaults\nstart-at-login = false\n") && text.contains("1 = 'main'"), "Write the change:\n\(text)")
    check(service.config.assignments["1"] == ["main"], "The loaded config has the change")

    // Changes made together are saved together.
    async let a = changed(service) { $0.assignments["2"] = ["secondary"] }
    async let b = changed(service) { $0.layout = "accordion" }
    let (ra, rb) = await (a, b)
    guard case .success(let second) = ra.0, case .success(let third) = rb.0 else { fail("Coalesced changes failed") }
    check(second == third && !second.created, "Coalesced changes share one save")
    text = try String(contentsOf: file, encoding: .utf8)
    check(text.contains("2 = 'secondary'") && text.contains("default-root-container-layout = 'accordion'"), "Both changes saved")

    // A file changed outside is rebased onto: the outside edit and the new edit both survive.
    try Data((text + "# edited elsewhere\n").utf8).write(to: file)
    (result, _) = await changed(service) { $0.assignments["3"] = ["main"] }
    guard case .success = result else { fail("Replay after an outside change failed: \(result)") }
    text = try String(contentsOf: file, encoding: .utf8)
    check(text.contains("# edited elsewhere") && text.contains("3 = 'main'"), "Replay once after the file changed:\n\(text)")

    // Undo reverts only its own change.
    undo()
    try await Task.sleep(nanoseconds: 400_000_000)
    text = try String(contentsOf: file, encoding: .utf8)
    check(!text.contains("1 = 'main'") && text.contains("3 = 'main'") && text.contains("2 = 'secondary'"),
          "Undo removes only the first change:\n\(text)")

    // An edit that changes nothing completes at once.
    (result, _) = await changed(service) { _ in }
    guard case .success(let none) = result, !none.written else { fail("A no-op change writes nothing") }

    // Rules go through the service too.
    (result, undo) = await changed(service) { $0.rules.insert(.make(.float, appId: "com.x", title: "PiP"), at: 0) }
    check(service.config.rules.first?.title == "PiP" && service.config.rules.first!.id >= 0, "Add a rule")
    undo()
    try await Task.sleep(nanoseconds: 400_000_000)
    let afterUndo = try String(contentsOf: file, encoding: .utf8)
    check(service.config.rules.isEmpty && !afterUndo.contains("com.x"), "Undo a rule")

    // Outside changes with nothing pending reload silently.
    service.reloadIfChangedOnDisk()
    try Data("start-at-login = false\ndefault-root-container-orientation = 'vertical'\n".utf8).write(to: file)
    try files.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
    service.reloadIfChangedOnDisk()
    try await Task.sleep(nanoseconds: 200_000_000)
    check(service.config.orientation == "vertical" && !service.changedOutside, "Reload an outside change")

    // Restore a backup; the current file is backed up first.
    let backups = ConfigStore.backups(for: file)
    check(!backups.isEmpty, "Saving kept a backup")
    let restored = await withCheckedContinuation { continuation in
        service.restore(backups.last!) { continuation.resume(returning: $0) }
    }
    guard case .success(let safety) = restored else { fail("Restore failed: \(restored)") }
    check(try Data(contentsOf: file) == Data(contentsOf: backups.last!), "Restore the backup's bytes")
    check(try String(contentsOf: safety, encoding: .utf8).contains("vertical"), "Back up the replaced file")

    // An existing file is never overwritten when creating one.
    let other = home.appendingPathComponent("other")
    try files.createDirectory(at: other, withIntermediateDirectories: false)
    let existing = other.appendingPathComponent(".aerospace.toml")
    try Data("mine = 1\n".utf8).write(to: existing)
    check(try ConfigService.createConfigFile(template: template, environment: [:], home: other) == existing,
          "Return the existing file")
    check(try String(contentsOf: existing, encoding: .utf8) == "mine = 1\n"
          && !files.fileExists(atPath: other.appendingPathComponent(".config/aerospace/aerospace.toml").path),
          "Never overwrite or add a config")

    // Duplicate and broken files block config changes.
    let blocked = ConfigService()
    blocked.environment = [:]
    blocked.home = other
    blocked.template = template
    let secondFile = other.appendingPathComponent(".config/aerospace/aerospace.toml")
    try files.createDirectory(at: secondFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: secondFile)
    blocked.loadNow()
    guard case .duplicate(let urls) = blocked.state, urls.count == 2, !blocked.editable else { fail("Report two files") }
    (result, _) = await changed(blocked) { $0.layout = "accordion" }
    guard case .failure = result else { fail("Refuse to change a duplicate config") }
    try files.removeItem(at: existing)
    try Data("ok = 1\na = [1,\n".utf8).write(to: secondFile)
    blocked.loadNow()
    guard case .broken(let url, let message) = blocked.state, url == secondFile, message.contains("3") else {
        fail("Report a broken file with its line: \(blocked.state)")
    }
    (result, _) = await changed(blocked) { $0.layout = "accordion" }
    guard case .failure = result else { fail("Refuse to change a broken config") }
    check(try String(contentsOf: secondFile, encoding: .utf8) == "ok = 1\na = [1,\n", "Leave a broken file alone")
}

// MARK: - Health checks

@MainActor
func testHealthChecks() {
    let health = HealthModel()
    let file = URL(fileURLWithPath: "/tmp/aerospace.toml")
    var context = HealthContext(integrated: true, accessibility: true, engine: .running, config: .ready(file),
                                configChangedOutside: false, stageManagerWorkspace: nil,
                                mouseSideButtons: .workspaces, mouseButtonsActive: true)
    var rows = health.checks(context)
    check(rows.map(\.id) == ["accessibility", "engine", "config", "arrangement", "stageManager", "mouse", "trackpad"],
          "Rows in order: \(rows.map(\.id))")
    // Trackpad gestures are off until someone chooses them
    check(rows.allSatisfy { $0.status == ($0.id == "trackpad" ? .idle : .ok) } && rows.allSatisfy { $0.fix == nil || $0.fixTitle != nil },
          "A healthy setup is all ok, and every fix has a title")
    check(health.issueCount(context) == 0, "Healthy setup has zero issues")

    // Built-in mouse side buttons health states: off, paused, missing Accessibility, active.
    var offContext = context
    offContext.mouseSideButtons = .off
    let offRow = HealthModel.mouseCheck(offContext)
    check(offRow.status == .idle && offRow.fix == .openShortcuts, "Off mouse side buttons is idle with Shortcuts link")

    var pausedMouse = context
    pausedMouse.engine = .paused
    check(HealthModel.mouseCheck(pausedMouse).status == .idle, "Paused tiling sets mouse row to idle")

    var companionNoAx = context
    companionNoAx.integrated = false
    companionNoAx.accessibility = false
    let companionMouse = HealthModel.mouseCheck(companionNoAx)
    check(companionMouse.status == .warn && companionMouse.fix == .openAccessibility,
          "Companion mode with mouse buttons on flags missing Accessibility")

    var customAllPass = context
    customAllPass.mouseSideButtons = .custom
    customAllPass.mouseBindings = .off
    customAllPass.mouseButtonsActive = false // The listener is off when no button needs it.
    check(HealthModel.mouseCheck(customAllPass).status == .idle,
          "Custom with every button on its normal click is idle, not a listener stuck starting")

    // Apps that refuse: information by itself, and a restart once WorkspaceMenu's files were replaced.
    var refusing = context
    refusing.refusedApps = ["Notes", "Slack"]
    rows = health.checks(refusing)
    check(rows[1].id == "refused" && rows[1].status == .info && rows[1].fix == nil, "Nothing to do about an app that refuses")
    check(rows[1].detail.contains("Notes") && rows[1].detail.contains("Slack") && health.issueCount(refusing) == 0, "It is named")
    refusing.accessProblem = .replaced
    rows = health.checks(refusing)
    check(rows[1].status == .warn && rows[1].fix == .restart && rows[1].fixTitle != nil && health.issueCount(refusing) == 1, "Restart")
    refusing.accessibility = false
    check(!health.checks(refusing).contains { $0.id == "refused" }, "Without the permission every app refuses, and one row says so")
    refusing.accessibility = true
    refusing.integrated = false
    check(!health.checks(refusing).contains { $0.id == "refused" }, "Not our engine")

    context.accessibility = false
    context.engine = .problem("AeroSpace isn't running.")
    context.config = .broken(file, "Line 12: Invalid value")
    context.stageManagerWorkspace = "6"
    rows = health.checks(context)
    check(rows[0].status == .error && rows[0].fix == .openAccessibility, "Missing permission is an error with a fix")
    check(rows[1].status == .error && rows[1].detail == "AeroSpace isn't running." && rows[1].fix == .reconnect,
          "Engine problems show the sentence")
    check(rows[1].link == nil, "Without the permission no window can be brought back")
    for integrated in [true, false] {
        var other = context
        (other.accessibility, other.integrated) = (true, integrated)
        check(health.checks(other).first { $0.id == "engine" }?.link == (integrated ? .bringWindowsBack : nil),
              "Only our own engine leaves windows that need bringing back")
    }
    check(rows[2].status == .error && rows[2].detail == "Line 12: Invalid value" && rows[2].fix == .openConfig,
          "A broken config opens in the editor")
    check(rows[4].status == .info && rows[4].detail.contains("6"), "Stage Manager names the tiling workspace")

    context.engine = .paused
    context.config = .missing
    rows = health.checks(context)
    check(rows[1].status == .idle && rows[1].fix == .resume, "Paused offers resume")
    check(rows[2].status == .info && !rows[2].status.isIssue && rows[2].fix == .createConfig,
          "A missing config is expected: information with a create button, not an issue")
    context.config = .duplicate([file, file])
    check(health.checks(context)[2].fix == .revealConfigs([file, file]), "Duplicates reveal both files")
    context.config = .ready(file)
    context.configChangedOutside = true
    check(health.checks(context)[2].fix == .loadConfigChanges, "An outside change offers to load it")

    context.integrated = false
    rows = health.checks(context)
    check(rows[0].status == .idle && rows[4].status == .idle && rows[1].fixTitle != nil,
          "Companion mode needs no permission and has no Stage Manager guard")
}
