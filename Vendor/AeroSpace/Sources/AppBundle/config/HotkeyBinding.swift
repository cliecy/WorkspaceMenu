import AppKit
import Common
import Foundation
import HotKey

@MainActor private var hotkeys: [String: any BindingKey] = [:]

/// WorkspaceMenu: a key combination that no other app gets while it is enabled. Tests bring their own, or they would take
/// keys from the Mac they run on.
@MainActor protocol BindingKey: AnyObject {
    var isEnabled: Bool { get set }
}
extension HotKey: BindingKey {}
@MainActor var makeBindingKey: @MainActor (HotkeyBinding, _ pressed: @escaping () -> Void) -> any BindingKey = {
    HotKey(key: $0.keyCode, modifiers: $0.modifiers, keyDownHandler: $1)
}

@MainActor func resetHotKeys() {
    // Explicitly unregister all hotkeys. We cannot always rely on destruction of the HotKey object to trigger
    // unregistration because we might be running inside a hotkey handler that is keeping its HotKey object alive.
    for (_, key) in hotkeys {
        key.isEnabled = false
    }
    hotkeys = [:]
}

/// WorkspaceMenu: see `workspaceMenuRenewEscape`.
@MainActor func renewEscape() {
    let escape = Key.escape.toString()
    for (binding, key) in hotkeys where key.isEnabled && (binding == escape || binding.hasSuffix("-" + escape)) {
        key.isEnabled = false
        key.isEnabled = true
    }
}

extension HotKey {
    var isEnabled: Bool {
        get { !isPaused }
        set {
            if isEnabled != newValue {
                isPaused = !newValue
            }
        }
    }
}

@MainActor var activeMode: String? = mainModeId
@MainActor func activateMode_nonCancellable(_ targetMode: String?) async {
    workspaceMenuBindingsWillChange?() // WorkspaceMenu integration
    // WorkspaceMenu: without the permission the keys of a mode do nothing, and the bare ones would be missing everywhere else
    let targetMode = targetMode != nil && WindowPermission.shared.isAway ? mainModeId : targetMode
    let targetBindings = targetMode.flatMap { config.modes[$0] }?.bindings ?? [:]
    for binding in targetBindings.values where !hotkeys.keys.contains(binding.descriptionWithKeyCode) {
        hotkeys[binding.descriptionWithKeyCode] = makeBindingKey(binding, {
            SwitchLog.shared?.reached(.heard)
            let mode = activeMode // One that began since doesn't know this key
            FocusTurn.$keyAt.withValue(FocusOwner.shared.shortcutAt) {
                OrderPlace.run(closes: binding.commands.closes) {
                    if let mode, activeMode != nil {
                        try await runBinding(binding.descriptionWithKeyCode, notation: binding.descriptionWithKeyNotation, mode: mode,
                                             .checkServerIsEnabledOrDie())
                    }
                }
            }
        })
    }
    for (binding, key) in hotkeys {
        key.isEnabled = targetBindings.keys.contains(binding)
    }
    let oldMode = activeMode
    activeMode = targetMode
    if oldMode != targetMode {
        broadcastEvent(.modeChanged(mode: targetMode))
        _ = await config.onModeChanged.run(.defaultEnv, .emptyStdin)
    }
}

/// WorkspaceMenu: what a key does. A mouse button that stands for the key does the same (`workspaceMenuRunBinding`).
@MainActor func runBinding(_ key: String, notation: String, mode: String, _ token: @autoclosure () -> RunSessionGuard) async throws {
    broadcastEvent(.bindingTriggered(mode: mode, binding: notation))
    guard let commands = config.modes[mode]?.bindings[key]?.commands else { return }
    try await runShortcut(commands, token())
}

/// WorkspaceMenu: also for a button or a gesture that has a command and no key (`workspaceMenuRunCommand`).
@MainActor func runShortcut(_ commands: Shell<any Command>, _ token: @autoclosure () -> RunSessionGuard) async throws {
    // One that starts a program is what the user has done for it to come, also if Option was down before
    if commands.startsOthers { FocusOwner.shared.pressed(isCommand: false) } else { FocusOwner.shared.usedShortcut() }
    try await runCommandSession(.hotkeyBinding, token(), picksWorkspace: commands.picksWorkspace,
                                picksFocus: commands.picksFocus, closes: commands.closes) { () throws in
        _ = await commands.run(.defaultEnv, .emptyStdin)
    }
}

struct HotkeyBinding: Equatable, Sendable {
    let modifiers: NSEvent.ModifierFlags
    let keyCode: Key
    let commands: Shell<any Command>
    let descriptionWithKeyCode: String
    let descriptionWithKeyNotation: String

    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.commands = commands
        self.descriptionWithKeyCode = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    static func == (lhs: HotkeyBinding, rhs: HotkeyBinding) -> Bool {
        lhs.modifiers == rhs.modifiers &&
            lhs.keyCode == rhs.keyCode &&
            lhs.descriptionWithKeyCode == rhs.descriptionWithKeyCode &&
            lhs.commands.strictEquals(rhs.commands)
    }
}

func parseBindings(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext, _ mapping: [String: Key]) -> [String: HotkeyBinding] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: HotkeyBinding] = [:]
    for (binding, rawCommand): (String, OrderedJson) in rawTable {
        let backtrace = backtrace + .key(binding)
        let binding = parseBinding(binding, backtrace, mapping)
            .map { modifiers, key -> HotkeyBinding in
                let commands = parseShellOfCommandsForConfig(rawCommand, backtrace, &c)
                return HotkeyBinding(modifiers, key, commands, descriptionWithKeyNotation: binding)
            }
            .getOrNil(appendErrorTo: &c.errors)
        if let binding {
            if result.keys.contains(binding.descriptionWithKeyCode) {
                c.errors.append(.init(backtrace, "'\(binding.descriptionWithKeyCode)' Binding redeclaration"))
            }
            result[binding.descriptionWithKeyCode] = binding
        }
    }
    return result
}

func parseBinding(_ raw: String, _ backtrace: ConfigBacktrace, _ mapping: [String: Key]) -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> {
    let rawKeys = raw.split(separator: "-")
    let modifiers: ResOrConfigParseDiagnostic<NSEvent.ModifierFlags> = rawKeys.dropLast()
        .mapAllOrFailure {
            modifiersMap[String($0)].toResult(.init(backtrace, "Can't parse modifiers in '\(raw)' binding"))
        }
        .map { NSEvent.ModifierFlags($0) }
    let key: ResOrConfigParseDiagnostic<Key> = rawKeys.last.flatMap { mapping[String($0)] }
        .toResult(.init(backtrace, "Can't parse the key in '\(raw)' binding"))
    return modifiers.flatMap { modifiers -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> in
        key.flatMap { key -> ResOrConfigParseDiagnostic<(NSEvent.ModifierFlags, Key)> in
            .success((modifiers, key))
        }
    }
}
