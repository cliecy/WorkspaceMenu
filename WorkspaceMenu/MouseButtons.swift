import AppKit
import ApplicationServices

// Built-in mouse buttons using a native macOS CGEventTap.
// Works with any 5-button mouse out of the box — no Karabiner-Elements, VID/PID rules, or helper scripts.
//
// Back (button 3), Forward (button 4) and Middle (button 2) each run one action: keep the normal click,
// the previous/next workspace on the display under the pointer, the last used workspace on any display, or any
// WorkspaceMenu shortcut action.
// The presets set all three at once; Custom keeps the user's own choice.
// - Hold ⌘ while clicking -> Passes straight through to apps
// - While tiling is paused or offline -> Passes straight through untouched

enum MouseSideButtonsMode: String, CaseIterable, Codable, Sendable {
    case workspaces
    case forwardOnly
    case custom
    case off

    var title: String {
        switch self {
        case .workspaces: return tr("Switch workspaces", "切换工作区")
        case .forwardOnly: return tr("Forward only", "仅前进键")
        case .custom: return tr("Custom", "自定义")
        case .off: return tr("Off", "关闭")
        }
    }

    var summary: String {
        switch self {
        case .workspaces:
            return tr("Back and Forward cycle on the display under the pointer. Hold ⌘ to pass clicks through. Pausing tiling also restores normal clicks.",
                      "后退和前进侧键在指针所在屏幕上循环切换。按住 ⌘ 或暂停平铺时，侧键交给应用。")
        case .forwardOnly:
            return tr("Forward cycles on the display under the pointer. Back keeps its normal action. Hold ⌘ or pause tiling to pass Forward through.",
                      "前进侧键在指针所在屏幕上循环切换，后退键保留原功能。按住 ⌘ 或暂停平铺时，前进键交给应用。")
        case .custom:
            return tr("Each button does what you pick below. Hold ⌘ or pause tiling to pass clicks through.",
                      "每个按键执行下方选择的操作。按住 ⌘ 或暂停平铺时，按键交给应用。")
        case .off:
            return tr("Side buttons stay normal Back and Forward in every app.",
                      "鼠标侧键保持所有应用的默认前进/后退行为。")
        }
    }

    var symbol: String {
        switch self {
        case .workspaces: return "computermouse.fill"
        case .forwardOnly: return "computermouse"
        case .custom: return "slider.horizontal.3"
        case .off: return "nosign"
        }
    }
}

enum MouseSideButtonAction: Equatable, Sendable {
    case previous
    case next
}

/// The mouse buttons WorkspaceMenu can take over.
enum MouseButton: String, CaseIterable, Codable, Sendable {
    case back, forward, middle

    /// CoreGraphics button number (`CGEventField.mouseEventButtonNumber`).
    var number: Int64 {
        switch self {
        case .back: return MouseSideButtons.backButton
        case .forward: return MouseSideButtons.forwardButton
        case .middle: return MouseSideButtons.middleButton
        }
    }

    init?(number: Int64) {
        guard let button = Self.allCases.first(where: { $0.number == number }) else { return nil }
        self = button
    }

    var title: String {
        switch self {
        case .back: return tr("Back button", "侧后键")
        case .forward: return tr("Forward button", "侧前键")
        case .middle: return tr("Middle button", "中键")
        }
    }
}

/// What one mouse button does. Stored as a string: `pass`, `previous`, `next`, `hold-shortcuts` (versions before 2.0
/// don't know it and keep the normal click), `last-workspace` (the same for versions up to 2.0.3), or
/// `key:<shortcut action>`
/// where the action is any key the keyboard shortcuts use (`panel`, a window behaviour or layout action).
enum MouseButtonAction: Hashable, Sendable {
    case passThrough
    case previousWorkspace
    case nextWorkspace
    /// The workspace you were just on, on any display: `workspace-back-and-forth`.
    case lastWorkspace
    /// Shows the shortcuts while the button is down.
    case holdShortcuts
    case shortcut(String)

    init?(rawValue: String) {
        switch rawValue {
        case "pass": self = .passThrough
        case "previous": self = .previousWorkspace
        case "next": self = .nextWorkspace
        case "last-workspace": self = .lastWorkspace
        case "hold-shortcuts": self = .holdShortcuts
        default:
            guard rawValue.hasPrefix("key:"), rawValue.count > 4 else { return nil }
            self = .shortcut(String(rawValue.dropFirst(4)))
        }
    }

    var rawValue: String {
        switch self {
        case .passThrough: return "pass"
        case .previousWorkspace: return "previous"
        case .nextWorkspace: return "next"
        case .lastWorkspace: return "last-workspace"
        case .holdShortcuts: return "hold-shortcuts"
        case .shortcut(let key): return "key:\(key)"
        }
    }

    var title: String { title(unified: false) }

    func title(unified: Bool) -> String {
        switch self {
        case .passThrough: return tr("Normal click", "保持原功能")
        case .previousWorkspace: return L.previousWorkspace
        case .nextWorkspace: return L.nextWorkspace
        case .lastWorkspace: return L.lastWorkspace
        case .holdShortcuts: return tr("Show shortcuts while held", "按住显示快捷键")
        case .shortcut(let key): return ShortcutTitles.title(for: key, unified: unified)
        }
    }

    /// The actions offered for a button, in menu order. Window behaviour and layout actions need built-in tiling.
    static func choices(integrated: Bool) -> [MouseButtonAction] {
        let base: [MouseButtonAction] = [.passThrough, .previousWorkspace, .nextWorkspace, .lastWorkspace, .shortcut("panel"), .holdShortcuts]
        guard integrated else { return base }
        return base + ModeAction.bindable.map { .shortcut($0.key) }
    }

    /// The choices a button's menu lists. With Keep layout, former behaviour actions do the same as another choice
    /// under the same name, so one is listed only while the button still has it.
    static func menu(integrated: Bool, unified: Bool, current: MouseButtonAction) -> [MouseButtonAction] {
        let former = unified ? ShortcutsPage.formerModeActions.map { MouseButtonAction.shortcut($0.key) } : []
        return choices(integrated: integrated).filter { $0 == current || !former.contains($0) }
    }

    /// Whether this action can run now. A window behaviour or layout action kept from built-in tiling does
    /// nothing with a separate AeroSpace, so its click goes to the app instead of being swallowed.
    func isAvailable(integrated: Bool) -> Bool {
        Self.choices(integrated: integrated).contains(self)
    }
}

/// What the Back, Forward and Middle buttons do.
struct MouseButtonBindings: Equatable, Codable, Sendable {
    var back: MouseButtonAction = .passThrough
    var forward: MouseButtonAction = .passThrough
    var middle: MouseButtonAction = .passThrough

    static let workspaces = MouseButtonBindings(back: .previousWorkspace, forward: .nextWorkspace)
    static let forwardOnly = MouseButtonBindings(forward: .nextWorkspace)
    static let off = MouseButtonBindings()

    subscript(button: MouseButton) -> MouseButtonAction {
        get {
            switch button {
            case .back: return back
            case .forward: return forward
            case .middle: return middle
            }
        }
        set {
            switch button {
            case .back: back = newValue
            case .forward: forward = newValue
            case .middle: middle = newValue
            }
        }
    }

    var allPassThrough: Bool { MouseButton.allCases.allSatisfy { self[$0] == .passThrough } }

    /// What the buttons do with this engine: actions it can't run keep their normal click.
    func usable(integrated: Bool) -> MouseButtonBindings {
        var result = self
        for button in MouseButton.allCases where !self[button].isAvailable(integrated: integrated) {
            result[button] = .passThrough
        }
        return result
    }

    /// The bindings a preset stands for, or nil for Custom.
    static func preset(_ mode: MouseSideButtonsMode) -> MouseButtonBindings? {
        switch mode {
        case .workspaces: return .workspaces
        case .forwardOnly: return .forwardOnly
        case .off: return .off
        case .custom: return nil
        }
    }

    /// The preset these bindings equal, or `.custom`.
    var mode: MouseSideButtonsMode {
        [.workspaces, .forwardOnly, .off].first { Self.preset($0) == self } ?? .custom
    }

    init(back: MouseButtonAction = .passThrough, forward: MouseButtonAction = .passThrough,
         middle: MouseButtonAction = .passThrough) {
        self.back = back
        self.forward = forward
        self.middle = middle
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.singleValueContainer().decode([String: String].self)
        for button in MouseButton.allCases {
            // Unknown values (a removed action, a typo, a newer version) keep the normal click.
            let action = values[button.rawValue].flatMap(MouseButtonAction.init(rawValue:))
            self[button] = action.flatMap { $0.isAvailable(integrated: true) ? $0 : nil } ?? .passThrough
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: MouseButton.allCases.map { ($0.rawValue, self[$0].rawValue) }))
    }

    /// "Back: Previous workspace · Forward: Next workspace", leaving out buttons that keep their normal click.
    func summary(unified: Bool) -> String {
        let parts = MouseButton.allCases.filter { self[$0] != .passThrough }.map { tr("\($0.title): \(self[$0].title(unified: unified))", "\($0.title)：\(self[$0].title(unified: unified))") }
        return parts.isEmpty ? tr("All buttons keep their normal click", "所有按键保持原功能")
                             : parts.joined(separator: " · ")
    }
}

/// Pure decision logic for mouse side-button interception, testable without hardware events.
enum MouseSideButtons {
    /// CoreGraphics button numbers on macOS (`CGEventField.mouseEventButtonNumber`):
    /// 0 = left, 1 = right, 2 = middle, 3 = Back side button, 4 = Forward side button.
    static let middleButton: Int64 = 2
    static let backButton: Int64 = 3
    static let forwardButton: Int64 = 4

    /// The action a button press runs, or nil to pass the click through.
    static func action(
        buttonNumber: Int64,
        bindings: MouseButtonBindings,
        modifiers: CGEventFlags,
        enabled: Bool
    ) -> MouseButtonAction? {
        guard enabled, !modifiers.contains(.maskCommand), let button = MouseButton(number: buttonNumber) else { return nil }
        let action = bindings[button]
        return action == .passThrough ? nil : action
    }

    static func action(
        buttonNumber: Int64,
        mode: MouseSideButtonsMode,
        modifiers: CGEventFlags,
        enabled: Bool
    ) -> MouseSideButtonAction? {
        guard let bindings = MouseButtonBindings.preset(mode) else { return nil }
        switch action(buttonNumber: buttonNumber, bindings: bindings, modifiers: modifiers, enabled: enabled) {
        case .previousWorkspace: return .previous
        case .nextWorkspace: return .next
        default: return nil
        }
    }
}

/// Whether there is a workspace to go back to. The built-in engine starts with WorkspaceMenu, so its history is what
/// the snapshots showed: once the focus moved to a second workspace there always is one.
struct WorkspaceHistory {
    private var focused: String?
    private(set) var canGoBack = false

    mutating func note(_ spaces: [Workspace]) {
        guard let name = spaces.first(where: \.focus)?.name else { return }
        if let focused, focused != name { canGoBack = true }
        focused = name
    }
}

/// Gets the clicks of all apps before they do, and can hold them back.
@MainActor
protocol MouseTap: AnyObject {
    var isEnabled: Bool { get }
    func enable()
    func stop()
}

private final class SessionMouseTap: MouseTap {
    private let handler: @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?
    private var port: CFMachPort?

    /// Nil if macOS doesn't allow it.
    init?(_ handler: @escaping @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?) {
        self.handler = handler
        let mask: CGEventMask = [CGEventType.otherMouseDown, .otherMouseUp, .otherMouseDragged].reduce(0) { $0 | 1 << $1.rawValue }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<SessionMouseTap>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated { tap.handler(type, event) }
        }
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                 callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            stop()
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        enable()
    }

    var isEnabled: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    func enable() { if let port { CGEvent.tapEnable(tap: port, enable: true) } }

    func stop() {
        guard let port else { return }
        self.port = nil
        // Also ends its run loop source.
        CFMachPortInvalidate(port)
    }
}

/// Listens globally for mouse side buttons via a lightweight main-runloop CGEventTap.
/// Stops completely (zero overhead, zero hook) when `mode == .off` or Accessibility is missing.
@MainActor
final class MouseButtonsController {
    var resolveTarget: @MainActor (MouseSideButtonAction, CGPoint) -> SwitchTarget? = { _, _ in nil }
    var onSelect: @MainActor (SwitchTarget) -> Void = { _ in }
    /// Whether there is a last used workspace, and going back to it.
    var canGoBack: @MainActor () -> Bool = { false }
    var onGoBack: @MainActor () -> Void = {}
    /// Runs a shortcut action key, the same keys the keyboard shortcuts use.
    var onShortcut: @MainActor (String) -> Void = { _ in }
    /// A button set to show the shortcuts went down, or up (nil).
    var onHold: @MainActor (MouseButton?) -> Void = { _ in }
    var onStateChange: @MainActor () -> Void = {}
    /// Whether an app has just let WorkspaceMenu in.
    var confirmAccess: @MainActor () async -> Bool = { await Permission.isConfirmed() }
    /// macOS stopped the tap, and no app lets WorkspaceMenu in.
    var onAccessLost: @MainActor () -> Void = {}
    /// The time until the apps are asked again.
    var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(2)) }
    /// Replaced in tests, which must not listen to the Mac's mouse.
    var makeTap: @MainActor (@escaping @MainActor (CGEventType, CGEvent) -> Unmanaged<CGEvent>?) -> (any MouseTap)? = { SessionMouseTap($0) }

    private(set) var bindings: MouseButtonBindings = .workspaces
    private(set) var canIntercept = false
    private(set) var isRunning = false

    private var tap: (any MouseTap)?
    /// macOS stopped the tap. Without the permission, a click that comes to it holds up all input until macOS does that, and
    /// macOS can go on saying that all is well. So no tap runs before an app has answered.
    private var isInDoubt = false
    private var question: Task<Void, Never>?
    private var suppressedButtons: Set<Int64> = []
    private var holding: MouseButton?

    /// Keeps the tap aligned with the user's buttons, Accessibility permission, and live engine state.
    func sync(bindings: MouseButtonBindings, canIntercept: Bool, axTrusted: Bool = Permission.trusted) {
        self.bindings = bindings
        self.canIntercept = canIntercept
        if bindings.allPassThrough || !axTrusted {
            stop()
            return
        }
        turnOn()
    }

    func stop() {
        question?.cancel()
        question = nil
        turnOff()
    }

    private func turnOff() {
        tap?.stop()
        tap = nil
        suppressedButtons.removeAll()
        endHold()
        setRunning(false)
    }

    private func turnOn() {
        // macOS has stopped it, and the message about that is still on its way
        if tap?.isEnabled == false { isInDoubt = true }
        isInDoubt ? askApps() : run()
    }

    private func run() {
        if let tap {
            tap.enable()
        } else {
            tap = makeTap { [weak self] type, event in
                guard let self else { return Unmanaged.passUnretained(event) }
                return handle(type: type, event: event)
            }
        }
        setRunning(tap != nil)
    }

    /// Until one answers, or until `stop`, which follows if the permission is gone.
    private func askApps() {
        guard question == nil else { return }
        question = Task { @MainActor [weak self, confirmAccess, pause] in
            while !Task.isCancelled {
                let isAllowed = await confirmAccess()
                guard let self, !Task.isCancelled else { return }
                if isAllowed {
                    question = nil
                    isInDoubt = false
                    return run()
                }
                turnOff()
                onAccessLost()
                await pause()
            }
        }
    }

    private func setRunning(_ value: Bool) {
        if isRunning == value { return }
        isRunning = value
        onStateChange()
    }

    private func endHold() {
        guard holding != nil else { return }
        holding = nil
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onHold(nil) } }
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            suppressedButtons.removeAll()
            endHold()
            isInDoubt = true
            askApps()
            return Unmanaged.passUnretained(event)
        }

        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .otherMouseDown:
            let run: (@MainActor () -> Void)?
            switch MouseSideButtons.action(buttonNumber: button, bindings: bindings, modifiers: event.flags,
                                           enabled: canIntercept) {
            case .previousWorkspace?, .nextWorkspace?:
                let direction: MouseSideButtonAction = bindings[MouseButton(number: button)!] == .previousWorkspace
                    ? .previous : .next
                // With fewer than two occupied workspaces on this display, the click goes to the app.
                run = resolveTarget(direction, event.location).map { target in { [weak self] in self?.onSelect(target) } }
            case .lastWorkspace?:
                // With no workspace to go back to, the click goes to the app.
                run = canGoBack() ? onGoBack : nil
            case .shortcut(let key)?:
                run = { [weak self] in self?.onShortcut(key) }
            case .holdShortcuts?:
                let pressed = MouseButton(number: button)
                holding = pressed
                run = { [weak self] in self?.onHold(pressed) }
            case .passThrough?, nil:
                run = nil
            }
            guard let run else { return Unmanaged.passUnretained(event) }
            suppressedButtons.insert(button)
            // Dispatch asynchronously so the event tap returns immediately and never stalls input.
            DispatchQueue.main.async { MainActor.assumeIsolated { run() } }
            return nil
        case .otherMouseDragged:
            return suppressedButtons.contains(button) ? nil : Unmanaged.passUnretained(event)
        case .otherMouseUp:
            if holding?.number == button { endHold() }
            if suppressedButtons.remove(button) != nil { return nil }
            return Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
