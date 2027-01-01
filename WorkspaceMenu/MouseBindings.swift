import AppKit

// What the mouse buttons do. A button means "press this shortcut": it keeps the keys, and the config says what they do.
//
// Any button except left and right, also with ⌃, ⌥ or ⇧ held, has an action for a click. Each can also have four for holding
// it and moving the mouse. The presets set Back and Forward; Custom keeps the user's own choice.

enum MouseSideButtonsMode: String, CaseIterable, Codable, Sendable {
    case workspaces
    case forwardOnly
    case custom
    case off

    var title: String {
        switch self {
        case .workspaces: return tr("Workspaces", "切换工作区")
        case .forwardOnly: return tr("Forward only", "仅前进键")
        case .custom: return tr("Custom", "自定义")
        case .off: return tr("Off", "关闭")
        }
    }

    var symbol: String {
        switch self {
        case .workspaces: return "computermouse.fill"
        case .forwardOnly: return "computermouse"
        case .custom: return "slider.horizontal.3"
        case .off: return "nosign"
        }
    }
}

enum MouseSideButtonAction: Equatable, Sendable {
    case previous
    case next
}

/// A mouse button that WorkspaceMenu can take over: any but left and right.
struct MouseButton: Hashable, Sendable {
    /// CoreGraphics button number (`CGEventField.mouseEventButtonNumber`): 0 = left, 1 = right, 2 = middle, 3 = Back,
    /// 4 = Forward, then whatever else the mouse has.
    let number: Int64

    static let middle = MouseButton(number: 2)!
    static let back = MouseButton(number: 3)!
    static let forward = MouseButton(number: 4)!
    /// The ones that always have a row.
    static let usual: [MouseButton] = [.back, .forward, .middle]

    init?(number: Int64) {
        guard (2..<32).contains(number) else { return nil }
        self.number = number
    }

    /// As stored: "back", "forward", "middle" or "button5".
    init?(rawValue: String) {
        if let usual = Self.usual.first(where: { $0.rawValue == rawValue }) { self = usual; return }
        guard rawValue.hasPrefix("button"), let number = Int64(rawValue.dropFirst(6)) else { return nil }
        self.init(number: number)
    }

    var rawValue: String {
        switch number {
        case 2: return "middle"
        case 3: return "back"
        case 4: return "forward"
        default: return "button\(number)"
        }
    }

    var title: String {
        switch number {
        case 2: return tr("Middle button", "中键")
        case 3: return tr("Back button", "侧后键")
        case 4: return tr("Forward button", "侧前键")
        // Mice and other programs count from 1.
        default: return tr("Button \(number + 1)", "第 \(number + 1) 键")
        }
    }

    /// Back, Forward, Middle, then the others.
    fileprivate var place: Int { Self.usual.firstIndex(of: self) ?? Int(number) + Self.usual.count }
}

/// The modifiers that tell one click from another. ⌘ always lets the click through.
struct MouseModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let control = MouseModifiers(rawValue: 1)
    static let option = MouseModifiers(rawValue: 2)
    static let shift = MouseModifiers(rawValue: 4)

    private static let all: [(MouseModifiers, String, NSEvent.ModifierFlags)] =
        [(.control, "ctrl", .control), (.option, "alt", .option), (.shift, "shift", .shift)]

    init(rawValue: Int) { self.rawValue = rawValue }
    init(_ flags: NSEvent.ModifierFlags) { self = Self.all.reduce(into: []) { if flags.contains($1.2) { $0.insert($1.0) } } }
    init(_ flags: CGEventFlags) { self.init(NSEvent.ModifierFlags(rawValue: UInt(flags.rawValue))) }

    init?(names: [String]) {
        var result: MouseModifiers = []
        for name in names {
            guard let modifier = Self.all.first(where: { $0.1 == name }) else { return nil }
            result.insert(modifier.0)
        }
        self = result
    }

    var names: [String] { Self.all.filter { contains($0.0) }.map(\.1) }
    var flags: NSEvent.ModifierFlags { Self.all.reduce(into: []) { if contains($1.0) { $0.formUnion($1.2) } } }
}

/// A button with the modifiers held.
struct MouseTrigger: Hashable, Sendable {
    let button: MouseButton
    var modifiers: MouseModifiers = []

    /// The three usual buttons by themselves always have a row.
    var isUsual: Bool { modifiers.isEmpty && MouseButton.usual.contains(button) }
    /// "back", "ctrl-alt-button5".
    var rawValue: String { (modifiers.names + [button.rawValue]).joined(separator: "-") }
    var title: String { modifiers.isEmpty ? button.title : Shortcut.symbols(modifiers.flags) + " " + button.title }

    init(button: MouseButton, modifiers: MouseModifiers = []) {
        self.button = button
        self.modifiers = modifiers
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let button = parts.last.flatMap(MouseButton.init(rawValue:)), let modifiers = MouseModifiers(names: parts.dropLast()) else { return nil }
        self.init(button: button, modifiers: modifiers)
    }
}

/// Where the mouse goes while a button is held, in the order of the keys H, J, K and L.
enum MouseDirection: String, CaseIterable, Sendable {
    case left, down, up, right

    var symbol: String {
        switch self {
        case .left: return "←"
        case .down: return "↓"
        case .up: return "↑"
        case .right: return "→"
        }
    }

    var title: String {
        switch self {
        case .left: return tr("Left", "左")
        case .down: return tr("Down", "下")
        case .up: return tr("Up", "上")
        case .right: return tr("Right", "右")
        }
    }
}

/// One thing that can have an action: a click, or a direction.
struct MouseSlot: Hashable, Sendable {
    let trigger: MouseTrigger
    var direction: MouseDirection?

    /// "back", "alt-back.left".
    var rawValue: String { trigger.rawValue + (direction.map { "." + $0.rawValue } ?? "") }
    var title: String { trigger.title + (direction.map { " " + $0.symbol } ?? "") }

    init(_ trigger: MouseTrigger, _ direction: MouseDirection? = nil) {
        self.trigger = trigger
        self.direction = direction
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, let trigger = MouseTrigger(rawValue: parts[0]) else { return nil }
        self.init(trigger)
        guard parts.count == 2 else { return }
        guard let direction = MouseDirection(rawValue: parts[1]) else { return nil }
        self.direction = direction
    }
}

/// What a click or a direction does. Stored as a string. A version that doesn't know one keeps the normal click: before
/// 2.0 `hold-shortcuts`, up to 2.0.3 `last-workspace`, before 3.0 `config:` and `press:`.
enum MouseButtonAction: Hashable, Sendable {
    /// The normal click. For a direction: nothing.
    case passThrough
    case previousWorkspace
    case nextWorkspace
    /// The workspace you were just on, on any display: `workspace-back-and-forth`.
    case lastWorkspace
    /// Shows the shortcuts while the button is down.
    case holdShortcuts
    /// Only for a swipe to the left or right: the row that scrolls follows the fingers, or there is none and it goes to the
    /// workspace beside.
    case followRow
    /// The same without the workspace beside.
    case scrollRow
    /// An action of WorkspaceMenu, under the key its keyboard shortcut is stored with (`panel`, a layout action).
    case shortcut(String)
    /// Whatever these keys do in the config.
    case config(ConfigChord)
    /// A command of the engine without a key (`DirectCommand`).
    case command(String)
    /// A real key press for the app in front.
    case press(Shortcut)

    init?(rawValue: String) {
        func rest(_ prefix: String) -> String? {
            rawValue.hasPrefix(prefix) && rawValue.count > prefix.count ? String(rawValue.dropFirst(prefix.count)) : nil
        }
        switch rawValue {
        case "pass": self = .passThrough
        case "previous": self = .previousWorkspace
        case "next": self = .nextWorkspace
        case "last-workspace": self = .lastWorkspace
        case "hold-shortcuts": self = .holdShortcuts
        case "follow-row": self = .followRow
        case "scroll-row": self = .scrollRow
        default:
            if let key = rest("key:") {
                self = .shortcut(key)
            } else if let chord = rest("config:").flatMap(ConfigChord.init(rawValue:)) {
                self = .config(chord)
            } else if let id = rest("command:"), DirectCommand.ids.contains(id) {
                self = .command(id)
            } else if let shortcut = rest("press:").flatMap(Self.keys) {
                self = .press(shortcut)
            } else {
                return nil
            }
        }
    }

    var rawValue: String {
        switch self {
        case .passThrough: return "pass"
        case .previousWorkspace: return "previous"
        case .nextWorkspace: return "next"
        case .lastWorkspace: return "last-workspace"
        case .holdShortcuts: return "hold-shortcuts"
        case .followRow: return "follow-row"
        case .scrollRow: return "scroll-row"
        case .shortcut(let key): return "key:\(key)"
        case .config(let chord): return "config:\(chord.rawValue)"
        case .command(let id): return "command:\(id)"
        case .press(let shortcut):
            // By number: not every key has a name in AeroSpace's notation.
            let modifiers = Shortcut.aerospaceModifiers.filter { shortcut.flags.contains($0.value) }.keys.sorted()
            return "press:" + (modifiers + ["#\(shortcut.keyCode)"]).joined(separator: "-")
        }
    }

    private static func keys(_ text: String) -> Shortcut? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.last, last.hasPrefix("#"), let code = UInt32(last.dropFirst()), code < 256 else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts.dropLast() {
            guard let flag = Shortcut.aerospaceModifiers[part] else { return nil }
            flags.insert(flag)
        }
        return Shortcut(keyCode: code, modifiers: flags)
    }

    /// The names of what only a mouse has. For everything else ask `ShortcutCatalogue.title`.
    var ownTitle: String {
        switch self {
        case .previousWorkspace: return L.previousWorkspace
        case .nextWorkspace: return L.nextWorkspace
        case .lastWorkspace: return L.lastWorkspace
        case .holdShortcuts: return tr("Show shortcuts while held", "按住显示快捷键")
        case .followRow: return tr("Scroll with the fingers, or switch workspace", "跟随手指滚动，或切换工作区")
        case .scrollRow: return tr("Scroll with the fingers", "跟随手指滚动")
        case .passThrough, .shortcut, .config, .command, .press: return tr("Normal click", "保持原功能")
        }
    }

    func title(for slot: MouseSlot) -> String {
        self == .passThrough && slot.direction != nil ? tr("Nothing", "不做任何事") : ownTitle
    }

    /// Whether this action exists with this engine. A layout action kept from built-in tiling does nothing with a separate
    /// AeroSpace, so its click goes to the app instead of being swallowed. Keys of the config are looked up when they are used.
    func isAvailable(integrated: Bool) -> Bool {
        if case .command(let id) = self { return integrated || DirectCommand[id]?.scrolls == false }
        guard case .shortcut(let key) = self else { return true }
        if ModeAction.layout(key) != nil { return integrated }
        return ShortcutTitles.workspace(key, "workspace.go.") != nil || ShortcutTitles.workspace(key, "workspace.move.") != nil
            || ShortcutCatalogue.actions(integrated: integrated, workspaces: []).contains(key)
    }

    /// For the diagnostic report, without anything the user has written.
    var kindForReport: String {
        switch self {
        case .config: return "config-shortcut"
        case .press: return "key-press"
        case .shortcut(let key) where key.hasPrefix("workspace."): return "workspace-shortcut"
        case .shortcut(let key) where ModeAction.layout(key) != nil: return "layout"
        default: return rawValue
        }
    }
}

/// A stored dictionary of strings. One broken value costs that value, not all the others.
struct StoredStrings: Decodable {
    let values: [String: String]

    private struct Value: Decodable {
        let text: String?
        init(from decoder: Decoder) throws { text = try? decoder.singleValueContainer().decode(String.self) }
    }

    init(from decoder: Decoder) throws {
        values = try decoder.singleValueContainer().decode([String: Value].self).compactMapValues(\.text)
    }
}

/// What the user can set up under Custom, for the mouse and for the trackpad.
protocol CustomBindings: Equatable {
    /// It is none of the presets.
    var isCustom: Bool { get }
    /// Takes over what has no row here: everything but the usual rows.
    mutating func addHidden(from other: Self)
}

/// What all buttons do.
struct MouseButtonBindings: Equatable, Codable, Sendable, CustomBindings {
    /// The three usual buttons by themselves are only here while they do something. Another trigger is here as long as it has a
    /// row, and four directions as long as they are switched on.
    private var actions: [MouseSlot: MouseButtonAction] = [:]
    /// What this version doesn't know, such as an action of a newer one. It does nothing and is stored again as it was.
    private var unknown: [String: String] = [:]

    static func == (a: Self, b: Self) -> Bool { a.actions == b.actions }

    static let workspaces = MouseButtonBindings(back: .previousWorkspace, forward: .nextWorkspace)
    static let forwardOnly = MouseButtonBindings(forward: .nextWorkspace)
    static let off = MouseButtonBindings()

    init(back: MouseButtonAction = .passThrough, forward: MouseButtonAction = .passThrough,
         middle: MouseButtonAction = .passThrough) {
        self[.back] = back
        self[.forward] = forward
        self[.middle] = middle
    }

    subscript(slot: MouseSlot) -> MouseButtonAction {
        get { actions[slot] ?? .passThrough }
        set {
            unknown[slot.rawValue] = nil
            actions[slot] = newValue == .passThrough && slot.direction == nil && slot.trigger.isUsual ? nil : newValue
        }
    }

    /// The click of a button by itself.
    subscript(button: MouseButton) -> MouseButtonAction {
        get { self[MouseSlot(MouseTrigger(button: button))] }
        set { self[MouseSlot(MouseTrigger(button: button))] = newValue }
    }

    /// Everything with a row: the three usual buttons, then what was added.
    var triggers: [MouseTrigger] {
        let usual = MouseButton.usual.map { MouseTrigger(button: $0) }
        return Set(actions.keys.map(\.trigger)).union(usual).sorted {
            ($0.isUsual ? 0 : 1, $0.button.place, $0.modifiers.rawValue) < ($1.isUsual ? 0 : 1, $1.button.place, $1.modifiers.rawValue)
        }
    }

    func has(_ trigger: MouseTrigger) -> Bool { trigger.isUsual || actions.keys.contains { $0.trigger == trigger } }

    mutating func add(_ trigger: MouseTrigger) { if !has(trigger) { actions[MouseSlot(trigger)] = .passThrough } }
    mutating func remove(_ trigger: MouseTrigger) {
        actions = actions.filter { $0.key.trigger != trigger }
        unknown = unknown.filter { MouseSlot(rawValue: $0.key)?.trigger != trigger }
    }

    func hasDirections(_ trigger: MouseTrigger) -> Bool { MouseDirection.allCases.contains { actions[MouseSlot(trigger, $0)] != nil } }

    /// Nil switches the directions off.
    mutating func setDirections(_ trigger: MouseTrigger, _ directions: [MouseDirection: MouseButtonAction]?) {
        for direction in MouseDirection.allCases {
            unknown[MouseSlot(trigger, direction).rawValue] = nil
            actions[MouseSlot(trigger, direction)] = directions.map { $0[direction] ?? .passThrough }
        }
        if !trigger.isUsual, actions[MouseSlot(trigger)] == nil { actions[MouseSlot(trigger)] = .passThrough }
    }

    /// What answers a press: the button with exactly these modifiers, or else the button by itself.
    func trigger(_ button: MouseButton, _ modifiers: MouseModifiers) -> MouseTrigger {
        let exact = MouseTrigger(button: button, modifiers: modifiers)
        return has(exact) ? exact : MouseTrigger(button: button)
    }

    var isCustom: Bool { mode == .custom }

    mutating func addHidden(from other: Self) {
        actions.merge(other.actions.filter { !($0.key.trigger.isUsual && $0.key.direction == nil) }) { mine, _ in mine }
        unknown.merge(other.unknown.filter { MouseSlot(rawValue: $0.key).map { !($0.trigger.isUsual && $0.direction == nil) } ?? true }) { mine, _ in mine }
    }

    var allPassThrough: Bool { actions.values.allSatisfy { $0 == .passThrough } }

    /// What the buttons do with this engine: actions it can't run keep their normal click.
    func usable(integrated: Bool) -> MouseButtonBindings {
        var result = self
        for (slot, action) in actions where !action.isAvailable(integrated: integrated) { result[slot] = .passThrough }
        return result
    }

    /// The bindings a preset stands for, or nil for Custom.
    static func preset(_ mode: MouseSideButtonsMode) -> MouseButtonBindings? {
        switch mode {
        case .workspaces: return .workspaces
        case .forwardOnly: return .forwardOnly
        case .off: return .off
        case .custom: return nil
        }
    }

    /// The preset these bindings equal, or `.custom`.
    var mode: MouseSideButtonsMode {
        [.workspaces, .forwardOnly, .off].first { Self.preset($0) == self } ?? .custom
    }

    // MARK: Stored form

    // One dictionary of strings, as before 3.0. An older version reads the three buttons it knows, takes values it doesn't
    // know as a normal click, and doesn't look at the other keys.

    init(from decoder: Decoder) throws {
        for (key, value) in try decoder.singleValueContainer().decode(StoredStrings.self).values {
            guard let slot = MouseSlot(rawValue: key) else {
                unknown[key] = value
                continue
            }
            // Unknown values (a removed action, a typo, a newer version) keep the normal click.
            let action = MouseButtonAction(rawValue: value).flatMap { $0.isAvailable(integrated: true) ? $0 : nil }
            self[slot] = action ?? .passThrough
            if action == nil { unknown[key] = value }
        }
    }

    func encode(to encoder: Encoder) throws {
        var stored = Dictionary(uniqueKeysWithValues: actions.map { ($0.key.rawValue, $0.value.rawValue) })
        for button in MouseButton.usual { stored[button.rawValue] = self[button].rawValue }
        stored.merge(unknown) { $1 }
        var container = encoder.singleValueContainer()
        try container.encode(stored)
    }

    // MARK: Names

    /// The rows for a list: "Back button" and what it does, leaving out what keeps its normal click. Four directions that do
    /// one thing in four ways share a row.
    func rows(_ catalogue: ShortcutCatalogue) -> [(keys: String, title: String)] {
        triggers.flatMap { trigger -> [(keys: String, title: String)] in
            func row(_ slot: MouseSlot) -> (keys: String, title: String)? {
                guard self[slot] != .passThrough, let title = catalogue.title(self[slot]) else { return nil }
                return (slot.title, title)
            }
            let click = row(MouseSlot(trigger)).map { [$0] } ?? []
            let ways = MouseDirection.allCases.map { catalogue.entry(self[MouseSlot(trigger, $0)])?.direction }
            if let verb = ways[0]?.verb, zip(ways, MouseDirection.allCases).allSatisfy({ $0?.verb == verb && $0?.word == $1.rawValue }),
               let title = BindingText.directional(verb, MouseDirection.allCases.map(\.rawValue)) {
                return click + [(trigger.title + " " + MouseDirection.allCases.map(\.symbol).joined(separator: " "), title)]
            }
            return click + MouseDirection.allCases.compactMap { row(MouseSlot(trigger, $0)) }
        }
    }

    /// "Back button: Previous workspace · Forward button: Next workspace".
    func summary(_ catalogue: ShortcutCatalogue) -> String {
        let parts = rows(catalogue).map { tr("\($0.keys): \($0.title)", "\($0.keys)：\($0.title)") }
        return parts.isEmpty ? tr("All buttons keep their normal click", "所有按键保持原功能")
                             : parts.joined(separator: " · ")
    }

    var report: String {
        let extra = actions.filter { !($0.key.direction == nil && $0.key.trigger.isUsual) }.sorted { $0.key.rawValue < $1.key.rawValue }
        return (MouseButton.usual.map { ($0.rawValue, self[$0]) } + extra.map { ($0.key.rawValue, $0.value) })
            .map { "\($0.0)=\($0.1.kindForReport)" }.joined(separator: " ")
    }
}
