import AppKit
import SwiftUI

/// Whatever waits for keys, a mouse button or a gesture in Settings. One at a time: another one that starts ends it, or the next key
/// would go to the wrong one and the shortcuts would stay off.
enum Recorders {
    fileprivate static let name = Notification.Name("WorkspaceMenu.recorderBegan")
    static func began(_ id: String) { NotificationCenter.default.post(name: name, object: id) }
}

extension View {
    /// Runs when a recorder other than `id` starts.
    func onOtherRecorder(_ id: String, _ end: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: Recorders.name)) { if $0.object as? String != id { end() } }
    }
}

/// Records a global shortcut (§4.13). Click Record, then press keys: Esc cancels, Delete clears, and the
/// combination needs ⌘, ⌥ or ⌃ (or is an F-key). Conflicts show inline, and taking a combination from another
/// action asks first. Starts by itself when "Set shortcut…" opened the page for this key.
struct KeyRecorder: View {
    @ObservedObject var model: AppModel
    let key: String
    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?
    @State private var pendingMove: (shortcut: Shortcut, owner: String)?
    @FocusState private var focused: Bool

    init(model: AppModel, key: String) {
        self.model = model
        self.key = key
    }

    var body: some View {
        let hotkeys = model.hotkeys
        let current = hotkeys.shortcuts[key]
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.xs) {
                Button {
                    recording ? finish() : start()
                } label: {
                    Text(recording ? tr("Press keys…", "请按键…") : current?.display ?? tr("Record", "录制"))
                        .font(current == nil || recording ? DS.Font.caption : DS.Font.mono)
                        .foregroundStyle(current == nil && !recording ? DS.textMuted : DS.text)
                        .frame(minWidth: 84)
                        .padding(.horizontal, DS.Space.s)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                            .fill(recording ? DS.selected : DS.muted))
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous)
                            .strokeBorder(recording || focused ? DS.textMuted : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused)
                .help(ShortcutTitles.title(for: key, unified: model.unified))
                .accessibilityLabel(ShortcutTitles.title(for: key, unified: model.unified) + ", " + (current?.display ?? tr("no shortcut", "无快捷键")))
                if current != nil, !recording {
                    DSIconButton(symbol: "xmark.circle", help: tr("Remove shortcut", "移除快捷键")) {
                        message = nil
                        model.setShortcut(key: key, shortcut: nil)
                    }
                }
            }
            if recording {
                Text(tr("Esc cancels · Delete clears · needs ⌘, ⌥ or ⌃ (or an F-key)",
                        "Esc 取消 · Delete 清除 · 需包含 ⌘、⌥ 或 ⌃（或 F 键）"))
                    .dsCaption().fixedSize(horizontal: false, vertical: true)
            } else if let move = pendingMove {
                HStack(spacing: DS.Space.s) {
                    Text(tr("Move \(move.shortcut.display) from “\(ShortcutTitles.title(for: move.owner, unified: model.unified))”?",
                            "把 \(move.shortcut.display) 从“\(ShortcutTitles.title(for: move.owner, unified: model.unified))”移过来？"))
                        .dsCaption().fixedSize(horizontal: false, vertical: true)
                    DSButton(L.cancel, kind: .plain) { pendingMove = nil }.keyboardShortcut(.cancelAction)
                    DSButton(tr("Move", "移过来"), kind: .primary) {
                        pendingMove = nil
                        model.setShortcut(key: key, shortcut: move.shortcut)
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .onExitCommand { pendingMove = nil }
            } else if let message {
                warning(message)
            } else if current != nil, hotkeys.conflicts.contains(key) {
                warning(Self.usedByConfig)
            } else if current != nil, hotkeys.failed.contains(key) {
                warning(Self.usedElsewhere)
            }
        }
        .onAppear(perform: startIfAsked)
        .onChange(of: model.recordingKey) { _, _ in startIfAsked() }
        .onDisappear { if recording { finish() } }
        // Recording ends when focus leaves, so shortcuts never stay suspended in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if recording { finish() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording { finish() }
        }
        .onOtherRecorder(key) { if recording { finish() } }
    }

    static var usedByConfig: String { tr("Used by your config file", "已被配置文件占用") }
    /// Why a combination is refused: "⌥3 is used in your config file for workspace 3".
    static func reservedMessage(_ shortcut: Shortcut, bindings: [String: [String]], notes: [String: String] = [:]) -> String {
        guard let binding = bindings.filter({ Shortcut(aerospace: $0.key) == shortcut }).sorted(by: { $0.key < $1.key })
            .first
        else { return usedByConfig }
        // The user's own commands by name: a script can be hundreds of characters long.
        let command = binding.value.contains(where: CommandName.isCustom) ? BindingText.describe(binding.value, note: notes[binding.key])
            : binding.value.joined(separator: "; ")
        return tr("\(shortcut.display) is used in your config file for \(command)",
                  "\(shortcut.display) 已在配置文件中用于 \(command)")
    }

    static var usedElsewhere: String { tr("macOS or another app uses this", "系统或其他应用已占用") }

    private func warning(_ text: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(DS.warn)
            Text(text).dsCaption()
        }
    }

    private func startIfAsked() {
        guard model.recordingKey == key else { return }
        model.recordingKey = nil
        focused = true
        // Wait for the window to become key, so the first key press reaches the recorder.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if !recording { start() } }
    }

    private func start() {
        Recorders.began(key)
        message = nil
        pendingMove = nil
        recording = true
        model.hotkeys.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let plain = flags.intersection([.command, .option, .control, .shift]).isEmpty
        if plain && event.keyCode == 53 { // Escape
            finish()
            return
        }
        if plain && (event.keyCode == 51 || event.keyCode == 117) { // Delete, Forward Delete
            finish()
            if model.hotkeys.shortcuts[key] != nil { model.setShortcut(key: key, shortcut: nil) }
            return
        }
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: flags)
        guard shortcut.isAcceptable, !KeyCapture.isGlobe(event.keyCode, event.modifierFlags) else { return } // Keep recording; the hint says what is needed.
        finish()
        switch Self.decide(shortcut, for: key, current: model.hotkeys.shortcuts, reserved: model.hotkeys.reserved()) {
        case .unchanged:
            break
        case .reserved:
            message = Self.reservedMessage(shortcut, bindings: model.config.config.bindings, notes: model.config.config.notes["main"] ?? [:])
        case .move(let owner):
            pendingMove = (shortcut, owner)
        case .save:
            model.setShortcut(key: key, shortcut: shortcut)
        }
    }

    private func finish() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        model.hotkeys.suspend(false)
    }

    enum Decision: Equatable {
        case unchanged, reserved, save
        /// Another action holds the combination; ask before moving it.
        case move(String)
    }

    /// What recording a combination for `key` does. The config's own bindings keep their keys.
    static func decide(_ shortcut: Shortcut, for key: String, current: [String: Shortcut], reserved: [Shortcut]) -> Decision {
        if current[key] == shortcut { return .unchanged }
        if reserved.contains(shortcut) { return .reserved }
        if let owner = current.filter({ $0.value == shortcut && $0.key != key }).map(\.key).min() { return .move(owner) }
        return .save
    }
}

/// The names of the actions shortcuts can run, as the Shortcuts page and its questions show them.
enum ShortcutTitles {
    /// The workspace of an action such as "workspace.go.3".
    static func workspace(_ key: String, _ prefix: String) -> String? {
        key.hasPrefix(prefix) && key.count > prefix.count ? String(key.dropFirst(prefix.count)) : nil
    }

    static func title(for key: String, unified: Bool = false) -> String {
        if key == "panel" { return tr("Open the panel", "打开面板") }
        if key.hasPrefix("workspace.go.") { return L.goToWorkspace(String(key.dropFirst("workspace.go.".count))) }
        if key.hasPrefix("workspace.move.") {
            let name = String(key.dropFirst("workspace.move.".count))
            return tr("Move window to workspace \(name)", "把窗口移到工作区 \(name)")
        }
        return ModeAction.bindable.first { $0.key == key }?.title(unified: unified) ?? key
    }
}
