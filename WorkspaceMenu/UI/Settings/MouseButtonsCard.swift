import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Settings › Shortcuts › Mouse buttons: a row for every button, and the list of everything it can do.
struct MouseButtonsCard: View {
    @ObservedObject var model: AppModel
    /// The click or direction whose list is open.
    @State private var open: MouseSlot?
    @StateObject private var capture = MouseCapture()
    @FocusState private var focused: MouseSlot?

    init(model: AppModel, open: MouseSlot? = nil) {
        self.model = model
        _open = State(initialValue: open)
    }

    var body: some View {
        let catalogue = model.catalogue
        let bindings = model.mouseBindings
        DSCard(header: tr("Mouse buttons", "鼠标按键"), badge: .app) {
            DSButton(capture.isOn ? L.cancel : tr("Add a button…", "添加按键…")) { capture.isOn ? endCapture() : startCapture() }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSSegmented(
                    selection: Binding(get: { model.mouseSideButtons }, set: { open = nil; model.setMouseSideButtons($0) }),
                    options: MouseSideButtonsMode.allCases.map { ($0, $0.title, $0.symbol) }
                )
                if capture.isOn {
                    Text(tr("Press the mouse button you want to use, with ⌃, ⌥ or ⇧ held if you like.",
                            "请按下要用的鼠标按键，也可以同时按住 ⌃、⌥ 或 ⇧。"))
                        .dsBody().fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(bindings.triggers, id: \.self) { rows($0, bindings, catalogue) }
                }
                Text(tr("Hold ⌘ for the normal click.", "按住 ⌘ 点击，保持原功能。")).dsCaption()
                if !model.activeMouseBindings.allPassThrough && !model.axTrusted {
                    DSBanner(status: .warn,
                             title: model.accessProblem == .notAllowed
                                 ? tr("Allow \(L.permission) so WorkspaceMenu can listen for mouse buttons.",
                                      "请先授予\(L.permission)权限，WorkspaceMenu 才能监听鼠标按键。")
                                 : L.accessSentence(model.accessProblem),
                             primary: (model.accessFix.title, { model.perform(model.accessFix.action) }))
                }
            }
        }
        .onDisappear(perform: endCapture)
        .onOtherRecorder(Self.recorder, endCapture)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in endCapture() }
    }

    // MARK: Rows

    @ViewBuilder
    private func rows(_ trigger: MouseTrigger, _ bindings: MouseButtonBindings, _ catalogue: ShortcutCatalogue) -> some View {
        let moves = bindings.hasDirections(trigger)
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Text(trigger.title).dsBody().lineLimit(1).frame(width: Self.names(bindings), alignment: .leading)
                choiceButton(MouseSlot(trigger), bindings, catalogue)
                Button {
                    if open?.trigger == trigger, open?.direction != nil { open = nil }
                    model.setMouseDirections(trigger, !moves)
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: moves ? "checkmark.square.fill" : "square").font(.system(size: DS.Icon.row))
                            .foregroundStyle(moves ? DS.text : DS.textMuted)
                        Text(L.mouseDirections).dsBody()
                    }
                    .frame(height: DS.Height.button).contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .help(tr("Hold the button and move the mouse left, down, up or right.", "按住按键，再把鼠标往左、下、上、右移。"))
                .accessibilityLabel(L.settingNow("\(trigger.title) \(L.mouseDirections)", L.onOff(moves)))
                if bindings.triggers.contains(where: { !$0.isUsual }) {
                    // Also in the rows that can't be removed, so that they stay in line
                    DSIconButton(symbol: "xmark.circle", help: tr("Remove \(trigger.title)", "移除\(trigger.title)")) {
                        if open?.trigger == trigger { open = nil }
                        model.removeMouse(trigger)
                    }
                    .opacity(trigger.isUsual ? 0 : 1).disabled(trigger.isUsual).accessibilityHidden(trigger.isUsual)
                }
            }
            if let note = catalogue.note(bindings[MouseSlot(trigger)]) { ActionNote(text: note).padding(.leading, Self.names(bindings) + DS.Space.s) }
            if open?.direction == nil { list(trigger, bindings, catalogue) }
            if moves {
                FillRowsLayout(perRow: 2, minimum: 240, spacing: DS.Space.m, rowSpacing: DS.Space.xs) {
                    ForEach(MouseDirection.allCases, id: \.self) { direction in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            HStack(spacing: DS.Space.s) {
                                Text(direction.symbol).dsBody().frame(width: 14).accessibilityHidden(true)
                                choiceButton(MouseSlot(trigger, direction), bindings, catalogue)
                            }
                            if let note = catalogue.note(bindings[MouseSlot(trigger, direction)]) { ActionNote(text: note).padding(.leading, 14 + DS.Space.s) }
                        }
                    }
                }
                .padding(.leading, DS.Space.l)
            }
            if open?.direction != nil { list(trigger, bindings, catalogue) }
        }
    }

    /// The width of the longest button name.
    private static func names(_ bindings: MouseButtonBindings) -> CGFloat { width(bindings.triggers.map(\.title)) }

    static func width(_ names: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        return ceil(names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0) + DS.Space.s
    }

    /// The open list, if it belongs to this button: right below the row it was opened from.
    @ViewBuilder
    private func list(_ trigger: MouseTrigger, _ bindings: MouseButtonBindings, _ catalogue: ShortcutCatalogue) -> some View {
        if let open, open.trigger == trigger {
            MouseActionList(model: model, place: .mouse(open), current: bindings[open], catalogue: catalogue) { action in
                if let action { model.setMouse(open, action) }
                self.open = nil
                focused = open
            }
            .id(open)
        }
    }

    /// What it does now, with its keys. A press opens the list below.
    private func choiceButton(_ slot: MouseSlot, _ bindings: MouseButtonBindings, _ catalogue: ShortcutCatalogue) -> some View {
        ActionButton(name: slot.direction.map { "\(slot.trigger.title), \($0.title)" } ?? slot.title, isNothing: bindings[slot] == .passThrough,
                     label: Self.label(bindings[slot], slot, catalogue, isLoading: model.config.state == .loading), isOpen: open == slot) {
            withDSAnimation(DS.Motion.reveal) { open = open == slot ? nil : slot }
        }
        .focused($focused, equals: slot)
    }

    /// The name and the keys on a row. Keys that are gone from the config say so.
    static func label(_ action: MouseButtonAction, _ slot: MouseSlot, _ catalogue: ShortcutCatalogue, isLoading: Bool = false)
        -> (title: String, keys: String?, isGone: Bool) {
        label(action, .mouse(slot), catalogue, isLoading: isLoading)
    }

    static func label(_ action: MouseButtonAction, _ place: ActionPlace, _ catalogue: ShortcutCatalogue, isLoading: Bool)
        -> (title: String, keys: String?, isGone: Bool) {
        guard let gone = catalogue.gone(action) else {
            return (action == .passThrough ? place.title(action) : catalogue.title(action) ?? "", catalogue.keys(action), false)
        }
        if isLoading, case .config(let chord) = action { return (chord.display, nil, false) }
        return (gone, nil, true)
    }

    // MARK: Another button

    private static let recorder = "mouse button"

    private func startCapture() {
        Recorders.began(Self.recorder)
        open = nil
        model.recordingMouse = true
        capture.start { trigger in
            endCapture()
            guard let trigger else { return }
            model.addMouse(trigger)
            open = MouseSlot(trigger)
        }
    }

    private func endCapture() {
        capture.stop()
        if model.recordingMouse { model.recordingMouse = false }
    }
}

/// What a button or a gesture does now, with its keys. Opens the list.
struct ActionButton: View {
    /// Of the button or the gesture.
    let name: String
    let isNothing: Bool
    let label: (title: String, keys: String?, isGone: Bool)
    let isOpen: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: DS.Space.s) {
                if label.isGone { Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(DS.warn) }
                Text(label.title).font(DS.Font.body).foregroundStyle(isNothing ? DS.textMuted : DS.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: DS.Space.xs)
                if let keys = label.keys { KeyHint(keys).fixedSize() }
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.textMuted)
            }
            .padding(.horizontal, DS.Space.m)
            .frame(maxWidth: .infinity).frame(height: DS.Height.button)
            .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.card))
            .dsHairline(radius: DS.Radius.control, color: isOpen ? DS.textMuted : DS.input)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([label.title, label.keys].compactMap { $0 }.joined(separator: "  "))
        .accessibilityLabel(L.settingNow(name, label.title))
    }
}

/// One quiet line below a row: what else happens with that button or gesture.
struct ActionNote: View {
    let text: String
    var body: some View { Text(text).dsCaption().fixedSize(horizontal: false, vertical: true) }
}

/// Waits for a mouse button over WorkspaceMenu's window. Meanwhile the buttons do nothing else (`AppModel.recordingMouse`).
@MainActor
final class MouseCapture: ObservableObject {
    @Published private(set) var isOn = false
    private var monitor: Any?

    /// Calls back with the button, or nil for Escape.
    func start(_ done: @escaping @MainActor (MouseTrigger?) -> Void) {
        stop()
        isOn = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .keyDown]) { event in
            let taken = MainActor.assumeIsolated {
                if event.type == .keyDown {
                    guard event.keyCode == UInt16(kVK_Escape) else { return false }
                    done(nil)
                } else if let trigger = Self.trigger(event.buttonNumber, event.modifierFlags) {
                    done(trigger)
                }
                return true
            }
            return taken ? nil : event
        }
    }

    /// ⌘ always means the normal click.
    static func trigger(_ number: Int, _ flags: NSEvent.ModifierFlags) -> MouseTrigger? {
        guard !flags.contains(.command) else { return nil }
        return MouseButton(number: Int64(number)).map { MouseTrigger(button: $0, modifiers: MouseModifiers(flags)) }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isOn { isOn = false }
    }
}

/// Everything a button can do, in the groups of the catalogue, with a search and a way to record other keys.
struct MouseActionList: View {
    @ObservedObject var model: AppModel
    let place: ActionPlace
    let current: MouseButtonAction
    let catalogue: ShortcutCatalogue
    /// Nil closes the list as it was.
    let done: (MouseButtonAction?) -> Void
    @State private var search = ""
    /// The row the arrow keys have reached. Return takes it.
    @State private var marked: MouseButtonAction?
    @StateObject private var keys = KeyCapture()
    /// The last keys were refused.
    @State private var wasGlobe = false
    @FocusState private var searching: Bool

    private static let rowHeight: CGFloat = 26

    var body: some View {
        let groups = catalogue.choices(for: place, current: current, search: search)
        let height = groups.reduce(CGFloat(0)) { $0 + Self.rowHeight * CGFloat($1.choices.count + 1) }
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                DSSearchField(text: $search, prompt: tr("Search names and keys", "搜索名称或按键"))
                    .focused($searching)
                    .onSubmit {
                        let ids = groups.flatMap(\.choices).map(\.id)
                        if let marked, ids.contains(marked) { done(marked) } else if let first = ids.first, !search.isEmpty { done(first) }
                    }
                    .onKeyPress(.downArrow) { mark(1, groups) }
                    .onKeyPress(.upArrow) { mark(-1, groups) }
                    .onChange(of: search) { marked = nil }
                DSButton(keys.isOn ? tr("Press the keys now…", "请按键…") : tr("Record keys…", "录制按键…")) { keys.isOn ? stopRecording() : record() }
                    .help(tr("Any keys, such as ⌘C, for the app in front.", "任意按键，例如 ⌘C，发给最前面的应用。"))
            }
            if keys.isOn, wasGlobe {
                ActionNote(text: tr("Shortcuts with the 🌐 key can't be passed on. Press others, or Esc.", "带 🌐 键的快捷键无法代按。请按其他按键，或按 Esc 取消。"))
            }
            if groups.isEmpty {
                Text(tr("Nothing found", "没有找到")).dsCaption().padding(.horizontal, DS.Space.m)
            } else {
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(groups) { group in
                                Text(group.title).dsSection().padding(.horizontal, DS.Space.m)
                                    .frame(height: Self.rowHeight, alignment: .bottomLeading)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(group.choices) { choice in row(choice).id(choice.id) }
                            }
                        }
                    }
                    .frame(height: min(height, 300))
                    .onChange(of: marked) { _, marked in if let marked { scroll.scrollTo(marked) } }
                }
            }
        }
        .padding(DS.Space.m)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.muted.opacity(0.5)))
        .dsHairline(radius: DS.Radius.control, color: DS.divider)
        .onAppear { searching = true }
        .onDisappear { stopRecording() }
        .onOtherRecorder(recorder) { stopRecording() }
        .onExitCommand { done(nil) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stopRecording() }
    }

    private func mark(_ step: Int, _ groups: [ShortcutCatalogue.ChoiceGroup]) -> KeyPress.Result {
        marked = Self.next(marked, from: current, by: step, in: groups.flatMap(\.choices).map(\.id))
        if let marked, let title = groups.flatMap(\.choices).first(where: { $0.id == marked })?.title {
            // The focus stays in the search field, so VoiceOver has to be told
            AccessibilityNotification.Announcement(title).post()
        }
        return .handled
    }

    /// The row above or below, beginning at what is chosen now, and not past the ends.
    static func next(_ marked: MouseButtonAction?, from current: MouseButtonAction, by step: Int, in ids: [MouseButtonAction]) -> MouseButtonAction? {
        guard let marked, let index = ids.firstIndex(of: marked) else { return ids.contains(current) ? current : ids.first }
        return ids[min(max(index + step, 0), ids.count - 1)]
    }

    private func row(_ choice: ShortcutCatalogue.Choice) -> some View {
        Button { done(choice.id) } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.text)
                    .opacity(choice.id == current ? 1 : 0).accessibilityHidden(true)
                Text(choice.title).dsBody().lineLimit(1).truncationMode(.tail)
                Spacer(minLength: DS.Space.m)
                if let keys = choice.keys { KeyHint(keys).fixedSize() }
            }
            .padding(.horizontal, DS.Space.m)
            .frame(maxWidth: .infinity).frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(choice.id == marked ? DS.hover : .clear))
        .dsHoverFill()
        .help(choice.title)
        .accessibilityLabel([choice.title, choice.keys].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(choice.id == current ? .isSelected : [])
    }

    private var recorder: String { "keys for \(place)" }

    private func record() {
        Recorders.began(recorder)
        wasGlobe = false
        model.hotkeys.suspend(true)
        keys.start { answer in
            if answer == .globe { return wasGlobe = true }
            stopRecording()
            if case .keys(let shortcut) = answer { done(catalogue.action(for: shortcut)) }
        }
    }

    private func stopRecording() {
        guard keys.isOn else { return }
        keys.stop()
        model.hotkeys.suspend(false)
    }
}

/// Records one key combination typed into WorkspaceMenu's window. Shortcuts of macOS and of the config, such as ⌃↑, rest
/// meanwhile, so that they can be recorded too; macOS brings them back by itself if another app comes to the front.
@MainActor
final class KeyCapture: ObservableObject {
    @Published private(set) var isOn = false
    private var monitor: Any?
    private var mode: UnsafeMutableRawPointer?

    enum Answer: Equatable {
        case keys(Shortcut)
        /// With 🌐, which a posted key press can't have. It would press the key alone.
        case globe
        /// Escape alone.
        case cancelled
    }

    func start(_ done: @escaping @MainActor (Answer) -> Void) {
        stop()
        isOn = true
        mode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { done(Self.answer(event.keyCode, event.modifierFlags)) }
            return nil
        }
    }

    static func answer(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Answer {
        if isGlobe(code, flags) { return .globe }
        let shortcut = Shortcut(keyCode: UInt32(code), modifiers: flags)
        return code == UInt16(kVK_Escape) && shortcut.flags.isEmpty ? .cancelled : .keys(shortcut)
    }

    /// Whether 🌐 is held. Arrows, F-keys and their neighbours always say so.
    static func isGlobe(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.function) && !KeySender.flags(Shortcut(keyCode: UInt32(code), modifiers: [])).contains(.maskSecondaryFn)
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let mode { PopSymbolicHotKeyMode(mode) }
        mode = nil
        if isOn { isOn = false }
    }
}
