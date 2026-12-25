import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Settings › Shortcuts › Trackpad: a row for every gesture, with the same list of actions as the mouse buttons.
struct TrackpadCard: View {
    @ObservedObject var model: AppModel
    /// The gesture whose list is open.
    @State private var open: TrackpadGesture?
    /// Those that macOS uses too.
    @State private var shared: [TrackpadGesture: TrackpadSettings.Use] = [:]
    @State private var escape: Any?
    @FocusState private var focused: TrackpadGesture?
    private let used: ([TrackpadGesture]) -> [TrackpadGesture: TrackpadSettings.Use]

    /// `used`: those of these gestures that macOS uses too.
    init(model: AppModel, open: TrackpadGesture? = nil, used: @escaping ([TrackpadGesture]) -> [TrackpadGesture: TrackpadSettings.Use] = { TrackpadSettings.used($0) }) {
        self.model = model
        self.used = used
        _open = State(initialValue: open)
    }

    var body: some View {
        let catalogue = model.catalogue
        let bindings = model.trackpadBindings
        let gestures = bindings.gestures
        let names = MouseButtonsCard.width(gestures.map(\.title))
        DSCard(header: ShortcutSheet.Kind.trackpad.title, badge: .app) {
            if model.axTrusted {
                DSButton(model.recordingGesture ? L.cancel : tr("Add a gesture…", "添加手势…")) { model.recordingGesture ? endCapture() : startCapture() }
            }
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                DSSegmented(
                    selection: Binding(get: { model.trackpadMode }, set: { open = nil; model.setTrackpadMode($0) }),
                    options: TrackpadMode.allCases.map { ($0, $0.title, $0.symbol) }
                )
                if model.recordingGesture, !model.trackpadRefused {
                    Text(tr("Swipe or tap with three or four fingers, with ⌃, ⌥ or ⇧ held if you like.",
                            "请用三指或四指轻扫或轻点，也可以同时按住 ⌃、⌥ 或 ⇧。"))
                        .dsBody().fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(gestures, id: \.self) { row($0, bindings[$0], names, gestures.contains { !$0.isUsual }, catalogue) }
                }
                if !shared.isEmpty {
                    DSButton(tr("Trackpad settings of macOS…", "macOS 触控板设置…")) {
                        if let pane = TrackpadSettings.pane { model.perform(.openURL(pane)) }
                    }
                }
                if bindings.hasActions && !model.axTrusted {
                    DSBanner(status: .warn,
                             title: model.accessProblem == .notAllowed
                                 ? tr("Allow \(L.permission) so WorkspaceMenu can recognize trackpad gestures.",
                                      "请先授予\(L.permission)权限，WorkspaceMenu 才能识别触控板手势。")
                                 : L.accessSentence(model.accessProblem),
                             primary: (model.accessFix.title, { model.perform(model.accessFix.action) }))
                } else if model.trackpadRefused {
                    DSBanner(status: .warn, title: TrackpadCard.refused, primary: (TrackpadCard.listeningTitle, {
                        if let pane = TrackpadSettings.listening { model.perform(.openURL(pane)) }
                    }))
                }
            }
        }
        .onAppear(perform: look)
        .onChange(of: model.trackpadBindings) { _, _ in look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
        .onDisappear(perform: endCapture)
        .onOtherRecorder(Self.recorder, endCapture)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in endCapture() }
    }

    @ViewBuilder
    private func row(_ gesture: TrackpadGesture, _ action: MouseButtonAction, _ names: CGFloat, _ hasAdded: Bool, _ catalogue: ShortcutCatalogue) -> some View {
        let place = ActionPlace.trackpad(gesture)
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Text(gesture.title).dsBody().lineLimit(1).frame(width: names, alignment: .leading).accessibilityLabel(gesture.spoken)
                ActionButton(name: gesture.spoken, isNothing: action == .passThrough,
                             label: MouseButtonsCard.label(action, place, catalogue, isLoading: model.config.state == .loading), isOpen: open == gesture) {
                    withDSAnimation(DS.Motion.reveal) { open = open == gesture ? nil : gesture }
                }
                .focused($focused, equals: gesture)
                if hasAdded {
                    // Also in the rows that can't be removed, so that they stay in line
                    DSIconButton(symbol: "xmark.circle", help: tr("Remove \(gesture.spoken)", "移除\(gesture.spoken)")) {
                        if open == gesture { open = nil }
                        model.removeGesture(gesture)
                    }
                    .opacity(gesture.isUsual ? 0 : 1).disabled(gesture.isUsual).accessibilityHidden(gesture.isUsual)
                }
            }
            ForEach(notes(gesture, action, catalogue), id: \.self) { ActionNote(text: $0).padding(.leading, names + DS.Space.s) }
            if open == gesture {
                MouseActionList(model: model, place: place, current: action, catalogue: catalogue) { action in
                    if let action { model.setGesture(gesture, action) }
                    open = nil
                    focused = gesture
                }
                .id(gesture)
            }
        }
    }

    nonisolated static var refused: String {
        tr("macOS doesn't let WorkspaceMenu notice trackpad gestures. Turn it on under Input Monitoring.",
           "macOS 不让 WorkspaceMenu 识别触控板手势，请在「输入监控」里打开。")
    }
    nonisolated static var listeningTitle: String { tr("Open Input Monitoring", "打开「输入监控」") }

    static func note(_ use: TrackpadSettings.Use) -> String {
        switch use {
        case .shared: return tr("macOS uses this gesture too", "macOS 也在用这个手势")
        case .drag: return tr("Does nothing while three finger drag is on in macOS", "macOS 开着三指拖移时，这个手势不起作用")
        }
    }

    /// What else happens with it.
    private func notes(_ gesture: TrackpadGesture, _ action: MouseButtonAction, _ catalogue: ShortcutCatalogue) -> [String] {
        [shared[gesture].map(Self.note), catalogue.note(action)].compactMap { $0 }
    }

    private func look() {
        let bindings = model.trackpadBindings
        shared = used(bindings.gestures.filter { bindings[$0] != .passThrough })
    }

    private static let recorder = "gesture"

    private func startCapture() {
        Recorders.began(Self.recorder)
        open = nil
        model.gestureMade = { gesture in
            endCapture()
            model.addGesture(gesture)
            open = gesture
        }
        model.recordingGesture = true
        // Only in WorkspaceMenu's own window, and only Escape
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            MainActor.assumeIsolated { endCapture() }
            return nil
        }
    }

    private func endCapture() {
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        if model.recordingGesture {
            model.recordingGesture = false
            model.gestureMade = { _ in }
        }
    }
}
