import AppKit
import Darwin
#if INTEGRATED
import AppBundle
import Combine
import SwiftUI
#endif

enum EngineMode: String, CaseIterable {
    case integrated
    case companion

    var title: String {
        switch self {
        case .integrated: return tr("Built-in tiling", "内置平铺")
        case .companion: return tr("Separate AeroSpace app", "独立 AeroSpace 应用")
        }
    }

    static let preference = "workspaceMenu.engineMode"

    // Never start a second window manager beside an existing AeroSpace session.
    static func resolve(preference: EngineMode?, externalRunning: Bool) -> EngineMode? {
        externalRunning ? .companion : preference
    }

    /// The mode for this launch. A first launch picks built-in tiling, or the separate app when it runs,
    /// without asking; the setup card in the main window explains the choice and offers a change.
    static func launchMode(preference: EngineMode?, externalRunning: Bool) -> EngineMode {
        resolve(preference: preference, externalRunning: externalRunning) ?? .integrated
    }

    @discardableResult
    static func seedFreshWindowMode(_ defaults: UserDefaults, hasUserConfig: Bool) -> Bool {
        guard !hasUserConfig, defaults.object(forKey: preference) == nil,
              defaults.object(forKey: onboardedKey) == nil,
              defaults.object(forKey: WindowModeSettings.key) == nil else { return false }
        var settings = WindowModeSettings()
        settings.defaultMode = .native
        settings.save(defaults)
        return true
    }

    @MainActor static func seedMousePreference(_ defaults: UserDefaults) {
        // Companion-only launches can leave the engine preference unset even after onboarding.
        guard defaults.object(forKey: preference) == nil,
              defaults.object(forKey: onboardedKey) == nil,
              defaults.object(forKey: AppModel.mouseSideButtonsKey) == nil else { return }
        defaults.set(MouseSideButtonsMode.off.rawValue, forKey: AppModel.mouseSideButtonsKey)
    }

    /// Whether the first-run setup card has been completed.
    static let onboardedKey = "workspaceMenu.onboarded"
}

/// The app's own program file. When an update puts another one in its place while WorkspaceMenu runs, macOS keeps the
/// apps opened from then on out of its reach until it restarts.
struct AppFiles: Equatable {
    private let device: Int32, file: UInt64, size: Int64, written: Int, nanoseconds: Int

    /// Nil when there is no file: moved or deleted, not replaced.
    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        (device, file, size) = (info.st_dev, info.st_ino, info.st_size)
        (written, nanoseconds) = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
    }

    private static let path = Bundle.main.executablePath ?? ""
    static let atLaunch = AppFiles(path: path)
    static var replaced: Bool { wasReplaced(atLaunch, now: AppFiles(path: path)) }
    static func wasReplaced(_ before: AppFiles?, now: AppFiles?) -> Bool { before != nil && now != nil && before != now }
}

@MainActor
final class EngineSession {
    private(set) var mode: EngineMode = .companion
    private var lock: Int32 = -1
    var handlingMenuClick: @MainActor () -> Bool = { false }
    /// A person floated a window or returned it to the layout in a workspace that keeps its layout (engine side).
    var floatingChanged: @MainActor (_ id: UInt64, _ app: String, _ floating: Bool, _ focused: Bool) -> Void = { _, _, _, _ in }
    /// `fullscreen` maximized or restored a window; never a rule, or the engine ending it by itself.
    var maximizedChanged: @MainActor (_ id: UInt64, _ app: String, _ maximized: Bool, _ focused: Bool) -> Void = { _, _, _, _ in }
    /// macOS started or stopped letting the engine move windows, those of one app or all.
    var accessChanged: @MainActor () -> Void = {}
    /// A shortcut from the config did nothing, because macOS doesn't let the engine move windows.
    var shortcutRefused: @MainActor () -> Void = {}
    /// A window came to a workspace or left it. Engine events don't say so for a window that closes in the background.
    var windowsChanged: @MainActor () -> Void = {}
    private var started = false
    private var lockWatcher: ScreenLockWatcher?
    private var logoutWatcher: LogoutWatcher?
    private var observer: NSKeyValueObservation?

    static var externalRunning: Bool {
        ["bobko.aerospace", "bobko.aerospace.debug"].contains { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated }
        }
    }

    static var helper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/aerospace")
    }

    var client: URL? {
        if mode == .companion, let cli = AeroSpace.executable() { return cli }
        return FileManager.default.isExecutableFile(atPath: Self.helper.path) ? Self.helper : nil
    }

    /// Held by the one process that moves windows, until it closes it or ends. -1 when another one has it.
    static func takeLock() -> Int32 {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("local.cliecy.WorkspaceMenu.lock")
        let lock = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0 {
            close(lock)
            return -1
        }
        return lock
    }

    func begin(modes: WindowModeController, places: WindowPlacesController) -> Bool {
        #if INTEGRATED
        _ = AppFiles.atLaunch
        lock = Self.takeLock()
        guard lock >= 0 else { return false }

        let defaults = UserDefaults.standard
        let configs = ConfigLocation.existing(environment: ProcessInfo.processInfo.environment,
                                              home: FileManager.default.homeDirectoryForCurrentUser)
        if UnifiedMode.isEnabled(defaults) {
            // Unified window mode (hidden flag): first launch keeps layouts, following the display (D9).
            if let fresh = UnifiedMode.freshSettings(defaults, hasUserConfig: !configs.isEmpty) { modes.replaceSettings(fresh) }
        } else if EngineMode.seedFreshWindowMode(defaults, hasUserConfig: !configs.isEmpty) {
            // The controller predates begin(). Install the seeded value before the first AX session.
            modes.setDefault(.native)
        }
        EngineMode.seedMousePreference(defaults)
        let saved = defaults.string(forKey: EngineMode.preference).flatMap(EngineMode.init(rawValue:))
        mode = EngineMode.launchMode(preference: saved, externalRunning: Self.externalRunning)
        if saved == nil {
            // A fresh install: no question at launch. The setup card shows until the user finishes it.
            // While a separate AeroSpace runs, nothing is stored, so a later launch without it tiles.
            if !Self.externalRunning { defaults.set(mode.rawValue, forKey: EngineMode.preference) }
            if defaults.object(forKey: EngineMode.onboardedKey) == nil { defaults.set(false, forKey: EngineMode.onboardedKey) }
        }

        if Self.externalRunning { mode = .companion }
        if mode == .companion {
            // The bundled CLI can talk to an unmodified server when no external CLI is installed.
            setenv("WORKSPACEMENU_EXTERNAL", "1", 1)
        } else {
            unsetenv("WORKSPACEMENU_EXTERNAL")
            guard client != nil, Bundle.main.url(forResource: "default-config", withExtension: "toml") != nil else {
                let error = NSAlert()
                error.messageText = tr("Incomplete WorkspaceMenu installation", "WorkspaceMenu 安装不完整")
                error.informativeText = tr("Open the complete app bundle.", "请打开完整的应用程序包。")
                error.runModal()
                return false
            }
            // Menu bar apps may not emit didLaunchApplicationNotification.
            observer = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    if self?.started == true, EngineSession.externalRunning {
                        NSLog("WorkspaceMenu: yielding to standalone AeroSpace")
                        NSApp.terminate(nil)
                    }
                }
            }
            guard !Self.externalRunning else { return false }
            // Install saved window modes before the engine sees any window, so startup never tiles a window
            // that belongs to an on-demand or native workspace.
            let embedded = EmbeddedWindowEngine()
            modes.engine = embedded
            modes.installModes()
            // Everything goes back to where it was before the engine lays anything out.
            places.engine = embedded
            places.locked = { ScreenLock.isLocked }
            lockWatcher = ScreenLockWatcher { [weak places] locked in places?.screenLockChanged(locked) }
            logoutWatcher = LogoutWatcher { [weak places] goesOn in places?.logout(goesOn) }
            places.begin()
            workspaceMenuArrangementNoted = { [weak places] in places?.note() }
            workspaceMenuHandlingClick = { [weak self] in self?.handlingMenuClick() == true }
            workspaceMenuActionHandler = { [weak modes] command, action, workspace in
                guard let modes else { return (false, "WorkspaceMenu is quitting") }
                return await modes.handle(command: command, action: action, workspace: workspace)
            }
            workspaceMenuMoveSlotHandler = { [weak modes] direction, workspace in
                await modes?.moveBetweenSlots(direction, workspace: workspace) ?? false
            }
            workspaceMenuOnDemandWindowAdded = { [weak modes] workspace in
                modes?.scheduleAutoSnap(workspace: workspace)
            }
            workspaceMenuTilingLayoutChosen = { [weak modes] workspace, layout in
                modes?.engineChose(EmbeddedWindowEngine.convert(layout), for: workspace)
            }
            workspaceMenuStripRefused = { [weak modes] reason in
                modes?.announce(WindowModeController.stripRefusal(reason.rawValue))
            }
            workspaceMenuWorkspaceShapeChanged = { [weak modes] workspace in
                modes?.displayShapeChanged(workspace)
            }
            workspaceMenuWindowFloatingChanged = { [weak self] id, app, floating, focused in
                self?.floatingChanged(id, app, floating, focused)
            }
            workspaceMenuWindowMaximizedChanged = { [weak self] id, app, maximized, focused in
                self?.maximizedChanged(id, app, maximized, focused)
            }
            workspaceMenuAccessChanged = { [weak self] in self?.accessChanged() }
            workspaceMenuShortcutRefused = { [weak self] in self?.shortcutRefused() }
            workspaceMenuWorkspaceWindowsChanged = { [weak self] _ in self?.windowsChanged() }
            // Host shortcuts start after the engine registered its own bindings, and yield to them.
            HotkeyCenter.shared.reserved = {
                workspaceMenuConfiguredShortcuts().map {
                    Shortcut(keyCode: $0.keyCode, modifiers: NSEvent.ModifierFlags(rawValue: $0.modifiers))
                }
            }
            workspaceMenuBindingsWillChange = { HotkeyCenter.shared.bindingsChanged() }
            workspaceMenuOnReady = { [weak places] in
                HotkeyCenter.shared.seedDefaultsIfNeeded()
                HotkeyCenter.shared.deduplicateDefaultsAgainstConfig()
                HotkeyCenter.shared.start()
                places?.engineReady()
            }
            started = true
            initAppBundle(promptForAccessibility: defaults.bool(forKey: EngineMode.onboardedKey))
        }
        #endif
        return true
    }

    /// Starts a new copy of the app once this one has exited, then quits. The new copy takes the engine
    /// lock after this process releases it. With `argument` it does only that (WorkspaceMenuEntry).
    static func relaunch(_ argument: String? = nil) {
        if RealMac.isLeftAlone { return }
        let path = Bundle.main.bundleURL.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; shift; /usr/bin/open -n \"$@\"",
                             "relaunch", String(ProcessInfo.processInfo.processIdentifier), path] + (argument.map { ["--args", $0] } ?? [])
        do {
            try process.run()
        } catch {
            NSLog("WorkspaceMenu: relaunch failed: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }

    func stop(places: WindowPlacesController) {
        observer?.invalidate()
        #if INTEGRATED
        if started {
            started = false
            workspaceMenuHandlingClick = nil
            workspaceMenuActionHandler = nil
            workspaceMenuMoveSlotHandler = nil
            workspaceMenuOnDemandWindowAdded = nil
            workspaceMenuTilingLayoutChosen = nil
            workspaceMenuStripRefused = nil
            workspaceMenuWindowFloatingChanged = nil
            workspaceMenuWindowMaximizedChanged = nil
            workspaceMenuAccessChanged = nil
            workspaceMenuShortcutRefused = nil
            workspaceMenuWorkspaceWindowsChanged = nil
            workspaceMenuOnReady = nil
            workspaceMenuBindingsWillChange = nil
            workspaceMenuArrangementNoted = nil
            HotkeyCenter.shared.stop()
            // Saves the arrangement and brings every parked window back where it belongs, within a time limit.
            // This replaces the engine's own quit handler (`workspaceMenuWillQuit`), which centred them all.
            places.quit()
        }
        #endif
        if lock >= 0 {
            close(lock)
            lock = -1
        }
    }
}

#if INTEGRATED
@main
enum WorkspaceMenuEntry {
    @MainActor static func main() {
        workspaceMenuIsTheApp()
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--check-config" {
            guard arguments.count == 3 else {
                FileHandle.standardError.write(Data("Usage: WorkspaceMenu --check-config <file.toml>\n".utf8))
                exit(2)
            }
            do {
                let source = try String(contentsOfFile: arguments[2], encoding: .utf8)
                let errors = workspaceMenuConfigErrors(source)
                for message in errors { FileHandle.standardError.write(Data((message + "\n").utf8)) }
                exit(errors.isEmpty ? 0 : 1)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(2)
            }
        }
        if arguments.dropFirst().first == StuckWindows.argument {
            let result = StuckWindows.bringBack()
            FileHandle.standardError.write(Data((result.message + "\n").utf8))
            exit(result.code)
        }
        WorkspaceMenuApp.main()
    }
}

struct WorkspaceMenuApp: App {
    @NSApplicationDelegateAdaptor(MenuController.self) private var menu

    init() { EngineMessages.start() }

    var body: some Scene {
        // AppKit owns the sole status item. The engine's own config message window is never opened (P1, P4).
        MenuBarExtra("WorkspaceMenu", isInserted: .constant(false)) { EmptyView() }
    }
}

/// Config problems the engine reports, for example from a `reload-config` binding in the user's config, go to
/// the one feedback line with Details on Health › config instead of a window of their own.
@MainActor
enum EngineMessages {
    static var report: () -> Void = {}
    private static var subscription: AnyCancellable?

    static func start() {
        guard subscription == nil else { return }
        subscription = MessageModel.shared.$message.sink { message in
            guard message != nil else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    MessageModel.shared.message = nil
                    report()
                }
            }
        }
    }
}
#endif
