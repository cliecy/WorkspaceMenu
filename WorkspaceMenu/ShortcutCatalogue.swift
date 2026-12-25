import AppKit
import Carbon.HIToolbox

// Everything a shortcut can do, in one list: each binding of the config (all key modes, main first) and each action of
// WorkspaceMenu. Settings, the panel that shows while a modifier is held, and the mouse buttons all read it, so a new line
// in the config is everywhere at once, under one name.

/// Keys of the config in one of its modes, such as alt-h in main. What they do is the config's business.
struct ConfigChord: Hashable, Sendable {
    let mode: String
    /// AeroSpace's notation, the modifiers always in the same order.
    let keys: String

    init(mode: String, keys: String) {
        self.mode = mode
        let parts = keys.split(separator: "-").map(String.init)
        let order = ["alt", "ctrl", "cmd", "shift"]
        func place(_ part: String) -> Int { order.firstIndex(of: part) ?? order.count }
        self.keys = (parts.dropLast().sorted { place($0) < place($1) } + parts.suffix(1)).joined(separator: "-")
    }

    /// "main:alt-h". Keys have no colon; the name of a mode can have one.
    init?(rawValue: String) {
        guard let colon = rawValue.lastIndex(of: ":"), colon > rawValue.startIndex, rawValue.index(after: colon) < rawValue.endIndex
        else { return nil }
        self.init(mode: String(rawValue[..<colon]), keys: String(rawValue[rawValue.index(after: colon)...]))
    }

    var rawValue: String { "\(mode):\(keys)" }
    var display: String { Shortcut(aerospace: keys)?.display ?? keys }
}

/// What an action is chosen for: a mouse button or a trackpad gesture.
enum ActionPlace: Hashable {
    case mouse(MouseSlot)
    case trackpad(TrackpadGesture)

    var kind: ShortcutSheet.Kind {
        switch self {
        case .mouse: return .mouse
        case .trackpad: return .trackpad
        }
    }

    /// Only a button can be held.
    var canHold: Bool {
        if case .mouse(let slot) = self { return slot.direction == nil }
        return false
    }

    /// Scrolling needs a swipe to the side.
    var rowActions: [MouseButtonAction] {
        if case .trackpad(let gesture) = self, gesture.isHorizontal { return [.followRow, .scrollRow] }
        return []
    }

    /// The names of the actions that no shortcut has.
    func title(_ action: MouseButtonAction) -> String {
        switch self {
        case .mouse(let slot): return action.title(for: slot)
        case .trackpad: return action == .passThrough ? tr("Leave as it is", "保持不变") : action.ownTitle
        }
    }
}

struct ShortcutCatalogue {
    /// One shortcut, or an action of WorkspaceMenu that may have none.
    struct Entry {
        /// What a mouse button that runs it stores.
        let id: MouseButtonAction
        /// The key mode, nil for WorkspaceMenu's own.
        let mode: String?
        let commands: [String]
        /// As the config writes it.
        let notation: String?
        let flags: NSEvent.ModifierFlags
        /// The key as the user's keyboard labels it, and its name in AeroSpace's notation. Empty without a shortcut.
        let key: String
        let keyName: String
        let isArrow: Bool
        let title: String
        /// What it does, to tell apart the user's own commands that have the same name.
        let action: String
        let kind: ShortcutSheet.Kind
        /// Place among the rows of its group: more used actions first.
        let rank: Int
        var workspace: (name: String, verb: WorkspaceVerb)?
        var direction: (word: String, verb: String)?
        /// Only for the scrolling layout, so the list has it in a group of its own.
        var scrolls = false

        enum WorkspaceVerb: Int { case go, move, moveAndGo }

        var cap: String { key.isEmpty ? "" : Shortcut.symbols(flags) + key }

        init(notation: String, commands: [String], mode: String = "main", unified: Bool, note: String? = nil) {
            id = .config(ConfigChord(mode: mode, keys: notation))
            self.mode = mode
            self.commands = commands
            self.notation = notation
            let shortcut = Shortcut(aerospace: notation)
            flags = Shortcut.modifiers(aerospace: notation)
            keyName = notation.split(separator: "-").last.map(String.init) ?? notation
            key = shortcut?.keyDisplay ?? keyName.uppercased()
            isArrow = Self.isArrow(shortcut)
            title = ShortcutSheet.title(commands, unified: unified, note: note)
            action = commands.contains(where: CommandName.isCustom) ? commands.joined(separator: "\n") : title
            let words = commands.map(ConfigActionMap.tokens)
            (kind, rank) = Self.place(words.first?.first ?? "")
            workspace = Self.workspace(words)
            if words.count == 1, let verb = words[0].first, let word = words[0].dropFirst().first(where: BindingText.directions.contains),
               BindingText.directional(verb, [word]) != nil {
                direction = (word, verb)
            }
        }

        init(_ command: DirectCommand) {
            id = .command(command.id)
            mode = nil
            commands = [command.command]
            notation = nil
            flags = []
            (key, keyName, isArrow) = ("", "", false)
            title = command.title
            action = title
            kind = command.kind
            rank = Self.place(ConfigActionMap.tokens(command.command).first ?? "").1
            scrolls = command.scrolls
        }

        init(layout: (id: String, title: String)) {
            id = .shortcut(ModeAction.layoutKey(layout.id))
            mode = nil
            commands = []
            notation = nil
            flags = []
            (key, keyName, isArrow) = ("", "", false)
            title = tr("Layout: \(layout.title)", "布局：\(layout.title)")
            action = title
            (kind, rank) = (.layout, 50)
        }

        init(action: String, shortcut: Shortcut?, unified: Bool) {
            id = .shortcut(action)
            mode = nil
            commands = []
            notation = shortcut?.aerospace
            flags = shortcut?.flags ?? []
            key = shortcut?.keyDisplay ?? ""
            keyName = shortcut?.aerospace?.split(separator: "-").last.map(String.init) ?? key
            isArrow = Self.isArrow(shortcut)
            title = ShortcutTitles.title(for: action, unified: unified)
            self.action = title
            scrolls = StripAction(rawValue: action) != nil
            if let name = ShortcutTitles.workspace(action, "workspace.go.") {
                workspace = (name, .go)
                (kind, rank) = Self.place("workspace")
            } else if let name = ShortcutTitles.workspace(action, "workspace.move.") {
                workspace = (name, .move)
                (kind, rank) = Self.place("move-node-to-workspace")
            } else if action == "panel" {
                (kind, rank) = (.other, 0)
            } else {
                (kind, rank) = Self.place("arrange")
            }
        }

        private static let verbs: [(ShortcutSheet.Kind, [String])] = [
            (.workspaces, ["workspace", "workspace-back-and-forth", "move-node-to-workspace", "summon-workspace",
                           "move-workspace-to-monitor"]),
            (.windows, ["focus", "focus-back-and-forth", "move", "swap", "resize", "join-with", "focus-monitor",
                        "move-node-to-monitor", "close", "close-all-windows-but-current", "macos-native-minimize"]),
            (.layout, ["fullscreen", "macos-native-fullscreen", "layout", "arrange", "window-mode", "balance-sizes",
                       "flatten-workspace-tree", "split"]),
        ]

        private static func place(_ verb: String) -> (ShortcutSheet.Kind, Int) {
            for (kind, verbs) in verbs {
                if let index = verbs.firstIndex(of: verb) { return (kind, index) }
            }
            return (.other, 1)
        }

        /// The one workspace a binding goes to or moves the window to, flags aside.
        private static func workspace(_ commands: [[String]]) -> (String, WorkspaceVerb)? {
            func target(_ words: [String], _ verb: String) -> String? {
                let names = words.dropFirst().filter { !$0.hasPrefix("--") }
                guard words.first == verb, names.count == 1, names[0] != "next", names[0] != "prev" else { return nil }
                return names[0]
            }
            if commands.count == 1 {
                if let name = target(commands[0], "workspace") { return (name, .go) }
                if let name = target(commands[0], "move-node-to-workspace") {
                    return (name, commands[0].contains("--focus-follows-window") ? .moveAndGo : .move)
                }
            }
            if commands.count == 2, let name = target(commands[0], "move-node-to-workspace"),
               target(commands[1], "workspace") == name { return (name, .moveAndGo) }
            return nil
        }

        /// Whether the keyboard has another letter on this key than the config calls it.
        var isLabelledOtherwise: Bool {
            key.count == 1 && keyName.count == 1 && key.first!.isASCII && key.first!.isLetter && key.lowercased() != keyName.lowercased()
        }

        private static func isArrow(_ shortcut: Shortcut?) -> Bool {
            shortcut.map { [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(Int($0.keyCode)) } ?? false
        }

        /// More used actions first, then by modifiers and key. Numeric, so F2 comes before F10.
        static func inOrder(_ a: Entry, _ b: Entry) -> Bool {
            if (a.rank, a.flags.rawValue) != (b.rank, b.flags.rawValue) { return (a.rank, a.flags.rawValue) < (b.rank, b.flags.rawValue) }
            return a.keyName.compare(b.keyName, options: .numeric) == .orderedAscending
        }
    }

    /// The config's main keys, those of its other modes, then WorkspaceMenu's actions.
    let entries: [Entry]
    /// What a button or a gesture can do besides: engine commands without a key, and the layouts.
    private let more: [Entry]
    let unified: Bool
    private let index: [MouseButtonAction: Int]

    /// `app` are WorkspaceMenu's own shortcuts, `actions` those of its actions to list although they have none.
    init(bindings: [String: [String]] = [:], otherModes: [String: [String: [String]]] = [:], notes: [String: [String: String]] = [:],
         app: [String: Shortcut] = [:], actions: [String] = [], layouts: [(id: String, title: String)] = [], unified: Bool) {
        self.unified = unified
        let modes = [("main", bindings)] + otherModes.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        var entries = modes.flatMap { mode, bindings in
            bindings.sorted { $0.key < $1.key }.map {
                Entry(notation: $0.key, commands: $0.value, mode: mode, unified: unified, note: notes[mode]?[$0.key])
            }
        }
        entries += actions.map { Entry(action: $0, shortcut: app[$0], unified: unified) }
        entries += app.filter { !actions.contains($0.key) }.sorted { $0.key < $1.key }
            .map { Entry(action: $0.key, shortcut: $0.value, unified: unified) }
        self.entries = entries
        // Actions on windows mean built-in tiling, and so does scrolling
        let isIntegrated = actions.contains(ModeAction.nextLayout.key)
        more = DirectCommand.all.filter { isIntegrated || !$0.scrolls }.map(Entry.init) + layouts.map(Entry.init(layout:))
        index = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every action of WorkspaceMenu. Those on windows and layouts need built-in tiling.
    static func actions(integrated: Bool, workspaces: [String]) -> [String] {
        ["panel"] + (integrated ? ModeAction.bindable.map(\.key) : [])
            + workspaces.map { "workspace.go.\($0)" } + workspaces.map { "workspace.move.\($0)" }
    }

    /// The bindings of one key mode.
    func config(_ mode: String) -> [Entry] { entries.filter { $0.mode == mode } }
    /// The names of the key modes that bind something, main first.
    var modes: [String] {
        entries.reduce(into: []) { modes, entry in
            if let mode = entry.mode, modes.last != mode { modes.append(mode) }
        }
    }

    func entry(_ action: MouseButtonAction) -> Entry? { index[action].map { entries[$0] } ?? more.first { $0.id == action } }

    /// Whether going on with the same movement does it again: only what makes sense several times.
    func repeats(_ action: MouseButtonAction) -> Bool {
        switch action {
        case .previousWorkspace, .nextWorkspace: return true
        case .config: return entry(action).map { Self.repeats($0.commands) } ?? false
        case .command(let id): return DirectCommand[id].map { Self.repeats([$0.command]) } ?? false
        case .shortcut(let key): return key == StripAction.nextWidth.rawValue
        case .passThrough, .lastWorkspace, .holdShortcuts, .followRow, .scrollRow, .press: return false
        }
    }

    private static func repeats(_ commands: [String]) -> Bool {
        // Many configs let the pointer go along
        let words = commands.map(ConfigActionMap.tokens).filter { $0.first != "move-mouse" }
        return !words.isEmpty && words.allSatisfy { words in
            guard let verb = words.first else { return false }
            let rest = words.dropFirst()
            switch verb {
            case "focus", "move", "swap": return rest.contains { BindingText.directions.contains($0) || $0 == "dfs-next" || $0 == "dfs-prev" }
            case "resize": return rest.contains { $0.hasPrefix("+") || $0.hasPrefix("-") && !$0.hasPrefix("--") }
            case "workspace": return rest.contains("next") || rest.contains("prev")
            case "arrange": return rest.contains(StripAction.nextWidth.rawValue)
            default: return false
            }
        }
    }

    // MARK: What a mouse button does

    /// The name of an action, the same everywhere. Nil if its keys are gone from the config.
    func title(_ action: MouseButtonAction) -> String? {
        switch action {
        case .config: return entry(action)?.title
        case .command(let id): return DirectCommand[id]?.title
        case .shortcut(let key) where ModeAction.layout(key) != nil: return entry(action)?.title
        case .shortcut(let key): return ShortcutTitles.title(for: key, unified: unified)
        case .press(let shortcut): return tr("Press \(shortcut.display)", "按下 \(shortcut.display)")
        case .passThrough, .previousWorkspace, .nextWorkspace, .lastWorkspace, .holdShortcuts, .followRow, .scrollRow: return action.ownTitle
        }
    }

    /// The keys to show beside it.
    func keys(_ action: MouseButtonAction) -> String? {
        switch action {
        case .config(let chord): return chord.display
        case .press: return nil // The name says them
        // The key that does the same
        case .command: return entry(action).flatMap { mine in config("main").first { $0.commands == mine.commands } }?.cap
        default: return entry(action).flatMap { $0.key.isEmpty ? nil : $0.cap }
        }
    }

    /// What is chosen but isn't there any more: a key that was taken out of the config, or a layout.
    func gone(_ action: MouseButtonAction) -> String? {
        switch action {
        case .config(let chord): return entry(action) == nil ? tr("\(chord.display) isn't in your config", "\(chord.display) 已不在配置里") : nil
        case .shortcut(let key):
            guard let id = ModeAction.layout(key), entry(action) == nil else { return nil }
            return tr("The layout “\(id)” isn't there any more", "布局「\(id)」已经没有了")
        default: return nil
        }
    }

    /// The shortcut these keys already are: the config's first, then WorkspaceMenu's. Anything else goes to the app in front.
    func action(for shortcut: Shortcut) -> MouseButtonAction {
        config("main").first { $0.notation.flatMap(Shortcut.init(aerospace:)) == shortcut }?.id
            ?? entries.first { $0.mode == nil && !$0.key.isEmpty && $0.notation.flatMap(Shortcut.init(aerospace:)) == shortcut }?.id
            ?? .press(shortcut)
    }

    /// Keys that were recorded for the app in front, and have since become a shortcut: pressing them does that now. The shortcut
    /// never presses a button or makes a gesture, so it ends there.
    func note(_ action: MouseButtonAction) -> String? {
        guard case .press(let keys) = action, let title = title(self.action(for: keys)), self.action(for: keys) != action else { return nil }
        return tr("\(keys.display) is your shortcut for “\(title)”, so it does that", "\(keys.display) 是「\(title)」的快捷键，按下后会执行它")
    }

    /// The config's keys that focus a window in each direction, letters before arrows.
    var focusDirections: [MouseDirection: MouseButtonAction] {
        var result: [MouseDirection: MouseButtonAction] = [:]
        let focus = config("main").filter { $0.direction?.verb == "focus" }.sorted { !$0.isArrow && $1.isArrow }
        for entry in focus {
            if let direction = entry.direction.flatMap({ MouseDirection(rawValue: $0.word) }), result[direction] == nil {
                result[direction] = entry.id
            }
        }
        return result
    }

    // MARK: The list to choose from

    struct Choice: Identifiable, Equatable {
        let id: MouseButtonAction
        let title: String
        let keys: String?
        /// Everything the search looks at.
        let words: String
    }

    struct ChoiceGroup: Identifiable, Equatable {
        let title: String
        var choices: [Choice]
        var id: String { title }
    }

    /// What a button can do, in groups. `current` is listed whatever happens, unless it is gone. An action of WorkspaceMenu
    /// is left out if a main key of the config or another action has its name: they do the same.
    func choices(for slot: MouseSlot, current: MouseButtonAction, search: String = "") -> [ChoiceGroup] {
        choices(for: .mouse(slot), current: current, search: search)
    }

    func choices(for place: ActionPlace, current: MouseButtonAction, search: String = "") -> [ChoiceGroup] {
        let scrolling = tr("Scrolling layout", "卷轴布局")
        func choice(_ action: MouseButtonAction, _ title: String, _ entry: Entry? = nil) -> Choice {
            let notation = entry?.notation ?? ""
            return Choice(id: action, title: title, keys: keys(action),
                          words: ([title, keys(action) ?? "", notation, notation.replacingOccurrences(of: "-", with: " ")]
                              + (entry?.commands ?? []) + (entry?.scrolls == true ? [scrolling] : [])).joined(separator: " "))
        }
        var seen = Set(config("main").map(\.title))
        let bound = Set(config("main").map(\.commands))
        // A key of the config that does it is listed instead, except where the name says what it means for scrolling
        let own = (entries.filter { $0.mode == nil } + more.filter { $0.scrolls || $0.commands.isEmpty || !bound.contains($0.commands) || $0.id == current })
            .filter { seen.insert($0.title).inserted || $0.id == current }
        var first: [MouseButtonAction] = [.passThrough] + place.rowActions + [.previousWorkspace, .nextWorkspace]
        if seen.insert(MouseButtonAction.lastWorkspace.ownTitle).inserted || current == .lastWorkspace { first.append(.lastWorkspace) }
        if place.canHold { first.append(.holdShortcuts) }

        var groups = [ChoiceGroup(title: place.kind.title, choices: first.map { choice($0, place.title($0)) })]
        for kind in ShortcutSheet.Kind.allCases where kind != .mouse && kind != .trackpad {
            let entries = (config("main") + own.filter { !$0.scrolls }).filter { $0.kind == kind }.sorted(by: Entry.inOrder)
            groups.append(ChoiceGroup(title: kind.title, choices: entries.map { choice($0.id, $0.title, $0) }))
            if kind == .layout { groups.append(ChoiceGroup(title: scrolling, choices: own.filter(\.scrolls).map { choice($0.id, $0.title, $0) })) }
        }
        for mode in modes where mode != "main" {
            groups.append(ChoiceGroup(title: L.keys(mode), choices: config(mode).sorted(by: Entry.inOrder).map { choice($0.id, $0.title, $0) }))
        }
        let wanted = search.split(whereSeparator: \.isWhitespace)
        return groups.compactMap { group in
            var group = group
            group.choices.removeAll { choice in !wanted.allSatisfy { choice.words.localizedCaseInsensitiveContains($0) } }
            return group.choices.isEmpty ? nil : group
        }
    }
}
