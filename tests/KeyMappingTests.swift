import AppKit
import Carbon.HIToolbox

private func check(_ condition: Bool, _ message: @autoclosure () -> String, line: UInt = #line) {
    if !condition {
        print("tests/KeyMappingTests.swift:\(line): \(message())")
        exit(1)
    }
}

/// Issue 85: a binding is written with names, and `[key-mapping]` says which keys they stand for. What the app shows, compares and
/// records has to be the key the engine binds.
@MainActor
func testKeyMapping() async throws {
    defer { KeyNotation.current = KeyNotation() }
    let dvorak = KeyNotation(preset: "dvorak"), colemak = KeyNotation(preset: "colemak")
    func code(_ name: String, _ keys: KeyNotation) -> Int? { Shortcut(aerospace: "alt-\(name)", keys: keys).map { Int($0.keyCode) } }

    check(KeyNotation(preset: "qwerty") == KeyNotation() && KeyNotation(preset: "azerty") == KeyNotation() && KeyNotation(preset: nil) == KeyNotation(),
          "Without a preset nothing changes")
    check(["h", "j", "k", "l"].map { code($0, dvorak) } == [kVK_ANSI_J, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_P], "Dvorak")
    check(["h", "n", "e", "i"].map { code($0, colemak) } == [kVK_ANSI_H, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L], "Colemak")
    for keys in [dvorak, colemak] {
        check(["1", "f5", "left", "enter", "keypad3"].allSatisfy { code($0, keys) == code($0, KeyNotation()) }, "Digits and the like stay")
        check(Set(keys.codes.values) == Set(Shortcut.aerospaceKeys.values) && keys.codes.count == Shortcut.aerospaceKeys.count, "Every key once")
    }

    // The engine's own tables, so that a change there cannot go unnoticed
    let source = try String(contentsOfFile: "Vendor/AeroSpace/Sources/AppBundle/config/keysMap.swift", encoding: .utf8)
    func table(_ start: String) -> [String: String] {
        guard let from = source.range(of: start), let to = source.range(of: "\n]", range: from.upperBound..<source.endIndex) else { return [:] }
        return source[from.upperBound..<to.lowerBound].split(separator: "\n").reduce(into: [:]) { result, line in
            let parts = line.prefix { $0 != "/" }.trimmingCharacters(in: CharacterSet(charactersIn: " ,")).components(separatedBy: ": .")
            if parts.count == 2 { result[parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\""))] = parts[1] }
        }
    }
    let plain = table("let keyNotationToKeyCode: [String: Key] = [")
    check(Set(plain.keys) == Set(Shortcut.aerospaceKeys.keys), "The same names: \(Set(plain.keys).symmetricDifference(Shortcut.aerospaceKeys.keys))")
    let codes = Dictionary(uniqueKeysWithValues: plain.map { ($1, Shortcut.aerospaceKeys[$0]!) })
    for (start, keys) in [("let dvorakMap: [String: Key] = keyNotationToKeyCode + [", dvorak), ("let colemakMap: [String: Key] = keyNotationToKeyCode + [", colemak)] {
        let theirs = table(start)
        check(theirs.count > 30, "Found \(start)")
        for (name, key) in theirs { check(keys.codes[name] == codes[key], "\(start) \(name)") }
        for (name, code) in Shortcut.aerospaceKeys where theirs[name] == nil { check(keys.codes[name] == code, "\(start) keeps \(name)") }
    }

    // From the config, in both ways to write it
    let text = """
    [key-mapping]
    preset = 'colemak'
    [key-mapping.key-notation-to-key-code]
    "ü" = 'leftSquareBracket'
    q = 'a'
    a = 'nonsense'
    [mode.main.binding]
    "alt-ü" = 'layout tiles accordion'
    alt-q = 'workspace Q'
    alt-n = 'focus down'
    """
    let config = WorkspaceConfig(try TOMLDocument(text))
    check(code("ü", config.keys) == kVK_ANSI_LeftBracket && code("q", config.keys) == kVK_ANSI_A && code("a", config.keys) == kVK_ANSI_A,
          "The user's own names, after the preset")
    check(config.keys.name(kVK_ANSI_LeftBracket) == "leftSquareBracket" && config.keys.name(kVK_ANSI_J) == "n" && config.keys.name(kVK_ANSI_Q) == nil,
          "The usual name comes first, and a key can lose its name")
    check(WorkspaceConfig(try TOMLDocument("key-mapping.preset = 'dvorak'\n")).keys == dvorak, "On one line")
    check(WorkspaceConfig(try TOMLDocument("a = 1\n")).keys == KeyNotation(), "No section")

    // Everything that shows or compares keys, through the service that reads the file
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("KeyMapping \(UUID().uuidString)")
    let file = home.appendingPathComponent(".config/aerospace/aerospace.toml")
    try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    let bindings = "[mode.main.binding]\nalt-h = 'focus left'\nalt-j = 'focus down'\nalt-k = 'focus up'\nalt-l = 'focus right'\nalt-1 = 'workspace 1'\n"
    try Data(bindings.utf8).write(to: file)
    let service = ConfigService()
    service.environment = [:]
    service.home = home
    service.loadNow()
    var heard: [KeyNotation] = []
    let listener = service.$config.map(\.boundKeys).removeDuplicates().dropFirst().sink { heard.append($0.keys); check(KeyNotation.current == $0.keys, "Set before anyone hears of it") }
    defer { listener.cancel() }
    let before = Shortcut(aerospace: "alt-h")!
    check(Int(before.keyCode) == kVK_ANSI_H, "Without a mapping")

    try Data(("[key-mapping]\npreset = 'dvorak'\n" + bindings).utf8).write(to: file)
    service.loadNow()
    check(heard == [dvorak], "Another mapping with the same bindings is a change")
    let physical = Shortcut(keyCode: UInt32(kVK_ANSI_J), modifiers: .option)
    check(Shortcut(aerospace: "alt-h") == physical && physical.aerospace == "alt-h", "The key the engine binds, both ways")
    let catalogue = ShortcutCatalogue(bindings: service.config.bindings, unified: true)
    let chord = MouseButtonAction.config(ConfigChord(mode: "main", keys: "alt-h"))
    check(catalogue.action(for: physical) == chord, "What is recorded is found under its name")
    check(catalogue.action(for: before) == .press(before), "The key that QWERTY has there is free")
    check(catalogue.entry(chord)?.key == physical.keyDisplay && catalogue.keys(chord) == physical.display, "Shortcut sheet, mouse and trackpad show it")
    check(catalogue.focusDirections[.left] == chord, "The preset with four directions")
    check(KeyRecorder.reservedMessage(physical, bindings: service.config.bindings).contains("focus left")
          && KeyRecorder.reservedMessage(before, bindings: service.config.bindings) == KeyRecorder.usedByConfig, "Conflicts name the right one")
    check(ShortcutsPage.configKeys(verb: "workspace", workspace: "1", in: service.config.bindings).count == 1, "Digits as before")

    // Letters that open the workspace of the same name are one row only if the keyboard says the same
    let letters = ["a", "b", "c", "d"].reduce(into: [String: [String]]()) { $0["alt-\($1)"] = ["workspace \($1.uppercased())"] }
    KeyNotation.current = KeyNotation()
    let isLatin = ["a", "b", "c", "d"].allSatisfy { Shortcut(aerospace: "alt-\($0)")?.keyDisplay == $0.uppercased() }
    if isLatin {
        let entries = ShortcutCatalogue(bindings: letters, unified: true).config("main")
        check(entries.allSatisfy { !$0.isLabelledOtherwise }, "The keyboard agrees")
        KeyNotation.current = KeyNotation(preset: nil, custom: ["a": "b", "b": "a"])
        let swapped = ShortcutCatalogue(bindings: letters, unified: true).config("main").filter(\.isLabelledOtherwise).map(\.keyName)
        check(Set(swapped) == ["a", "b"], "Two are swapped: \(swapped)")
    }

    // A config that goes back takes its mapping along
    try Data(bindings.utf8).write(to: file)
    service.loadNow()
    check(KeyNotation.current == KeyNotation() && Shortcut(aerospace: "alt-h") == before, "Back to QWERTY")
    print("PASS: key-mapping of the config (Dvorak, Colemak, the user's own names)")
}
