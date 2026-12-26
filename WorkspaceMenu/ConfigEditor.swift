import AppKit
import Carbon.HIToolbox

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
    /// The 1-based line of a syntax error, when known.
    var line: Int? = nil
    /// The file changed on disk since it was loaded, so a reload and a replay can resolve it.
    var changedOnDisk = false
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
            throw TOMLEditError(message: tr("\(parent.path.joined(separator: ".")) is written inline. Edit it in the config file.",
                                            "\(parent.path.joined(separator: ".")) 是内联写法，请在配置文件中编辑。"))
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
            // A table that does not exist yet goes at the end in its own section. Deep paths such as
            // mode.main.binding.alt-1 get their full table header.
            let table = path.count > 3 ? Array(path.dropLast()) : [path[0]]
            let key = path.dropFirst(table.count).map(Self.renderKey).joined(separator: ".")
            insertion = newline + "[" + table.map(Self.renderKey).joined(separator: ".") + "]" + newline + key + " = "
                + value.rendered + newline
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
        return TOMLEditError(message: tr("Line \(line): ", "第 \(line) 行：") + message, line: line)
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
        if current != nil { throw fail(tr("Expected the end of the line", "此处应为行尾")) }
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
                guard current == 93, !array || peek(1) == 93 else { throw fail(tr("Unclosed table header", "表头未闭合")) }
                cursor += array ? 2 : 1
                try endLine()
                if !array {
                    guard !tables.contains(path), !seen.contains(path) else {
                        throw fail(tr("Table [\(path.joined(separator: "."))] is defined twice", "表 [\(path.joined(separator: "."))] 重复定义"), at: lineStart)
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
            guard current == 61 else { throw fail(tr("Expected = after a key", "键后应为 =")) }
            cursor += 1
            skipSpaces()
            let valueStart = cursor
            let value = try parseValue()
            let valueEnd = cursor
            try endLine()
            let path = table + name
            if !arrayTable {
                guard !seen.contains(path), !tables.contains(path) else {
                    throw fail(tr("Key \(path.joined(separator: ".")) is defined twice", "键 \(path.joined(separator: ".")) 重复定义"), at: lineStart)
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
                guard !starts(with: "\"\"\""), !starts(with: "'''") else { throw fail(tr("Invalid key", "无效的键")) }
                guard case .string(let part) = try parseString() else { throw fail(tr("Invalid key", "无效的键")) }
                parts.append(part)
            } else {
                let start = cursor
                while let byte = current, Self.isBare(byte) { cursor += 1 }
                guard cursor > start else { throw fail(tr("Expected a key", "此处应为键")) }
                parts.append(String(decoding: bytes[start..<cursor], as: UTF8.self))
            }
            skipSpaces()
            guard current == 46 else { return parts }
            cursor += 1
        }
    }

    private mutating func parseValue() throws -> TOMLValue {
        guard let byte = current else { throw fail(tr("Missing value", "缺少值")) }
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
                guard current == 93 else { throw fail(tr("Unclosed array", "数组未闭合")) }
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
                guard current == 61 else { throw fail(tr("Expected = in an inline table", "内联表中应为 =")) }
                cursor += 1
                skipSpaces()
                _ = try parseValue()
                skipSpaces()
                if current == 44 { cursor += 1; skipSpaces(); continue }
                guard current == 125 else { throw fail(tr("Unclosed inline table", "内联表未闭合")) }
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
            else { throw fail(tr("Invalid value", "无效的值")) }
            return .other(token)
        }
    }

    private mutating func parseString() throws -> TOMLValue {
        let start = cursor
        if starts(with: "\"\"\"") || starts(with: "'''") {
            let delimiter = bytes[cursor]
            cursor += 3
            while true {
                guard let byte = current else { throw fail(tr("Unclosed multi-line string", "多行字符串未闭合"), at: start) }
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
            guard let byte = current, byte != 10, byte != 13 else { throw fail(tr("Unclosed string", "字符串未闭合"), at: start) }
            cursor += 1
            if byte == delimiter { break }
            if delimiter == 34, byte == 92 {
                guard let escape = current else { throw fail(tr("Unclosed string", "字符串未闭合"), at: start) }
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
                    else { throw fail(tr("Invalid escape", "无效的转义")) }
                    cursor += count
                    raw.append(contentsOf: Array(String(Character(scalar)).utf8))
                default: throw fail(tr("Invalid escape", "无效的转义"))
                }
                continue
            }
            raw.append(byte)
        }
        return .string(String(decoding: raw, as: UTF8.self))
    }
}

// MARK: - Array tables

extension TOMLDocument {
    /// One [[table]] instance: its header line, its key lines and the region up to the next header.
    struct ArrayTable {
        let path: [String]
        /// Where the header line starts. Stable while the file is unchanged, so it identifies the table.
        let lineStart: Int
        /// The end of the last key line, or of the header when the table is empty.
        let bodyEnd: Int
        /// The next header or the end of the file. Comments after bodyEnd belong to no table.
        let regionEnd: Int
        let entries: [Entry]
    }

    /// A replacement of bytes start..<end with text, against the current bytes.
    struct Edit {
        let start: Int
        let end: Int
        let text: [UInt8]
    }

    var arrayTables: [ArrayTable] {
        headers.enumerated().filter { $0.element.array }.map { index, header in
            let regionEnd = index + 1 < headers.count ? headers[index + 1].lineStart : bytes.count
            let own = entries.filter { $0.inArrayTable && $0.lineStart >= header.lineEnd && $0.lineEnd <= regionEnd }
            return ArrayTable(path: header.path, lineStart: header.lineStart, bodyEnd: own.last?.lineEnd ?? header.lineEnd,
                              regionEnd: regionEnd, entries: own)
        }
    }

    var newline: String { bytes.contains(13) ? "\r\n" : "\n" }

    /// A [[path]] header followed by one line per entry, ending with a newline.
    func render(table path: [String], entries: [(key: [String], value: TOMLValue)]) -> [UInt8] {
        var text = "[[" + path.map(Self.renderKey).joined(separator: ".") + "]]" + newline
        for entry in entries {
            text += entry.key.map(Self.renderKey).joined(separator: ".") + " = " + entry.value.rendered + newline
        }
        return Array(text.utf8)
    }

    /// Adds a table after the last table with the same path, or at the end of the file.
    mutating func appendArrayTable(_ path: [String], entries: [(key: [String], value: TOMLValue)]) throws {
        try apply([appending(render(table: path, entries: entries), path: path)])
    }

    /// Inserts a table before the table whose header starts at `before`, above any comment attached to it.
    mutating func insertArrayTable(_ path: [String], entries: [(key: [String], value: TOMLValue)], before: Int) throws {
        guard let target = self.table(at: before) else { throw missingTable() }
        try apply([inserting(render(table: path, entries: entries), before: target)])
    }

    /// Removes a table's header and key lines. Comments outside them stay.
    mutating func removeArrayTable(startingAt start: Int) throws {
        guard let table = self.table(at: start) else { throw missingTable() }
        try apply([removing(table)])
    }

    /// Moves a table, byte for byte, before another table, or after the last table with its path when
    /// `before` is nil.
    mutating func moveArrayTable(startingAt start: Int, before: Int?) throws {
        guard let moving = self.table(at: start) else { throw missingTable() }
        let text = Array(bytes[moving.lineStart..<moving.bodyEnd])
        if let before {
            guard before != start else { return }
            guard let target = self.table(at: before) else { throw missingTable() }
            try apply([removing(moving), inserting(text, before: target)])
        } else {
            let all = arrayTables.filter { $0.path == moving.path }
            guard let last = all.last, last.lineStart != start else { return }
            try apply([removing(moving), Edit(start: last.bodyEnd, end: last.bodyEnd, text: Array(newline.utf8) + text)])
        }
    }

    /// Applies non-overlapping edits made against the current bytes, then rescans.
    mutating func apply(_ edits: [Edit]) throws {
        guard !edits.isEmpty else { return }
        // Insertions at the same offset as a replacement go first.
        let ordered = edits.enumerated().sorted {
            ($0.element.start, $0.element.end == $0.element.start ? 0 : 1, $0.offset)
                < ($1.element.start, $1.element.end == $1.element.start ? 0 : 1, $1.offset)
        }.map(\.element)
        var result: [UInt8] = []
        var cursor = 0
        for edit in ordered {
            precondition(edit.start >= cursor && edit.end >= edit.start && edit.end <= bytes.count, "Overlapping edits")
            result += bytes[cursor..<edit.start]
            result += edit.text
            cursor = edit.end
        }
        result += bytes[cursor...]
        let previous = bytes
        bytes = result
        do { try scan() } catch {
            bytes = previous
            try scan()
            throw error
        }
    }

    func table(at start: Int) -> ArrayTable? { arrayTables.first { $0.lineStart == start } }

    private func missingTable() -> TOMLEditError {
        TOMLEditError(message: tr("The config file changed outside WorkspaceMenu.", "配置文件已在外部修改。"), changedOnDisk: true)
    }

    /// Comment lines directly above a header describe it, so insertions go above them.
    private func attachedStart(_ start: Int) -> Int {
        var offset = start
        while offset > 0 {
            var lineStart = offset - 1
            while lineStart > 0, bytes[lineStart - 1] != 10 { lineStart -= 1 }
            let line = bytes[lineStart..<offset].drop { $0 == 32 || $0 == 9 }
            guard line.first == 35 else { break }
            offset = lineStart
        }
        return offset
    }

    /// The end of a whitespace-only line starting at offset, if it is one.
    private func blankLineEnd(at offset: Int) -> Int? {
        var cursor = offset
        while cursor < bytes.count, bytes[cursor] == 32 || bytes[cursor] == 9 || bytes[cursor] == 13 { cursor += 1 }
        return cursor < bytes.count && bytes[cursor] == 10 ? cursor + 1 : nil
    }

    func removing(_ table: ArrayTable) -> Edit {
        var start = table.lineStart
        var end = table.bodyEnd
        if let blank = blankLineEnd(at: end) {
            end = blank
        } else if end == bytes.count, start > 0 {
            // The last table: take the blank line above it instead, so no trailing blank line is left.
            var previous = start - 1
            while previous > 0, bytes[previous - 1] != 10 { previous -= 1 }
            if blankLineEnd(at: previous) == start { start = previous }
        }
        return Edit(start: start, end: end, text: [])
    }

    func inserting(_ text: [UInt8], before table: ArrayTable) -> Edit {
        let offset = attachedStart(table.lineStart)
        return Edit(start: offset, end: offset, text: text + Array(newline.utf8))
    }

    func appending(_ text: [UInt8], path: [String]) -> Edit {
        if let last = arrayTables.last(where: { $0.path == path }) {
            return Edit(start: last.bodyEnd, end: last.bodyEnd, text: Array(newline.utf8) + text)
        }
        var prefix = ""
        if !bytes.isEmpty {
            if bytes.last != 10 { prefix += newline }
            prefix += newline
        }
        return Edit(start: bytes.count, end: bytes.count, text: Array(prefix.utf8) + text)
    }
}

// MARK: - Window rules ([[on-window-detected]])

/// One [[on-window-detected]] table. Rules the editor can express are editable; every other rule is kept
/// exactly as written and can only be moved.
struct WindowRule: Equatable {
    enum Action: Equatable {
        case float
        case tile
        case workspace(String)

        var command: String {
            switch self {
            case .float: return "layout floating"
            case .tile: return "layout tiling"
            case .workspace(let name):
                return "move-node-to-workspace " + (name.contains(where: { $0.isWhitespace || $0 == "'" }) ? "\"\(name)\"" : name)
            }
        }

        init?(command: String) {
            let words = command.split(separator: " ", maxSplits: 1).map(String.init)
            switch words.first {
            case "layout" where words.count == 2 && words[1] == "floating": self = .float
            case "layout" where words.count == 2 && words[1] == "tiling": self = .tile
            case "move-node-to-workspace" where words.count == 2:
                var name = words[1].trimmingCharacters(in: .whitespaces)
                if name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
                guard !name.isEmpty, !name.hasPrefix("-"), !name.contains("\"") else { return nil }
                if words[1].first != "\"", name.contains(where: \.isWhitespace) { return nil }
                self = .workspace(name)
            default: return nil
            }
        }
    }

    static let table = ["on-window-detected"]

    /// Where the rule's header starts in the loaded file, or -1 for a rule that is not written yet.
    var id: Int = -1
    var appId: String?
    /// Plain text the window title contains. Written regex-escaped as if.window-title-regex-substring.
    var title: String?
    var commands: [String] = []
    var checkFurther = false
    /// False for rules the editor cannot express; they are shown read-only and kept as written.
    var editable = true
    /// A title pattern that is a real regular expression rather than escaped text.
    var titlePattern: String?
    /// Other conditions, rendered as written, such as "if.app-name-regex-substring = 'x'".
    var otherConditions: [String] = []
    /// Keys that are not conditions or commands, rendered as written.
    var otherKeys: [String] = []

    var action: Action? {
        get { commands.count == 1 ? Action(command: commands[0]) : nil }
        set { commands = newValue.map { [$0.command] } ?? [] }
    }

    /// The app's display name, from its bundle id when the app is installed.
    var appName: String {
        guard let appId else { return "" }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appId) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return appId
    }

    /// A rule for one app, or with `appId` nil for every app (then it should match a title).
    static func make(_ action: Action, appId: String?, title: String? = nil) -> WindowRule {
        var rule = WindowRule()
        rule.appId = appId
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.title = trimmed?.isEmpty == false ? trimmed : nil
        rule.action = action
        return rule
    }

    /// True when `earlier`, which runs before this rule, catches every window this rule matches and stops
    /// there, so this rule never runs.
    func shadowed(by earlier: WindowRule) -> Bool {
        guard !earlier.checkFurther, earlier.otherConditions.isEmpty, earlier.titlePattern == nil, earlier.title == nil
        else { return false }
        return earlier.appId == nil || earlier.appId == appId
    }

    /// A one-line summary of everything the rule says, for rules shown read-only.
    var summary: String {
        var parts: [String] = []
        if let appId { parts.append("if.app-id = " + TOMLDocument.quote(appId)) }
        if let pattern = titlePattern ?? title.map(NSRegularExpression.escapedPattern(for:)) {
            parts.append("if.window-title-regex-substring = " + TOMLDocument.quote(pattern))
        }
        parts += otherConditions
        if checkFurther { parts.append("check-further-callbacks = true") }
        parts.append("run = " + TOMLValue.array(commands.map(TOMLValue.string)).rendered)
        return (parts + otherKeys).joined(separator: "  ")
    }

    /// The table's entries as the editor writes them.
    var entries: [(key: [String], value: TOMLValue)] {
        var result: [(key: [String], value: TOMLValue)] = []
        if let appId { result.append((["if", "app-id"], .string(appId))) }
        if let title { result.append((["if", "window-title-regex-substring"], .string(NSRegularExpression.escapedPattern(for: title)))) }
        if checkFurther { result.append((["check-further-callbacks"], .bool(true))) }
        result.append((["run"], commands.count == 1 ? .string(commands[0]) : .array(commands.map(TOMLValue.string))))
        return result
    }

    /// The text a title pattern stands for, when the pattern is exactly that text escaped.
    static func unescapeTitle(_ pattern: String) -> String? {
        var text = ""
        var escaping = false
        for character in pattern {
            if escaping {
                text.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                text.append(character)
            }
        }
        guard !escaping, !text.isEmpty, NSRegularExpression.escapedPattern(for: text) == pattern else { return nil }
        return text
    }

    init() {}

    init(_ table: TOMLDocument.ArrayTable) {
        id = table.lineStart
        var commandsFound = false
        for entry in table.entries {
            let written = entry.key.map(TOMLDocument.renderKey).joined(separator: ".") + " = " + entry.value.rendered
            switch entry.key {
            case ["if", "app-id"]:
                if let value = entry.value.string { appId = value } else { otherConditions.append(written) }
            case ["if", "window-title-regex-substring"]:
                if let value = entry.value.string, let text = Self.unescapeTitle(value) {
                    title = text
                } else if let value = entry.value.string {
                    titlePattern = value
                } else {
                    otherConditions.append(written)
                }
            case ["check-further-callbacks"]:
                if case .bool(let value) = entry.value { checkFurther = value } else { otherKeys.append(written) }
            case ["run"]:
                if case .integer = entry.value { otherKeys.append(written); break }
                if case .array(let items) = entry.value, items.contains(where: { $0.string == nil }) {
                    otherKeys.append(written)
                    break
                }
                if let value = entry.value.strings {
                    commands = value
                    commandsFound = true
                } else {
                    otherKeys.append(written)
                }
            default:
                if entry.key.first == "if" { otherConditions.append(written) } else { otherKeys.append(written) }
            }
        }
        editable = commandsFound && (appId != nil || title != nil) && titlePattern == nil && otherConditions.isEmpty && otherKeys.isEmpty
            && action != nil
    }

    static func parse(_ document: TOMLDocument) -> [WindowRule] {
        document.arrayTables.filter { $0.path == table }.map(WindowRule.init)
    }

    /// The same rule wherever it sits in the file.
    var content: WindowRule {
        var copy = self
        copy.id = 0
        return copy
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
    /// [[on-window-detected]] rules in file order.
    var rules: [WindowRule] = []
    /// Which key each name in a binding stands for: `[key-mapping]`.
    var keys = KeyNotation()
    /// Main-mode key bindings, such as alt-1 → ["workspace 1"]. Values that are not strings are left out.
    var bindings: [String: [String]] = [:]
    /// The bindings of the other key modes, such as service → esc → ["reload-config", "mode main"]. Read only.
    var otherModes: [String: [String: [String]]] = [:]
    /// The user's own comments that name a binding, by mode (main too) and key.
    var notes: [String: [String: String]] = [:]

    static let bindingTable = ["mode", "main", "binding"]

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
        rules = WindowRule.parse(document)
        keys = KeyNotation(document)
        for (key, value) in document.children(of: Self.bindingTable) {
            if let commands = value.commands { bindings[key] = commands }
        }
        for entry in document.entries where !entry.inArrayTable && entry.path.count == 4 {
            let path = entry.path
            guard path[0] == "mode", path[2] == "binding", let commands = entry.value.commands else { continue }
            if commands.contains(where: CommandName.isCustom), let note = document.note(for: entry, keys: keys) {
                notes[path[1], default: [:]][path[3]] = note
            }
            guard path[1] != "main" else { continue }
            otherModes[path[1], default: [:]][path[3]] = commands
        }
    }

    /// The keys of the main mode as the engine binds them. They change with the bindings and with `[key-mapping]`.
    struct BoundKeys: Equatable {
        let bindings: [String: [String]]
        let keys: KeyNotation
    }

    var boundKeys: BoundKeys { BoundKeys(bindings: bindings, keys: keys) }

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
        for key in Set(old.bindings.keys).union(new.bindings.keys).sorted() where old.bindings[key] != new.bindings[key] {
            let path = bindingTable + [key]
            switch new.bindings[key] {
            case nil, []?: try document.remove(path)
            case let commands?:
                try document.set(path, commands.count == 1 ? .string(commands[0]) : .array(commands.map(TOMLValue.string)))
            }
        }
        try applyRules(from: old.rules, to: new.rules, in: &document)
    }

    /// Writes rule changes with the fewest edits: unchanged rules keep their bytes, the longest run of rules
    /// that kept their order stays in place, and only added, edited, moved and removed tables are touched.
    static func applyRules(from old: [WindowRule], to new: [WindowRule], in document: inout TOMLDocument) throws {
        guard old != new else { return }
        let tables = Dictionary(document.arrayTables.filter { $0.path == WindowRule.table }.map { ($0.lineStart, $0) },
                                uniquingKeysWith: { first, _ in first })
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = TOMLEditError(message: tr("The config file changed outside WorkspaceMenu.", "配置文件已在外部修改。"),
                                    changedOnDisk: true)
        let kept = new.filter { $0.id >= 0 }
        for rule in kept {
            guard let table = tables[rule.id], let original = before[rule.id],
                  WindowRule(table).content == original.content else { throw changed }
            if rule.content != original.content, !original.editable {
                throw TOMLEditError(message: tr("This rule can only be changed in the config file.", "此规则只能在配置文件中修改。"))
            }
        }
        guard Set(kept.map(\.id)).count == kept.count else { throw changed }
        let keptIds = Set(kept.map(\.id))
        let position = Dictionary(old.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let order = kept.map { position[$0.id] ?? 0 }
        let stationary = Set(longestIncreasing(order).map { kept[$0].id })

        func text(_ rule: WindowRule) -> [UInt8] {
            guard rule.id >= 0, let table = tables[rule.id] else {
                return document.render(table: WindowRule.table, entries: rule.entries)
            }
            let verbatim = Array(document.bytes[table.lineStart..<table.bodyEnd])
            guard let original = before[rule.id], rule.content != original.content else { return verbatim }
            // Same keys: replace only the values, so comments on those lines survive.
            let wanted = rule.entries
            let keys = table.entries.map(\.key)
            guard keys.count == wanted.count, Set(keys) == Set(wanted.map(\.key)) else {
                return document.render(table: WindowRule.table, entries: wanted)
            }
            var result = verbatim
            for entry in table.entries.sorted(by: { $0.valueStart > $1.valueStart }) {
                let value = wanted.first { $0.key == entry.key }!.value
                result.replaceSubrange((entry.valueStart - table.lineStart)..<(entry.valueEnd - table.lineStart),
                                       with: Array(value.rendered.utf8))
            }
            return result
        }

        var edits: [TOMLDocument.Edit] = []
        for rule in old where !keptIds.contains(rule.id) {
            if let table = tables[rule.id] { edits.append(document.removing(table)) }
        }
        for rule in kept {
            guard let table = tables[rule.id] else { continue }
            if !stationary.contains(rule.id) {
                edits.append(document.removing(table))
            } else if rule.content != before[rule.id]?.content {
                edits.append(TOMLDocument.Edit(start: table.lineStart, end: table.bodyEnd, text: text(rule)))
            }
        }
        let blank = Array(document.newline.utf8)
        var pending: [[UInt8]] = []
        var last: TOMLDocument.ArrayTable?
        for rule in new {
            if rule.id >= 0, stationary.contains(rule.id), let table = tables[rule.id] {
                if !pending.isEmpty {
                    edits.append(document.inserting(Array(pending.joined(separator: blank)), before: table))
                    pending = []
                }
                last = table
            } else {
                pending.append(text(rule))
            }
        }
        if !pending.isEmpty {
            let joined = Array(pending.joined(separator: blank))
            if let last {
                edits.append(TOMLDocument.Edit(start: last.bodyEnd, end: last.bodyEnd, text: blank + joined))
            } else if let first = old.compactMap({ tables[$0.id] }).min(by: { $0.lineStart < $1.lineStart }) {
                edits.append(document.inserting(joined, before: first))
            } else {
                edits.append(document.appending(joined, path: WindowRule.table))
            }
        }
        try document.apply(edits)
    }

    /// Indices of one longest strictly increasing subsequence.
    static func longestIncreasing(_ values: [Int]) -> [Int] {
        guard !values.isEmpty else { return [] }
        var length = Array(repeating: 1, count: values.count)
        var previous = Array(repeating: -1, count: values.count)
        for i in values.indices {
            for j in 0..<i where values[j] < values[i] && length[j] + 1 > length[i] {
                length[i] = length[j] + 1
                previous[i] = j
            }
        }
        var index = length.indices.max { length[$0] < length[$1] }!
        var result: [Int] = []
        while index >= 0 {
            result.append(index)
            index = previous[index]
        }
        return result.reversed()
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
    static func candidates(environment: [String: String] = ProcessInfo.processInfo.environment,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let xdg = environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config")
        return [home.appendingPathComponent(".aerospace.toml"), xdg.appendingPathComponent("aerospace/aerospace.toml")]
    }

    /// Where a new config file goes: $XDG_CONFIG_HOME/aerospace/aerospace.toml or ~/.config/aerospace/aerospace.toml.
    static func preferred(environment: [String: String] = ProcessInfo.processInfo.environment,
                          home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        candidates(environment: environment, home: home)[1]
    }

    static func existing(environment: [String: String] = ProcessInfo.processInfo.environment,
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        candidates(environment: environment, home: home).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func find(environment: [String: String] = ProcessInfo.processInfo.environment,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result<URL, TOMLEditError> {
        let existing = existing(environment: environment, home: home)
        switch existing.count {
        case 1: return .success(existing[0])
        case 0: return .failure(TOMLEditError(message: tr(
            "No config file. Built-in defaults are in use.", "没有配置文件，正在使用内置默认设置。")))
        default: return .failure(TOMLEditError(message: tr(
            "Two config files exist. Keep only one: ", "存在两个配置文件，请只保留一个：")
            + existing.map(\.path).joined(separator: ", ")))
        }
    }
}

struct ConfigStore {
    struct Saved: Equatable {
        let file: URL
        /// The backup made before writing, or nil when nothing was written or a recent backup exists.
        let backup: URL?
        /// True when the file changed.
        let written: Bool
    }

    let file: URL
    /// Returns an error description for a file that must not be loaded, or nil when it parses.
    var validate: (URL) -> String?
    var now: () -> Date = Date.init
    /// A save within this many seconds of the newest backup makes no new one, so a burst of edits keeps
    /// the state from before the burst.
    var backupInterval: TimeInterval = 600
    /// The most backups kept next to the file. Older ones go to the Trash.
    var maxBackups = 20
    /// Moves an old backup out of the way. The Trash keeps it recoverable.
    var discard: (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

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

    /// Backups next to the file, newest first.
    static func backups(for file: URL) -> [URL] {
        let target = file.resolvingSymlinksInPath()
        let folder = target.deletingLastPathComponent()
        let prefix = target.lastPathComponent + ".bak-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { folder.appendingPathComponent($0) }
    }

    /// When a backup was made, read from its name.
    static func backupDate(_ backup: URL) -> Date? {
        guard let range = backup.lastPathComponent.range(of: ".bak-") else { return nil }
        let stamp = backup.lastPathComponent[range.upperBound...].prefix(15)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = "yyyyMMdd-HHmmss"
        return format.date(from: String(stamp))
    }

    /// Copies the file to a new timestamped backup, never overwriting one, and keeps at most maxBackups.
    func makeBackup(of target: URL) throws -> URL {
        let files = FileManager.default
        let folder = target.deletingLastPathComponent()
        var backup = folder.appendingPathComponent(Self.backupName(for: target, at: now()))
        var suffix = 1
        while files.fileExists(atPath: backup.path) {
            backup = folder.appendingPathComponent(Self.backupName(for: target, at: now()) + "-\(suffix)")
            suffix += 1
        }
        try files.copyItem(at: target, to: backup)
        return backup
    }

    func pruneBackups(of target: URL) {
        for old in Self.backups(for: target).dropFirst(max(1, maxBackups)) { discard(old) }
    }

    /// Edits only the changed keys, backs up the original, validates a temporary copy and then
    /// atomically replaces the file. Any failure leaves the original untouched.
    func save(original: String, from old: WorkspaceConfig, to new: WorkspaceConfig) throws -> Saved {
        let files = FileManager.default
        // Write through a symlink, for example a dotfiles checkout, instead of replacing it.
        let target = file.resolvingSymlinksInPath()
        let current = try String(contentsOf: target, encoding: .utf8)
        guard current == original else {
            throw TOMLEditError(message: tr("The config file changed outside WorkspaceMenu.", "配置文件已在外部修改。"),
                                changedOnDisk: true)
        }
        var document = try TOMLDocument(original)
        try WorkspaceConfig.apply(from: old, to: new, in: &document)
        let edited = document.text
        guard edited != original else { return Saved(file: target, backup: nil, written: false) }
        let expected = WorkspaceConfig(try TOMLDocument(original)).merging(old, new).comparable
        let actual = WorkspaceConfig(try TOMLDocument(edited)).comparable
        guard actual == expected else {
            throw TOMLEditError(message: tr("The edited file does not read back as expected. Nothing was changed.",
                                            "修改后的文件读回结果与预期不符，未做任何更改。"))
        }

        let folder = target.deletingLastPathComponent()
        let newest = Self.backups(for: target).first.flatMap(Self.backupDate)
        let recent = newest.map { now() >= $0 && now().timeIntervalSince($0) < backupInterval } ?? false
        let backup = recent ? nil : try makeBackup(of: target)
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
            if let backup { try? files.removeItem(at: backup) }
            throw error
        }
        if backup != nil { pruneBackups(of: target) }
        return Saved(file: target, backup: backup, written: true)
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
            : .failure(TOMLEditError(message: text.isEmpty
                ? tr("exit status \(process.terminationStatus)", "退出状态 \(process.terminationStatus)") : text))
    }
}

extension WorkspaceConfig {
    /// What the file should read back as: the original values with the user's changes on top. Also
    /// replays a change made against one snapshot onto another, for undo and for a rebase after the file
    /// changed on disk.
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
        for key in Set(old.bindings.keys).union(new.bindings.keys) where old.bindings[key] != new.bindings[key] {
            let value = new.bindings[key]
            result.bindings[key] = value == [] ? nil : value
        }
        if old.rules != new.rules { result.rules = Self.mergeRules(base: rules, old: old.rules, new: new.rules) }
        return result
    }

    /// Applies the rule change old → new onto base. Rules are matched by content, because positions change
    /// with every write: rules removed or edited in the change are removed or replaced in base, added rules
    /// go before the same neighbour as in the new list, and a reorder carries over to the rules base shares.
    private static func mergeRules(base: [WindowRule], old: [WindowRule], new: [WindowRule]) -> [WindowRule] {
        if base == old { return new }
        let before = old.map(\.content), after = new.map(\.content)
        var unmatched = after
        var removed: [WindowRule] = []
        for rule in before {
            if let index = unmatched.firstIndex(of: rule) { unmatched.remove(at: index) } else { removed.append(rule) }
        }
        var result = base
        for rule in removed {
            if let index = result.firstIndex(where: { $0.content == rule }) { result.remove(at: index) }
        }
        for (index, rule) in after.enumerated() {
            guard let added = unmatched.firstIndex(of: rule) else { continue }
            unmatched.remove(at: added)
            var inserted = new[index]
            inserted.id = -1
            let anchor = after[(index + 1)...].first { next in result.contains { $0.content == next } }
            let at = anchor.flatMap { next in result.firstIndex { $0.content == next } } ?? result.count
            result.insert(inserted, at: at)
        }
        // Carry a reorder over to the rules both sides still have.
        let shared = after.filter { rule in before.contains(rule) }
        if shared != before.filter({ after.contains($0) }) {
            let slots = result.indices.filter { shared.contains(result[$0].content) }
            let moved = slots.map { result[$0] }.enumerated().sorted { a, b in
                (shared.firstIndex(of: a.element.content)!, a.offset) < (shared.firstIndex(of: b.element.content)!, b.offset)
            }.map(\.element)
            for (slot, rule) in zip(slots, moved) { result[slot] = rule }
        }
        return result
    }

    /// The config with what cannot be compared across files cleared: workspace order and rule positions.
    var comparable: WorkspaceConfig {
        var copy = self
        copy.workspaces = []
        copy.rules = rules.map(\.content)
        return copy
    }
}

// MARK: - AeroSpace key notation

/// Which physical key a name in a binding stands for. `[key-mapping]` in the config changes it: a preset for Dvorak or
/// Colemak, and names of the user's own. It follows the engine's `KeyMapping`, so what the app shows and compares is what
/// the engine binds.
struct KeyNotation: Equatable, Sendable {
    /// Name to virtual key code.
    private(set) var codes = Shortcut.aerospaceKeys

    init() {}

    init(_ document: TOMLDocument) {
        let table = "key-mapping"
        self.init(preset: document.value([table, "preset"])?.string,
                  custom: document.children(of: [table, "key-notation-to-key-code"]).reduce(into: [:]) { $0[$1.key] = $1.value.string })
    }

    /// What the engine refuses (an unknown preset or key) changes nothing here.
    init(preset: String?, custom: [String: String] = [:]) {
        let standard = Shortcut.aerospaceKeys
        for (name, place) in Self.presets[preset ?? ""] ?? [:] { codes[name] = standard[place] }
        for (name, key) in custom {
            if let code = standard[key] { codes[name] = code }
        }
    }

    func code(_ name: String) -> Int? {
        codes[name] ?? codes.first { $0.key.lowercased() == name.lowercased() }?.value
    }

    /// The name of a key, the usual one before the user's own.
    func name(_ code: Int) -> String? {
        let names = codes.filter { $0.value == code }.map(\.key)
        return names.filter { Shortcut.aerospaceKeys[$0] != nil }.min() ?? names.min()
    }

    /// The names of a layout's keys, row by row, and the QWERTY names of the same places.
    private static let presets: [String: [String: String]] = {
        let places = """
        minus equal q w e r t y u i o p leftSquareBracket rightSquareBracket backslash
        a s d f g h j k l semicolon quote z x c v b n m comma period slash
        """
        let layouts = [
            "dvorak": """
            leftSquareBracket rightSquareBracket quote comma period p y f g c r l slash equal backslash
            a o e u i d h t n s minus semicolon q j k x b m w v z
            """,
            "colemak": """
            minus equal q w f p g j l u y semicolon leftSquareBracket rightSquareBracket backslash
            a r s t d h n e i o quote z x c v b k m comma period slash
            """,
        ]
        func names(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
        return layouts.mapValues { Dictionary(uniqueKeysWithValues: zip(names($0), names(places))) }
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var inUse = KeyNotation()

    /// The one of the config in use. `ConfigService` sets it before anyone hears of a new config; any thread may read it.
    static var current: KeyNotation {
        get { lock.withLock { inUse } }
        set { lock.withLock { inUse = newValue } }
    }
}

extension Shortcut {
    /// Key names as AeroSpace writes them in bindings, mapped to ANSI virtual key codes, without `[key-mapping]`.
    static let aerospaceKeys: [String: Int] = {
        var keys: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "period": kVK_ANSI_Period, "comma": kVK_ANSI_Comma,
            "slash": kVK_ANSI_Slash, "backslash": kVK_ANSI_Backslash, "quote": kVK_ANSI_Quote,
            "semicolon": kVK_ANSI_Semicolon, "backtick": kVK_ANSI_Grave,
            "leftSquareBracket": kVK_ANSI_LeftBracket, "rightSquareBracket": kVK_ANSI_RightBracket,
            "space": kVK_Space, "enter": kVK_Return, "esc": kVK_Escape, "backspace": kVK_Delete, "tab": kVK_Tab,
            "forwardDelete": kVK_ForwardDelete, "home": kVK_Home, "end": kVK_End, "pageUp": kVK_PageUp,
            "pageDown": kVK_PageDown, "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow,
            "down": kVK_DownArrow, "sectionSign": kVK_ISO_Section,
            "keypad0": kVK_ANSI_Keypad0, "keypad1": kVK_ANSI_Keypad1, "keypad2": kVK_ANSI_Keypad2,
            "keypad3": kVK_ANSI_Keypad3, "keypad4": kVK_ANSI_Keypad4, "keypad5": kVK_ANSI_Keypad5,
            "keypad6": kVK_ANSI_Keypad6, "keypad7": kVK_ANSI_Keypad7, "keypad8": kVK_ANSI_Keypad8,
            "keypad9": kVK_ANSI_Keypad9, "keypadClear": kVK_ANSI_KeypadClear, "keypadDecimalMark": kVK_ANSI_KeypadDecimal,
            "keypadDivide": kVK_ANSI_KeypadDivide, "keypadEnter": kVK_ANSI_KeypadEnter, "keypadEqual": kVK_ANSI_KeypadEquals,
            "keypadMinus": kVK_ANSI_KeypadMinus, "keypadMultiply": kVK_ANSI_KeypadMultiply, "keypadPlus": kVK_ANSI_KeypadPlus,
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in functionKeys.enumerated() { keys["f\(index + 1)"] = code }
        return keys
    }()

    static let aerospaceModifiers: [String: NSEvent.ModifierFlags] = [
        "cmd": .command, "alt": .option, "ctrl": .control, "shift": .shift,
    ]

    /// The modifiers of a binding, also when its key is not one `init(aerospace:)` knows.
    static func modifiers(aerospace notation: String) -> NSEvent.ModifierFlags {
        notation.split(separator: "-").dropLast().reduce(into: []) { $0.formUnion(aerospaceModifiers[String($1)] ?? []) }
    }

    /// Parses AeroSpace binding notation such as "alt-shift-1" or "cmd-ctrl-leftSquareBracket".
    init?(aerospace notation: String) { self.init(aerospace: notation, keys: .current) }

    init?(aerospace notation: String, keys: KeyNotation) {
        let parts = notation.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last, !key.isEmpty else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts.dropLast() {
            guard let flag = Self.aerospaceModifiers[part] else { return nil }
            flags.insert(flag)
        }
        guard let code = keys.code(key) else { return nil }
        self.init(keyCode: UInt32(code), modifiers: flags)
    }

    /// The binding notation AeroSpace understands, in its own modifier order, such as "alt-shift-1".
    var aerospace: String? {
        guard let key = KeyNotation.current.name(Int(keyCode)) else { return nil }
        var parts: [String] = []
        if flags.contains(.option) { parts.append("alt") }
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.command) { parts.append("cmd") }
        if flags.contains(.shift) { parts.append("shift") }
        return (parts + [key]).joined(separator: "-")
    }
}
