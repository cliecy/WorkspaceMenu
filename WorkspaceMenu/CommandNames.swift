import Foundation

// Names for the commands a user wrote (`exec-and-forget …`): the comment they left in the config, or what the command
// opens or runs. The shell source itself is never a name.

enum CommandName {
    /// Whether a binding's command runs something of the user's own rather than an AeroSpace command.
    static func isCustom(_ command: String) -> Bool { ConfigActionMap.tokens(command).first == "exec-and-forget" }

    /// One name for a binding's commands. `note` names the user's own commands among them, once.
    static func joined(_ commands: [String], note: String?, title: (String) -> String) -> String {
        var names: [String] = []
        var noted = false
        for command in commands {
            guard let note, isCustom(command) else { names.append(title(command)); continue }
            if !noted { names.append(note) }
            noted = true
        }
        return names.joined(separator: tr(", then ", "，然后"))
    }

    static var script: String { tr("Run a custom script", "运行自定义脚本") }

    /// "Open Ghostty: nvim", "Open cheatsheet.html", "Run backup.sh", or `script` for shell code.
    static func title(_ command: String) -> String {
        let source = command.drop { $0.isWhitespace }.dropFirst("exec-and-forget".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = ConfigActionMap.tokens(source)
        guard let first = words.first else { return tr("Run a command", "运行命令") }
        guard !isShellCode(source), !first.contains("="), !shellWords.contains(first) else { return script }
        let program = fileName(first)
        let rest = Array(words.dropFirst())
        if program == "open" { return opened(rest) ?? script }
        if interpreters.contains(program) {
            // `zsh -c '…'` is code; `zsh ~/bin/backup.sh` is a file with a name.
            guard let file = rest.first, !file.hasPrefix("-") else { return script }
            return with(tr("Run \(fileName(file))", "运行 \(fileName(file))"), detail(Array(rest.dropFirst())))
        }
        return with(tr("Run \(program)", "运行 \(program)"), detail(rest))
    }

    private static let shellWords: Set<String> = ["if", "for", "while", "until", "case", "[", "[[", "test", "cd", "eval", "source", ".",
                                                  "set", "export", "env", "exec", "nohup", "sudo", "sleep", "command", "{"]
    private static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "osascript", "python", "python3", "node", "ruby", "perl"]

    /// Pipes, lists, redirections and substitutions outside quotes (substitutions also inside double quotes).
    static func isShellCode(_ source: String) -> Bool {
        var quote: Character?
        var previous: Character = " "
        var escaped = false
        for character in source {
            defer { previous = character }
            if escaped { escaped = false; continue }
            if character == "\\", quote != "'" { escaped = true; continue }
            if character.isNewline { return true }
            if quote != "'", character == "`" || (character == "(" && previous == "$") { return true }
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if ";|&<>()".contains(character) {
                return true
            }
        }
        return false
    }

    private static func with(_ title: String, _ detail: String?) -> String {
        detail.map { tr("\(title): \($0)", "\(title)：\($0)") } ?? title
    }

    /// What `open` with these arguments opens.
    private static func opened(_ words: [String]) -> String? {
        var app: String?
        var targets: [String] = []
        var arguments: [String] = []
        var reveal = false
        var index = 0
        func next() -> String? {
            index += 1
            return index < words.count ? words[index] : nil
        }
        while index < words.count {
            let word = words[index]
            if word == "--args" {
                arguments = Array(words[(index + 1)...])
                break
            }
            if ["--env", "--stdin", "--stdout", "--stderr", "--arch"].contains(word) {
                _ = next()
            } else if word.hasPrefix("-"), !word.hasPrefix("--"), word.count > 1 {
                for flag in word.dropFirst() {
                    switch flag {
                    case "a": app = next().map(fileName)
                    case "b": app = next().map { id in id.split(separator: ".").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? id }
                    case "e": app = "TextEdit"
                    case "u": if let url = next() { targets.append(url) }
                    case "R": reveal = true
                    default: break
                    }
                }
            } else if !word.hasPrefix("--") {
                targets.append(word)
            }
            index += 1
        }
        let names = targets.map(place)
        let list = names.isEmpty ? nil : names.count > 2 ? names[0] + "…" : names.joined(separator: tr(", ", "、"))
        if let app { return with(tr("Open \(app)", "打开 \(app)"), list ?? detail(arguments)) }
        guard let list else { return nil }
        return reveal ? tr("Show \(list) in Finder", "在访达中显示 \(list)") : tr("Open \(list)", "打开 \(list)")
    }

    /// A file, folder or address, as short as it still says what it is.
    private static func place(_ target: String) -> String {
        if ["~", "~/", "$HOME", "$HOME/"].contains(target) { return tr("your home folder", "个人文件夹") }
        if target == "/" { return tr("the startup disk", "启动磁盘") }
        if target.hasPrefix("x-apple.systempreferences:") { return tr("System Settings", "系统设置") }
        guard let scheme = target.range(of: "://") else { return fileName(target) }
        let name = String(target[..<scheme.lowerBound])
        if name == "file" { return fileName(String(target[scheme.upperBound...])) }
        var address = String(target[scheme.upperBound...].prefix { $0 != "?" && $0 != "#" })
        while address.hasSuffix("/") { address.removeLast() }
        if name == "http" || name == "https" {
            if address.hasPrefix("www.") { address.removeFirst(4) }
            return address.count <= longest ? address : address.split(separator: "/").first.map(String.init) ?? address
        }
        return address.split(separator: "/").last.map { "\(name) \($0)" } ?? name
    }

    private static func fileName(_ path: String) -> String {
        let last = path.split(separator: "/").last.map(String.init) ?? path
        return last.hasSuffix(".app") ? String(last.dropLast(4)) : last
    }

    /// Longer arguments say nothing at a glance.
    private static let longest = 32

    /// The part of an app's or program's arguments that tells it apart: the program a terminal runs, or the options.
    private static func detail(_ arguments: [String]) -> String? {
        func short(_ word: String) -> String {
            guard word.contains("/"), !word.contains("://") else { return word }
            if word.hasPrefix("-"), let equals = word.firstIndex(of: "=") {
                return word[...equals] + fileName(String(word[word.index(after: equals)...]))
            }
            return fileName(word)
        }
        func line(_ words: [String]) -> String? {
            guard !words.contains(where: isShellCode) else { return nil }
            let text = words.map(short).joined(separator: " ")
            return text.isEmpty || text.count > longest ? nil : text
        }
        if let index = arguments.firstIndex(where: { $0 == "-e" || $0 == "--command" }), index + 1 < arguments.count {
            // Some terminals take the whole command line as one argument.
            let run = arguments[(index + 1)...].count == 1 ? ConfigActionMap.tokens(arguments[index + 1]) : Array(arguments[(index + 1)...])
            guard let program = run.first.map(fileName) else { return nil }
            if interpreters.contains(program), run.count > 1, run[1].hasPrefix("-") { return tr("custom script", "自定义脚本") }
            return line(run) ?? program
        }
        if let run = arguments.first(where: { $0.hasPrefix("--command=") }) { return fileName(String(run.dropFirst("--command=".count))) }
        return line(arguments) ?? arguments.first.flatMap { line([$0]) }
    }
}

// MARK: - Comments in the config

extension TOMLDocument {
    /// The comment that names one binding: at the end of its own line, or on the line above when it belongs to that
    /// binding alone. The scanner found where the value ends, so a `#` inside a quoted command is never a comment.
    func note(for entry: Entry, keys: KeyNotation) -> String? {
        let key = entry.key.last ?? ""
        let tail = String(decoding: bytes[entry.valueEnd..<entry.lineEnd], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if tail.hasPrefix("#"), let note = BindingNote(tail, key: key, keys: keys) {
            // On its own line it is about this binding, even when it starts with another key (what the key stands for).
            let text = note.isOther ? note.full : note.text
            if !text.isEmpty { return text }
        }

        // Only comment lines between this binding and whatever is before it; a blank line ends them.
        let before = max(entries.last { $0.lineEnd <= entry.lineStart }?.lineEnd ?? 0,
                         headers.last { $0.lineEnd <= entry.lineStart }?.lineEnd ?? 0)
        var lines = String(decoding: bytes[before..<entry.lineStart], as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.last == "" { lines.removeLast() } // After the last newline
        let notes = lines.reversed().prefix { $0.hasPrefix("#") }.reversed().filter { !BindingNote.isHeading($0) }.compactMap { BindingNote($0, key: key, keys: keys) }
        if let own = notes.last(where: \.isOwn), !own.text.isEmpty { return own.text }
        // Another binding on the very next line: the comment may be about all of them.
        guard !entries.contains(where: { $0.lineStart == entry.lineEnd }) else { return nil }
        return notes.first { !$0.isOther && !$0.text.isEmpty }?.text
    }
}

/// A comment's text without its `#` and a leading key name ("⌥ + I：…").
struct BindingNote: Equatable {
    var text: String
    /// With the key name.
    let full: String
    /// The comment names this binding's key, or another one.
    var isOwn = false
    var isOther = false

    /// nil for a binding that was commented out.
    init?(_ comment: String, key notation: String, keys: KeyNotation) {
        full = comment.drop { $0 == "#" }.trimmingCharacters(in: .whitespacesAndNewlines)
        text = full
        if text.range(of: #"^["']?[A-Za-z0-9_-]+["']?\s*=\s*['"\[]"#, options: .regularExpression) != nil { return nil }
        guard let match = Self.keyName.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range, in: text), let modifiers = Range(match.range(at: 1), in: text),
              let key = Range(match.range(at: 2), in: text) else { return }
        let named = (Self.modifiers(String(text[modifiers])), text[key].lowercased())
        let parts = notation.lowercased().split(separator: "-").map(String.init)
        let own = (Self.modifiers(parts.dropLast().joined(separator: "+")), parts.last ?? "")
        let label = Shortcut(aerospace: notation, keys: keys)?.keyDisplay.lowercased()
        isOwn = named.0 == own.0 && (named.1 == own.1 || named.1 == label)
        // Names such as "Enter" or 空格 have too many spellings to say they are another key.
        isOther = !isOwn && (named.0 != own.0 || (named.1.count == 1 && own.1.count == 1))
        text = String(text[whole.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `# ---------- Tools ----------`, `## Tools`, `# === Tools`.
    static func isHeading(_ comment: String) -> Bool {
        comment.range(of: #"^##|^#\s*[-=*~_─━═—]{3,}|[-=*#~_─━═—]{3,}$"#, options: .regularExpression) != nil
    }

    /// Modifiers as symbols, or as words joined with + or -, then a key and a colon, a dash or (after symbols) a space.
    private static let keyName = try! NSRegularExpression(
        pattern: #"^((?:[⌥⇧⌃⌘]\s*\+?\s*)+|(?:(?:alt|option|opt|shift|ctrl|control|cmd|command)\s*[+-]\s*)+)([\x21-\x7E]{1,12}?|[←→↑↓↩⇥␣⎋⌫]|空格|回车)(?:\s*[:：]\s*|\s+[-–—]+\s+|\s+|$)"#,
        options: .caseInsensitive)

    private static func modifiers(_ text: String) -> Set<Character> {
        var result = Set(text.filter { "⌥⇧⌃⌘".contains($0) })
        for word in text.lowercased().split(whereSeparator: { "+- ".contains($0) }) {
            switch word {
            case "alt", "option", "opt": result.insert("⌥")
            case "shift": result.insert("⇧")
            case "ctrl", "control": result.insert("⌃")
            case "cmd", "command": result.insert("⌘")
            default: break
            }
        }
        return result
    }
}

extension TOMLValue {
    /// The commands of a binding: like `strings`, and also multi-line strings, which the editor keeps as raw text.
    var commands: [String]? {
        switch self {
        case .integer, .bool: return nil
        case .other(let raw): return Self.multiline(raw).map { [$0] }
        case .array(let items) where items.contains(where: { $0.string == nil }):
            let all = items.compactMap { item in item.commands?.first }
            return all.count == items.count ? all : strings
        default: return strings
        }
    }

    private static func multiline(_ raw: String) -> String? {
        for quote in ["'''", "\"\"\""] where raw.hasPrefix(quote) && raw.hasSuffix(quote) && raw.count >= 6 {
            var body = String(raw.dropFirst(3).dropLast(3))
            if let first = body.first, first.isNewline { body.removeFirst() }
            guard quote != "'''" else { return body }
            // A backslash at the end of a line joins it with the next text.
            body = body.replacingOccurrences(of: #"(?<!\\)((?:\\\\)*)\\[ \t]*\r?\n\s*"#, with: "$1", options: .regularExpression)
            var text = ""
            var escaped = false
            for character in body {
                if escaped {
                    text.append(["n": "\n", "t": "\t", "r": "\r"][character] ?? character)
                    escaped = false
                } else if character == "\\" { escaped = true } else { text.append(character) }
            }
            return text
        }
        return nil
    }
}
