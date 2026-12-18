import AppKit
import Darwin
#if INTEGRATED
import AppBundle
import SwiftUI
#endif

enum EngineMode: String, CaseIterable {
    case integrated
    case companion

    var title: String {
        switch self {
        case .integrated: return tr("Built-in tiling", "内置平铺")
        case .companion: return tr("Companion only", "仅菜单栏")
        }
    }

    static let preference = "workspaceMenu.engineMode"

    // Never start a second window manager beside an existing AeroSpace session.
    static func resolve(preference: EngineMode?, externalRunning: Bool) -> EngineMode? {
        externalRunning ? .companion : preference
    }
}

@MainActor
final class EngineSession {
    private(set) var mode: EngineMode = .companion
    private var lock: Int32 = -1
    private var started = false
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

    func begin(modes: WindowModeController) -> Bool {
        #if INTEGRATED
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("local.cliecy.WorkspaceMenu.lock")
        lock = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { return false }

        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: EngineMode.preference).flatMap(EngineMode.init(rawValue:))
        if let automatic = EngineMode.resolve(preference: saved, externalRunning: Self.externalRunning) {
            mode = automatic
        } else {
            let alert = NSAlert()
            alert.messageText = tr("How should WorkspaceMenu manage windows?", "选择窗口管理方式")
            alert.informativeText = tr(
                "Built-in tiling uses your AeroSpace configuration, including its startup commands, and needs Accessibility access. Companion mode connects to a separate AeroSpace app. You can change this in Menu bar settings.",
                "内置平铺会读取现有 AeroSpace 配置并执行其中的启动命令，需要辅助功能权限。仅菜单栏模式连接独立运行的 AeroSpace。之后可在菜单栏设置中更改。")
            alert.addButton(withTitle: EngineMode.integrated.title)
            alert.addButton(withTitle: EngineMode.companion.title)
            alert.addButton(withTitle: tr("Quit", "退出"))
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn: mode = .integrated
            case .alertSecondButtonReturn: mode = .companion
            default: return false
            }
            defaults.set(mode.rawValue, forKey: EngineMode.preference)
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
            modes.engine = EmbeddedWindowEngine()
            modes.installModes()
            workspaceMenuActionHandler = { [weak modes] command, action, workspace in
                guard let modes else { return (false, "WorkspaceMenu is quitting") }
                return await modes.handle(command: command, action: action, workspace: workspace)
            }
            // Host shortcuts start after the engine registered its own bindings, and yield to them.
            HotkeyCenter.shared.reserved = {
                workspaceMenuConfiguredShortcuts().map {
                    Shortcut(keyCode: $0.keyCode, modifiers: NSEvent.ModifierFlags(rawValue: $0.modifiers))
                }
            }
            workspaceMenuBindingsWillChange = { HotkeyCenter.shared.bindingsChanged() }
            workspaceMenuOnReady = { HotkeyCenter.shared.start() }
            started = true
            initAppBundle()
        }
        #endif
        return true
    }

    func stop() {
        observer?.invalidate()
        #if INTEGRATED
        if started {
            started = false
            workspaceMenuActionHandler = nil
            workspaceMenuOnReady = nil
            workspaceMenuBindingsWillChange = nil
            HotkeyCenter.shared.stop()
            workspaceMenuWillQuit()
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
        WorkspaceMenuApp.main()
    }
}

struct WorkspaceMenuApp: App {
    @NSApplicationDelegateAdaptor(MenuController.self) private var menu
    @StateObject private var messages = MessageModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // AppKit owns the sole status item. Keep the config error window secondary.
        MenuBarExtra("WorkspaceMenu", isInserted: .constant(false)) { EmptyView() }
        getMessageWindow(messageModel: messages)
            .onChangeCompat(of: messages.message) { message in
                if message != nil { openWindow(id: messageWindowId) }
            }
    }
}
#endif
