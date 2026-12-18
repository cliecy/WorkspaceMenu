import AppKit
import SwiftUI

// MARK: - Workspace and layout settings stored in aerospace.toml

@MainActor
final class ConfigSettingsModel: ObservableObject {
    struct Status: Equatable {
        let text: String
        let error: Bool
    }

    @Published var file: URL?
    @Published var original = WorkspaceConfig()
    @Published var edited = WorkspaceConfig()
    @Published var choices: [MonitorChoice] = []
    @Published var status: Status?
    @Published var busy = false
    private var source = ""
    private let work = DispatchQueue(label: "WorkspaceMenu.settings", qos: .userInitiated)

    /// The CLI connected to the running engine, if any.
    var client: () -> URL? = { nil }
    /// Workspace names the engine currently knows, so unconfigured ones can be assigned too.
    var running: () -> [String] = { [] }
    var reloaded: () -> Void = {}

    var dirty: Bool { file != nil && edited != original }

    var workspaces: [String] {
        var names = edited.workspaces
        for name in running() + Array(edited.assignments.keys) where !names.contains(name) { names.append(name) }
        return names.sorted(by: WorkspaceConfig.workspaceOrder)
    }

    func load() {
        status = nil
        busy = true
        let cli = client()
        work.async { [weak self] in
            // Ask the engine which file it loaded; fall back to the same lookup it uses.
            var url: URL?
            if let cli, case .success(let path) = ConfigStore.run(cli, ["config", "--config-path"]),
               path.hasPrefix("/"), !path.contains(".app/Contents/Resources/") {
                url = URL(fileURLWithPath: path)
            }
            let located = url.map { Result<URL, TOMLEditError>.success($0) } ?? ConfigLocation.find()
            let result = located.flatMap { url in
                Result { (url, try ConfigSettingsModel.store(url).load()) }
                    .mapError { TOMLEditError(message: url.path + ": " + $0.localizedDescription) }
            }
            DispatchQueue.main.async { self?.loaded(result) }
        }
    }

    private func loaded(_ result: Result<(URL, (text: String, config: WorkspaceConfig)), TOMLEditError>) {
        busy = false
        switch result {
        case .success(let (url, loaded)):
            file = url
            source = loaded.text
            original = loaded.config
            edited = loaded.config
        case .failure(let error):
            file = nil
            source = ""
            original = WorkspaceConfig()
            edited = original
            status = Status(text: error.message, error: true)
        }
        refreshMonitors()
    }

    func refreshMonitors() {
        let screens = NSScreen.screens
        let builtIn = Set(screens.filter { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }.map(\.localizedName))
        choices = MonitorChoice.options(connected: screens.map(\.localizedName), builtIn: builtIn, config: edited)
    }

    func save() {
        guard let file, dirty, !busy else { return }
        busy = true
        status = nil
        let (source, original, edited, cli) = (source, original, edited, client())
        work.async { [weak self] in
            let saved = Result { try ConfigSettingsModel.store(file).save(original: source, from: original, to: edited) }
            var reload: Result<String, TOMLEditError>?
            if case .success(let result) = saved, result.backup != nil, let cli {
                reload = ConfigStore.run(cli, ["reload-config", "--no-gui"])
            }
            DispatchQueue.main.async { self?.finished(saved, reload) }
        }
    }

    private func finished(_ saved: Result<ConfigStore.Saved, Error>, _ reload: Result<String, TOMLEditError>?) {
        busy = false
        switch saved {
        case .failure(let error):
            status = Status(text: (error as? TOMLEditError)?.message ?? error.localizedDescription, error: true)
            return
        case .success(let result):
            let backup = result.backup.map { tr("Backup: ", "备份：") + $0.path } ?? ""
            let next = status
            load()
            switch reload {
            case nil where result.backup == nil:
                status = next
            case nil:
                status = Status(text: tr("Saved. Reload config once AeroSpace is running. ", "已保存。AeroSpace 运行后请重新载入配置。") + backup,
                                error: false)
            case .success?:
                status = Status(text: tr("Saved and reloaded. ", "已保存并重新载入。") + backup, error: false)
                reloaded()
            case .failure(let error)?:
                status = Status(text: tr("Saved, but reload failed: ", "已保存，但重新载入失败：") + error.message + "\n" + backup,
                                error: true)
            }
        }
    }

    func revert() {
        edited = original
        status = nil
        refreshMonitors()
    }

    nonisolated private static func store(_ file: URL) -> ConfigStore {
        ConfigStore(file: file, validate: { url in
            #if INTEGRATED
            // The app's parse-only mode uses the embedded engine's own config parser.
            guard let executable = Bundle.main.executableURL else { return "Missing WorkspaceMenu executable" }
            if case .failure(let error) = ConfigStore.run(executable, ["--check-config", url.path]) {
                return error.message
            }
            return nil
            #else
            return (try? TOMLDocument(String(contentsOf: url, encoding: .utf8))) == nil ? "Invalid TOML" : nil
            #endif
        })
    }
}

final class ConfigSettingsWindow: NSWindow {
    let model: ConfigSettingsModel

    @MainActor init(_ model: ConfigSettingsModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = tr("Workspace Settings", "工作区设置")
        isReleasedWhenClosed = false
        minSize = NSSize(width: 480, height: 420)
        contentView = NSHostingView(rootView: ConfigSettingsView(model: model))
        center()
        setFrameAutosaveName("WorkspaceMenu.Settings")
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
    }

    @objc private func screensChanged() {
        if isVisible { model.refreshMonitors() }
    }

    @MainActor func present() {
        if !isVisible || !model.dirty { model.load() } else { model.refreshMonitors() }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

struct ConfigSettingsView: View {
    @ObservedObject var model: ConfigSettingsModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if model.workspaces.isEmpty {
                        Text(tr("No workspaces found in the config or the running engine.",
                                "配置和正在运行的引擎中都没有工作区。")).foregroundStyle(.secondary)
                    }
                    ForEach(model.workspaces, id: \.self) { name in
                        Picker(selection: assignment(name)) {
                            ForEach(model.choices) { choice in
                                Text(choice.detail.isEmpty ? choice.title : "\(choice.title)  ·  \(choice.detail)")
                                    .tag(choice.patterns)
                            }
                        } label: {
                            Text(tr("Workspace \(name)", "工作区 \(name)"))
                        }
                    }
                } header: {
                    Text(tr("Workspace → display", "工作区 → 显示器"))
                } footer: {
                    Text(tr("Saved under [workspace-to-monitor-force-assignment]. Names match as case-insensitive patterns. A list tries each display in order. Unplugged displays stay listed.",
                            "保存到 [workspace-to-monitor-force-assignment]。显示器名按不区分大小写的模式匹配，列表按顺序尝试。未连接的显示器仍会列出。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Picker(tr("New workspace layout", "新工作区布局"), selection: $model.edited.layout) {
                        Text(tr("Tiles", "平铺")).tag("tiles")
                        Text(tr("Accordion", "手风琴")).tag("accordion")
                        if !WorkspaceConfig.layouts.contains(model.edited.layout) {
                            Text(model.edited.layout).tag(model.edited.layout)
                        }
                    }
                    Picker(tr("Orientation", "方向"), selection: $model.edited.orientation) {
                        Text(tr("Auto (by display shape)", "自动（按屏幕形状）")).tag("auto")
                        Text(tr("Horizontal", "水平")).tag("horizontal")
                        Text(tr("Vertical", "垂直")).tag("vertical")
                        if !WorkspaceConfig.orientations.contains(model.edited.orientation) {
                            Text(model.edited.orientation).tag(model.edited.orientation)
                        }
                    }
                    gap(tr("Gap between windows", "窗口间距"), \.innerGap)
                    gap(tr("Gap at display edges", "屏幕边缘间距"), \.outerGap)
                } header: {
                    Text(tr("Defaults", "默认设置"))
                } footer: {
                    Text(tr("Layout and orientation apply to new workspace roots. Gaps are in points.",
                            "布局与方向用于新建工作区的根容器。间距单位为点。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(model.file == nil || model.busy)
            Divider()
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let status = model.status {
                        Text(status.text).foregroundStyle(status.error ? Color.red : Color.secondary)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else if let file = model.file {
                        Text(file.path).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
                if model.busy { ProgressView().controlSize(.small) }
                Button(tr("Revert", "还原")) { model.revert() }.disabled(!model.dirty || model.busy)
                Button(tr("Save and Reload", "保存并重新载入")) { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.dirty || model.busy)
            }
            .padding(14)
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    private func assignment(_ name: String) -> Binding<[String]> {
        Binding(get: { model.edited.assignments[name] ?? [] }, set: { patterns in
            model.edited.assignments[name] = patterns.isEmpty && model.original.assignments[name] == nil ? nil : patterns
        })
    }

    @ViewBuilder
    private func gap(_ title: String, _ key: WritableKeyPath<WorkspaceConfig, Int?>) -> some View {
        let value = Binding<Int>(get: { model.edited[keyPath: key] ?? 0 },
                                 set: { model.edited[keyPath: key] = max(0, min($0, 200)) })
        LabeledContent(title) {
            HStack(spacing: 6) {
                if model.edited[keyPath: key] == nil {
                    Text(tr("Custom", "自定义")).foregroundStyle(.secondary)
                        .help(tr("The file uses different or per-display values. Change this to use one value everywhere.",
                                 "配置中各边或各显示器的值不同。修改此处会统一为一个值。"))
                }
                TextField("", value: value, format: .number).frame(width: 52).multilineTextAlignment(.trailing)
                Stepper("", value: value, in: 0...200).labelsHidden()
                Text("pt").foregroundStyle(.secondary)
            }
        }
    }
}
