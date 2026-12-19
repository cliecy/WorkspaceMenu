import AppKit
import ApplicationServices

// Built-in mouse side-button workspace switching using a native macOS CGEventTap.
// Works with any 5-button mouse out of the box — no Karabiner-Elements, VID/PID rules, or helper scripts.
//
// - Button 3 (Back)    -> Previous occupied workspace on the display under the pointer (in `.workspaces` mode)
// - Button 4 (Forward) -> Next occupied workspace on the display under the pointer (in `.workspaces` / `.forwardOnly`)
// - Button 2 (Middle)  -> Never intercepted
// - Hold ⌘ while clicking -> Passes straight through to apps as normal Back / Forward
// - While tiling is paused or offline -> Passes straight through untouched

enum MouseSideButtonsMode: String, CaseIterable, Codable, Sendable {
    case workspaces
    case forwardOnly
    case off

    var title: String {
        switch self {
        case .workspaces: return tr("Switch workspaces", "切换工作区")
        case .forwardOnly: return tr("Forward only", "仅前进键")
        case .off: return tr("Off", "关闭")
        }
    }

    var summary: String {
        switch self {
        case .workspaces:
            return tr("Back and Forward step through occupied workspaces on the display under your pointer. Hold ⌘ while clicking to pass through to apps; passes through automatically when tiling is paused.",
                      "鼠标后退/前进侧键切换指针所在屏幕上有窗口的工作区。点击时按住 ⌘ 可透传给应用（浏览器前进/后退）；暂停平铺时自动恢复默认。")
        case .forwardOnly:
            return tr("Forward cycles occupied workspaces on the display under your pointer; Back stays normal browser/app Back. Hold ⌘ to pass through; passes through when paused.",
                      "鼠标前进侧键循环切换指针所在屏幕上有窗口的工作区，后退键保留为应用默认后退。按住 ⌘ 可透传；暂停平铺时自动恢复默认。")
        case .off:
            return tr("Side buttons stay normal Back and Forward in every app.",
                      "鼠标侧键保持所有应用的默认前进/后退行为。")
        }
    }

    var symbol: String {
        switch self {
        case .workspaces: return "computermouse.fill"
        case .forwardOnly: return "computermouse"
        case .off: return "nosign"
        }
    }
}

enum MouseSideButtonAction: Equatable, Sendable {
    case previous
    case next
}

/// Pure decision logic for mouse side-button interception, testable without hardware events.
enum MouseSideButtons {
    /// CoreGraphics button numbers on macOS (`CGEventField.mouseEventButtonNumber`):
    /// 0 = left, 1 = right, 2 = middle, 3 = Back side button, 4 = Forward side button.
    static let backButton: Int64 = 3
    static let forwardButton: Int64 = 4

    static func action(
        buttonNumber: Int64,
        mode: MouseSideButtonsMode,
        modifiers: CGEventFlags,
        enabled: Bool
    ) -> MouseSideButtonAction? {
        guard enabled, mode != .off, !modifiers.contains(.maskCommand) else { return nil }
        switch buttonNumber {
        case backButton:
            return mode == .workspaces ? .previous : nil
        case forwardButton:
            return .next
        default:
            return nil
        }
    }
}

/// Listens globally for mouse side buttons via a lightweight main-runloop CGEventTap.
/// Stops completely (zero overhead, zero hook) when `mode == .off` or Accessibility is missing.
@MainActor
final class MouseButtonsController {
    var resolveTarget: @MainActor (MouseSideButtonAction, CGPoint) -> String? = { _, _ in nil }
    var onSelect: @MainActor (String) -> Void = { _ in }
    var onStateChange: @MainActor () -> Void = {}

    private(set) var mode: MouseSideButtonsMode = .workspaces
    private(set) var canIntercept = false
    private(set) var isRunning = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var suppressedButtons: Set<Int64> = []

    /// Keeps the tap aligned with the user's mode, Accessibility permission, and live engine state.
    func sync(mode: MouseSideButtonsMode, canIntercept: Bool, axTrusted: Bool = AXIsProcessTrusted()) {
        self.mode = mode
        self.canIntercept = canIntercept
        if mode == .off || !axTrusted {
            stop()
            return
        }
        if tap == nil {
            start()
        } else if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func stop() {
        let wasRunning = isRunning
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        suppressedButtons.removeAll()
        isRunning = false
        if wasRunning { onStateChange() }
    }

    private func start() {
        let mask: CGEventMask =
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<MouseButtonsController>.fromOpaque(userInfo).takeUnretainedValue()
            return MainActor.assumeIsolated {
                controller.handle(type: type, event: event)
            }
        }

        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) else {
            let wasRunning = isRunning
            isRunning = false
            if wasRunning { onStateChange() }
            return
        }

        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        tap = created
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        isRunning = true
        onStateChange()
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            suppressedButtons.removeAll()
            return Unmanaged.passUnretained(event)
        }

        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .otherMouseDown:
            if let action = MouseSideButtons.action(
                buttonNumber: button,
                mode: mode,
                modifiers: event.flags,
                enabled: canIntercept
            ), let target = resolveTarget(action, event.location) {
                suppressedButtons.insert(button)
                // Dispatch asynchronously so the event tap returns immediately and never stalls input.
                DispatchQueue.main.async { [weak self] in
                    self?.onSelect(target)
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        case .otherMouseDragged:
            return suppressedButtons.contains(button) ? nil : Unmanaged.passUnretained(event)
        case .otherMouseUp:
            if suppressedButtons.remove(button) != nil { return nil }
            return Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
