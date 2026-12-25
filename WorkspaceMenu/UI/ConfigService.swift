import AppKit

/// The one owner of aerospace.toml. Every edit goes through change(): it applies at once in memory, is
/// saved after a short pause together with the edits around it, is backed up, validated and written
/// without touching unrelated lines, and then reloaded by the engine. Nothing is ever saved by a button.
@MainActor
final class ConfigService: ObservableObject {
    enum State: Equatable {
        case loading
        case ready(URL)
        /// No config file: the engine uses its built-in defaults. The first change creates one.
        case missing
        /// Two config files exist; the engine refuses to choose.
        case duplicate([URL])
        /// The file does not parse. The message starts with its line.
        case broken(URL, String)
    }

    /// What a change did, once it is on disk.
    struct Change: Equatable {
        /// The change created the config file first.
        let created: Bool
        /// The file changed. False when the edit matched what was already there.
        let written: Bool
        let file: URL?
        let backup: URL?
        /// Set when the file was saved but the engine could not reload it.
        let reloadError: String?
    }

    @Published private(set) var state: State = .loading
    /// The settings as the user sees them: what is on disk plus edits that are still being saved.
    @Published private(set) var config = WorkspaceConfig() {
        willSet { KeyNotation.current = newValue.keys }
    }
    @Published private(set) var choices: [MonitorChoice] = []
    @Published private(set) var saving = false
    /// The file changed outside WorkspaceMenu while edits were pending, so it was not reloaded silently.
    @Published private(set) var changedOutside = false
    /// Backups next to the config file, newest first.
    @Published private(set) var backups: [URL] = []

    /// The CLI connected to the running engine, if any.
    var client: () -> URL? = { nil }
    /// Workspace names the engine currently knows, so unconfigured ones can be assigned too.
    var running: () -> [String] = { [] }
    /// Called after the engine reloaded the config.
    var reloaded: () -> Void = {}
    /// Reports how an Undo returned by change() went, so a failed Undo is never shown as done.
    var undoCompletion: (Result<Change, Error>) -> Void = { _ in }

    // Injectable for tests.
    var environment = ProcessInfo.processInfo.environment
    var home = FileManager.default.homeDirectoryForCurrentUser
    var useTemplateFallback = false
    var fallbackTemplate: URL? { useTemplateFallback ? template : nil }
    private var readGeneration = 0
    var template = Bundle.main.url(forResource: "default-config", withExtension: "toml")
    var coalesce: TimeInterval = 0.6
    var validate: (URL) -> String? = ConfigService.engineValidation
    var backupInterval: TimeInterval = 600

    private var source = ""
    /// The config as last read from disk. Rule ids are positions in that text.
    private var loaded = WorkspaceConfig()
    private var modified: Date?
    private var pending: [Pending] = []
    private var timer: DispatchWorkItem?
    private var observer: NSObjectProtocol?
    private let work = DispatchQueue(label: "WorkspaceMenu.config", qos: .userInitiated)

    private struct Pending {
        let created: Bool
        let completion: (Result<Change, Error>) -> Void
    }

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMonitors() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// The config file in use, or the file being repaired.
    var configFile: URL? {
        switch state {
        case .ready(let url), .broken(let url, _): return url
        case .duplicate(let urls): return urls.first
        case .loading, .missing: return nil
        }
    }

    /// Where a new config file is created.
    var newConfigFile: URL { ConfigLocation.preferred(environment: environment, home: home) }

    /// Config-backed controls work when the file is usable or can be created on the first change.
    var editable: Bool {
        switch state {
        case .ready, .missing: return true
        case .loading, .duplicate, .broken: return false
        }
    }

    var workspaces: [String] {
        var names = config.workspaces
        for name in running() + Array(config.assignments.keys) where !names.contains(name) { names.append(name) }
        return names.sorted(by: WorkspaceConfig.workspaceOrder)
    }

    // MARK: Loading

    /// Reads the file the engine uses, off the main thread.
    func load() {
        readGeneration += 1
        let generation = readGeneration
        let fallback = fallbackTemplate
        // Keep the currently effective defaults visible while querying the engine.
        switch state {
        case .missing, .ready: break
        default: state = .loading
        }
        let (cli, environment, home) = (client(), environment, home)
        work.async { [weak self] in
            let result = ConfigService.read(cli: cli, environment: environment, home: home, fallbackTemplate: fallback)
            DispatchQueue.main.async {
                guard let self, self.readGeneration == generation else { return }
                self.loaded(result)
            }
        }
    }

    /// Reads the file now, without asking the engine. Used before a change and by tests. A file already
    /// known, such as one the engine reported for --config-path, is read again; the lookup runs only when
    /// there is none.
    func loadNow() {
        readGeneration += 1 // A queued read must never replace a newer edit or newly created file.
        if let file = knownFile, FileManager.default.fileExists(atPath: file.path) {
            loaded(Self.read(url: file))
        } else {
            loaded(Self.read(cli: nil, environment: environment, home: home, fallbackTemplate: fallbackTemplate))
        }
    }

    /// The file in use or being repaired; nil while it is missing, ambiguous or not read yet.
    private var knownFile: URL? {
        switch state {
        case .ready(let url), .broken(let url, _): return url
        case .loading, .missing, .duplicate: return nil
        }
    }

    private func loaded(_ result: ReadResult) {
        let previous = loaded
        state = result.state
        source = result.text
        loaded = result.config
        modified = result.modified
        changedOutside = false
        // Edits still being saved stay on top of what was read; they are saved onto the new file.
        config = pending.isEmpty && !saving ? result.config : result.config.merging(previous, config)
        refreshBackups()
        refreshMonitors()
    }

    struct ReadResult {
        var state: State
        var text = ""
        var config = WorkspaceConfig()
        var modified: Date?
    }

    nonisolated static func read(cli: URL?, environment: [String: String], home: URL, fallbackTemplate: URL? = nil) -> ReadResult {
        var url: URL?
        // Ask the engine which file it loaded; fall back to the same lookup it uses.
        if let cli, case .success(let path) = ConfigStore.run(cli, ["config", "--config-path"]),
           path.hasPrefix("/"), !path.contains(".app/Contents/Resources/"),
           FileManager.default.fileExists(atPath: path) {
            url = URL(fileURLWithPath: path)
        }
        if url == nil {
            let existing = ConfigLocation.existing(environment: environment, home: home)
            switch existing.count {
            case 0:
                var result = ReadResult(state: .missing)
                if let fallbackTemplate { result.config = read(url: fallbackTemplate).config }
                return result
            case 1: url = existing[0]
            default: return ReadResult(state: .duplicate(existing))
            }
        }
        guard let url else { return ReadResult(state: .missing) }
        return read(url: url)
    }

    /// Reads one config file.
    nonisolated static func read(url: URL) -> ReadResult {
        let modified = modificationDate(url)
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            do {
                return ReadResult(state: .ready(url), text: text, config: WorkspaceConfig(try TOMLDocument(text)),
                                  modified: modified)
            } catch {
                return ReadResult(state: .broken(url, error.localizedDescription), text: text, modified: modified)
            }
        } catch {
            return ReadResult(state: .broken(url, error.localizedDescription), modified: modified)
        }
    }

    nonisolated static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
    }

    /// Reloads when the file changed since it was read. With edits pending, it only flags the change; the
    /// next save rebases onto the new file.
    func reloadIfChangedOnDisk() {
        guard let file = configFile else {
            if state == .missing, !ConfigLocation.existing(environment: environment, home: home).isEmpty { load() }
            return
        }
        guard Self.modificationDate(file) != modified else { return }
        if pending.isEmpty, !saving { load() } else { changedOutside = true }
    }

    func refreshMonitors() {
        let screens = NSScreen.screens
        let builtIn = Set(screens.filter { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }.map(\.localizedName))
        choices = MonitorChoice.options(connected: screens.map(\.localizedName), builtIn: builtIn, config: config)
    }

    private func refreshBackups() {
        backups = configFile.map(ConfigStore.backups(for:)) ?? []
    }

    // MARK: Creating

    /// Creates the config file from the built-in defaults when there is none. Returns true if it created one.
    @discardableResult
    func ensureConfig() throws -> Bool {
        switch state {
        case .ready:
            return false
        case .loading:
            loadNow()
            if case .loading = state { throw TOMLEditError(message: tr("Can't read the config file.", "无法读取配置文件。")) }
            return try ensureConfig()
        case .missing:
            try createConfigFile()
            switch state {
            case .ready: return true
            case .missing, .loading: throw TOMLEditError(message: tr("Can't read the config file.", "无法读取配置文件。"))
            case .duplicate, .broken: return try ensureConfig()
            }
        case .duplicate:
            throw TOMLEditError(message: tr("Two config files exist. Keep only one.", "存在两个配置文件，请只保留一个。"))
        case .broken(_, let message):
            throw TOMLEditError(message: message)
        }
    }

    /// Copies the built-in defaults to $XDG_CONFIG_HOME/aerospace/aerospace.toml or
    /// ~/.config/aerospace/aerospace.toml. An existing config file is never overwritten.
    @discardableResult
    func createConfigFile() throws -> URL {
        let url = try Self.createConfigFile(template: template, environment: environment, home: home)
        if case .ready = state {} else { loadNow() }
        return url
    }

    nonisolated static func createConfigFile(template: URL?, environment: [String: String], home: URL) throws -> URL {
        if let existing = ConfigLocation.existing(environment: environment, home: home).first { return existing }
        guard let template, let data = try? Data(contentsOf: template) else {
            throw TOMLEditError(message: tr("The built-in default config is missing.", "缺少内置默认配置。"))
        }
        let url = ConfigLocation.preferred(environment: environment, home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    // MARK: Changing

    /// Applies an edit at once and saves it after a short pause, together with any edits made meanwhile.
    /// The completion runs once the edit is on disk. Returns an undo that reverts only this edit.
    @discardableResult
    func change(_ edit: (inout WorkspaceConfig) -> Void,
                completion: @escaping (Result<Change, Error>) -> Void = { _ in }) -> () -> Void {
        let created: Bool
        do {
            created = try ensureConfig()
        } catch {
            completion(.failure(error))
            return {}
        }
        let before = config
        edit(&config)
        let after = config
        guard after != before else {
            completion(.success(Change(created: created, written: false, file: configFile, backup: nil, reloadError: nil)))
            return {}
        }
        pending.append(Pending(created: created, completion: completion))
        refreshMonitors()
        schedule()
        return { [weak self] in
            self?.change({ $0 = $0.merging(after, before) }, completion: { self?.undoCompletion($0) })
        }
    }

    /// Saves pending edits now instead of after the pause.
    func flush() {
        timer?.cancel()
        timer = nil
        save(replayed: false)
    }

    /// Saves pending edits before the app quits: waits for a save already running, then writes the rest
    /// and has the engine reload it, all before returning.
    func flushNow() {
        timer?.cancel()
        timer = nil
        work.sync {}
        guard !pending.isEmpty, let file = knownFile, case .ready = state else { return }
        let fresh = Self.read(url: file)
        guard case .ready = fresh.state else { return }
        // A save that finished meanwhile is already in the file; replaying it there changes nothing.
        let target = fresh.config.merging(loaded, config)
        let (store, cli) = (makeStore(file), client())
        pending = []
        work.sync {
            if let saved = try? store.save(original: fresh.text, from: fresh.config, to: target), saved.written, let cli {
                _ = ConfigStore.run(cli, ["reload-config", "--no-gui"])
            }
        }
    }

    private func schedule() {
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
        timer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + coalesce, execute: item)
    }

    private func save(replayed: Bool) {
        guard !pending.isEmpty, !saving else { return }
        guard case .ready(let file) = state else {
            let batch = pending
            pending = []
            config = loaded
            let error = TOMLEditError(message: tr("Can't read the config file.", "无法读取配置文件。"))
            for item in batch { item.completion(.failure(error)) }
            return
        }
        let batch = pending
        pending = []
        saving = true
        let (source, base, target, cli) = (source, loaded, config, client())
        let store = makeStore(file)
        work.async { [weak self] in
            let saved = Result { try store.save(original: source, from: base, to: target) }
            var reload: Result<String, TOMLEditError>?
            if case .success(let result) = saved, result.written, let cli {
                reload = ConfigStore.run(cli, ["reload-config", "--no-gui"])
            }
            DispatchQueue.main.async {
                self?.finished(batch, target: target, saved: saved, reload: reload, replayed: replayed)
            }
        }
    }

    private func finished(_ batch: [Pending], target: WorkspaceConfig, saved: Result<ConfigStore.Saved, Error>,
                          reload: Result<String, TOMLEditError>?, replayed: Bool) {
        saving = false
        let current = config
        let previous = loaded
        switch saved {
        case .success(let result):
            loadNow()
            // Edits made while saving go on top of what is now on disk.
            config = loaded.merging(target, current)
            if case .success? = reload { reloaded() }
            var reloadError: String?
            if case .failure(let error)? = reload { reloadError = error.message }
            let change = Change(created: batch.contains(where: \.created), written: result.written, file: result.file,
                                backup: result.backup, reloadError: reloadError)
            for item in batch { item.completion(.success(change)) }
        case .failure(let error as TOMLEditError) where error.changedOnDisk && !replayed:
            // Rebase every edit onto the file as it is now, then try once more.
            loadNow()
            config = loaded.merging(previous, current)
            pending = batch + pending
            save(replayed: true)
            return
        case .failure(let error):
            // Drop the failed edits; keep any made since.
            config = loaded.merging(target, current)
            for item in batch { item.completion(.failure(error)) }
        }
        refreshMonitors()
        if !pending.isEmpty { schedule() }
    }

    private func makeStore(_ file: URL) -> ConfigStore {
        var store = ConfigStore(file: file, validate: validate)
        store.backupInterval = backupInterval
        return store
    }

    // MARK: Backups

    /// Replaces the config with a backup. The current file is backed up first, and that backup is
    /// returned so the restore can be undone by restoring it.
    func restore(_ backup: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        guard case .ready(let file) = state else {
            completion(.failure(TOMLEditError(message: tr("Can't read the config file.", "无法读取配置文件。"))))
            return
        }
        flush()
        let (store, cli) = (makeStore(file), client())
        work.async { [weak self] in
            let result = Result<URL, Error> {
                if let problem = store.validate(backup) {
                    throw TOMLEditError(message: tr("This backup does not parse, so it was not restored: ",
                                                    "此备份无法解析，未恢复：") + problem)
                }
                let target = file.resolvingSymlinksInPath()
                let safety = try store.makeBackup(of: target)
                try Data(contentsOf: backup).write(to: target, options: .atomic)
                store.pruneBackups(of: target)
                return safety
            }
            if case .success = result, let cli { _ = ConfigStore.run(cli, ["reload-config", "--no-gui"]) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadNow()
                if case .success = result, cli != nil { self.reloaded() }
                completion(result)
            }
        }
    }

    /// Moves backups older than the age to the Trash. Returns how many were moved.
    @discardableResult
    func trashBackups(olderThan age: TimeInterval = 30 * 24 * 3600, now: Date = Date()) -> Int {
        var moved = 0
        for backup in backups {
            guard let date = ConfigStore.backupDate(backup), now.timeIntervalSince(date) > age else { continue }
            if (try? FileManager.default.trashItem(at: backup, resultingItemURL: nil)) != nil { moved += 1 }
        }
        refreshBackups()
        return moved
    }

    // MARK: Validation

    /// The engine's own parser checks a file before it replaces the config.
    nonisolated static func engineValidation(_ url: URL) -> String? {
        #if INTEGRATED
        // The app's parse-only mode uses the embedded engine's own config parser.
        guard let executable = Bundle.main.executableURL else { return "Missing WorkspaceMenu executable" }
        if case .failure(let error) = ConfigStore.run(executable, ["--check-config", url.path]) {
            return error.message
        }
        return nil
        #else
        return (try? TOMLDocument(String(contentsOf: url, encoding: .utf8))) == nil
            ? tr("Invalid TOML", "无效的 TOML") : nil
        #endif
    }
}
