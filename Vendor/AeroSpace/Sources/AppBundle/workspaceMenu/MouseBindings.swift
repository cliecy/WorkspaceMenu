import AppKit
import Common

// WorkspaceMenu: a mouse button can stand for a key of the configuration. The host listens to the mouse; what the key does
// is known here.

/// `move-mouse` puts the pointer somewhere else, in the coordinates of CGEvent.
@MainActor public var workspaceMenuPointerMoved: (@MainActor (CGPoint) -> Void)? = nil

/// A change of the workspace on the same display leaves the pointer where it is, although the configuration lets it follow the focus.
@MainActor public var workspaceMenuPointerStaysOnSwitch = true

/// The loaded configuration moves the pointer when the focus changes.
@MainActor public func workspaceMenuPointerFollowsFocus() -> Bool { config.onFocusChanged.flatten().contains { $0 is MoveMouseCommand } }

/// Moves the pointer, with a real event. In a test it does nothing: the pointer of this Mac belongs to whoever works on it. False if
/// there is no event to be had.
@MainActor var workspaceMenuMovePointer: @MainActor (CGPoint) -> Bool = { point in
    if isUnitTest { return true }
    guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { return false }
    event.post(tap: .cghidEventTap)
    return true
}

/// Whether the loaded configuration binds these keys, such as "alt-h", in this binding mode, whichever way round the
/// modifiers are written.
@MainActor public func workspaceMenuHasBinding(_ keys: String, mode: String) -> Bool { loadedBinding(keys, mode: mode) != nil }

/// Does what the key does, also while another binding mode is on. False if the key is gone or the window manager is paused.
@MainActor @discardableResult public func workspaceMenuRunBinding(_ keys: String, mode: String) -> Bool {
    guard workspaceMenuEngineReady || isUnitTest, let binding = loadedBinding(keys, mode: mode), RunSessionGuard.isServerEnabled != nil
    else { return false }
    OrderPlace.run(closes: binding.commands.closes) {
        guard let token: RunSessionGuard = .isServerEnabled else { return } // Paused since
        try await runBinding(binding.descriptionWithKeyCode, notation: binding.descriptionWithKeyNotation, mode: mode, token)
    }
    return true
}

/// Does what a key with this command would do, for a button or a gesture that needs no key. False if it is no command, or the
/// window manager is paused.
@MainActor @discardableResult public func workspaceMenuRunCommand(_ command: String) -> Bool {
    guard workspaceMenuEngineReady || isUnitTest, RunSessionGuard.isServerEnabled != nil,
          case .cmd(let commands) = parseCommand(command, allowExecAndForget: false, allowEval: false) else { return false }
    OrderPlace.run(closes: commands.closes) {
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        try await runShortcut(commands, token)
    }
    return true
}

/// The host is about to press keys for the app in front. Its own events reach the engine's watch over the keyboard too late, or
/// say nothing, like F5. What comes to the front next can be what they have called.
@MainActor public func workspaceMenuPressesKeys(isCommand: Bool) { FocusOwner.shared.pressed(isCommand: isCommand) }

/// The host had Escape to itself for a moment, and macOS gives a key only once. If a binding mode that began meanwhile has it, it is
/// asked for again.
@MainActor public func workspaceMenuRenewEscape() { renewEscape() }

@MainActor private func loadedBinding(_ keys: String, mode: String) -> HotkeyBinding? {
    guard let bindings = config.modes[mode]?.bindings,
          case .success((let modifiers, let key)) = parseBinding(keys, .emptyRoot, config.keyMapping.resolve()) else { return nil }
    return bindings.values.first { $0.modifiers == modifiers && $0.keyCode == key }
}
