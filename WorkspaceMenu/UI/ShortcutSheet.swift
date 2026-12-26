import AppKit
import SwiftUI

// What the hold-to-see panel lists (`ShortcutSheet`), how it fits a display (`SheetFit`) and how it looks.

enum HoldShortcutsText {
    static var title: String { tr("Show shortcuts while holding a modifier", "按住修饰键时显示快捷键") }
    static var modifier: String { tr("Modifier to hold", "按住哪个键") }
    static var delay: String { tr("Show after", "多久后显示") }
    /// The line that teaches it, in the guide and the setup card.
    static func tip(_ modifier: HoldModifier) -> String {
        tr("Forgot a shortcut? Hold \(modifier.symbols) in any app to see what it can do.",
           "忘了快捷键？在任何应用里按住 \(modifier.symbols) 就能看到。")
    }
}

/// The shortcuts that work right now, grouped by what the user wants to do.
struct ShortcutSheet: Equatable {
    enum Kind: Int, CaseIterable {
        case workspaces, windows, layout, other, mouse

        var title: String {
            switch self {
            case .workspaces: return tr("Workspaces", "工作区")
            case .windows: return tr("Focus and move windows", "聚焦与移动窗口")
            case .layout: return tr("Layout", "布局")
            case .other: return tr("Other", "其他")
            case .mouse: return tr("Mouse buttons", "鼠标按键")
            }
        }
    }

    struct Row: Equatable {
        /// Key caps: "⌥F", "⌥1–⌥9", "⌥H J K L".
        var keys: [String]
        var title: String
        /// How many shortcuts the row stands for.
        var count = 1
    }

    struct Group: Equatable {
        let kind: Kind
        var rows: [Row]
    }

    /// More shortcuts one modifier further.
    struct More: Equatable {
        let symbols: String
        let count: Int
    }

    let heading: String
    /// The caps next to the heading: the held modifiers, or nothing.
    let held: String
    let groups: [Group]
    let more: [More]
    /// Whether any shortcut uses the held modifiers, alone or with more. Without one there is nothing to show.
    let hasShortcuts: Bool

    /// `mode` is the engine's binding mode and `bindings` are that mode's. Outside main, all its keys are listed
    /// whatever is held, because they are what the keyboard does until the mode ends. `held` nil lists everything.
    /// `notes` are the user's names for their own commands, by key.
    init(bindings: [String: [String]], app: [String: Shortcut], mouse: MouseButtonBindings, mode: String = "main",
         held: NSEvent.ModifierFlags?, unified: Bool, notes: [String: String] = [:]) {
        let held = held.map { $0.intersection(HoldHint.modifiers) }
        let config = bindings.map { Entry(notation: $0.key, commands: $0.value, unified: unified, note: notes[$0.key]) }
        let own = app.map { Entry(action: $0.key, shortcut: $0.value, unified: unified) }
        let entries = (mode == "main" ? config + own : own)
        var shown = entries.filter { held == nil || $0.flags == held }
        if mode != "main" { shown += config }

        var groups = Kind.allCases.compactMap { kind -> Group? in
            let rows = Self.rows(shown.filter { $0.kind == kind })
            return rows.isEmpty ? nil : Group(kind: kind, rows: rows)
        }
        let buttons = MouseButton.allCases.filter { mouse[$0] != .passThrough }
            .map { Row(keys: [$0.title], title: mouse[$0].title(unified: unified)) }
        if !buttons.isEmpty { groups.append(Group(kind: .mouse, rows: buttons)) }
        self.groups = groups

        var further: [UInt: Int] = [:]
        if let held {
            for entry in entries where entry.flags != held && entry.flags.isSuperset(of: held) {
                further[entry.flags.subtracting(held).rawValue, default: 0] += 1
            }
        }
        more = further.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { More(symbols: Shortcut.symbols(NSEvent.ModifierFlags(rawValue: $0.key)), count: $0.value) }
        self.held = held.map(Shortcut.symbols) ?? ""
        hasShortcuts = !shown.isEmpty || !further.isEmpty
        heading = mode != "main" ? L.keys(mode)
            : held == nil ? tr("All shortcuts", "全部快捷键")
            : shown.isEmpty ? tr("has no shortcuts on its own", "没有单独的快捷键") : tr("shortcuts", "快捷键")
    }

    // MARK: Rows

    /// One shortcut before rows are put together.
    struct Entry {
        let flags: NSEvent.ModifierFlags
        /// The key as the user's keyboard labels it, and its name in AeroSpace's notation.
        let key: String
        let keyName: String
        let title: String
        /// What it does, to tell apart the user's own commands that have the same name.
        let action: String
        let kind: Kind
        /// Place among the rows of its group: more used actions first.
        let rank: Int
        var workspace: (name: String, verb: WorkspaceVerb)?
        var direction: (word: String, verb: String)?

        enum WorkspaceVerb: Int { case go, move, moveAndGo }

        var cap: String { Shortcut.symbols(flags) + key }

        /// Whether the keyboard has another letter on this key than the config calls it.
        var isLabelledOtherwise: Bool {
            key.count == 1 && keyName.count == 1 && key.first!.isASCII && key.first!.isLetter && key.lowercased() != keyName.lowercased()
        }

        init(notation: String, commands: [String], unified: Bool, note: String? = nil) {
            let shortcut = Shortcut(aerospace: notation)
            flags = Shortcut.modifiers(aerospace: notation)
            keyName = notation.split(separator: "-").last.map(String.init) ?? notation
            key = shortcut?.keyDisplay ?? keyName.uppercased()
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

        init(action: String, shortcut: Shortcut, unified: Bool) {
            flags = shortcut.flags
            key = shortcut.keyDisplay
            keyName = shortcut.aerospace?.split(separator: "-").last.map(String.init) ?? key
            title = ShortcutTitles.title(for: action, unified: unified)
            self.action = title
            if action.hasPrefix("workspace.go.") {
                workspace = (String(action.dropFirst("workspace.go.".count)), .go)
                (kind, rank) = Self.place("workspace")
            } else if action.hasPrefix("workspace.move.") {
                workspace = (String(action.dropFirst("workspace.move.".count)), .move)
                (kind, rank) = Self.place("move-node-to-workspace")
            } else if action == "panel" {
                (kind, rank) = (.other, 0)
            } else {
                (kind, rank) = Self.place("arrange")
            }
        }

        private static let verbs: [(Kind, [String])] = [
            (.workspaces, ["workspace", "workspace-back-and-forth", "move-node-to-workspace", "summon-workspace",
                           "move-workspace-to-monitor"]),
            (.windows, ["focus", "focus-back-and-forth", "move", "swap", "resize", "join-with", "focus-monitor",
                        "move-node-to-monitor", "close", "close-all-windows-but-current", "macos-native-minimize"]),
            (.layout, ["fullscreen", "macos-native-fullscreen", "layout", "arrange", "window-mode", "balance-sizes",
                       "flatten-workspace-tree", "split"]),
        ]

        private static func place(_ verb: String) -> (Kind, Int) {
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
    }

    static func workspaceTitle(_ names: String, _ verb: Entry.WorkspaceVerb) -> String {
        switch verb {
        case .go: return L.goToWorkspace(names)
        case .move: return tr("Move window to workspace \(names)", "把窗口移到工作区 \(names)")
        case .moveAndGo: return tr("Move window to workspace \(names) and follow it", "把窗口移到工作区 \(names) 并跟过去")
        }
    }

    /// The name of a config binding, in the panel and in Settings' list of the config's bindings.
    static func title(_ commands: [String], unified: Bool, note: String?) -> String {
        CommandName.joined(commands, note: note) { title($0, unified: unified) }
    }

    /// One action's name. Commands `BindingText` doesn't know stay as the config writes them.
    static func title(_ command: String, unified: Bool) -> String {
        let words = ConfigActionMap.tokens(command)
        if words.count == 2, words[0] == "mode", words[1] != "main" {
            return tr("Switch to the “\(words[1])” keys", "切到「\(words[1])」按键模式")
        }
        if words.count >= 2, words[0] == "window-mode" || words[0] == "arrange",
           let action = ModeAction.parse(command: words[0], action: words[1]) { return action.title(unified: unified) }
        if words.first == "fullscreen" { return tr("Maximize or restore window", "最大化或恢复窗口") }
        // With Keep layout, the engine's layout commands do what these actions do, and Settings names them so.
        if unified, words.first == "layout",
           let action = [ModeAction.nextLayout, .previousLayout, .flipOrientation, .toggleFloating]
               .first(where: { ConfigActionMap.commandCovers(words, action: $0) }) { return action.title }
        return BindingText.describe(command: command)
    }

    private static func rows(_ entries: [Entry]) -> [Row] {
        var rows: [(rank: Int, order: Int, key: String, row: Row)] = []
        // Numeric, so F2 comes before F10.
        var rest = entries.sorted { a, b in
            (a.rank, a.flags.rawValue) != (b.rank, b.flags.rawValue) ? (a.rank, a.flags.rawValue) < (b.rank, b.flags.rawValue)
                : a.keyName.compare(b.keyName, options: .numeric) == .orderedAscending
        }

        /// Takes entries out of `rest` by index.
        func take(_ indices: [Int]) -> [Entry] {
            let taken = indices.map { rest[$0] }
            let gone = Set(indices)
            rest = rest.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            return taken
        }

        // ⌥1–⌥9: the digit is the workspace's name (0 also for 10), without gaps.
        for verb in [Entry.WorkspaceVerb.go, .move, .moveAndGo] {
            for flags in Set(entries.map(\.flags.rawValue)).sorted() {
                func candidates(_ test: (Entry, String) -> Int?) -> [(value: Int, index: Int)] {
                    var seen: Set<Int> = []
                    return rest.indices.compactMap { index in
                        guard rest[index].flags.rawValue == flags, let target = rest[index].workspace, target.verb == verb,
                              let value = test(rest[index], target.name), seen.insert(value).inserted else { return nil }
                        return (value, index)
                    }.sorted { $0.value < $1.value }
                }
                let digits = candidates { entry, name in
                    entry.keyName == name || (entry.keyName == "0" && name == "10") ? Int(name) : nil
                }
                var runs: [[(value: Int, index: Int)]] = []
                for item in digits {
                    if let last = runs.last?.last, last.value + 1 == item.value { runs[runs.count - 1].append(item) } else { runs.append([item]) }
                }
                let long = runs.filter { $0.count > 1 }
                let ends = long.map { run in (run.map(\.index), rest[run[0].index], rest[run[run.count - 1].index], run.count) }
                for (_, first, last, count) in ends {
                    let names = "\(first.workspace!.name)–\(last.workspace!.name)"
                    rows.append((first.rank, verb.rawValue, first.keyName,
                                 Row(keys: ["\(first.cap)–\(last.cap)"], title: workspaceTitle(names, verb), count: count)))
                }
                _ = take(ends.flatMap(\.0))

                // Letters that open the workspace of the same name.
                let letters = candidates { entry, name in
                    guard name.count == 1, entry.keyName.lowercased() == name.lowercased(), !entry.isLabelledOtherwise, let scalar = name.uppercased().unicodeScalars.first,
                          ("A"..."Z").contains(scalar) else { return nil }
                    return Int(scalar.value)
                }
                if letters.count > 2 {
                    let first = rest[letters[0].index]
                    let names = ranges(letters.map(\.value))
                    rows.append((first.rank, verb.rawValue, "a", Row(
                        keys: [Shortcut.symbols(first.flags) + tr("letter", "字母")], title: workspaceTitle(names, verb), count: letters.count)))
                    _ = take(letters.map(\.index))
                }
            }
        }

        // ⌥H J K L: one action in several directions.
        let families = Set(rest.compactMap { entry in entry.direction.map { "\($0.verb) \(entry.flags.rawValue)" } })
        for family in families.sorted() {
            let members = rest.indices.filter { index in
                rest[index].direction.map { "\($0.verb) \(rest[index].flags.rawValue)" } == family
            }
            // Two sets, such as letters and arrows, make two caps on one row.
            var sets: [[Int]] = []
            for word in BindingText.directions {
                let same = members.filter { rest[$0].direction?.word == word }
                    .sorted { (isArrow(rest[$0]) ? 1 : 0, rest[$0].keyName) < (isArrow(rest[$1]) ? 1 : 0, rest[$1].keyName) }
                for (number, index) in same.enumerated() {
                    if sets.count <= number { sets.append([]) }
                    sets[number].append(index)
                }
            }
            let words = BindingText.directions.filter { word in members.contains { rest[$0].direction?.word == word } }
            guard words.count > 1, sets.allSatisfy({ $0.count == words.count }), let verb = rest[members[0]].direction?.verb,
                  let title = BindingText.directional(verb, words) else { continue }
            let first = rest[members[0]]
            let caps = sets.map { set in Shortcut.symbols(first.flags) + set.map { rest[$0].key }.joined(separator: " ") }
            rows.append((first.rank, 0, "", Row(keys: caps, title: title, count: members.count)))
            _ = take(members)
        }

        // The same action on several keys.
        var titles: [String: Int] = [:]
        for entry in rest {
            let title = entry.workspace.map { workspaceTitle($0.name, $0.verb) } ?? entry.title
            let action = entry.workspace == nil ? entry.action : title
            if let index = titles[action] {
                rows[index].row.keys.append(entry.cap)
                rows[index].row.count += 1
            } else {
                titles[action] = rows.count
                rows.append((entry.rank, entry.workspace?.verb.rawValue ?? 1, entry.keyName, Row(keys: [entry.cap], title: title)))
            }
        }
        return rows.enumerated().sorted {
            ($0.element.rank, $0.element.order, $0.offset) < ($1.element.rank, $1.element.order, $1.offset)
        }.map(\.element.row)
    }

    private static func isArrow(_ entry: Entry) -> Bool { BindingText.directions.contains(entry.keyName) }

    /// "A–E, G, M–P".
    private static func ranges(_ letters: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for letter in letters {
            if let last = runs.last, last.upperBound + 1 == letter { runs[runs.count - 1] = last.lowerBound...letter } else { runs.append(letter...letter) }
        }
        func name(_ value: Int) -> String { UnicodeScalar(value).map { String(Character($0)) } ?? "" }
        return runs.map { $0.count == 1 ? name($0.lowerBound) : $0.count == 2 ? name($0.lowerBound) + tr(", ", "、") + name($0.upperBound)
            : "\(name($0.lowerBound))–\(name($0.upperBound))" }.joined(separator: tr(", ", "、"))
    }
}

/// Places a sheet's groups in columns on a display. Pure; `measure` gives text widths.
struct SheetFit: Equatable {
    struct Section: Equatable {
        let kind: ShortcutSheet.Kind
        var rows: [ShortcutSheet.Row]
    }

    struct Column: Equatable {
        var sections: [Section]
        var width: CGFloat
        /// The width of the key caps, so the titles in a column line up.
        var keys: CGFloat
    }

    /// Every length on the panel, for a text size.
    struct Metrics: Equatable {
        var scale: CGFloat = 1
        var text: CGFloat { 14 * scale }
        var caption: CGFloat { 12 * scale }
        var row: CGFloat { 29 * scale }
        var header: CGFloat { 24 * scale }
        var sectionGap: CGFloat { 14 * scale }
        var columnGap: CGFloat { 32 * scale }
        var keyGap: CGFloat { 12 * scale }
        var capGap: CGFloat { DS.Space.xs }
        var padding: CGFloat { 22 * scale }
        var heading: CGFloat { 26 * scale }
        var headingGap: CGFloat { 14 * scale }
        var footer: CGFloat { 26 * scale }
        /// A row whose name takes two lines.
        var tallRow: CGFloat { 49 * scale }
        /// How wide names may make a column before they wrap; the next one is tried when a display is too narrow.
        var titleLimits: [CGFloat] { [360, 300, 250, 210].map { $0 * scale } }

        /// The text size the user chose for the system.
        static var system: Metrics {
            Metrics(scale: min(1.8, max(1, NSFont.preferredFont(forTextStyle: .body).pointSize / 13)))
        }
    }

    enum Text { case cap, title, caption, heading }

    let columns: [Column]
    let size: CGSize
    /// The names that take two lines.
    let wrapped: Set<String>
    /// Shortcuts left out because they don't fit.
    let hidden: Int

    static let maxCaps = 3

    static func caps(_ row: ShortcutSheet.Row) -> [String] {
        row.keys.count <= maxCaps ? row.keys : Array(row.keys.prefix(maxCaps - 1)) + ["+\(row.keys.count - maxCaps + 1)"]
    }

    static func hiddenText(_ count: Int) -> String {
        tr("\(count) more in Settings → Shortcuts", "还有 \(count) 个，见设置 → 快捷键")
    }

    static func moreText(_ more: ShortcutSheet.More) -> String {
        more.count == 1 ? tr("1 more", "还有 1 个") : tr("\(more.count) more", "还有 \(more.count) 个")
    }

    static let measure: (Text, String, Metrics) -> CGFloat = { kind, text, metrics in
        let font: NSFont
        switch kind {
        case .cap: font = .monospacedSystemFont(ofSize: metrics.text, weight: .regular)
        case .title: font = .systemFont(ofSize: metrics.text)
        case .caption: font = .systemFont(ofSize: metrics.caption)
        case .heading: font = .systemFont(ofSize: metrics.text * 1.2, weight: .semibold)
        }
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + (kind == .cap ? DS.Space.s * 2 : 0) + 1
    }

    /// How many lines a name needs at a width.
    static func lines(_ title: String, width: CGFloat, metrics: Metrics) -> Int {
        let font = NSFont.systemFont(ofSize: metrics.text)
        func height(_ text: String) -> CGFloat {
            (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        }
        let one = height("Ag国"), two = height("Ag国\nAg国")
        return one > 0 && two > one ? max(1, 1 + Int(((height(title) - one) / (two - one)).rounded(.up))) : 1
    }

    func height(_ row: ShortcutSheet.Row, _ metrics: Metrics) -> CGFloat {
        wrapped.contains(row.title) ? metrics.tallRow : metrics.row
    }

    /// `visible` is the display's area without the menu bar and the Dock.
    init(_ sheet: ShortcutSheet, visible: CGSize, metrics: Metrics = Metrics(),
         measure: (Text, String, Metrics) -> CGFloat = SheetFit.measure) {
        let limit = CGSize(width: visible.width * 0.92 - metrics.padding * 2, height: visible.height * 0.88 - metrics.padding * 2)
        var sections = sheet.groups.map { Section(kind: $0.kind, rows: $0.rows) }
        var hidden = 0
        var cap = metrics.titleLimits[0]
        var wrapped: Set<String> = []

        func widths(_ row: ShortcutSheet.Row) -> (keys: CGFloat, title: CGFloat) {
            let caps = Self.caps(row).map { measure(.cap, $0, metrics) }
            return (caps.reduce(0, +) + metrics.capGap * CGFloat(caps.count - 1), measure(.title, row.title, metrics))
        }
        // Each row is measured once; packing tries many arrangements of the same rows.
        var known: [String: (keys: CGFloat, title: CGFloat)] = [:]
        func natural(_ row: ShortcutSheet.Row) -> (keys: CGFloat, title: CGFloat) {
            let id = row.title + "\u{0}" + row.keys.joined(separator: "\u{0}")
            if let width = known[id] { return width }
            let width = widths(row)
            known[id] = width
            return width
        }
        func rowHeight(_ row: ShortcutSheet.Row) -> CGFloat { wrapped.contains(row.title) ? metrics.tallRow : metrics.row }
        func height(_ rows: [ShortcutSheet.Row]) -> CGFloat { rows.reduce(0) { $0 + rowHeight($1) } }
        func column(_ sections: [Section]) -> Column {
            var keys: CGFloat = 0, titles: CGFloat = 0
            for section in sections {
                for row in section.rows {
                    let width = natural(row)
                    keys = max(keys, width.keys)
                    titles = max(titles, min(cap, width.title))
                }
            }
            return Column(sections: sections, width: keys + metrics.keyGap + titles, keys: keys)
        }
        func height(_ sections: [Section]) -> CGFloat {
            sections.reduce(-metrics.sectionGap) { $0 + metrics.sectionGap + metrics.header + height($1.rows) }
        }
        func width(_ columns: [Column]) -> CGFloat {
            columns.reduce(-metrics.columnGap) { $0 + metrics.columnGap + $1.width }
        }
        /// Fills columns of this height in order. A group moves to the next column whole if it fits there, and is
        /// split, with its title repeated, if it is long and would leave a large gap or is taller than a column.
        func pack(_ max: CGFloat) -> [Column]? {
            let most = max - metrics.header
            guard most >= (sections.flatMap(\.rows).map(rowHeight).max() ?? metrics.row) else { return nil }
            var result: [[Section]] = [[]]
            for section in sections {
                var rest = section
                while !rest.rows.isEmpty {
                    let used = result[result.count - 1].isEmpty ? 0 : height(result[result.count - 1]) + metrics.sectionGap
                    let room = max - used - metrics.header
                    if room >= height(rest.rows) {
                        result[result.count - 1].append(rest)
                        break
                    }
                    if used > 0, room < metrics.row * 3 || (height(rest.rows) <= most && (rest.rows.count < 8 || room * 4 < most)) {
                        result.append([])
                        continue
                    }
                    var filled: CGFloat = 0
                    let count = rest.rows.prefix { row in
                        filled += rowHeight(row)
                        return filled <= room
                    }.count
                    result[result.count - 1].append(Section(kind: rest.kind, rows: Array(rest.rows.prefix(count))))
                    rest.rows.removeFirst(count)
                    result.append([])
                }
            }
            return result.filter { !$0.isEmpty }.map(column)
        }

        let top = metrics.heading + metrics.headingGap
        let more = sheet.more.isEmpty ? 0 : sheet.more.prefix(3).reduce(CGFloat(0)) {
            $0 + measure(.cap, $1.symbols, metrics) + measure(.caption, Self.moreText($1), metrics) + 24 * metrics.scale
        }
        let headingWidth = measure(.cap, sheet.held, metrics) * 1.2 + measure(.heading, sheet.heading, metrics) + 40 * metrics.scale + more

        // Names wrap earlier rather than leave out shortcuts, as long as two lines still hold every one that fits now.
        let titles = Set(sections.flatMap(\.rows).filter { natural($0).title > metrics.titleLimits.last! }.map(\.title))
        let naturals = Dictionary(sections.flatMap(\.rows).map { ($0.title, natural($0).title) }, uniquingKeysWith: { a, _ in a })
        func cut(_ limit: CGFloat) -> Int { titles.filter { Self.lines($0, width: limit, metrics: metrics) > 2 }.count }
        let least = titles.isEmpty ? 0 : cut(cap)
        for titleLimit in metrics.titleLimits where titleLimit == cap || (!titles.isEmpty && cut(titleLimit) == least) {
            cap = titleLimit
            wrapped = titles.filter { naturals[$0]! > cap }
            if let columns = pack(limit.height - top), width(columns) <= limit.width { break }
        }

        // Leave out the least used rows until the rest fits; the mouse buttons stay, they are few.
        var room = limit.height - top
        while let columns = pack(room), width(columns) > limit.width || columns.isEmpty,
              let last = sections.lastIndex(where: { $0.kind != .mouse }) {
            hidden += sections[last].rows.removeLast().count
            if sections[last].rows.isEmpty { sections.remove(at: last) }
            room = limit.height - top - metrics.footer
        }

        // Of the arrangements that fit, the one with the least empty area and a shape close to the display's.
        var best: (score: CGFloat, columns: [Column], height: CGFloat)?
        let shape = min(1.7, max(0.8, visible.width / visible.height))
        var seen = 0
        var tall = room
        // Walk down from the full height; every step that needs another column is a new arrangement.
        while let columns = pack(tall), width(columns) <= limit.width {
            let tallest = columns.map { height($0.sections) }.max() ?? 0
            let total = CGSize(width: max(width(columns), headingWidth), height: tallest + top)
            let area = columns.reduce(0) { $0 + $1.width * height($1.sections) }
            let blank = 1 - area / max(1, total.width * tallest)
            // Whole groups read better, so splitting one has to save some space.
            let splits = columns.reduce(0) { $0 + $1.sections.count } - sections.count
            let score = blank + 0.1 * CGFloat(splits) + 0.3 * abs(log(total.width / total.height / shape))
            if best == nil || score < best!.score - 0.001 { best = (score, columns, tallest) }
            seen += 1
            tall = min(tall, tallest) - metrics.row / 2
            if tall < metrics.header + metrics.row || seen > 200 { break }
        }
        var columns = best?.columns ?? []
        // A heading wider than the columns spreads them, so nothing hangs over on one side.
        let extra = headingWidth - width(columns)
        if extra > 0, !columns.isEmpty {
            for index in columns.indices { columns[index].width += extra / CGFloat(columns.count) }
        }
        self.columns = columns
        self.hidden = hidden
        self.wrapped = wrapped
        size = CGSize(width: max(width(columns), min(headingWidth, limit.width)) + metrics.padding * 2,
                      height: (columns.isEmpty ? metrics.heading : top + (best?.height ?? 0)) + (hidden > 0 ? metrics.footer : 0)
                          + metrics.padding * 2)
    }
}

struct ShortcutSheetView: View {
    let sheet: ShortcutSheet
    let fit: SheetFit
    let metrics: SheetFit.Metrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading.frame(height: metrics.heading)
            HStack(alignment: .top, spacing: metrics.columnGap) {
                ForEach(Array(fit.columns.enumerated()), id: \.offset) { _, column in
                    self.column(column)
                }
            }
            .padding(.top, fit.columns.isEmpty ? 0 : metrics.headingGap)
            if fit.hidden > 0 {
                Text(SheetFit.hiddenText(fit.hidden))
                    .font(.system(size: metrics.caption)).foregroundStyle(DS.textMuted)
                    .frame(height: metrics.footer, alignment: .bottom)
            }
        }
        .padding(metrics.padding)
        .frame(width: fit.size.width, height: fit.size.height, alignment: .topLeading)
        .background(DS.raised.opacity(DS.reduceTransparency ? 1 : 0.88))
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(DS.divider, lineWidth: DS.hairlineWidth))
    }

    static let radius: CGFloat = 14

    private var heading: some View {
        HStack(spacing: DS.Space.m) {
            if !sheet.held.isEmpty { KeyHint(sheet.held, size: metrics.text * 1.15) }
            Text(sheet.heading).font(.system(size: metrics.text * 1.2, weight: .semibold)).foregroundStyle(DS.text).lineLimit(1)
            Spacer(minLength: DS.Space.l)
            ForEach(Array(sheet.more.prefix(3).enumerated()), id: \.offset) { _, more in
                HStack(spacing: DS.Space.xs) {
                    KeyHint("+" + more.symbols, size: metrics.caption)
                    Text(SheetFit.moreText(more)).font(.system(size: metrics.caption)).foregroundStyle(DS.textMuted).lineLimit(1)
                }
            }
        }
    }

    private func column(_ column: SheetFit.Column) -> some View {
        VStack(alignment: .leading, spacing: metrics.sectionGap) {
            ForEach(Array(column.sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 0) {
                    Text(section.kind.title).font(.system(size: metrics.caption, weight: .semibold))
                        .foregroundStyle(DS.textMuted).lineLimit(1)
                        .frame(height: metrics.header, alignment: .top)
                    ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: metrics.keyGap) {
                            HStack(spacing: metrics.capGap) {
                                ForEach(Array(SheetFit.caps(row).enumerated()), id: \.offset) { _, key in
                                    KeyHint(key, size: metrics.text)
                                }
                            }
                            .frame(width: column.keys, alignment: .leading)
                            Text(row.title).font(.system(size: metrics.text)).foregroundStyle(DS.text)
                                .lineLimit(2).truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: fit.height(row, metrics))
                    }
                }
            }
        }
        .frame(width: column.width, alignment: .leading)
    }
}

/// Shows a sheet. Replaced in tests, which never put a window on screen.
@MainActor
protocol ShortcutSheetShowing: AnyObject {
    func show(_ sheet: ShortcutSheet)
    func hide()
}

/// The panel on screen: click-through, never key, without animation, so it is there and gone at once.
@MainActor
final class ShortcutSheetPanel: ShortcutSheetShowing {
    private var panel: NSPanel?
    private var host: NSHostingView<ShortcutSheetView>?
    /// The display the hold began on; more modifiers don't move the panel.
    private var screen: NSScreen?

    func show(_ sheet: ShortcutSheet) {
        if panel?.isVisible != true { screen = nil }
        guard let screen = screen ?? NSScreen.screens.first(where: { SnapMath.containsPointer(NSEvent.mouseLocation, in: $0.frame) })
            ?? NSScreen.main else { return }
        self.screen = screen
        let area = screen.visibleFrame
        let metrics = SheetFit.Metrics.system
        let fit = SheetFit(sheet, visible: area.size, metrics: metrics)
        let view = ShortcutSheetView(sheet: sheet, fit: fit, metrics: metrics)
        let panel = self.panel ?? make(view)
        self.panel = panel
        host?.rootView = view
        panel.setFrame(NSRect(x: (area.midX - fit.size.width / 2).rounded(), y: (area.midY - fit.size.height / 2).rounded(),
                              width: fit.size.width, height: fit.size.height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func make(_ view: ShortcutSheetView) -> NSPanel {
        let panel = Hud.clickThroughPanel(view.fit.size)
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = ShortcutSheetView.radius
        effect.layer?.masksToBounds = true
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = effect.bounds
        effect.addSubview(host)
        panel.contentView = effect
        self.host = host
        return panel
    }
}
