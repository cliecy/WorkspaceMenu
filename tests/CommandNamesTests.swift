import AppKit

// Names for the user's own commands: the config's comments, readable names without one, and that the shortcut panel
// has room for them.

private func checkName(_ ok: Bool, _ message: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/CommandNamesTests.swift:\(line): \(message)\n".utf8))
        exit(1)
    }
}

@MainActor
func testCommandNames() {
    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    AppLanguage.current = .english
    testNotes()
    testNamesWithoutNotes()
    testOwnCommandsInTheSheet()
    testNamesFit()
    print("PASS: names of the user's own commands (config comments, open, scripts) and their room in the shortcut panel")
}

private func notes(_ text: String) -> [String: String] {
    WorkspaceConfig(try! TOMLDocument(text)).notes["main"] ?? [:]
}

private func note(_ line: String, key: String = "alt-y") -> String? {
    notes("[mode.main.binding]\n\(line)\n")[key]
}

private func testNotes() {
    checkName(note("alt-y = 'exec-and-forget open ~'  # yazi") == "yazi", "At the end of the line")
    checkName(note("alt-y = 'exec-and-forget echo # one' # two # three") == "two # three", "# inside single quotes")
    checkName(note(##"alt-y = "exec-and-forget echo \"# one\" '#'" # two"##) == "two", "# inside double quotes, with escapes")
    checkName(note("alt-y = 'exec-and-forget echo # one'") == nil && note(#"alt-y = "exec-and-forget echo # one""#) == nil, "Only quoted #")
    checkName(note("alt-y = 'exec-and-forget open ~'") == nil && note("alt-y = 'exec-and-forget open ~' #") == nil, "No comment")
    checkName(note("alt-y = ['exec-and-forget open ~', 'mode main'] # 打开") == "打开", "After an array")
    checkName(note("alt-y = [\n  'exec-and-forget open ~', # inner\n  'mode main',\n] # whole") == "whole", "After a long array")
    checkName(note("alt-y = '''\nexec-and-forget a # one\nb'''  # two") == "two", "After a multi-line string")
    checkName(note("alt-y = 'workspace 3' # mail") == nil, "Known commands keep the app's names")
    checkName(note("\"alt-y\" = 'exec-and-forget open ~' # Chrome 无痕（简化为 3 键）") == "Chrome 无痕（简化为 3 键）", "Quoted key")
    checkName(notes("mode.main.binding.alt-y = 'exec-and-forget open ~' # dotted") == ["alt-y": "dotted"], "Dotted key")
    let crlf = notes("[mode.main.binding]\r\n# 翻译选中的文字\r\nalt-i = 'exec-and-forget a; b'\r\n\r\nalt-y = 'exec-and-forget open ~' # yazi\r\n")
    checkName(crlf == ["alt-i": "翻译选中的文字", "alt-y": "yazi"], "CRLF: \(crlf)")
    checkName(note("alt-y = 'exec-and-forget open ~' # last") == "last"
              && WorkspaceConfig(try! TOMLDocument("[mode.main.binding]\nalt-y = 'exec-and-forget open ~' # end")).notes["main"] == ["alt-y": "end"],
              "At the end of the file")

    // Above
    checkName(note("# Translate\nalt-y = 'exec-and-forget a; b'") == "Translate", "The line above")
    checkName(note("# Translate\nalt-y = 'exec-and-forget a; b' # Better") == "Better", "Its own line wins")
    checkName(note("# Translate\n\nalt-y = 'exec-and-forget a; b'") == nil, "Not across a blank line")
    for heading in ["# ---------- 工具 ----------", "#---- Tools", "## Tools", "# === Tools ===", "# 工具 ─────"] {
        checkName(note("\(heading)\nalt-y = 'exec-and-forget a; b'") == nil, "Heading: \(heading)")
    }
    checkName(note("# --- Tools ---\n# Translate\nalt-y = 'exec-and-forget a; b'") == "Translate", "Below a heading")
    let group = "# Terminal apps\nalt-y = 'exec-and-forget a; b'\nalt-b = 'exec-and-forget c; d'"
    checkName(notes("[mode.main.binding]\n\(group)\n").isEmpty, "A comment over a group names none of them")
    checkName(note("# ⌥ + Y：翻译\nalt-y = 'exec-and-forget a; b'\nalt-b = 'exec-and-forget c; d'") == "翻译", "It names this key, so it is this one's")
    checkName(note("# ⌥ + B：翻译\nalt-y = 'exec-and-forget a; b'") == nil, "It names another key")
    checkName(note("# alt-y = 'exec-and-forget old'\nalt-y = 'exec-and-forget a; b'") == nil, "A binding that was commented out")
    checkName(note("alt-x = 'exec-and-forget open ~' # x\nalt-y = 'exec-and-forget a; b'") == nil, "Another binding's comment")

    // The key's name goes
    for (comment, key) in [("⌥ + I：解释", "alt-i"), ("⌥I 解释", "alt-i"), ("⌥⇧I: 解释", "alt-shift-i"), ("Alt+Shift+I - 解释", "shift-alt-i"),
                           ("alt-i：解释", "alt-i"), ("⌥ + 回车：解释", "alt-enter"), ("⌥ ↩ 解释", "alt-enter")] {
        checkName(note("\(key) = 'exec-and-forget a; b' # \(comment)", key: key) == "解释", "\(comment): \(note("\(key) = 'exec-and-forget a; b' # \(comment)", key: key) ?? "nil")")
    }
    checkName(note("alt-y = 'exec-and-forget a; b' # Command line: top") == "Command line: top", "A word that is not a key stays")
    checkName(note("alt-y = 'exec-and-forget a; b' # ⌘T: new tab") == "⌘T: new tab", "What the key stands for stays")

    let service = WorkspaceConfig(try! TOMLDocument("[mode.service.binding]\nb = ['exec-and-forget a; b', 'mode main'] # Backup"))
    checkName(service.notes == ["service": ["b": "Backup"]], "Other modes too")
    let long = WorkspaceConfig(try! TOMLDocument("[mode.main.binding]\nalt-y = '''\nexec-and-forget a\nb'''\nalt-x = \"\"\"exec-and-forget \\\n  open ~\"\"\"\nalt-z = true"))
    checkName(long.bindings == ["alt-y": ["exec-and-forget a\nb"], "alt-x": ["exec-and-forget open ~"]], "Multi-line commands are read: \(long.bindings)")
}

private func testNamesWithoutNotes() {
    let script = #"a=$(pbpaste); if [ -z "$a" ]; then osascript -e 'display notification "empty"'; exit; fi; "# + String(repeating: "echo \"$a\" | sed 's/x/y/' >> ~/log.txt; ", count: 12)
    let names: [(String, String, String)] = [
        ("open -na Ghostty --args -e /opt/homebrew/bin/nvim", "Open Ghostty: nvim", "打开 Ghostty：nvim"),
        ("open -na Ghostty --args -e /opt/homebrew/bin/btop", "Open Ghostty: btop", "打开 Ghostty：btop"),
        ("open -na Ghostty --args -e '/opt/homebrew/bin/zellij attach'", "Open Ghostty: zellij attach", "打开 Ghostty：zellij attach"),
        ("open -na Ghostty --args --command=/opt/homebrew/bin/yazi", "Open Ghostty: yazi", "打开 Ghostty：yazi"),
        ("open -na \"Google Chrome\" --args --new-window", "Open Google Chrome: --new-window", "打开 Google Chrome：--new-window"),
        ("open -na 'Google Chrome' --args --incognito", "Open Google Chrome: --incognito", "打开 Google Chrome：--incognito"),
        ("open -na Ghostty", "Open Ghostty", "打开 Ghostty"),
        ("open -b com.mitchellh.ghostty", "Open Ghostty", "打开 Ghostty"),
        ("open /Applications/Safari.app", "Open Safari", "打开 Safari"),
        ("open ~", "Open your home folder", "打开 个人文件夹"),
        ("open ~/Downloads/", "Open Downloads", "打开 Downloads"),
        ("open ~/.config/aerospace/cheatsheet.html", "Open cheatsheet.html", "打开 cheatsheet.html"),
        ("open -t ~/.config/aerospace/aerospace.toml", "Open aerospace.toml", "打开 aerospace.toml"),
        ("open -a 'Visual Studio Code' ~/work/notes", "Open Visual Studio Code: notes", "打开 Visual Studio Code：notes"),
        ("open -R ~/a.txt", "Show a.txt in Finder", "在访达中显示 a.txt"),
        ("open 'https://www.example.com/docs/?q=1&b=2'", "Open example.com/docs", "打开 example.com/docs"),
        ("open raycast://extensions/raycast/clipboard-history", "Open raycast clipboard-history", "打开 raycast clipboard-history"),
        ("~/bin/backup.sh", "Run backup.sh", "运行 backup.sh"),
        ("/bin/zsh ~/bin/backup.sh now", "Run backup.sh: now", "运行 backup.sh：now"),
        ("/bin/zsh -c 'echo secret'", "Run a custom script", "运行自定义脚本"),
        ("osascript -e 'tell application \"Finder\" to activate'", "Run a custom script", "运行自定义脚本"),
        ("A=1 thing", "Run a custom script", "运行自定义脚本"),
        (script, "Run a custom script", "运行自定义脚本"),
        ("open -a Safari && sleep 1", "Run a custom script", "运行自定义脚本"),
        ("", "Run a command", "运行命令"),
    ]
    for (command, english, chinese) in names {
        for (language, name) in [(AppLanguage.english, english), (.chinese, chinese)] {
            AppLanguage.current = language
            let title = BindingText.describe(["exec-and-forget " + command])
            checkName(title == name, "\(command.prefix(60)): \(title), not \(name)")
        }
    }
    AppLanguage.current = .english
    checkName(BindingText.describe(["exec-and-forget a; b", "exec-and-forget c; d", "mode main"], note: "Backup") == "Backup, then Back to normal keys",
              "A comment names the user's commands once")
    checkName(BindingText.describe(["workspace 3"], note: "Mail") == L.goToWorkspace("3"), "And not known ones")
}

/// A config shaped like a real one: a terminal opened with several programs, a browser with options, files and scripts.
let ownCommandsConfig: (_ comments: Bool) -> WorkspaceConfig = { comments in
    let script = "exec-and-forget text=$(pbpaste); if [ -n \"$text\" ]; then " + String(repeating: "echo \"$text\" | tr a-z A-Z >> ~/log.txt; ", count: 12) + "fi"
    let lines: [(String, String, String)] = [
        ("alt-e", "'exec-and-forget open -na Ghostty --args -e /opt/homebrew/bin/nvim'", "nvim"),
        ("alt-b", "'exec-and-forget open -na Ghostty --args -e /opt/homebrew/bin/btop'", "btop 系统监视"),
        ("alt-y", "'exec-and-forget open -na Ghostty --args -e /opt/homebrew/bin/yazi'", "yazi"),
        ("alt-z", "'exec-and-forget open -na Ghostty --args -e /opt/homebrew/bin/zellij'", "zellij"),
        ("alt-enter", "'exec-and-forget open -na Ghostty'", "新终端窗口"),
        ("alt-c", "'exec-and-forget open -na \"Google Chrome\" --args --new-window'", "Chrome 新窗口"),
        ("alt-shift-c", "'exec-and-forget open -na \"Google Chrome\" --args --incognito'", "Chrome 无痕（简化为 3 键）"),
        ("alt-g", "'exec-and-forget open ~'", "打开个人文件夹"),
        ("alt-shift-slash", "'exec-and-forget open ~/.config/aerospace/cheatsheet.html'", "打开快捷键速查表"),
        ("alt-shift-comma", "'exec-and-forget open -t ~/.config/aerospace/aerospace.toml'", "打开配置文件"),
        ("alt-i", "'''\(script)'''", "把剪贴板里的文字转成大写，追加到日志文件，然后在通知里显示结果和字数"),
        ("alt-shift-x", "'''\(script) '''", "截图并识别文字"),
        ("ctrl-alt-r", "'''\(script)  '''", "重新启动状态栏和边框"),
    ]
    var text = try! String(contentsOfFile: "WorkspaceMenu/default-config.toml", encoding: .utf8)
    if !text.hasSuffix("\n") { text += "\n" }
    // At the end of the main bindings, wherever the file has them.
    var document = try! TOMLDocument(text)
    for (key, value, comment) in lines {
        let addition = "mode.main.binding.\(key) = \(value)" + (comments ? " # \(comment)" : "") + "\n"
        _ = try? document.remove(["mode", "main", "binding", key])
        document = try! TOMLDocument(addition + document.text)
    }
    return WorkspaceConfig(document)
}

private func testOwnCommandsInTheSheet() {
    func titles(_ config: WorkspaceConfig, _ held: NSEvent.ModifierFlags?) -> [String: String] {
        let sheet = ShortcutSheet(bindings: config.bindings, app: [:], mouse: .off, held: held, unified: true, notes: config.notes["main"] ?? [:])
        return Dictionary(uniqueKeysWithValues: (sheet.groups.first { $0.kind == .other }?.rows ?? []).map { ($0.keys.joined(separator: " "), $0.title) })
    }
    let noted = titles(ownCommandsConfig(true), .option), plain = titles(ownCommandsConfig(false), .option)
    checkName(noted["⌥Y"] == "yazi" && noted["⌥C"] == "Chrome 新窗口" && noted["⌥I"]?.hasPrefix("把剪贴板") == true, "\(noted)")
    checkName(plain["⌥Y"] == "Open Ghostty: yazi" && plain["⌥G"] == "Open your home folder" && plain["⌥I"] == "Run a custom script", "\(plain)")
    for held in [nil, NSEvent.ModifierFlags.option, [.option, .shift], [.control, .option]] {
        for title in titles(ownCommandsConfig(false), held).values {
            checkName(!title.contains("exec-and-forget") && !title.contains("pbpaste") && !title.contains("/opt"), "No source in the panel: \(title)")
        }
    }
    // Different commands with one name stay apart; the same command on two keys is one row.
    let same = ShortcutSheet(bindings: ["alt-a": ["exec-and-forget a; b"], "alt-b": ["exec-and-forget c; d"], "alt-c": ["exec-and-forget c; d"]],
                             app: [:], mouse: .off, held: .option, unified: true)
    checkName(same.groups[0].rows.map(\.keys) == [["⌥A"], ["⌥B", "⌥C"]], "\(same.groups[0].rows)")

    let guide = GuidePage.cheatsheetSections(appShortcuts: [:], configBindings: ownCommandsConfig(true).bindings, notes: ownCommandsConfig(true).notes["main"] ?? [:])
    checkName(guide.first { $0.id == "own" }?.items.contains { $0.label == "yazi" && $0.keys == ["⌥Y"] } == true, "The guide uses the same names")
    let taken = KeyRecorder.reservedMessage(Shortcut(aerospace: "alt-i")!, bindings: ownCommandsConfig(false).bindings)
    checkName(taken.hasSuffix("Run a custom script"), "Settings says who has a key without the source: \(taken)")
}

@MainActor
private func testNamesFit() {
    let app = HotkeyCenter.defaultShortcuts
    let mouse = MouseButtonBindings(back: .previousWorkspace, forward: .nextWorkspace, middle: .holdShortcuts)
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        for comments in [true, false] {
            let config = ownCommandsConfig(comments)
            // Full displays less the menu bar and a Dock.
            for display in [CGSize(width: 1920, height: 985), CGSize(width: 1512, height: 875), CGSize(width: 1080, height: 1825)] {
                for held in [nil, NSEvent.ModifierFlags.option, [.option, .shift], [.control, .option]] {
                    let sheet = ShortcutSheet(ShortcutCatalogue(bindings: config.bindings, notes: config.notes, app: app, unified: true), mouse: mouse, held: held)
                    let metrics = SheetFit.Metrics(), fit = SheetFit(sheet, visible: display, metrics: metrics)
                    let name = "\(language) \(display) \(sheet.held) comments \(comments)"
                    checkName(fit.hidden == 0 && fit.size.width <= display.width && fit.size.height <= display.height, "\(name): \(fit.size), \(fit.hidden) hidden")
                    for column in fit.columns {
                        for row in column.sections.flatMap(\.rows) {
                            let room = column.width - column.keys - metrics.keyGap
                            let lines = SheetFit.lines(row.title, width: room, metrics: metrics)
                            checkName(lines == 1 || (lines == 2 && fit.wrapped.contains(row.title)), "\(name): \(row.title) takes \(lines) lines in \(room)")
                            let caps = SheetFit.caps(row).map { SheetFit.measure(.cap, $0, metrics) }
                            checkName(caps.reduce(0, +) + metrics.capGap * CGFloat(caps.count - 1) <= column.keys + 0.5, "\(name): caps of \(row.title)")
                        }
                    }
                }
            }
        }
    }
    AppLanguage.current = .english
    // One long name widens its own column up to a limit, not the others.
    var bindings = Dictionary(uniqueKeysWithValues: "abcdefghijklmnopqrstuvwxyz".map { ("alt-\($0)", ["exec-and-forget open -a App\($0)"]) })
    let short = SheetFit(ShortcutSheet(bindings: bindings, app: [:], mouse: .off, held: .option, unified: true), visible: CGSize(width: 1920, height: 500))
    bindings["alt-a"] = ["exec-and-forget a; b"]
    let long = SheetFit(ShortcutSheet(bindings: bindings, app: [:], mouse: .off, held: .option, unified: true,
                                      notes: ["alt-a": String(repeating: "A long name. ", count: 6)]), visible: CGSize(width: 1920, height: 500))
    let limit = SheetFit.Metrics().titleLimits[0]
    checkName(long.wrapped.count == 1 && long.columns.count > 1 && long.columns.allSatisfy { $0.width - $0.keys <= limit + 13 }, "It wraps at the limit")
    checkName(long.columns.dropFirst().allSatisfy { $0.width < 200 } && short.wrapped.isEmpty, "Other columns keep their width: \(long.columns.map(\.width))")
    // A name longer than two lines is cut after two, and nothing else suffers.
    let endless = SheetFit(ShortcutSheet(bindings: ["alt-a": ["exec-and-forget a; b"]], app: [:], mouse: .off, held: .option, unified: true,
                                         notes: ["alt-a": String(repeating: "endless ", count: 60)]), visible: CGSize(width: 1080, height: 1825))
    checkName(endless.hidden == 0 && endless.wrapped.count == 1, "Shown anyway")
}
