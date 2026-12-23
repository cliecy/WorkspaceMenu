import AppKit

/// The config is read on its own queue. A comment that names its key ("⌥ + I: …") needs the key's label, and
/// asking the keyboard layout off the main thread stops the app: HIToolbox asserts the main queue. 2.0.0 did
/// that when Settings opened.
@MainActor
func testConfigReadOffMain() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("ConfigThread \(UUID().uuidString)")
    let file = home.appendingPathComponent(".config/aerospace/aerospace.toml")
    try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    try Data("""
    [mode.main.binding]
    # ⌥ + I: open the notes
    alt-i = 'exec-and-forget open -a Notes'
    alt-semicolon = 'exec-and-forget open ~/todo.txt' # ⌥ ; : open the list
    # ⌥⇧ P - run the backup script
    alt-shift-p = 'exec-and-forget ~/bin/backup.sh'
    # alt-o: another key's comment
    alt-k = 'exec-and-forget open -a Calculator'
    """.utf8).write(to: file)
    let onMain = ConfigService.read(url: file).config
    KeyboardLabels.offMainLookups = 0

    // The real path: load() reads and parses on the config queue.
    let service = ConfigService()
    service.environment = [:]
    service.home = home
    service.load()
    for _ in 0..<400 where service.state == .loading { try await Task.sleep(for: .milliseconds(5)) }
    guard case .ready = service.state else { preconditionFailure("The config loads off the main thread: \(service.state)") }
    precondition(service.config.notes == onMain.notes, "Notes read off the main thread match: \(service.config.notes)")
    precondition(service.config.notes["main"]?["alt-i"] == "open the notes", "\(service.config.notes)")
    precondition(service.config.notes["main"]?["alt-shift-p"] == "run the backup script", "\(service.config.notes)")
    precondition(KeyboardLabels.offMainLookups == 0, "Reading the config asked the keyboard layout off the main queue")

    // Directly: off the main thread a label comes from the table the main thread made, without asking the layout.
    KeyboardLabels.refresh()
    let keys = ["alt-semicolon", "alt-i", "alt-shift-1", "alt-slash", "alt-enter"]
    let mainLabels = keys.map { Shortcut(aerospace: $0)?.keyDisplay }
    let offMain = await Task.detached { () -> ([String?], Bool) in
        (keys.map { Shortcut(aerospace: $0)?.keyDisplay }, KeyboardLabels.onMainQueue)
    }.value
    precondition(!offMain.1, "The detached task runs off the main queue")
    precondition(offMain.0 == mainLabels, "Labels off the main thread match: \(offMain.0) vs \(mainLabels)")
    precondition(KeyboardLabels.offMainLookups == 0, "No layout lookup off the main queue")
}
