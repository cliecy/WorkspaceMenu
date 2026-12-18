import Foundation

// MARK: - Minimal round-trip TOML editing

/// The subset of TOML values the settings window reads. Everything else is kept as raw text.
enum TOMLValue: Equatable {
    case string(String)
    case integer(Int)
    case bool(Bool)
    case array([TOMLValue])
    case other(String)

    var string: String? { if case .string(let value) = self { return value } else { return nil } }
    var integer: Int? { if case .integer(let value) = self { return value } else { return nil } }

    /// A string, or an array containing only strings.
    var strings: [String]? {
        switch self {
        case .string(let value): return [value]
        case .integer(let value): return [String(value)]
        case .array(let items):
            let strings = items.compactMap { item -> String? in
                if case .integer(let value) = item { return String(value) }
                return item.string
            }
            return strings.count == items.count ? strings : nil
        default: return nil
        }
    }

    var rendered: String {
        switch self {
        case .string(let value): return TOMLDocument.quote(value)
        case .integer(let value): return String(value)
        case .bool(let value): return value ? "true" : "false"
        case .array(let items): return "[" + items.map(\.rendered).joined(separator: ", ") + "]"
        case .other(let raw): return raw
        }
    }
}

struct TOMLEditError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// A line-preserving view of a TOML file. It records where each key and value sits in the
/// original bytes so an edit replaces only that value. Comments, ordering, spacing and every
/// unrelated line survive untouched. Files it cannot fully scan are refused rather than guessed.
struct TOMLDocument {
    struct Entry {
        let table: [String]
        let key: [String]
        let lineStart: Int
        let valueStart: Int
        let valueEnd: Int
        let lineEnd: Int
        let inArrayTable: Bool
        let indent: String
        let value: TOMLValue
        var path: [String] { table + key }
    }

    struct Header {
        let path: [String]
        let array: Bool
        let lineStart: Int
        let lineEnd: Int
    }

    private(set) var bytes: [UInt8]
    private(set) var entries: [Entry] = []
    private(set) var headers: [Header] = []

    init(_ text: String) throws {
        bytes = Array(text.utf8)
        try scan()
    }

    var text: String { String(decoding: bytes, as: UTF8.self) }

    func value(_ path: [String]) -> TOMLValue? {
        entries.first { $0.path == path }?.value
    }

    /// Direct children of a table, in file order, whether written under a header or as dotted keys.
    func children(of table: [String]) -> [(key: String, value: TOMLValue)] {
        entries.filter { !$0.inArrayTable && $0.path.count == table.count + 1 && $0.path.starts(with: table) }
            .map { ($0.path.last!, $0.value) }
    }

    mutating func set(_ path: [String], _ value: TOMLValue) throws {
        precondition(!path.isEmpty)
        let rendered = Array(value.rendered.utf8)
        if let entry = entries.first(where: { $0.path == path && !$0.inArrayTable }) {
            bytes.replaceSubrange(entry.valueStart..<entry.valueEnd, with: rendered)
            try scan()
            return
        }
        if let parent = entries.first(where: { !$0.inArrayTable && path.starts(with: $0.path) }) {
            throw TOMLEditError(message: "\(parent.path.joined(separator: ".")) is written inline. Edit it by hand.")
        }

        // Insert beside the most closely related existing key so the file keeps its grouping.
        var best: (score: Int, offset: Int, prefix: Int, indent: String)?
        for entry in entries where !entry.inArrayTable && path.starts(with: entry.table) {
            let shared = zip(entry.path, path).prefix { $0 == $1 }.count
            if shared > entry.table.count, best == nil || shared >= best!.score {
                best = (shared, entry.lineEnd, entry.table.count, entry.indent)
            }
        }
        for (index, header) in headers.enumerated() where !header.array {
            guard path.count > header.path.count, path.starts(with: header.path),
                  best == nil || header.path.count > best!.score else { continue }
            let end = index + 1 < headers.count ? headers[index + 1].lineStart : bytes.count
            let last = entries.last { $0.lineStart >= header.lineEnd && $0.lineEnd <= end }
            best = (header.path.count, last?.lineEnd ?? header.lineEnd, header.path.count, last?.indent ?? "")
        }

        let newline = bytes.contains(13) ? "\r\n" : "\n"
        var insertion: String
        var offset: Int
        if let best {
            let key = path.dropFirst(best.prefix).map(Self.renderKey).joined(separator: ".")
            insertion = best.indent + key + " = " + value.rendered + newline
            offset = best.offset
        } else if path.count > 1 {
            // A table that does not exist yet goes at the end in its own section.
            let key = path.dropFirst().map(Self.renderKey).joined(separator: ".")
            insertion = newline + "[" + Self.renderKey(path[0]) + "]" + newline + key + " = " + value.rendered + newline
            offset = bytes.count
        } else {
            // A top-level key goes after the last top-level key, before any table.
            insertion = Self.renderKey(path[0]) + " = " + value.rendered + newline
            let firstHeader = headers.first?.lineStart ?? bytes.count
            // Prefer a related key, so default-root-container-* settings stay together.
            let roots = entries.filter { $0.table.isEmpty && $0.lineEnd <= firstHeader }
            let related = roots.max { a, b in
                let x = a.key[0].commonPrefix(with: path[0]).count, y = b.key[0].commonPrefix(with: path[0]).count
                return x <= y
            }
            if let related, related.key[0].commonPrefix(with: path[0]).count >= 8 {
                offset = related.lineEnd
            } else if let last = roots.last {
                offset = last.lineEnd
            } else if headers.isEmpty {
                offset = bytes.count
            } else {
                offset = firstHeader
                insertion += newline
            }
        }
        if offset == bytes.count, offset > 0, bytes[offset - 1] != 10 {
            insertion = newline + insertion
        }
        bytes.insert(contentsOf: Array(insertion.utf8), at: offset)
        try scan()
    }

    /// Removes the key's whole line, including a comment on that line. Other comments stay.
    mutating func remove(_ path: [String]) throws {
        guard let entry = entries.first(where: { $0.path == path && !$0.inArrayTable }) else { return }
        bytes.removeSubrange(entry.lineStart..<entry.lineEnd)
        try scan()
    }

    // MARK: Rendering

    static func renderKey(_ key: String) -> String {
        let bare = !key.isEmpty && key.utf8.allSatisfy { isBare($0) }
        return bare ? key : basicString(key)
    }

    /// Prefer literal strings, as AeroSpace examples do, so regex backslashes stay readable.
    static func quote(_ value: String) -> String {
        let literal = !value.contains("'") && !value.unicodeScalars.contains {
            ($0.value < 0x20 && $0 != "\t") || $0.value == 0x7F
        }
        return literal ? "'" + value + "'" : basicString(value)
    }

    private static func basicString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += String(format: "\\u%04X", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    private static func isBare(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 || byte == 45
    }

    // MARK: Scanning

    private var cursor = 0

    private func fail(_ message: String, at offset: Int? = nil) -> TOMLEditError {
        let position = min(offset ?? cursor, bytes.count)
        let line = bytes[..<position].filter { $0 == 10 }.count + 1
        return TOMLEditError(message: "Line \(line): \(message)")
    }

    private var current: UInt8? { cursor < bytes.count ? bytes[cursor] : nil }
    private func peek(_ distance: Int) -> UInt8? { cursor + distance < bytes.count ? bytes[cursor + distance] : nil }
    private func starts(with text: String) -> Bool {
        let pattern = Array(text.utf8)
        return cursor + pattern.count <= bytes.count && Array(bytes[cursor..<cursor + pattern.count]) == pattern
    }

    private mutating func skipSpaces() {
        while let byte = current, byte == 32 || byte == 9 { cursor += 1 }
    }

    private mutating func skipComment() {
        guard current == 35 else { return }
        while let byte = current, byte != 10 { cursor += 1 }
    }

    /// Whitespace, newlines and comments, as allowed inside arrays.
    private mutating func skipBlank() {
        while let byte = current {
            if byte == 32 || byte == 9 || byte == 10 || byte == 13 { cursor += 1 } else if byte == 35 { skipComment() } else { break }
        }
    }

    private mutating func endLine() throws {
        skipSpaces()
        skipComment()
        if current == 13, peek(1) == 10 { cursor += 2; return }
        if current == 10 { cursor += 1; return }
        if current != nil { throw fail("Expected the end of the line") }
    }

    private mutating func scan() throws {
        entries = []
        headers = []
        cursor = 0
        var table: [String] = []
        var arrayTable = false
        var seen: Set<[String]> = []
        var tables: Set<[String]> = []
        while cursor < bytes.count {
            let lineStart = cursor
            skipSpaces()
            let indent = String(decoding: bytes[lineStart..<cursor], as: UTF8.self)
            guard let byte = current else { break }
            if byte == 10 || byte == 13 || byte == 35 { try endLine(); continue }
            if byte == 91 {
                let array = peek(1) == 91
                cursor += array ? 2 : 1
                skipSpaces()
                let path = try key()
                skipSpaces()
                guard current == 93, !array || peek(1) == 93 else { throw fail("Unclosed table header") }
                cursor += array ? 2 : 1
                try endLine()
                if !array {
                    guard !tables.contains(path), !seen.contains(path) else {
                        throw fail("Table [\(path.joined(separator: "."))] is defined twice", at: lineStart)
                    }
                    tables.insert(path)
                }
                table = path
                arrayTable = array
                headers.append(Header(path: path, array: array, lineStart: lineStart, lineEnd: cursor))
                continue
            }
            let name = try key()
            skipSpaces()
            guard current == 61 else { throw fail("Expected = after a key") }
            cursor += 1
            skipSpaces()
            let valueStart = cursor
            let value = try parseValue()
            let valueEnd = cursor
            try endLine()
            let path = table + name
            if !arrayTable {
                guard !seen.contains(path), !tables.contains(path) else {
                    throw fail("Key \(path.joined(separator: ".")) is defined twice", at: lineStart)
                }
                seen.insert(path)
            }
            entries.append(Entry(table: table, key: name, lineStart: lineStart, valueStart: valueStart,
                                 valueEnd: valueEnd, lineEnd: cursor, inArrayTable: arrayTable, indent: indent,
                                 value: value))
        }
    }

    private mutating func key() throws -> [String] {
        var parts: [String] = []
        while true {
            skipSpaces()
            if current == 34 || current == 39 {
                guard !starts(with: "\"\"\""), !starts(with: "'''") else { throw fail("Invalid key") }
                guard case .string(let part) = try parseString() else { throw fail("Invalid key") }
                parts.append(part)
            } else {
                let start = cursor
                while let byte = current, Self.isBare(byte) { cursor += 1 }
                guard cursor > start else { throw fail("Expected a key") }
                parts.append(String(decoding: bytes[start..<cursor], as: UTF8.self))
            }
            skipSpaces()
            guard current == 46 else { return parts }
            cursor += 1
        }
    }

    private mutating func parseValue() throws -> TOMLValue {
        guard let byte = current else { throw fail("Missing value") }
        switch byte {
        case 34, 39:
            return try parseString()
        case 91:
            cursor += 1
            var items: [TOMLValue] = []
            while true {
                skipBlank()
                if current == 93 { cursor += 1; return .array(items) }
                items.append(try parseValue())
                skipBlank()
                if current == 44 { cursor += 1; continue }
                guard current == 93 else { throw fail("Unclosed array") }
                cursor += 1
                return .array(items)
            }
        case 123:
            let start = cursor
            cursor += 1
            skipSpaces()
            if current == 125 { cursor += 1; return .other("{}") }
            while true {
                _ = try key()
                skipSpaces()
                guard current == 61 else { throw fail("Expected = in an inline table") }
                cursor += 1
                skipSpaces()
                _ = try parseValue()
                skipSpaces()
                if current == 44 { cursor += 1; skipSpaces(); continue }
                guard current == 125 else { throw fail("Unclosed inline table") }
                cursor += 1
                return .other(String(decoding: bytes[start..<cursor], as: UTF8.self))
            }
        default:
            let start = cursor
            while let next = current, ![32, 9, 10, 13, 44, 93, 125, 35].contains(next) { cursor += 1 }
            let token = String(decoding: bytes[start..<cursor], as: UTF8.self)
            if token == "true" { return .bool(true) }
            if token == "false" { return .bool(false) }
            let digits = token.replacingOccurrences(of: "_", with: "")
            if !token.hasPrefix("_"), !token.hasSuffix("_"), !token.contains("__"),
               digits.range(of: #"^[+-]?(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil,
               let int = Int(digits) {
                return .integer(int)
            }
            // Floats, dates, hex and similar are kept verbatim if they use only value characters.
            guard !token.isEmpty, token.range(of: #"^[0-9A-Za-z_:.+\-]+$"#, options: .regularExpression) != nil,
                  token.first.map({ $0.isNumber || $0 == "+" || $0 == "-" || ["inf", "nan"].contains(token) }) ?? false
            else { throw fail("Invalid value") }
            return .other(token)
        }
    }

    private mutating func parseString() throws -> TOMLValue {
        let start = cursor
        if starts(with: "\"\"\"") || starts(with: "'''") {
            let delimiter = bytes[cursor]
            cursor += 3
            while true {
                guard let byte = current else { throw fail("Unclosed multi-line string", at: start) }
                if delimiter == 34, byte == 92 { cursor += 2; continue }
                if byte == delimiter, peek(1) == delimiter, peek(2) == delimiter {
                    cursor += 3
                    // Up to two quotes may directly precede the closing delimiter.
                    for _ in 0..<2 where current == delimiter { cursor += 1 }
                    return .other(String(decoding: bytes[start..<cursor], as: UTF8.self))
                }
                cursor += 1
            }
        }
        let delimiter = bytes[cursor]
        cursor += 1
        var raw: [UInt8] = []
        while true {
            guard let byte = current, byte != 10, byte != 13 else { throw fail("Unclosed string", at: start) }
            cursor += 1
            if byte == delimiter { break }
            if delimiter == 34, byte == 92 {
                guard let escape = current else { throw fail("Unclosed string", at: start) }
                cursor += 1
                switch escape {
                case 98: raw.append(8)
                case 116: raw.append(9)
                case 110: raw.append(10)
                case 102: raw.append(12)
                case 114: raw.append(13)
                case 34: raw.append(34)
                case 92: raw.append(92)
                case 117, 85:
                    let count = escape == 117 ? 4 : 8
                    guard cursor + count <= bytes.count,
                          let code = UInt32(String(decoding: bytes[cursor..<cursor + count], as: UTF8.self), radix: 16),
                          let scalar = Unicode.Scalar(code)
                    else { throw fail("Invalid escape") }
                    cursor += count
                    raw.append(contentsOf: Array(String(Character(scalar)).utf8))
                default: throw fail("Invalid escape")
                }
                continue
            }
            raw.append(byte)
        }
        return .string(String(decoding: raw, as: UTF8.self))
    }
}

// MARK: - The settings the window edits

/// The handful of AeroSpace settings WorkspaceMenu exposes, read from one config file.
struct WorkspaceConfig: Equatable {
    static let assignmentTable = "workspace-to-monitor-force-assignment"
    static let layouts = ["tiles", "accordion"]
    static let orientations = ["auto", "horizontal", "vertical"]
    static let innerKeys = [["gaps", "inner", "horizontal"], ["gaps", "inner", "vertical"]]
    static let outerKeys = [["gaps", "outer", "left"], ["gaps", "outer", "bottom"],
                            ["gaps", "outer", "top"], ["gaps", "outer", "right"]]

    /// Workspace name to monitor patterns, in priority order. Missing means no assignment.
    var assignments: [String: [String]] = [:]
    /// Workspaces in the order the file lists them, followed by persistent workspaces.
    var workspaces: [String] = []
    var layout = "tiles"
    var orientation = "auto"
    /// nil when the file uses different or per-monitor values that one number cannot show.
    var innerGap: Int? = 0
    var outerGap: Int? = 0

    init() {}

    init(_ document: TOMLDocument) {
        for (name, value) in document.children(of: [Self.assignmentTable]) {
            assignments[name] = value.strings ?? []
            workspaces.append(name)
        }
        for name in document.value(["persistent-workspaces"])?.strings ?? [] where !workspaces.contains(name) {
            workspaces.append(name)
        }
        layout = document.value(["default-root-container-layout"])?.string ?? "tiles"
        orientation = document.value(["default-root-container-orientation"])?.string ?? "auto"
        func uniform(_ keys: [[String]]) -> Int? {
            let values = keys.map { document.value($0) }
            let numbers = values.map { $0 == nil ? 0 : $0?.integer }
            guard let first = numbers.first ?? nil, numbers.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
        innerGap = uniform(Self.innerKeys)
        outerGap = uniform(Self.outerKeys)
    }

    /// Applies only what differs between two snapshots, leaving everything else in the file alone.
    static func apply(from old: WorkspaceConfig, to new: WorkspaceConfig, in document: inout TOMLDocument) throws {
        for name in Set(old.assignments.keys).union(new.assignments.keys).sorted(by: workspaceOrder)
        where old.assignments[name] != new.assignments[name] {
            let path = [assignmentTable, name]
            switch new.assignments[name] {
            case nil, []?: try document.remove(path)
            case let patterns?:
                try document.set(path, patterns.count == 1 ? .string(patterns[0]) : .array(patterns.map(TOMLValue.string)))
            }
        }
        if old.layout != new.layout { try document.set(["default-root-container-layout"], .string(new.layout)) }
        if old.orientation != new.orientation {
            try document.set(["default-root-container-orientation"], .string(new.orientation))
        }
        if old.innerGap != new.innerGap, let gap = new.innerGap {
            for key in innerKeys { try document.set(key, .integer(gap)) }
        }
        if old.outerGap != new.outerGap, let gap = new.outerGap {
            for key in outerKeys { try document.set(key, .integer(gap)) }
        }
    }

    /// Numeric names in numeric order, then the rest alphabetically.
    static func workspaceOrder(_ a: String, _ b: String) -> Bool {
        switch (Int(a), Int(b)) {
        case let (x?, y?): return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.localizedStandardCompare(b) == .orderedAscending
        }
    }
}

// MARK: - Monitor choices

struct MonitorChoice: Hashable, Identifiable {
    let patterns: [String]
    let title: String
    let detail: String
    var id: [String] { patterns }

    static let keywords: Set<String> = ["main", "secondary"]

    /// The connected screens plus every pattern in the config, so a monitor that is unplugged
    /// right now keeps its assignment visible instead of disappearing from the list.
    static func options(connected: [String], builtIn: Set<String> = [], config: WorkspaceConfig) -> [MonitorChoice] {
        var choices = [MonitorChoice(patterns: [], title: tr("No assignment", "不指定"), detail: "")]
        choices.append(MonitorChoice(patterns: ["main"], title: tr("Main display", "主显示器"), detail: "main"))
        choices.append(MonitorChoice(patterns: ["secondary"], title: tr("Secondary display", "副显示器"), detail: "secondary"))
        let used = config.workspaces.flatMap { config.assignments[$0] ?? [] }
        var patterns: [String] = []
        for pattern in used where !patterns.contains(pattern) && !keywords.contains(pattern) { patterns.append(pattern) }
        // AeroSpace matches localized names, so 'built-in' only works on English systems.
        let laptop = connected.first { builtIn.contains($0) }
        let builtInPattern = laptop.map { name in
            (patterns + ["built-in"]).first { matches($0, name) } ?? NSRegularExpression.escapedPattern(for: name)
        } ?? (patterns.contains("built-in") ? "built-in" : nil)
        var claimed: Set<String> = []
        if let builtInPattern {
            claimed.insert(builtInPattern)
            choices.append(MonitorChoice(patterns: [builtInPattern], title: tr("Built-in display", "内建显示器"),
                                         detail: laptop == nil ? tr("Not connected", "未连接") : builtInPattern))
        }
        for screen in connected where !builtIn.contains(screen) {
            let pattern = patterns.first { matches($0, screen) && !claimed.contains($0) }
                ?? NSRegularExpression.escapedPattern(for: screen)
            claimed.insert(pattern)
            choices.append(MonitorChoice(patterns: [pattern], title: screen,
                                         detail: pattern == screen ? "" : pattern))
        }
        for pattern in patterns where !claimed.contains(pattern) {
            let screen = connected.first { matches(pattern, $0) }
            choices.append(MonitorChoice(
                patterns: [pattern], title: pattern,
                detail: screen.map { tr("Matches \($0)", "匹配 \($0)") } ?? tr("Not connected", "未连接")))
        }
        // Fallback lists, such as ['EV3895', 'LG \(2\)', 'main'], stay selectable as a whole.
        var lists: [[String]] = []
        for name in config.workspaces {
            if let list = config.assignments[name], list.count > 1, !lists.contains(list) { lists.append(list) }
        }
        for list in lists {
            let active = list.first { pattern in
                keywords.contains(pattern) || connected.contains { matches(pattern, $0) }
            }
            choices.append(MonitorChoice(patterns: list, title: list.joined(separator: " → "),
                                         detail: active.map { tr("Now: \($0)", "当前：\($0)") } ?? tr("Not connected", "未连接")))
        }
        return choices
    }

    /// AeroSpace matches monitor names as case-insensitive regular expressions, anywhere in the name.
    static func matches(_ pattern: String, _ screen: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return false }
        return regex.firstMatch(in: screen, range: NSRange(screen.startIndex..., in: screen)) != nil
    }
}

// MARK: - Locating, saving and reloading

enum ConfigLocation {
    /// The same candidates the engine checks. Exactly one may exist.
    static func find(environment: [String: String] = ProcessInfo.processInfo.environment,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result<URL, TOMLEditError> {
        let xdg = environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config")
        let candidates = [home.appendingPathComponent(".aerospace.toml"),
                          xdg.appendingPathComponent("aerospace/aerospace.toml")]
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        switch existing.count {
        case 1: return .success(existing[0])
        case 0: return .failure(TOMLEditError(message: tr(
            "No AeroSpace config found. Open config, copy the template to ~/.config/aerospace/aerospace.toml, then try again.",
            "未找到 AeroSpace 配置。请先打开配置，将模板复制到 ~/.config/aerospace/aerospace.toml 后再试。")))
        default: return .failure(TOMLEditError(message: tr(
            "Two config files exist. Keep only one: ", "存在两个配置文件，请只保留一个：")
            + existing.map(\.path).joined(separator: ", ")))
        }
    }
}

struct ConfigStore {
    struct Saved: Equatable {
        let file: URL
        let backup: URL?
    }

    let file: URL
    /// Returns an error description for a file that must not be loaded, or nil when it parses.
    var validate: (URL) -> String?
    var now: () -> Date = Date.init

    func load() throws -> (text: String, config: WorkspaceConfig) {
        let text = try String(contentsOf: file, encoding: .utf8)
        return (text, WorkspaceConfig(try TOMLDocument(text)))
    }

    static func backupName(for file: URL, at date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = "yyyyMMdd-HHmmss"
        return file.lastPathComponent + ".bak-" + format.string(from: date)
    }

    /// Edits only the changed keys, backs up the original, validates a temporary copy and then
    /// atomically replaces the file. Any failure leaves the original untouched.
    func save(original: String, from old: WorkspaceConfig, to new: WorkspaceConfig) throws -> Saved {
        let files = FileManager.default
        // Write through a symlink, for example a dotfiles checkout, instead of replacing it.
        let target = file.resolvingSymlinksInPath()
        let current = try String(contentsOf: target, encoding: .utf8)
        guard current == original else {
            throw TOMLEditError(message: tr("The config changed on disk. Reload the settings and try again.",
                                            "配置文件已在磁盘上被修改。请重新载入设置后再试。"))
        }
        var document = try TOMLDocument(original)
        try WorkspaceConfig.apply(from: old, to: new, in: &document)
        let edited = document.text
        guard edited != original else { return Saved(file: target, backup: nil) }
        var expected = WorkspaceConfig(try TOMLDocument(original)).merging(old, new)
        var actual = WorkspaceConfig(try TOMLDocument(edited))
        expected.workspaces = []
        actual.workspaces = []
        guard actual == expected else { throw TOMLEditError(message: "The edited file does not read back as expected. Nothing was changed.") }

        let folder = target.deletingLastPathComponent()
        var backup = folder.appendingPathComponent(Self.backupName(for: target, at: now()))
        var suffix = 1
        while files.fileExists(atPath: backup.path) {
            backup = folder.appendingPathComponent(Self.backupName(for: target, at: now()) + "-\(suffix)")
            suffix += 1
        }
        try files.copyItem(at: target, to: backup)
        let temporary = folder.appendingPathComponent(".\(target.lastPathComponent).workspacemenu-\(UUID().uuidString).toml")
        do {
            try Data(edited.utf8).write(to: temporary, options: .withoutOverwriting)
            if let mode = try files.attributesOfItem(atPath: target.path)[.posixPermissions] {
                try files.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)
            }
            if let problem = validate(temporary) {
                throw TOMLEditError(message: tr("The edited config does not parse, so it was not saved: ",
                                                "修改后的配置无法解析，未保存：") + problem)
            }
            guard rename(temporary.path, target.path) == 0 else {
                throw TOMLEditError(message: String(cString: strerror(errno)))
            }
        } catch {
            try? files.removeItem(at: temporary)
            try? files.removeItem(at: backup)
            throw error
        }
        return Saved(file: target, backup: backup)
    }

    /// Runs a CLI command and returns its combined output, or an error with what it printed.
    static func run(_ cli: URL, _ arguments: [String]) -> Result<String, TOMLEditError> {
        let process = Process()
        let output = Pipe()
        process.executableURL = cli
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { return .failure(TOMLEditError(message: error.localizedDescription)) }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer { timeout.cancel() }
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return process.terminationStatus == 0 ? .success(text)
            : .failure(TOMLEditError(message: text.isEmpty ? "exit status \(process.terminationStatus)" : text))
    }
}

private extension WorkspaceConfig {
    /// What the file should read back as: the original values with the user's changes on top.
    func merging(_ old: WorkspaceConfig, _ new: WorkspaceConfig) -> WorkspaceConfig {
        var result = self
        for name in Set(old.assignments.keys).union(new.assignments.keys) where old.assignments[name] != new.assignments[name] {
            let value = new.assignments[name]
            result.assignments[name] = value == [] ? nil : value
        }
        if old.layout != new.layout { result.layout = new.layout }
        if old.orientation != new.orientation { result.orientation = new.orientation }
        if old.innerGap != new.innerGap, new.innerGap != nil { result.innerGap = new.innerGap }
        if old.outerGap != new.outerGap, new.outerGap != nil { result.outerGap = new.outerGap }
        return result
    }
}
