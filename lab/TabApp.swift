// A test app that is told what to do on its standard input and says on its standard output what happens to its windows.
// For lab/features.py, only on hosted runners.
//   TabApp --name <name> [--windows <n>] [--tabs <n>] [--delay <ms>] [--closing <ms>] [--color r,g,b]
// --tabs: the windows are tabs of one window. --delay: every Accessibility request is answered that much later.
// --closing: windowShouldClose takes that long.
// --top 1: its windows stay above those of others.
// Input: panel <open|save|sheet> | endpanel | note <x> <y> (a small floating panel there) | open | select <n> | flag <on|off> | list | quit. Windows count from 1 and keep their number.
import AppKit

let words = CommandLine.arguments
func option(_ name: String) -> String? { words.firstIndex(of: "--" + name).flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil } }
let name = option("name") ?? "tabs", delay = Double(option("delay") ?? "") ?? 0, closing = Double(option("closing") ?? "") ?? 0
let tabs = Int(option("tabs") ?? "") ?? 0, plain = Int(option("windows") ?? "") ?? (tabs > 0 ? 0 : 1)
let color: NSColor = {
    let c = (option("color") ?? "60,90,230").split(separator: ",").compactMap { Double($0) }.map { $0 / 255 }
    return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
}()
func say(_ event: String, _ more: [String: Any] = [:]) {
    var row = more
    row["t"] = ProcessInfo.processInfo.systemUptime
    row["e"] = event
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: row, options: .sortedKeys) + Data("\n".utf8))
}

/// One pause per Accessibility request, as in LabApp.swift
@MainActor enum Request {
    static var pass = 0, answered = -1
    static func watch() {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeTimers, .afterWaiting]).rawValue, true, 0) { _, _ in MainActor.assumeIsolated { pass += 1 } }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
    static func arrived() {
        guard delay > 0, answered != pass else { return }
        answered = pass
        usleep(UInt32(delay * 1000))
    }
}
final class SlowApplication: NSApplication {
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? { Request.arrived(); return super.accessibilityAttributeValue(attribute) }
    override func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) { Request.arrived(); super.accessibilitySetValue(value, forAttribute: attribute) }
}
final class SlowWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" else { return super.performKeyEquivalent(with: event) }
        performClose(nil)
        return true
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? { Request.arrived(); return super.accessibilityAttributeValue(attribute) }
    override func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) { Request.arrived(); super.accessibilitySetValue(value, forAttribute: attribute) }
}
final class Solid: NSView {
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirty: NSRect) { color.setFill(); bounds.fill() }
    override func keyDown(with event: NSEvent) { say("key", ["code": Int(event.keyCode)]) }
    override func mouseDown(with event: NSEvent) { say("button", ["n": 0, "down": true]) }
    override func otherMouseDown(with event: NSEvent) { say("button", ["n": event.buttonNumber, "down": true]) }
    override func otherMouseUp(with event: NSEvent) { say("button", ["n": event.buttonNumber, "down": false]) }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [Int: NSWindow] = [:], count = 0
    func number(_ window: NSWindow?) -> Int { windows.first { $0.value === window }?.key ?? 0 }
    func applicationDidFinishLaunching(_ notification: Notification) {
        for _ in 0..<plain { open(inTabs: false) }
        for _ in 0..<tabs { open(inTabs: true) }
        NSApp.activate(ignoringOtherApps: true)
        list("ready")
        Thread {
            while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { self.told(line.split(separator: " ").map(String.init)) } } }
            exit(0)  // The test is gone
        }.start()
    }
    func open(inTabs: Bool) {
        count += 1
        let w = SlowWindow(contentRect: NSRect(x: 160, y: 200, width: 420, height: 360), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "\(name) \(count)"
        if option("top") != nil { w.level = .floating }
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.tabbingIdentifier = name
        w.tabbingMode = inTabs ? .preferred : .disallowed
        let view = Solid()
        w.contentView = view
        w.delegate = self
        if inTabs, let first = windows.values.first(where: { $0.tabbingMode == .preferred }) { (first.tabGroup?.selectedWindow ?? first).addTabbedWindow(w, ordered: .above) }
        windows[count] = w
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
    }
    /// From the top of the main display down, as the window manager counts
    func place(_ w: NSWindow) -> [Double] { [w.frame.minX, (NSScreen.screens.first?.frame.maxY ?? 0) - w.frame.maxY, w.frame.width, w.frame.height].map { Double($0) } }
    func list(_ event: String) {
        say(event, ["pid": Int(getpid()), "windows": Dictionary(uniqueKeysWithValues: windows.map { ("\($0.key)", $0.value.windowNumber) }),
                    "front": number(windows.values.first { $0.tabGroup != nil }?.tabGroup?.selectedWindow), "key": number(NSApp.keyWindow), "active": NSApp.isActive,
                    "frames": Dictionary(uniqueKeysWithValues: windows.map { ("\($0.key)", place($0.value)) })])
    }
    func told(_ p: [String]) {
        switch p.first {
        case "open": open(inTabs: tabs > 0); list("opened")
        case "select":
            guard let w = Int(p[1]).flatMap({ windows[$0] }) else { return say("none") }
            w.tabGroup?.selectedWindow = w
            w.makeKey()
            say("selected", ["n": number(w)])
        case "panel":
            endPanel()
            let new: NSSavePanel = p[1] == "save" ? NSSavePanel() : NSOpenPanel()
            panel = new
            if p[1] == "sheet", let w = NSApp.keyWindow { new.beginSheetModal(for: w) { _ in say("panelEnded") } } else { new.begin { _ in say("panelEnded") } }
            say("panel", ["n": new.windowNumber])
        case "endpanel": endPanel(); say("endpanel")
        case "note":
            let n = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 180), styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
            n.isFloatingPanel = true
            n.hidesOnDeactivate = false
            n.isReleasedWhenClosed = false
            n.title = "\(name) note"
            n.setFrameTopLeftPoint(NSPoint(x: Double(p[1])!, y: (NSScreen.screens.first?.frame.maxY ?? 0) - Double(p[2])!))
            n.orderFrontRegardless()
            note = n
            say("note", ["n": n.windowNumber])
        case "flag": NSApp.accessibilitySetValue(p[1] == "on", forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        case "list": list("list")
        case "quit": exit(0)
        default: break
        }
    }
    var panel: NSSavePanel?, note: NSPanel?
    func endPanel() { panel?.cancel(nil); panel = nil }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        say("asked", ["n": number(sender)])
        usleep(UInt32(closing * 1000))
        return true
    }
    func windowWillClose(_ n: Notification) {
        let which = number(n.object as? NSWindow)
        windows[which] = nil
        say("closed", ["n": which])
    }
    func applicationDidBecomeActive(_ n: Notification) { say("active") }
    func applicationDidResignActive(_ n: Notification) { say("inactive") }
    func windowDidBecomeKey(_ n: Notification) { say("becameKey", ["n": number(n.object as? NSWindow)]) }
}

MainActor.assumeIsolated {
    let app = SlowApplication.shared, delegate = Delegate()
    app.setActivationPolicy(.regular)
    Request.watch()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
