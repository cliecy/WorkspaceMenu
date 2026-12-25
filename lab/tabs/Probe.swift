import AppKit
import ApplicationServices

// What happens to the tabs of a window when somebody presses its close button through Accessibility, as the engine's `close` does.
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
    app.run()
}

func play(_ name: String, _ pid: pid_t) {
    say("## \(name)")
    let app = AXUIElementCreateApplication(pid)
    say("before: \(state(pid))")
    func tabbed() -> AXUIElement? {
        (get(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first { window in
            (get(window, kAXChildrenAttribute) as? [AXUIElement] ?? []).contains { get($0, kAXRoleAttribute) as? String == "AXTabGroup" }
        }
    }
    guard let window = tabbed() else { return say("no window with tabs") }
    var point = CGPoint(x: 40, y: 60), size = CGSize(width: 640, height: 480)
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &point)!)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    wait(1)
    say("moved: \(state(pid))")
    for round in 1 ... 2 {
        guard let window = tabbed(), let button = get(window, kAXCloseButtonAttribute) else { return say("no close button left, round \(round)") }
        let started = Date()
        let answer = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        say("press \(round) on \(title(window)) answered \(answer.rawValue) after \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        var last = ""
        while Date().timeIntervalSince(started) < 1.5 {
            let now = state(pid)
            if now != last { say("  \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(now)"); last = now }
            usleep(3000)
        }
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
