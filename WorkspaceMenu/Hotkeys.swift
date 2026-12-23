import AppKit
import Carbon.HIToolbox

/// A global shortcut stored as a virtual key code and device-independent modifier flags.
struct Shortcut: Codable, Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift]).rawValue
    }

    /// Stored shortcuts go through the same filter, so stray flags in edited defaults cannot hide a match.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(keyCode: try container.decode(UInt32.self, forKey: .keyCode),
                  modifiers: NSEvent.ModifierFlags(rawValue: try container.decode(UInt.self, forKey: .modifiers)))
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// Global shortcuts need a modifier other than Shift, except for function keys.
    var isAcceptable: Bool {
        !flags.intersection([.command, .option, .control]).isEmpty || Self.functionKeys.contains(Int(keyCode))
    }

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let names: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    var display: String { Self.symbols(flags) + keyDisplay }

    /// The key without its modifiers.
    var keyDisplay: String { Self.names[Int(keyCode)] ?? Self.character(keyCode) ?? "#\(keyCode)" }

    /// "⌃⌥⇧⌘", in the order macOS writes them.
    static func symbols(_ flags: NSEvent.ModifierFlags) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text
    }

    /// The character the key produces on the current keyboard layout, without modifiers. Safe on any queue:
    /// the config is parsed on its own queue, and HIToolbox stops the app when the layout is asked for off the
    /// main queue. Other threads read the labels the main thread last made; see `KeyboardLabels`.
    static func character(_ keyCode: UInt32) -> String? {
        guard KeyboardLabels.onMainQueue else { return KeyboardLabels.label(keyCode) }
        return MainActor.assumeIsolated { KeyboardLabels.labelOnMain(keyCode) }
    }
}

/// What each key produces on the current keyboard layout, for showing shortcuts. Asking the layout
/// (`TISCopyCurrentKeyboardLayoutInputSource`) is only allowed on the main thread, so only `@MainActor` code
/// does it; any thread can read the table it keeps, which is made again when the layout changes.
enum KeyboardLabels {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var table: [UInt32: String] = [:]
    nonisolated(unsafe) private static var observing = false
    private static let mainKey: DispatchSpecificKey<Bool> = {
        let key = DispatchSpecificKey<Bool>()
        DispatchQueue.main.setSpecific(key: key, value: true)
        return key
    }()

    /// HIToolbox checks the queue, not the thread: after `dispatchMain()` the main queue can run on another thread.
    static var onMainQueue: Bool { DispatchQueue.getSpecific(key: mainKey) == true }

    /// The label from the table; nil before the main thread made one, or for a key that types nothing.
    static func label(_ keyCode: UInt32) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return table[keyCode]
    }

    @MainActor static func labelOnMain(_ keyCode: UInt32) -> String? {
        if !observing { refresh() }
        return layoutCharacter(keyCode)
    }

    /// Makes the table for every key and keeps it current. Called at launch, before the config is first read.
    @MainActor static func refresh() {
        if !observing {
            observing = true
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
                queue: .main
            ) { _ in MainActor.assumeIsolated { refresh() } }
        }
        var labels: [UInt32: String] = [:]
        for keyCode in UInt32(0)..<128 { labels[keyCode] = layoutCharacter(keyCode) }
        lock.lock()
        table = labels
        lock.unlock()
    }

    @MainActor private static func layoutCharacter(_ keyCode: UInt32) -> String? {
        #if TESTING
        if !onMainQueue { lock.lock(); offMainLookups += 1; lock.unlock() }
        #endif
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }

    #if TESTING
    /// Layout lookups made off the main thread; tests check that there are none.
    nonisolated(unsafe) static var offMainLookups = 0
    #endif
}

/// Registers WorkspaceMenu's own global shortcuts with Carbon. It uses its own signature, so it coexists
/// with the engine's binding handler, which ignores events it did not register.
@MainActor
final class HotkeyCenter {
    static let shared = HotkeyCenter()
    static let preference = "workspaceMenu.shortcuts"
    static let defaultsSeededKey = "workspaceMenu.shortcuts.defaultsSeeded"

    /// Default shortcuts for layout & window-behaviour actions (⌃⌥ chord avoids AeroSpace's ⌥ bindings
    /// and standard macOS text-editing shortcuts). Never overwrites existing user or config bindings.
    /// Previous layout has no default: it is rarely used, the Panel picks layouts directly and Next layout
    /// cycles; record one in Settings → Shortcuts or bind `arrange prev` in the config.
    static let defaultShortcuts: [String: Shortcut] = [
        ModeAction.nextLayout.key: Shortcut(keyCode: UInt32(kVK_ANSI_RightBracket), modifiers: [.control, .option]),
        ModeAction.applyLayout(nil).key: Shortcut(keyCode: UInt32(kVK_ANSI_Backslash), modifiers: [.control, .option]),
        ModeAction.undoLayout.key: Shortcut(keyCode: UInt32(kVK_ANSI_Z), modifiers: [.control, .option]),
        ModeAction.toggleAutomaticOnDemand.key: Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: [.control, .option]),
        ModeAction.allKeepLayout(nil).key: Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: [.control, .option, .shift]),
    ]

    /// The actions whose default shortcut was seeded, so a default added in a later version is seeded once too.
    static let seededActionsKey = "workspaceMenu.shortcuts.seededActions"
    /// The defaults that shipped before seeding was recorded per action.
    static let firstDefaultActions: Set<String> = [
        ModeAction.nextLayout.key, ModeAction.applyLayout(nil).key, ModeAction.undoLayout.key,
        ModeAction.toggleAutomaticOnDemand.key,
    ]

    var fire: (String) -> Void = { _ in }
    /// Key combinations the window manager configuration binds. They keep priority over these shortcuts.
    var reserved: () -> [Shortcut] = { [] }
    /// Action keys already handled by `aerospace.toml` (directly or via shared tiling bindings such as
    /// `layout tiles accordion`). Seeding and Restore defaults skip these to avoid duplicate shortcut sets.
    var coveredActions: () -> Set<String> = { [] }
    /// Actions that may register right now. Disabled actions keep their stored shortcut but are not
    /// registered, for example the window behaviour actions while a separate AeroSpace app runs.
    var isEnabled: (String) -> Bool = { _ in true }
    private(set) var shortcuts: [String: Shortcut]
    /// Actions whose shortcut could not be registered, usually because another app or binding uses it.
    private(set) var failed: Set<String> = []
    /// Actions skipped because the configuration binds the same keys.
    private(set) var conflicts: Set<String> = []
    private var suspensions = 0
    private var refs: [String: EventHotKeyRef] = [:]
    private var ids: [UInt32: String] = [:]
    private var nextId: UInt32 = 1
    private var handler: EventHandlerRef?
    private var active = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shortcuts = (defaults.data(forKey: Self.preference))
            .flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? [:]
    }

    nonisolated static let signature: OSType = {
        "WMhk".utf16.reduce(0) { ($0 << 8) + OSType($1) }
    }()

    func start() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), hotkeyEvent, 1, &spec, nil, &handler)
        active = suspensions == 0
        if active { registerAll() }
    }

    /// Re-registers when the configuration's bindings changed which shortcuts conflict. Runs before the
    /// engine registers the new bindings, so a released key is free for them.
    func bindingsChanged() {
        guard active else { return }
        let taken = Set(reserved())
        if Set(shortcuts.filter { taken.contains($0.value) && isEnabled($0.key) }.keys) != conflicts { registerAll() }
    }

    func stop() {
        unregisterAll()
        active = false
        suspensions = 0
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    /// Actions that work while a separate AeroSpace app arranges windows: workspace switching and moving,
    /// and opening the panel. Window behaviour and layout actions need built-in tiling.
    static func worksWithSeparateApp(_ action: String) -> Bool {
        action.hasPrefix("workspace.") || action == "panel"
    }

    /// The action that holds this shortcut, if any.
    func owner(of shortcut: Shortcut) -> String? {
        shortcuts.filter { $0.value == shortcut }.map(\.key).min()
    }

    /// Registers again after isEnabled or reserved changed.
    func refresh() {
        if active { registerAll() }
    }

    /// Whether a shortcut is being recorded.
    var isSuspended: Bool { suspensions > 0 }

    /// Pauses delivery while a shortcut is being recorded. Calls nest; each suspend needs one resume.
    func suspend(_ suspended: Bool) {
        suspensions = max(0, suspensions + (suspended ? 1 : -1))
        guard handler != nil else { return }
        let resume = suspensions == 0
        guard resume != active else { return }
        active = resume
        if resume { registerAll() } else { unregisterAll() }
    }

    /// Seeds each default layout and behaviour shortcut once: for a fresh user, after upgrading from a version
    /// without defaults, and for a default added later. A default the user cleared is not added again. Respects
    /// existing user shortcuts (one already on the action counts) and any keys bound in aerospace.toml.
    @discardableResult
    func seedDefaultsIfNeeded() -> Int {
        var seeded = Set(defaults.stringArray(forKey: Self.seededActionsKey) ?? [])
        if seeded.isEmpty, defaults.bool(forKey: Self.defaultsSeededKey) { seeded = Self.firstDefaultActions }
        let pending = Set(Self.defaultShortcuts.keys).subtracting(seeded)
        guard !pending.isEmpty else { return 0 }
        defaults.set(true, forKey: Self.defaultsSeededKey)
        defaults.set(seeded.union(pending).sorted(), forKey: Self.seededActionsKey)
        return applyDefaults(overwriteExisting: false, only: pending)
    }

    /// Assigns the built-in default shortcuts for layout & behaviour actions where neither bound in
    /// `aerospace.toml` nor already covered by a shared config binding (e.g. `layout tiles` / `horizontal`).
    @discardableResult
    func applyDefaults(overwriteExisting: Bool = true, only: Set<String>? = nil) -> Int {
        let taken = Set(reserved())
        let covered = coveredActions()
        var changed = 0
        for (action, shortcut) in Self.defaultShortcuts.sorted(by: { $0.key < $1.key }) where only?.contains(action) ?? true {
            if covered.contains(action) {
                if shortcuts[action] == shortcut {
                    shortcuts[action] = nil
                    changed += 1
                }
                continue
            }
            if !overwriteExisting, shortcuts[action] != nil { continue }
            if taken.contains(shortcut) { continue }
            if let existingOwner = owner(of: shortcut), existingOwner != action { continue }
            if shortcuts[action] == shortcut { continue }
            shortcuts[action] = shortcut
            changed += 1
        }
        if changed > 0 {
            if let data = try? JSONEncoder().encode(shortcuts) { defaults.set(data, forKey: Self.preference) }
            if active { registerAll() }
        }
        return changed
    }

    /// Removes untouched built-in defaults (such as ⌃⌥]) whose action is already covered by a
    /// binding in `aerospace.toml` (such as ⌥\ / ⌥/). Never removes custom user-recorded shortcuts.
    @discardableResult
    func deduplicateDefaultsAgainstConfig() -> Int {
        let covered = coveredActions()
        var removed = 0
        for (action, defaultShortcut) in Self.defaultShortcuts where covered.contains(action) {
            if shortcuts[action] == defaultShortcut {
                shortcuts[action] = nil
                removed += 1
            }
        }
        if removed > 0 {
            if let data = try? JSONEncoder().encode(shortcuts) { defaults.set(data, forKey: Self.preference) }
            if active { registerAll() }
        }
        return removed
    }

    /// Stores a shortcut, or removes it with nil. Returns false if registration failed.
    @discardableResult
    func set(_ action: String, _ shortcut: Shortcut?) -> Bool {
        shortcuts[action] = shortcut
        if let shortcut {
            for (other, existing) in shortcuts where other != action && existing == shortcut { shortcuts[other] = nil }
        }
        if let data = try? JSONEncoder().encode(shortcuts) { defaults.set(data, forKey: Self.preference) }
        if active { registerAll() }
        return !failed.contains(action)
    }

    private func registerAll() {
        unregisterAll()
        failed = []
        conflicts = []
        let taken = Set(reserved())
        for (action, shortcut) in shortcuts.sorted(by: { $0.key < $1.key }) where isEnabled(action) {
            if taken.contains(shortcut) {
                conflicts.insert(action)
                failed.insert(action)
                continue
            }
            let id = nextId
            nextId &+= 1
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers,
                                             EventHotKeyID(signature: Self.signature, id: id),
                                             GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref {
                refs[action] = ref
                ids[id] = action
            } else {
                failed.insert(action)
            }
        }
    }

    private func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs = [:]
        ids = [:]
    }

    fileprivate func pressed(_ id: UInt32) {
        guard active, let action = ids[id] else { return }
        fire(action)
    }
}

private func hotkeyEvent(_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard status == noErr, key.signature == HotkeyCenter.signature else { return OSStatus(eventNotHandledErr) }
    let id = key.id
    // Carbon delivers hot key events on the main thread.
    MainActor.assumeIsolated { HotkeyCenter.shared.pressed(id) }
    return noErr
}

/// Single source of truth mapping `aerospace.toml` main-mode bindings onto the `ModeAction`s they already
/// cover — either directly (`window-mode` / `arrange`) or by reusing familiar tiling keys in Arrange by
/// layout (`layout tiles`, `layout horizontal`, `layout floating tiling`, `flatten-workspace-tree`,
/// `balance-sizes`). Shared by `HotkeyCenter`, `ShortcutsPage`, `GuidePage`, `PanelView`, and `Inspector`
/// so every surface displays the exact same single shortcut with zero contradictions.
enum ConfigActionMap {
    /// Words of a command, keeping quoted names such as `"my desk"` together without their quotes.
    static func tokens(_ command: String) -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var started = false
        for character in command {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                started = true
            } else if character.isWhitespace {
                if started || !word.isEmpty { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(character)
            }
        }
        if started || !word.isEmpty { words.append(word) }
        return words
    }

    /// Raw `aerospace.toml` binding keys (e.g. `"alt-slash"`) that cover `action`.
    static func rawKeys(for action: ModeAction, in bindings: [String: [String]]) -> [String] {
        bindings.filter { _, commands in
            commands.contains { commandCovers(tokens($0), action: action) }
        }
        .map(\.key)
        .sorted()
    }

    /// Formatted display labels (e.g. `"⌥/"`) of config keys that cover `action`.
    static func displayKeys(for action: ModeAction, in bindings: [String: [String]]) -> [String] {
        rawKeys(for: action, in: bindings).map { Shortcut(aerospace: $0)?.display ?? $0 }
    }

    /// Action keys (e.g. `ModeAction.nextLayout.key`) already handled by `bindings`.
    static func coveredActionKeys(in bindings: [String: [String]]) -> Set<String> {
        var covered: Set<String> = []
        for action in ModeAction.bindable where !rawKeys(for: action, in: bindings).isEmpty {
            covered.insert(action.key)
        }
        return covered
    }

    /// Single resolved display keys for `action`: the user's explicit app shortcut if set, otherwise
    /// the config binding(s) that already perform this action.
    static func effectiveKeys(
        for action: ModeAction,
        appShortcuts: [String: Shortcut],
        configBindings: [String: [String]]
    ) -> [String] {
        if let app = appShortcuts[action.key] { return [app.display] }
        return displayKeys(for: action, in: configBindings)
    }

    /// True when a single parsed command in `aerospace.toml` already performs `action`.
    /// Must stay aligned with `LayoutCommand.swift`, `FlattenWorkspaceTreeCommand.swift`, and
    /// `BalanceSizesCommand.swift`.
    static func commandCovers(_ words: [String], action: ModeAction) -> Bool {
        guard let verb = words.first else { return false }
        let rest = Array(words.dropFirst())
        let flags = Set(rest.filter { $0.hasPrefix("-") })
        let positional = rest.filter { !$0.hasPrefix("-") }

        if (verb == "window-mode" || verb == "arrange"),
           let arg = positional.first,
           ModeAction.parse(command: verb, action: arg) == action {
            return true
        }

        let isRoot = flags.contains("--root")
        let forNextDetected = flags.contains("--for-next-detected-window")
        switch action {
        case .toggleFloating:
            return verb == "layout" && !isRoot && !forNextDetected
                && positional.contains("floating") && positional.contains("tiling")
        case .nextLayout:
            guard verb == "layout", !isRoot, !forNextDetected,
                  !positional.contains("floating"), !positional.contains("tiling") else { return false }
            return positional.contains("tiles") || positional.contains("h_tiles") || positional.contains("v_tiles")
        case .previousLayout, .flipOrientation:
            guard verb == "layout", !isRoot, !forNextDetected,
                  !positional.contains("floating"), !positional.contains("tiling"),
                  !positional.isEmpty else { return false }
            let hasTiles = positional.contains("tiles") || positional.contains("h_tiles") || positional.contains("v_tiles")
            // `layout horizontal vertical` (⌥\) flips the direction in every behaviour; other layout words
            // without tiles step back a layout in Arrange by layout.
            let flips = !hasTiles && (positional.contains("horizontal") || positional.contains("vertical"))
            return !hasTiles && (action == .flipOrientation) == flips
        case .applyLayout(nil):
            return verb == "flatten-workspace-tree" || verb == "balance-sizes"
        default:
            return false
        }
    }
}
