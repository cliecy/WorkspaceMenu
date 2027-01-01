// A test app whose windows behave like the difficult ones. Runs on hosted runners (lab/README.md) and,
// started by lab/local/gate.sh only, on a Mac in use.
// One binary; make-apps.sh makes a copy per kind with its own bundle id and these Info.plist keys:
//   LabDelay      every Accessibility request is answered after this many ms (the main thread is busy meanwhile)
//   LabSizeDelay  a size request takes this many ms more
//   LabMinWidth   the window refuses to become narrower than this
//   LabDraw       drawing at a new size takes this many ms
//   LabEvents     folder for the event files
//   LabWindows    number of windows, LabColor "r,g,b" the solid colour of their content
// Every window is one solid colour, so a picture of the screen shows whose window is where.
// Writes one JSON line per event (window became key, frame request, ...) to /tmp/lab/events/<kind>.jsonl.
import AppKit

let info = Bundle.main.infoDictionary ?? [:]
func number(_ key: String) -> Double { (info[key] as? NSNumber)?.doubleValue ?? 0 }
let kind = info["LabKind"] as? String ?? "?"
let delay = number("LabDelay"), sizeDelay = number("LabSizeDelay"), minWidth = number("LabMinWidth"), drawDelay = number("LabDraw")
let color: NSColor = {
    let c = (info["LabColor"] as? String ?? "200,0,0").split(separator: ",").compactMap { Double($0) }.map { $0 / 255 }
    return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
}()
func busy(_ ms: Double) { if ms > 0 { usleep(UInt32(ms * 1000)) } }

/// Buffered so writing costs nothing while a window is being moved.
@MainActor enum Log {
    static let file: FileHandle? = {
        let folder = info["LabEvents"] as? String ?? "/tmp/lab/events", path = "\(folder)/\(kind).jsonl"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let file = FileHandle(forWritingAtPath: path)
        _ = try? file?.seekToEnd()
        return file
    }()
    static func write(_ event: String, window: Int = 0, _ value: String = "") {
        let line = "{\"t\":\(ProcessInfo.processInfo.systemUptime),\"kind\":\"\(kind)\",\"pid\":\(getpid()),\"e\":\"\(event)\",\"w\":\(window),\"v\":\"\(value)\"}\n"
        file?.write(Data(line.utf8))
    }
}

/// One pause per Accessibility request, however many attributes AppKit looks up to answer it. Each request arrives as
/// its own run loop pass, so the pause is taken at the first lookup of a pass.
@MainActor enum Request {
    static var pass = 0, answered = -1
    static func watch() {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeTimers, .afterWaiting]).rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { pass += 1 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
    static func arrived() {
        guard answered != pass else { return }
        answered = pass
        busy(delay)
    }
}

/// "--watch <pid>": the app ends as soon as that process does, however it ended.
let watched: pid_t? = CommandLine.arguments.firstIndex(of: "--watch").flatMap { pid_t(CommandLine.arguments[$0 + 1]) }
let watcher = DispatchSource.makeTimerSource(queue: .global())
if let watched {
    watcher.schedule(deadline: .now() + 1, repeating: 1)
    watcher.setEventHandler { if kill(watched, 0) != 0 { exit(0) } }
    watcher.resume()
}

let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
@MainActor var enhancedOn = false

final class LabApplication: NSApplication {
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        Request.arrived()
        return super.accessibilityAttributeValue(attribute)
    }
    override func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) {
        Request.arrived()
        super.accessibilitySetValue(value, forAttribute: attribute)
        if attribute == enhanced {
            enhancedOn = (value as? Bool) == true
            Log.write("flag", enhancedOn ? "on" : "off")
        }
    }
}

final class LabWindow: NSWindow {
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        Request.arrived()
        return super.accessibilityAttributeValue(attribute)
    }
    override func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) {
        Request.arrived()
        if attribute == .size { busy(sizeDelay) }
        let position = (value as? NSValue).map { attribute == .size ? "\($0.sizeValue)" : attribute == .position ? "\($0.pointValue)" : "" } ?? ""
        Log.write("set", window: windowNumber, "\(attribute.rawValue) \(position) flag \(enhancedOn ? "on" : "off")")
        super.accessibilitySetValue(value, forAttribute: attribute)
    }
}

final class SolidView: NSView {
    private var drawn = NSSize.zero
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Says only whether it was the lab's own test key (F20), never what was typed.
    override func keyDown(with event: NSEvent) { Log.write("typed", window: window?.windowNumber ?? 0, event.keyCode == 90 ? "probe" : "other") }
    override func draw(_ dirty: NSRect) {
        if drawn != bounds.size { drawn = bounds.size; busy(drawDelay) }
        color.setFill()
        bounds.fill()
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [NSWindow] = [], more: [NSWindow] = [], sheet: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        for i in 0..<max(1, Int(number("LabWindows"))) { windows.append(make(i)) }
        if watched != nil { listen() }
        Log.write("ready", windows.map { String($0.windowNumber) }.joined(separator: " "))
    }
    func make(_ i: Int) -> NSWindow {
            let w = LabWindow(contentRect: NSRect(x: 160 + 40 * i, y: 200 - 30 * i, width: 420, height: 360),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Lab \(kind) \(i + 1)"
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            if minWidth > 0 { w.minSize = NSSize(width: minWidth, height: 200) }
            let view = SolidView()
            w.contentView = view
            w.delegate = self
            if watched == nil { w.makeKeyAndOrderFront(nil) } else { w.orderFront(nil) }  // In the background on a Mac in use
            w.makeFirstResponder(view)
            return w
    }

    /// What a person or the app itself does with its windows, for the part `daily` of lab/local. The menu has the usual keys.
    func listen() {
        let menu = NSMenu(), item = NSMenuItem(), some = NSMenu()
        some.addItem(withTitle: "Hide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        some.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        some.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        some.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = some
        menu.addItem(item)
        NSApp.mainMenu = menu
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(told(_:)), name: .init("lab.gate.\(kind)"), object: nil, suspensionBehavior: .deliverImmediately)
    }
    @objc func told(_ n: Notification) {
        guard let window = windows.first else { return }
        // "place:x,y,width,height" from the top left corner of the main display
        if let word = n.object as? String, word.hasPrefix("place:") {
            let r = word.dropFirst(6).split(separator: ",").compactMap { Double($0) }
            guard r.count == 4, let main = NSScreen.screens.first else { return }
            window.setFrame(NSRect(x: r[0], y: main.frame.height - r[1] - r[3], width: r[2], height: r[3]), display: true)
            return Log.write("placed", window: window.windowNumber)
        }
        switch n.object as? String {
        case "quit": exit(0)  // By itself, without asking anybody
        case "open":
            let w = make(more.count + 1)
            w.makeKeyAndOrderFront(nil)
            more.append(w)
            Log.write("opened", window: w.windowNumber)
        case "close": more.popLast()?.close()
        case "flash":
            for i in 0..<3 {
                let start = Double(i) / 3
                DispatchQueue.main.asyncAfter(deadline: .now() + start) { [self] in
                    let w = make(1)
                    w.makeKeyAndOrderFront(nil)
                    Log.write("opened", window: w.windowNumber)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { w.close(); Log.write("closed", window: w.windowNumber) }
                }
            }
        case "fullscreen": window.toggleFullScreen(nil)
        case "restore": window.deminiaturize(nil)
        case "sheet":
            let s = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
            s.isReleasedWhenClosed = false
            sheet = s
            window.beginSheet(s)
            Log.write("sheet", window: s.windowNumber)
        case "picker":
            let p = NSOpenPanel()
            p.directoryURL = URL(fileURLWithPath: "/System/Library")  // Nobody's own files
            sheet = p
            p.beginSheetModal(for: window) { _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Log.write("sheet", window: p.windowNumber) }
        case "unsheet":
            if let p = sheet as? NSOpenPanel { p.cancel(nil) } else if let s = sheet { window.endSheet(s) }
            sheet = nil
        default: break
        }
    }
    func windowDidEnterFullScreen(_ n: Notification) { Log.write("full", "on") }
    func windowDidExitFullScreen(_ n: Notification) { Log.write("full", "off") }
    func windowDidMiniaturize(_ n: Notification) { Log.write("mini", "on") }
    func windowDidDeminiaturize(_ n: Notification) { Log.write("mini", "off") }
    func windowDidBecomeKey(_ n: Notification) { Log.write("key", window: (n.object as? NSWindow)?.windowNumber ?? 0) }
    func windowDidResignKey(_ n: Notification) { Log.write("unkey", window: (n.object as? NSWindow)?.windowNumber ?? 0) }
    func applicationDidBecomeActive(_ n: Notification) { Log.write("active") }
    func applicationDidResignActive(_ n: Notification) { Log.write("inactive") }
}

MainActor.assumeIsolated {
    let app = LabApplication.shared, delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    Request.watch()
    withExtendedLifetime(delegate) { app.run() }
}
