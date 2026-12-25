import AppKit
import ApplicationServices

// What an app says through Accessibility when another tab of a window comes to the front.
// The same program is the app with the tabs (`target`) and the one that presses (`probe`). Only on a hosted Mac.

setvbuf(stdout, nil, _IOLBF, 0)
let out = FileHandle.standardOutput
func say(_ text: String) { print(text) }

func rows(_ pid: pid_t) -> [(id: UInt32, on: Bool, frame: CGRect, alpha: Double)] {
    (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { row in
        guard row[kCGWindowOwnerPID as String] as? Int32 == pid, row[kCGWindowLayer as String] as? Int == 0,
              let id = row[kCGWindowNumber as String] as? UInt32, let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return (id, row[kCGWindowIsOnscreen as String] as? Bool == true, frame, row[kCGWindowAlpha as String] as? Double ?? -1)
    }.sorted { $0.id < $1.id }
}
func spaces() -> Set<UInt32> { Set((NSWindow.windowNumbers(options: [.allApplications, .allSpaces]) ?? []).map(\.uint32Value)) }
func get(_ element: AXUIElement, _ key: String) -> AnyObject? { var value: AnyObject?; AXUIElementCopyAttributeValue(element, key as CFString, &value); return value }
func title(_ element: AXUIElement) -> String { get(element, kAXTitleAttribute) as? String ?? "?" }
func short(_ frame: CGRect) -> String { "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" }
func state(_ pid: pid_t) -> String {
    let all = spaces(), app = AXUIElementCreateApplication(pid)
    let windows = rows(pid).map { "\($0.id)\($0.on ? "*" : "")\(all.contains($0.id) ? "s" : "") \(short($0.frame)) a\($0.alpha)" }.joined(separator: " | ")
    let ax = (get(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map { window in
        let tabs = (get(window, kAXChildrenAttribute) as? [AXUIElement] ?? []).filter { get($0, kAXRoleAttribute) as? String == "AXTabGroup" }
        return "\(title(window)) tabs \(tabs.map { (get($0, kAXTabsAttribute) as? [AnyObject])?.count ?? -1 })"
    }
    let focused = get(app, kAXFocusedWindowAttribute).map { title($0 as! AXUIElement) } ?? "none"
    return "server: \(windows) || ax: \(ax) focused \(focused)"
}
func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }

if CommandLine.arguments.contains("--target") || Bundle.main.object(forInfoDictionaryKey: "TabTarget") != nil {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    var windows: [NSWindow] = []
    func make(_ name: String, _ x: CGFloat, released: Bool) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: x, y: 300, width: 500, height: 400), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = name
        window.isReleasedWhenClosed = false
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "one"
        windows.append(window)
        return window
    }
    DispatchQueue.main.async {
        let first = make("tab1", 100, released: false)
        first.makeKeyAndOrderFront(nil)
        for name in ["tab2", "tab3", "tab4", "tab5"] {
            let tab = make(name, 100, released: false)
            first.addTabbedWindow(tab, ordered: .above)
            tab.makeKeyAndOrderFront(nil)
        }
        let other = NSWindow(contentRect: NSRect(x: 700, y: 300, width: 300, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        other.title = "alone"; other.isReleasedWhenClosed = false; other.tabbingMode = .disallowed
        windows.append(other)
        other.orderFront(nil)
        app.activate(ignoringOtherApps: true)
        windows[4].makeKeyAndOrderFront(nil)
    }
    signal(SIGUSR1, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    source.setEventHandler { // The app itself changes to the first tab
        guard let first = app.keyWindow?.tabbedWindows?.first else { return }
        app.keyWindow?.tabGroup?.selectedWindow = first
        first.makeKeyAndOrderFront(nil)
    }
    source.resume()
    app.run()
}

var began = Date()
let heard: AXObserverCallback = { _, element, notice, context in
    var id: AnyObject?
    AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &id)
    say("  \(Int(Date().timeIntervalSince(began) * 1000)) ms: \(context == nil ? "app" : "window") says \(notice) about \(id as? String ?? "?")")
}
func press(_ key: CGKeyCode, _ flags: CGEventFlags) {
    for isDown in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)!
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}
func play(_ name: String, _ pid: pid_t) {
    say("## \(name)")
    let app = AXUIElementCreateApplication(pid)
    var observer: AXObserver?
    AXObserverCreate(pid, heard, &observer)
    guard let observer else { return say("no observer") }
    for notice in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXFocusedUIElementChangedNotification] {
        say("app \(notice): \(AXObserverAddNotification(observer, app, notice as CFString, nil).rawValue)")
    }
    for window in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        for notice in [kAXUIElementDestroyedNotification, kAXMovedNotification, kAXResizedNotification] {
            _ = AXObserverAddNotification(observer, window, notice as CFString, UnsafeMutableRawPointer(bitPattern: 1))
        }
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .commonModes)
    say("before: \(state(pid))")
    let isTarget = name.hasSuffix("target")
    let ways: [(String, () -> Void)] = (isTarget ? [("the app changes to its first tab", { kill(pid, SIGUSR1) })] : []) + [
        ("Ctrl-Tab", { press(48, .maskControl) }), ("Ctrl-Tab again", { press(48, .maskControl) }), ("Ctrl-Shift-Tab", { press(48, [.maskControl, .maskShift]) }),
    ] + (isTarget ? [("the app changes to its first tab once more", { kill(pid, SIGUSR1) })] : [])
    for (what, act) in ways {
        say("\(what):")
        began = Date()
        act()
        wait(1.5)
        say("  then: \(state(pid))")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let log = "/tmp/tabs/result.txt"
freopen(log, "w", stdout); setvbuf(stdout, nil, _IOLBF, 0)
say("\(ProcessInfo.processInfo.operatingSystemVersionString), allowed \(AXIsProcessTrusted())")
for id in ["com.workspacemenu.lab.tabs.target", "com.apple.TextEdit", "com.apple.finder", "com.apple.Terminal"] {
    guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { say("\(id) isn't running"); continue }
    running.activate(options: .activateIgnoringOtherApps)
    wait(1.5)
    if id == "com.apple.finder" || id == "com.apple.Terminal" { // Two more tabs, as a person makes them
        let count = 3
        for _ in 1 ..< count {
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 17, keyDown: isDown)!
                event.flags = .maskCommand
                event.post(tap: .cghidEventTap)
            }
            wait(1.5)
        }
    }
    play(id, running.processIdentifier)
}
say("# done")
exit(0)
