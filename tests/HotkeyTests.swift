import AppKit
import Carbon.HIToolbox
import Foundation

// Edge cases for Shortcut and HotkeyCenter. HotkeyCenter.start() is never called: it installs a Carbon
// handler and registers real global hotkeys. Every center here stays inactive, so set(), bindingsChanged()
// and suspend() never reach RegisterEventHotKey. Shortcut.display is only checked for named keys, because
// letter keys depend on the current keyboard layout.

private func checkHotkey(_ result: Bool, _ message: String, line: UInt = #line) {
    if !result {
        FileHandle.standardError.write(Data("tests/HotkeyTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
private func withHotkeyDefaults(_ body: (UserDefaults) -> Void) {
    let name = "WorkspaceMenuHotkeyTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    body(defaults)
    defaults.removePersistentDomain(forName: name)
}

@MainActor
private func storedShortcuts(_ defaults: UserDefaults) -> [String: Shortcut]? {
    guard let data = defaults.data(forKey: HotkeyCenter.preference) else { return nil }
    return try? JSONDecoder().decode([String: Shortcut].self, from: data)
}

private func shortcutStripsNonShortcutFlags() {
    let noisy = Shortcut(keyCode: 4, modifiers: [.command, .capsLock, .function, .numericPad, .help])
    checkHotkey(noisy.flags == [.command], "only command survives, got \(noisy.flags.rawValue)")
    checkHotkey(noisy.modifiers == NSEvent.ModifierFlags.command.rawValue, "raw modifiers are stripped")
    let clean = Shortcut(keyCode: 4, modifiers: .command)
    checkHotkey(noisy == clean, "stripped shortcut equals the clean one")
    checkHotkey(noisy.hashValue == clean.hashValue, "stripped shortcut hashes like the clean one")
    checkHotkey(Set([noisy, clean]).count == 1, "set deduplicates equal shortcuts")
    checkHotkey(Shortcut(keyCode: 5, modifiers: .command) != clean, "key code takes part in equality")
}

private func shortcutCarbonModifiers() {
    checkHotkey(Shortcut(keyCode: 0, modifiers: []).carbonModifiers == 0, "no modifiers")
    checkHotkey(Shortcut(keyCode: 0, modifiers: .command).carbonModifiers == UInt32(cmdKey), "command")
    checkHotkey(Shortcut(keyCode: 0, modifiers: .option).carbonModifiers == UInt32(optionKey), "option")
    checkHotkey(Shortcut(keyCode: 0, modifiers: .control).carbonModifiers == UInt32(controlKey), "control")
    checkHotkey(Shortcut(keyCode: 0, modifiers: .shift).carbonModifiers == UInt32(shiftKey), "shift")
    let all = Shortcut(keyCode: 0, modifiers: [.command, .option, .control, .shift])
    checkHotkey(all.carbonModifiers == UInt32(cmdKey | optionKey | controlKey | shiftKey), "all four")
    let noisy = Shortcut(keyCode: 0, modifiers: [.capsLock, .function])
    checkHotkey(noisy.carbonModifiers == 0, "non-shortcut flags give no Carbon modifiers")
}

private func shortcutIsAcceptable() {
    func ok(_ key: Int, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        Shortcut(keyCode: UInt32(key), modifiers: modifiers).isAcceptable
    }
    checkHotkey(!ok(kVK_ANSI_A, []), "bare letter is rejected")
    checkHotkey(!ok(kVK_ANSI_A, .shift), "shift alone is rejected")
    checkHotkey(!ok(kVK_Escape, []), "bare escape is rejected")
    checkHotkey(!ok(kVK_ANSI_A, [.capsLock, .function]), "non-shortcut flags do not count")
    checkHotkey(ok(kVK_ANSI_A, .option), "option is enough")
    checkHotkey(ok(kVK_ANSI_A, .command), "command is enough")
    checkHotkey(ok(kVK_ANSI_A, [.control, .shift]), "control with shift is accepted")
    checkHotkey(ok(kVK_F1, []), "bare F1 is accepted")
    checkHotkey(ok(kVK_F13, []), "bare F13 is accepted")
    checkHotkey(ok(kVK_F20, .shift), "shift F20 is accepted")
}

private func shortcutDisplayNamedKeys() {
    func display(_ key: Int, _ modifiers: NSEvent.ModifierFlags) -> String {
        Shortcut(keyCode: UInt32(key), modifiers: modifiers).display
    }
    let all = display(kVK_Return, [.control, .option, .shift, .command])
    checkHotkey(all == "⌃⌥⇧⌘↩", "modifier order, got \(all)")
    checkHotkey(display(kVK_Space, .command) == "⌘Space", "space")
    checkHotkey(display(kVK_F20, []) == "F20", "F20")
    checkHotkey(display(kVK_PageDown, .option) == "⌥⇟", "page down")
    checkHotkey(display(kVK_ForwardDelete, []) == "⌦", "forward delete")
    checkHotkey(display(kVK_Escape, [.capsLock]) == "⎋", "non-shortcut flags are not displayed")
}

private func shortcutCodableRoundTrip() {
    let original = Shortcut(keyCode: UInt32(kVK_ANSI_J), modifiers: [.option, .shift])
    guard let data = try? JSONEncoder().encode(original) else { return checkHotkey(false, "encode failed") }
    let decoded = try? JSONDecoder().decode(Shortcut.self, from: data)
    checkHotkey(decoded == original, "round trip")
    let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    checkHotkey(object.map { Set($0.keys) } == ["keyCode", "modifiers"], "coding keys, got \(String(describing: object))")
    checkHotkey((object?["keyCode"] as? NSNumber)?.intValue == kVK_ANSI_J, "keyCode value")
    let raw = NSEvent.ModifierFlags([.option, .shift]).rawValue
    checkHotkey((object?["modifiers"] as? NSNumber)?.uintValue == raw, "modifiers value")
}

private func shortcutDecodeDropsStrayModifiers() {
    // Decoding filters modifiers like init(keyCode:modifiers:), so stray flags in hand-edited defaults
    // cannot make a stored shortcut differ from the same keys recorded in the app.
    let raw = NSEvent.ModifierFlags([.command, .capsLock]).rawValue
    let json = Data("{\"keyCode\":4,\"modifiers\":\(raw)}".utf8)
    guard let decoded = try? JSONDecoder().decode(Shortcut.self, from: json) else {
        return checkHotkey(false, "decode failed")
    }
    checkHotkey(decoded.modifiers == NSEvent.ModifierFlags.command.rawValue, "stray modifiers are dropped")
    checkHotkey(decoded == Shortcut(keyCode: 4, modifiers: .command), "equals the stripped shortcut")
    checkHotkey(decoded.carbonModifiers == UInt32(cmdKey), "Carbon modifiers still ignore caps lock")
    checkHotkey(decoded.isAcceptable, "still acceptable")
}

@MainActor
private func hotkeyCenterConstants() {
    checkHotkey(HotkeyCenter.signature == 0x574D686B, "signature is WMhk, got \(String(HotkeyCenter.signature, radix: 16))")
    checkHotkey(HotkeyCenter.preference == "workspaceMenu.shortcuts", "preference key")
}

@MainActor
private func hotkeyCenterEmptyAndCorruptDefaults() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        checkHotkey(center.shortcuts.isEmpty, "empty suite has no shortcuts")
        checkHotkey(center.failed.isEmpty, "empty suite has no failures")
        checkHotkey(center.conflicts.isEmpty, "empty suite has no conflicts")
        checkHotkey(defaults.data(forKey: HotkeyCenter.preference) == nil, "init writes nothing")

        defaults.set(Data("{".utf8), forKey: HotkeyCenter.preference)
        checkHotkey(HotkeyCenter(defaults: defaults).shortcuts.isEmpty, "corrupt data gives no shortcuts")

        defaults.set("not data", forKey: HotkeyCenter.preference)
        checkHotkey(HotkeyCenter(defaults: defaults).shortcuts.isEmpty, "a string gives no shortcuts")

        defaults.set(Data("[]".utf8), forKey: HotkeyCenter.preference)
        checkHotkey(HotkeyCenter(defaults: defaults).shortcuts.isEmpty, "wrong JSON shape gives no shortcuts")
    }
}

@MainActor
private func hotkeyCenterSetPersists() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: [.control, .option])
        checkHotkey(center.set("next", s), "inactive set reports success")
        checkHotkey(center.shortcuts["next"] == s, "stored in memory")
        checkHotkey(storedShortcuts(defaults) == ["next": s], "stored in defaults")
        checkHotkey(HotkeyCenter(defaults: defaults).shortcuts == ["next": s], "reloaded by a new center")
        checkHotkey(center.failed.isEmpty, "no failures while inactive")
    }
}

@MainActor
private func hotkeyCenterSetDeduplicates() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        let other = Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: .option)
        center.set("next", s)
        center.set("menu", other)
        center.set("prev", s)
        checkHotkey(center.shortcuts == ["prev": s, "menu": other], "the older action loses the shortcut")
        checkHotkey(storedShortcuts(defaults) == ["prev": s, "menu": other], "persisted the same")
        checkHotkey(HotkeyCenter(defaults: defaults).shortcuts == ["prev": s, "menu": other], "reload agrees")
    }
}

@MainActor
private func hotkeyCenterSetSameActionTwice() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s1 = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        let s2 = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: [.option, .shift])
        center.set("next", s1)
        center.set("next", s2)
        checkHotkey(center.shortcuts == ["next": s2], "replaced in memory")
        checkHotkey(storedShortcuts(defaults) == ["next": s2], "replaced in defaults")
        center.set("next", s2)
        checkHotkey(center.shortcuts == ["next": s2], "setting the same shortcut again keeps it")
    }
}

@MainActor
private func hotkeyCenterRemove() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        let keep = Shortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: .option)
        center.set("next", s)
        center.set("prev", keep)
        checkHotkey(center.set("next", nil), "removal reports success")
        checkHotkey(center.shortcuts["next"] == nil, "removed in memory")
        checkHotkey(center.shortcuts == ["prev": keep], "other actions stay")
        let reloaded = HotkeyCenter(defaults: defaults).shortcuts
        checkHotkey(reloaded["next"] == nil && reloaded == ["prev": keep], "removed in defaults")
        center.set("missing", nil)
        checkHotkey(center.shortcuts == ["prev": keep], "removing an unknown action changes nothing")
        center.set("prev", nil)
        checkHotkey(storedShortcuts(defaults) == [:], "empty map is persisted, not left stale")
    }
}

@MainActor
private func hotkeyCenterInactiveIgnoresReserved() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        var asked = 0
        center.reserved = { asked += 1; return [s] }
        checkHotkey(center.set("next", s), "inactive set succeeds even when the keys are reserved")
        center.bindingsChanged()
        checkHotkey(center.conflicts.isEmpty, "inactive center computes no conflicts")
        checkHotkey(center.failed.isEmpty, "inactive center records no failures")
        checkHotkey(asked == 0, "inactive center never asks for reserved keys")
        checkHotkey(center.shortcuts == ["next": s], "shortcut kept")
    }
}

@MainActor
private func hotkeyCenterSuspendBalanceWithoutStart() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        center.set("next", s)
        center.suspend(true)
        center.suspend(true)
        center.suspend(false)
        center.suspend(false)
        center.suspend(false)
        checkHotkey(center.shortcuts == ["next": s], "shortcuts unchanged")
        checkHotkey(center.failed.isEmpty, "no failures")
        checkHotkey(center.conflicts.isEmpty, "no conflicts")
        checkHotkey(center.set("prev", Shortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: .option)), "set still works")
    }
}

@MainActor
private func hotkeyCenterStopWithoutStart() {
    withHotkeyDefaults { defaults in
        let center = HotkeyCenter(defaults: defaults)
        let s = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
        center.set("next", s)
        center.stop()
        center.stop()
        checkHotkey(center.shortcuts == ["next": s], "stop keeps shortcuts")
        checkHotkey(center.failed.isEmpty && center.conflicts.isEmpty, "stop leaves no failures")
        let t = Shortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: .option)
        checkHotkey(center.set("prev", t), "set after stop succeeds")
        checkHotkey(storedShortcuts(defaults) == ["next": s, "prev": t], "set after stop persists")
    }
}

@MainActor
func testHotkeyEdges() {
    shortcutStripsNonShortcutFlags()
    shortcutCarbonModifiers()
    shortcutIsAcceptable()
    shortcutDisplayNamedKeys()
    shortcutCodableRoundTrip()
    shortcutDecodeDropsStrayModifiers()
    hotkeyCenterConstants()
    hotkeyCenterEmptyAndCorruptDefaults()
    hotkeyCenterSetPersists()
    hotkeyCenterSetDeduplicates()
    hotkeyCenterSetSameActionTwice()
    hotkeyCenterRemove()
    hotkeyCenterInactiveIgnoresReserved()
    hotkeyCenterSuspendBalanceWithoutStart()
    hotkeyCenterStopWithoutStart()
}
