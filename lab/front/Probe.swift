// Which window and which request bring an app without a Dock icon to the front, so that it gets the keys while nothing of it is to be
// seen? For an empty workspace. Only for a hosted Mac: it types keys and moves windows of its own test app.
// One binary, two apps. With the Info.plist key ProbeTarget it is the app that has the keys before, with an ordinary window.
import AppKit
import ApplicationServices
import Carbon.HIToolbox

let info = Bundle.main.infoDictionary ?? [:], folder = "/tmp/front"
func nowMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
func write(_ line: String, to file: String) {
    let path = "\(folder)/\(file)"
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    guard let handle = FileHandle(forWritingAtPath: path) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((line + "\n").utf8))
    try? handle.close()
}

// MARK: The app that has the keys before

final class TypedWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { write("\(event.keyCode)", to: "target.txt") }
}

func post(_ key: CGKeyCode, _ flags: CGEventFlags = [], downs: [Bool] = [true, false]) {
    for isDown in downs {
        let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: key, keyDown: isDown)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }
}

func runTarget() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = TypedWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 350), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Target"
    window.backgroundColor = .systemTeal
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DistributedNotificationCenter.default().addObserver(forName: Notification.Name("front.key"), object: nil, queue: .main, using: { note in
        let words = (note.object as? String ?? "").split(separator: " ").compactMap { UInt64($0) }
        if words.count == 3 { post(CGKeyCode(words[0]), CGEventFlags(rawValue: words[1]), downs: words[2] == 2 ? [true, false] : [words[2] == 1]) }
    })
    app.run()
}

// MARK: Private calls, to compare

let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError
typealias ProcessForPid = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
let setFront = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions").map { unsafeBitCast($0, to: SetFront.self) }
let processForPid = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID").map { unsafeBitCast($0, to: ProcessForPid.self) }

/// Brings an app to the front as a user would. 0x200 is "user generated", 0x100 all windows, 0x400 no windows.
func windowServerFront(_ window: UInt32, _ options: UInt32 = 0x200) -> String {
    guard let setFront, let processForPid else { return "no such call" }
    var process = ProcessSerialNumber()
    let found = processForPid(getpid(), &process)
    return "\(found) \(setFront(&process, window, options).rawValue)"
}

// MARK: The probe

final class Anchor: NSWindow {
    static var typed: [UInt16] = []
    /// While the invisible window is to have the keys, the settings can't.
    var isBarred = false
    var mayBeMain = false
    override var canBecomeKey: Bool { !isBarred }
    override var canBecomeMain: Bool { !isBarred && (mayBeMain || styleMask.contains(.titled)) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    override func keyDown(with event: NSEvent) { Self.typed.append(event.keyCode) }
}

let kinds = ["tiny", "tiny-clear", "tiny-faint", "small-clear", "full-0", "full-clear", "full-faint", "desk-clear", "desk-faint", "desk-solid"]
func makeAnchor(_ kind: String) -> Anchor {
    let screen = NSScreen.screens[0].frame, words = kind.split(separator: "-")
    let rect = switch words[0] {
        case "tiny": NSRect(x: screen.midX, y: screen.midY, width: 1, height: 1)
        case "small": NSRect(x: screen.midX, y: screen.midY, width: 100, height: 100)
        default: screen
    }
    let window = Anchor(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    window.hasShadow = false
    if words[0] == "desk" { window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1) }
    switch words.last! {
        case "tiny", "0": window.alphaValue = 0
        case "clear": (window.isOpaque, window.backgroundColor) = (false, .clear)
        case "faint": (window.isOpaque, window.backgroundColor) = (false, NSColor(white: 0, alpha: 0.01))
        default: window.backgroundColor = .darkGray
    }
    return window
}

let me = NSRunningApplication.current
func axFront(async isAsync: Bool = true) {
    let work = {
        let error = AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        DispatchQueue.main.async { axError = "\(error.rawValue)" }
    }
    if isAsync { DispatchQueue.global(qos: .userInteractive).async(execute: work) } else { work() }
}
var axError = "-"
var onActive: (() -> Void)?

typealias SetFrontOptions = @convention(c) (UnsafePointer<ProcessSerialNumber>, UInt32) -> OSStatus
let setFrontOptions = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SetFrontProcessWithOptions").map { unsafeBitCast($0, to: SetFrontOptions.self) }
/// 1 is "front window only", 2 is "caused by user".
func causedByUser(_ options: UInt32) -> String {
    guard let setFrontOptions, let processForPid else { return "no such call" }
    var process = ProcessSerialNumber()
    return "\(processForPid(getpid(), &process)) \(setFrontOptions(&process, options))"
}

let asks: [(name: String, does: (Anchor) -> Void)] = [
    ("now", { $0.makeKey(); me.activate(); axFront() }), // What the app did
    ("ignoring", { $0.makeKey(); NSApp.activate(ignoringOtherApps: true) }),
    ("server", { $0.makeKey(); axError = windowServerFront(UInt32($0.windowNumber)) }),
    ("by user", { $0.makeKey(); axError = causedByUser(2) }),
    ("by user, front only", { $0.makeKey(); axError = causedByUser(3) }), // What the app does
    ("ordered front, by user, front only", { $0.makeKeyAndOrderFront(nil); axError = causedByUser(3) }),
    ("ordered regardless, by user, front only", { $0.orderFrontRegardless(); $0.makeKey(); axError = causedByUser(3) }),
    ("ordered front, then back", { window in
        window.makeKeyAndOrderFront(nil)
        onActive = { DispatchQueue.main.async { window.orderBack(nil) } }
        axError = causedByUser(3)
    }),
    ("anchor is main", { window in
        window.mayBeMain = true
        window.makeMain()
        window.makeKey()
        axError = causedByUser(3)
    }),
    ("settings barred", { window in
        settings.isBarred = true
        window.makeKey()
        axError = causedByUser(3)
    }),
    ("anchor is main, settings barred", { window in
        (window.mayBeMain, settings.isBarred) = (true, true)
        window.makeMain()
        window.makeKey()
        axError = causedByUser(3)
    }),
    ("settings lower", { window in
        settings.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        window.makeKey()
        onActive = { DispatchQueue.main.async { putBelow() } }
        axError = causedByUser(3)
    }),
    ("settings put below", { window in
        window.makeKey()
        onActive = { putBelow() }
        axError = causedByUser(3)
    }),
]
/// Right behind the other app's window, as an ordinary window again.
func putBelow() {
    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let theirs = rows.first { $0[kCGWindowOwnerName as String] as? String == "Target" && $0[kCGWindowLayer as String] as? Int == 0 }?[kCGWindowNumber as String] as? Int
    settings.level = .normal
    if let theirs { settings.order(.below, relativeTo: theirs) }
}

struct Trial { let window: String, ask: Int, isByHotkey: Bool, isParked: Bool }

func ask(_ key: CGKeyCode, _ flags: CGEventFlags = [], downs: [Bool] = [true, false]) {
    let text = "\(key) \(flags.rawValue) \(downs.count == 2 ? 2 : downs[0] ? 1 : 0)"
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("front.key"), object: text, deliverImmediately: true)
}
@MainActor func pass(_ ms: Double, until isTrue: () -> Bool = { false }) {
    let end = nowMs() + ms
    while nowMs() < end, !isTrue() {
        // As NSApplication.run does it. Otherwise no key would arrive
        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.001), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
    }
}
func targetTyped() -> [Substring] { (try? String(contentsOfFile: "\(folder)/target.txt", encoding: .utf8))?.split(separator: "\n") ?? [] }

/// Our own ordinary window. It must stay behind the window of the other app, and not get the keys.
let settings: Anchor = {
    let window = Anchor(contentRect: NSRect(x: 300, y: 250, width: 500, height: 350), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .systemRed
    return window
}()
/// Whether it lies over the window of the other app.
func settingsAreOnTop(_ target: pid_t) -> Bool {
    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let first = rows.first { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t == target || $0[kCGWindowNumber as String] as? Int == settings.windowNumber) }
    return first?[kCGWindowNumber as String] as? Int == settings.windowNumber
}

var hotkeyAt: Double?, onHotkey: (() -> Void)?

@MainActor func play(_ trial: Trial, _ window: Anchor, _ target: NSRunningApplication) -> String {
    let element = AXUIElementCreateApplication(target.processIdentifier)
    onActive = nil
    (settings.isBarred, settings.level, window.mayBeMain) = (false, .normal, false)
    window.orderOut(nil)
    pass(50)
    // The user has had our settings open and typed there, and has gone to the other app since. "Brought": later our app came to
    // the front with all its windows while the invisible one was to have the keys, and the settings went behind the other app
    for _ in 0 ..< 5 {
        settings.makeKeyAndOrderFront(nil)
        _ = causedByUser(3)
        pass(300) { NSApp.isActive && settings.isKeyWindow }
        if settings.isKeyWindow { break }
    }
    let hadKeys = settings.isKeyWindow
    pass(50)
    if trial.isParked {
        target.activate()
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        pass(300) { !NSApp.isActive }
        settings.orderBack(nil)
        window.orderBack(nil)
        window.makeKey()
        _ = causedByUser(2)
        pass(150)
    }
    for _ in 0 ..< 5 where NSWorkspace.shared.frontmostApplication != target || NSApp.isActive {
        target.activate()
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        pass(500) { NSWorkspace.shared.frontmostApplication == target && !NSApp.isActive }
    }
    let started = NSWorkspace.shared.frontmostApplication
    var list: CFTypeRef?
    AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &list)
    if let first = (list as? [AXUIElement])?.first {
        var place = CGPoint(x: 200, y: 200)
        AXUIElementSetAttributeValue(first, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &place)!)
    }
    if trial.isParked { settings.orderBack(nil) }
    window.orderBack(nil) // As in the app, long before the request
    pass(200)
    // Our own app gets a shortcut, and only then
    ask(CGKeyCode(kVK_Option), .maskAlternate, downs: [true])
    ask(CGKeyCode(kVK_ANSI_9), .maskAlternate)
    ask(CGKeyCode(kVK_Option), downs: [false])
    pass(200)
    ask(CGKeyCode(kVK_ANSI_L)) // The user types in the other app. macOS then takes every request of ours for an old one
    pass(150)
    AXUIElementPerformAction((list as? [AXUIElement])?.first ?? element, kAXRaiseAction as CFString)
    pass(50)
    let wasOnTop = settingsAreOnTop(target.processIdentifier), keyBefore = settings.isKeyWindow
    (Anchor.typed, axError, hotkeyAt) = ([], "-", nil)
    let before = targetTyped().count
    var asked = nowMs()
    if trial.isByHotkey {
        onHotkey = { asked = nowMs(); asks[trial.ask].does(window) }
        ask(CGKeyCode(kVK_Option), .maskAlternate, downs: [true])
        ask(CGKeyCode(kVK_ANSI_9), .maskAlternate)
        ask(CGKeyCode(kVK_Option), downs: [false])
        pass(500) { hotkeyAt != nil }
        onHotkey = nil
        if hotkeyAt == nil { return "the hotkey was not heard" }
    } else {
        asks[trial.ask].does(window)
    }
    var isFront: Double?, isActive: Double?, isKey: Double?, isFirstTyped = false, lost = 0, topFrom: Double?, topTo: Double?
    while nowMs() < asked + 900 {
        pass(1)
        let now = nowMs() - asked
        if NSWorkspace.shared.frontmostApplication == me { isFront = isFront ?? now } else if isFront != nil { lost += 1 }
        if NSApp.isActive { isActive = isActive ?? now }
        if settingsAreOnTop(target.processIdentifier) { (topFrom, topTo) = (topFrom ?? now, now) }
        if NSApp.isActive, window.isKeyWindow { isKey = isKey ?? now }
        if now > 150, !isFirstTyped { isFirstTyped = true; ask(CGKeyCode(kVK_ANSI_J)) }
    }
    ask(CGKeyCode(kVK_ANSI_K))
    pass(200)
    let theirs = targetTyped().dropFirst(before)
    func who(_ key: Int) -> String { Anchor.typed.contains(UInt16(key)) ? "us" : theirs.contains("\(key)") ? "target" : "nobody" }
    func ms(_ time: Double?) -> String { time.map { String(Int($0)) } ?? "-" }
    let isVisible = window.occlusionState.contains(.visible)
    let onScreen = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]])?.contains { $0[kCGWindowNumber as String] as? Int == window.windowNumber } == true
    let start = started == target ? "" : " STARTED WITH \(started?.localizedName ?? "nobody")"
    return "\(ms(isFront))\t\(ms(isActive))\t\(ms(isKey))\t\(who(kVK_ANSI_J))\t\(who(kVK_ANSI_K))\t\(isVisible ? "visible" : "occluded")\t\(onScreen ? "listed" : "unlisted")\t\(axError)\tlost \(lost)\(start)\(settings.isVisible ? "\(hadKeys ? "" : " NEVER HAD KEYS"), settings before \(wasOnTop ? "on top" : "behind")\(keyBefore ? " as key window" : ""), on top from \(ms(topFrom)) to \(ms(topTo)), now \(settingsAreOnTop(target.processIdentifier) ? "ON TOP" : "behind")\(settings.isKeyWindow ? " WITH THE KEYS" : "")" : "")"
}

@MainActor func runProbe() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let handler: EventHandlerUPP = { _, _, _ in
        hotkeyAt = nowMs()
        onHotkey?()
        return noErr
    }
    NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in onActive?() }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), hotkey: EventHotKeyRef?
    InstallEventHandler(GetApplicationEventTarget(), handler, 1, &spec, nil, nil)
    let registered = RegisterEventHotKey(UInt32(kVK_ANSI_9), UInt32(optionKey), EventHotKeyID(signature: 1, id: 1), GetApplicationEventTarget(), 0, &hotkey)
    write("# hotkey \(registered), trusted \(AXIsProcessTrusted()), \(ProcessInfo.processInfo.operatingSystemVersionString), \(NSScreen.screens.map(\.frame)), calls \(setFront != nil) \(processForPid != nil)", to: "result.tsv")
    guard let target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.workspacemenu.lab.front.target").first else {
        return write("# no target", to: "result.tsv")
    }
    var trials: [Trial] = []
    for name in ["by user, front only", "anchor is main", "settings barred", "anchor is main, settings barred", "settings lower", "settings put below"] {
        trials.append(Trial(window: "tiny", ask: asks.firstIndex { $0.name == name }!, isByHotkey: false, isParked: false))
    }
    let anchors = Dictionary(uniqueKeysWithValues: kinds.map { ($0, makeAnchor($0)) })
    write("window\task\ttrigger\ttarget\tfront ms\tactive ms\tkey ms\tkey at 150\tkey at 900\twindow is\tin the list\terror", to: "result.tsv")
    for _ in 0 ..< 10 {
        for trial in trials.shuffled() {
            let result = play(trial, anchors[trial.window]!, target)
            write("\(trial.window)\t\(asks[trial.ask].name)\t\(trial.isByHotkey ? "hotkey" : "none")\t\(trial.isParked ? "settings brought" : "settings used")\t\(result)", to: "result.tsv")
        }
    }
    write("# done", to: "result.tsv")
}

if info["ProbeTarget"] != nil { runTarget() } else { MainActor.assumeIsolated { runProbe() } }
