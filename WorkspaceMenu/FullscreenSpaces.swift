import AppKit
#if INTEGRATED
import AppBundle
#endif

enum SwitchTarget: Hashable, Sendable {
    case workspace(String)
    case fullscreen(UInt64)
}

struct FullscreenSpace: Equatable, Sendable {
    let windowId: UInt64
    let nativeWindowId: UInt32?
    let originWorkspace: String
    var title: String
    var screen: Int
    let appName: String
    let pid: Int32
    var visible = false
    var focused = false

    var label: String { tr("\(appName) · macOS Fullscreen", "\(appName) · 系统原生全屏") }

    static func resolve(_ windows: [Self], frames: [WindowKey: CGRect], screens: [CGRect],
                        focusedID: UInt64?, panelActive: Bool, previous: UInt64?) -> [Self] {
        let focus = panelActive ? previous : focusedID
        return windows.sorted { $0.windowId < $1.windowId }.map { window in
            var result = window
            result.visible = false
            if let id = window.nativeWindowId, let frame = frames[WindowKey(pid: window.pid, id: id)] {
                var best: CGFloat = 0
                for (index, screen) in screens.enumerated() {
                    let overlap = screen.intersection(frame)
                    guard !overlap.isNull, overlap.width * overlap.height > best else { continue }
                    best = overlap.width * overlap.height
                    result.screen = index + 1
                    result.visible = true
                }
            }
            result.focused = result.visible && window.windowId == focus
            return result
        }
    }
}

struct WindowKey: Hashable {
    let pid: Int32
    let id: UInt32

    static func onScreen() -> [Self: CGRect]? {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var result = [Self: CGRect]()
        for row in list {
            guard let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  let id = row[kCGWindowNumber as String] as? UInt32,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            result[Self(pid: pid, id: id)] = frame
        }
        return result
    }
}

class DesktopWindow: NSWindow {
    var gotKeyboard: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// When our app comes to the front, AppKit brings its main window along. That would be the settings if they were used before, and they
    /// would come out from behind another app. So this one is the main window by then.
    func takeKeys() {
        makeMain()
        makeKey()
    }
    override func becomeKey() {
        super.becomeKey()
        gotKeyboard()
    }
    /// On an empty workspace the keyboard belongs to no window. ⌘Q, ⌘W and ⌘H would otherwise reach our own menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    override func keyDown(with event: NSEvent) {} // No beep
}

/// An anchor belongs to a desktop before the slide starts. Creating one during
/// the slide could attach it to the very Space we are trying to leave.
@MainActor final class DesktopSpaceAnchor {
    private var windows: [CGDirectDisplayID: DesktopWindow] = [:]
    /// Those of the other desktops of Mission Control. A window stays on the one where it was made.
    private var others: [CGDirectDisplayID: [DesktopWindow]] = [:]
    /// The displays that showed a fullscreen Space when they were last looked at.
    private var covered: Set<Int> = []
    private var pending: Task<Void, Never>?
    private var active: DesktopWindow?
    var failed: () -> Void = {}
    var gotKeyboard: () -> Void = {}

    private func display(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        active?.orderBack(nil)
        active = nil
    }

    func reset() {
        cancel()
        (Array(windows.values) + others.values.joined()).forEach { $0.orderOut(nil) }
        windows.removeAll()
        others.removeAll()
    }

    func prepare(covered: Set<Int>) {
        let screens = NSScreen.screens
        let connected = Set(screens.compactMap(display))
        for id in windows.keys where !connected.contains(id) {
            windows.removeValue(forKey: id)?.orderOut(nil)
            others.removeValue(forKey: id)?.forEach { $0.orderOut(nil) }
        }
        self.covered = covered
        for (index, screen) in screens.enumerated() {
            guard !covered.contains(index + 1), let id = display(screen), windows[id] == nil else { continue }
            windows[id] = makeWindow(on: screen)
        }
    }

    private func makeWindow(on screen: NSScreen) -> DesktopWindow {
        let rect = NSRect(x: screen.frame.midX, y: screen.frame.midY, width: 1, height: 1)
        let window = DesktopWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0
        window.level = .normal
        window.ignoresMouseEvents = true
        window.collectionBehavior = []
        window.isExcludedFromWindowsMenu = true
        window.isReleasedWhenClosed = false
        window.gotKeyboard = { [weak self] in self?.gotKeyboard() }
        window.orderBack(nil)
        return window
    }

    /// Gives the keyboard to no window, on an empty workspace. The engine brings our app to the front.
    func hold(screen: Int) -> Bool {
        let screens = NSScreen.screens
        guard screens.indices.contains(screen - 1), let id = display(screens[screen - 1]), let window = windows[id] else { return false }
        if active === window { return true } // On its way back from a fullscreen Space
        // One of another desktop would make macOS switch to that
        let all = [window] + others[id, default: []]
        let choice = Self.choose(isOnActiveSpace: all.map(\.isOnActiveSpace), isReturning: active != nil, isCovered: covered.contains(screen))
        let held: DesktopWindow
        switch choice {
            case .none: return false
            case .use(let index): held = all[index]
            case .make: held = makeWindow(on: screens[screen - 1])
        }
        windows[id] = held
        others[id] = all.filter { $0 !== held }
        held.takeKeys()
        return true
    }

    enum Choice: Equatable { case none, use(Int), make }

    /// Which window of a display takes the keyboard. While a fullscreen Space shows or slides away, a new one could end up on that.
    static func choose(isOnActiveSpace: [Bool], isReturning: Bool, isCovered: Bool) -> Choice {
        if let index = isOnActiveSpace.firstIndex(of: true) { return .use(index) }
        return isReturning || isCovered ? .none : .make
    }

    var hasKeyboard: Bool { NSApp.isActive && (windows.values.contains(where: \.isKeyWindow) || others.values.joined().contains(where: \.isKeyWindow)) }

    func returnToDesktop(screen: Int, leaving: Set<WindowKey>) {
        cancel()
        guard !leaving.isEmpty else { return }
        let screens = NSScreen.screens
        guard screens.indices.contains(screen - 1), let id = display(screens[screen - 1]),
              let window = windows[id], window.screen.flatMap(display) == id else { failed(); return }
        active = window
        window.makeKeyAndOrderFront(nil)
        #if INTEGRATED
        OwnFront.come()
        #else
        NSApp.activate()
        #endif
        pending = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled {
                    window.orderBack(nil)
                    self?.active = nil
                }
            }
            for _ in 0..<12 {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                if window.isOnActiveSpace, let live = WindowKey.onScreen(), !live.isEmpty,
                   leaving.isDisjoint(with: live.keys) { return }
            }
            self?.failed()
        }
    }
}

@MainActor final class NativeSpaces {
    let anchor = DesktopSpaceAnchor()
    private var previous: UInt64?
    private var switching: Task<Void, Never>?
    private(set) var latest: [FullscreenSpace] = []

    func cancel() {
        switching?.cancel()
        switching = nil
        anchor.cancel()
    }

    func reset() {
        cancel()
        previous = nil
        latest = []
        anchor.reset()
    }

    func install(changed: @escaping @MainActor @Sendable () -> Void) {
        #if INTEGRATED
        workspaceMenuSpacesChanged = changed
        workspaceMenuSwitchRequested = { [weak self] screen in
            self?.cancel()
            if let screen { self?.emptyDesktop(screen) }
        }
        workspaceMenuHoldDesktop = { [weak self] in self?.anchor.hold(screen: $0) ?? false }
        workspaceMenuDesktopHasKeyboard = { [weak self] in self?.anchor.hasKeyboard ?? false }
        anchor.gotKeyboard = { workspaceMenuDesktopGotKeyboard() }
        #endif
    }

    static func title(_ id: UInt64) async -> String {
        #if INTEGRATED
        return await workspaceMenuNativeTitle(id) ?? ""
        #else
        return ""
        #endif
    }

    private func resolve(_ windows: [FullscreenSpace], frames: [WindowKey: CGRect],
                         focus: UInt64? = nil, panel: Bool = false) -> [FullscreenSpace] {
        let screens = NSScreen.screens
        let top = screens.first?.frame.maxY ?? 0
        let bounds = screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY,
                                          width: $0.frame.width, height: $0.frame.height) }
        return FullscreenSpace.resolve(windows, frames: frames, screens: bounds, focusedID: focus,
                                       panelActive: panel, previous: previous)
    }

    #if INTEGRATED
    private func candidates() -> [FullscreenSpace] {
        workspaceMenuNativeSpaces().map { item in
            FullscreenSpace(windowId: item.id, nativeWindowId: item.nativeID, originWorkspace: item.origin,
                            title: "", screen: item.screen, appName: item.app, pid: item.pid)
        }
    }
    #endif

    func capture() async -> [FullscreenSpace] {
        #if INTEGRATED
        let native = candidates()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = front == ProcessInfo.processInfo.processIdentifier
        let focus = native.isEmpty || own ? nil : await workspaceMenuNativeFocus()
        guard !Task.isCancelled else { return [] }
        let current = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = native.isEmpty || own ? native : candidates()
        let frames = windows.isEmpty ? [:] : WindowKey.onScreen()
        latest = resolve(windows, frames: frames ?? [:], focus: front == current ? focus : nil,
                         panel: current == ProcessInfo.processInfo.processIdentifier && !anchor.hasKeyboard)
        previous = latest.first(where: \.focused)?.windowId
        if frames != nil && !windows.contains(where: { $0.nativeWindowId == nil }) {
            anchor.prepare(covered: Set(latest.filter(\.visible).map(\.screen)))
        }
        #endif
        return latest
    }

    func emptyDesktop(_ screen: Int) {
        #if INTEGRATED
        // Hotkeys can arrive before the host has received its first Space notification.
        let windows = candidates()
        guard !windows.isEmpty else { return }
        guard let frames = WindowKey.onScreen(), !frames.isEmpty else { anchor.failed(); return }
        let leaving = resolve(windows, frames: frames).filter { $0.visible && $0.screen == screen }.compactMap { space in
            space.nativeWindowId.map { WindowKey(pid: space.pid, id: $0) }
        }
        if leaving.isEmpty && windows.contains(where: { $0.screen == screen && $0.nativeWindowId == nil }) {
            anchor.failed()
            return
        }
        anchor.returnToDesktop(screen: screen, leaving: Set(leaving))
        #endif
    }

    func raise(_ space: FullscreenSpace, completion: @escaping (Bool) -> Void) {
        cancel()
        #if INTEGRATED
        let initialPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        switching = Task { @MainActor in
            for attempt in 0..<2 {
                if attempt > 0 && !workspaceMenuIsStillWanted(space.windowId) { return } // The user has gone on
                guard !Task.isCancelled, workspaceMenuRaiseSpace(space.windowId, pid: space.pid,
                                                                  nativeID: space.nativeWindowId) else { break }
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
                let focus = await workspaceMenuNativeFocus()
                guard !Task.isCancelled else { return }
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if pid != initialPID && pid != space.pid { return }
                if focus == space.windowId, let id = space.nativeWindowId,
                   WindowKey.onScreen()?[WindowKey(pid: space.pid, id: id)] != nil {
                    completion(true)
                    return
                }
            }
            if !Task.isCancelled { completion(false) }
        }
        #endif
    }
}

/// AX writes request a transition. Only an explicit false plus a normal
/// desktop parent permits a move. Split View can restore the next item early.
@MainActor
struct FullscreenCollection {
    enum State { case fullscreen, restoring, desktop, unknown }
    struct Result: Equatable {
        var moved = 0
        var exitedOnly = 0
        var failed = 0
        var layoutFailed = false
        var success: Bool { exitedOnly == 0 && failed == 0 && !layoutFailed }

        func message(_ name: String) -> String {
            if success {
                return tr("Brought \(moved) fullscreen windows to Workspace \(name)",
                          "已将 \(moved) 个全屏窗口退出全屏并移至工作区 \(name)")
            }
            let counts = tr("Moved \(moved), exited only \(exitedOnly), unconfirmed \(failed).",
                            "已移入 \(moved) 个，仅退出全屏 \(exitedOnly) 个，未确认 \(failed) 个。")
            return counts + (layoutFailed ? tr(" Check the desktop layout.", "请检查桌面布局。")
                                          : tr(" Check the remaining windows and retry.", "请检查剩余窗口后重试。"))
        }
    }

    let valid: () -> Bool
    let state: (UInt64) async -> State
    let requestExit: (UInt64) async -> Void
    let move: (UInt64) -> Bool
    let contains: (UInt64) -> Bool
    let finish: (Set<UInt64>) async -> Bool
    var wait: () async -> Void = { try? await Task.sleep(for: .milliseconds(75)) }
    var now: () -> ContinuousClock.Instant = { .now }
    /// How long one window may take to come back to the desktop. When its fullscreen Space isn't the one shown
    /// on its display, macOS first slides that Space in and only then animates the exit: about 3 s in all.
    static let timeout: Duration = .seconds(6)
    /// Bounds the reads when `wait` returns at once; at 75 ms per wait the timeout ends the loop first.
    static let maxReads = 120

    func run(ids: [UInt64], focused: UInt64?) async -> Result {
        var moved = Set<UInt64>()
        let order = ids.filter { $0 == focused } + ids.filter { $0 != focused }
        for id in order {
            guard valid(), !Task.isCancelled else { break }
            let deadline = now().advanced(by: Self.timeout)
            var requested = false
            var desktopReads = 0
            for _ in 0..<Self.maxReads {
                let current = await state(id)
                guard valid(), !Task.isCancelled, now() < deadline else { break }
                switch current {
                case .fullscreen:
                    if !requested {
                        requested = true
                        await requestExit(id)
                    }
                case .restoring, .desktop, .unknown: break
                }
                // Allow AX notifications and parent normalization to settle between reads.
                desktopReads = current == .desktop ? desktopReads + 1 : 0
                if desktopReads >= 3 {
                    if move(id) { moved.insert(id) }
                    break
                }
                await wait()
            }
        }
        moved = moved.filter(contains)
        var layoutFailed = false
        if !moved.isEmpty && valid() && !Task.isCancelled {
            layoutFailed = !(await finish(moved))
        }
        // A late exit may have completed after its deadline. Count it without
        // performing a belated move. Never infer a successful exit from nil AX.
        var exited = Set<UInt64>()
        for id in ids where !Task.isCancelled {
            let final = await state(id)
            if final == .desktop || final == .restoring { exited.insert(id) }
            if final != .desktop || !contains(id) { moved.remove(id) }
        }
        moved.formIntersection(exited)
        return Result(moved: moved.count, exitedOnly: exited.count - moved.count,
                      failed: ids.count - exited.count, layoutFailed: layoutFailed)
    }
}

#if INTEGRATED
extension NativeSpaces {
    func collect(name: String, screen: Int, modes: WindowModeController) async -> FullscreenCollection.Result? {
        cancel()
        guard let batch = DesktopCollection(name: name, screen: screen), !batch.windows.isEmpty else { return nil }
        let items = Dictionary(uniqueKeysWithValues: batch.windows.map { ($0.id, $0) })
        let active = await workspaceMenuNativeFocus()
        let focused = active.flatMap { items[$0]?.id } ?? latest.first(where: \.focused)?.windowId
        let collection = FullscreenCollection(valid: { batch.valid }, state: { id in
            switch await batch.state(items[id]!) {
            case .desktop: return .desktop
            case .restoring: return .restoring
            case .fullscreen: return .fullscreen
            case .unknown: return .unknown
            }
        }, requestExit: { await batch.requestExit(items[$0]!) },
           move: { batch.move(items[$0]!) }, contains: { batch.contains(items[$0]!) },
           finish: { ids in
               guard await batch.finish(), batch.valid else { return false }
               let members = ids.filter { batch.contains(items[$0]!) }
               guard !members.isEmpty else { return false }
               return await modes.finishCollection(name, ids: members, valid: { batch.valid })
           })
        return await collection.run(ids: batch.windows.map(\.id).sorted(), focused: focused)
    }
}
#endif
