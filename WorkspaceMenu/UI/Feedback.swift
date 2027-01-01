import AppKit

/// The one feedback channel (spec §6, P4). Every change reports one line here:
/// - with the Panel open, the line shows in the Panel's feedback row;
/// - else, with the main window key, in its status bar;
/// - else in the Hud, without Undo or follow-ups, and only when the heads-up is on or the message is an error.
/// Nothing ever opens a window to show a message.
@MainActor
final class FeedbackCenter: ObservableObject {
    enum Kind: Equatable { case info, success, warning, error }
    enum Surface: Equatable { case panel, window, none }
    /// A key and what it does, drawn as a key cap and a word after the text: "⌥T Return".
    struct KeyAction: Equatable {
        var key: String
        var label: String
    }

    struct Message: Identifiable {
        let id = UUID()
        var text: String
        var symbol: String
        var kind: Kind
        /// Reverts the change. Shown as an Undo button and run by ⌘Z.
        var undo: (() -> Void)?
        /// At most two extra buttons, such as "Windows like this one".
        var followUps: [(String, () -> Void)]
        /// Where "Details" leads, usually a Health row.
        var details: AppAction?
        var duration: TimeInterval
        /// What Undo reports instead of "Undone", for example that open windows stay as they are.
        var undoMessage: String?
        /// The app's icon, shown instead of the symbol.
        var icon: NSImage? = nil
        var keyAction: KeyAction? = nil
    }

    /// The heads-up preference (General › Heads-up).
    static let hudKey = "workspaceMenu.hud"

    @Published private(set) var current: Message?
    /// Pauses the timer while the pointer is over the message.
    @Published var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            hovering ? pauseTimer() : resumeTimer()
        }
    }

    /// Where a message would show right now. The app sets it from the Panel and the main window.
    var surface: () -> Surface = { .none }
    var hudEnabled: () -> Bool = { UserDefaults.standard.object(forKey: FeedbackCenter.hudKey) as? Bool ?? true }
    /// Shows a heads-up. Injectable for tests.
    var hud: (_ text: String, _ symbol: String, _ failed: Bool) -> Void = { text, symbol, failed in
        #if !TESTING // Tests draw nothing on the screen
        Hud.shared.show(text, symbol: symbol, failed: failed)
        #endif
    }
    /// A heads-up with the app's icon or a key cap. Injectable for tests.
    var hudWithKey: (_ text: String, _ symbol: String, _ icon: NSImage?, _ key: KeyAction?, _ duration: TimeInterval?) -> Void = {
        #if TESTING
        _ = ($0, $1, $2, $3, $4)
        #else
        Hud.shared.show($0, symbol: $1, icon: $2, key: $3, duration: $4)
        #endif
    }

    private var timer: DispatchWorkItem?
    private var deadline: Date?
    private var remaining: TimeInterval?

    var canUndo: Bool { current?.undo != nil }

    /// How long a message stays: 6 s, 8 s with Undo, 10 s with follow-ups.
    static func duration(undo: Bool, followUps: Bool) -> TimeInterval {
        followUps ? 10 : undo ? 8 : 6
    }

    static func symbol(for kind: Kind) -> String {
        switch kind {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        }
    }

    /// Reports one change. Returns the message when it is shown with its buttons, or nil when it went to the
    /// Hud or was dropped.
    @discardableResult
    func post(_ text: String, symbol: String? = nil, kind: Kind = .info, undo: (() -> Void)? = nil,
              followUps: [(String, () -> Void)] = [], details: AppAction? = nil, duration: TimeInterval? = nil,
              undoMessage: String? = nil, icon: NSImage? = nil, keyAction: KeyAction? = nil,
              hudDuration: TimeInterval? = nil) -> Message? {
        guard !text.isEmpty else { return nil }
        let symbol = symbol ?? Self.symbol(for: kind)
        if surface() == .none {
            // The Hud never shows Undo and never captures ⌘Z, so a message there drops its buttons.
            clear()
            if hudEnabled() || kind == .error {
                if icon != nil || keyAction != nil || hudDuration != nil { hudWithKey(text, symbol, icon, keyAction, hudDuration) }
                else { hud(text, symbol, kind == .error || kind == .warning) }
            }
            return nil
        }
        let message = Message(text: text, symbol: symbol, kind: kind, undo: undo, followUps: Array(followUps.prefix(2)),
                              details: details,
                              duration: duration ?? Self.duration(undo: undo != nil, followUps: !followUps.isEmpty),
                              undoMessage: undoMessage, icon: icon, keyAction: keyAction)
        current = message
        remaining = message.duration
        if !hovering { resumeTimer() }
        return message
    }

    /// Runs the current message's Undo and reports it. Returns false when there is nothing to undo.
    @discardableResult
    func performUndo() -> Bool {
        guard let message = current, let undo = message.undo else { return false }
        clear()
        undo()
        // An Undo that failed reports why itself; "Undone" would hide it.
        if current == nil { post(message.undoMessage ?? L.undone, symbol: "arrow.uturn.backward", kind: .info) }
        return true
    }

    /// Runs one of the current message's follow-ups and clears the message.
    func performFollowUp(_ index: Int) {
        guard let message = current, message.followUps.indices.contains(index) else { return }
        clear()
        message.followUps[index].1()
    }

    func clear() {
        timer?.cancel()
        timer = nil
        deadline = nil
        remaining = nil
        current = nil
    }

    private func pauseTimer() {
        guard let deadline else { return }
        remaining = max(0, deadline.timeIntervalSinceNow)
        timer?.cancel()
        timer = nil
        self.deadline = nil
    }

    private func resumeTimer() {
        guard let message = current else { return }
        // After a hover, leave a moment to read the rest.
        let delay = max(remaining ?? message.duration, 1.5)
        timer?.cancel()
        let id = message.id
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.current?.id == id else { return }
                self.clear()
            }
        }
        timer = work
        deadline = Date().addingTimeInterval(delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
