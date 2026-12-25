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

func runTarget() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = TypedWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 350), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Target"
    window.backgroundColor = .systemTeal
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
}

// MARK: Private calls, to compare

let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError
typealias PostRecord = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
typealias ProcessForPid = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
let setFront = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions").map { unsafeBitCast($0, to: SetFront.self) }
let postRecord = dlsym(skyLight, "SLPSPostEventRecordTo").map { unsafeBitCast($0, to: PostRecord.self) }
let processForPid = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID").map { unsafeBitCast($0, to: ProcessForPid.self) }

func windowServerFront(_ window: UInt32, isKey: Bool) -> String {
    guard let setFront, let processForPid else { return "no such call" }
    var process = ProcessSerialNumber()
    let found = processForPid(getpid(), &process), error = setFront(&process, window, 0x200)
    if isKey, let postRecord {
        // "This window is key now", as the window server tells it. The layout is known from yabai (MIT)
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        for index in 0x20 ..< 0x30 { bytes[index] = 0xff }
        withUnsafeBytes(of: window) { for (index, byte) in $0.enumerated() { bytes[0x3c + index] = byte } }
        for kind in [1, 2] as [UInt8] {
            bytes[0x08] = kind
            _ = postRecord(&process, &bytes)
        }
    }
    return "\(found) \(error.rawValue)"
}

// MARK: The probe

final class Anchor: NSWindow {
    static var typed: [UInt16] = []
    override var canBecomeKey: Bool { true }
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

let asks: [(name: String, does: (Anchor) -> Void)] = [
    ("now", { $0.makeKey(); me.activate(); axFront() }), // What the app does
    ("activate", { $0.makeKey(); me.activate() }),
    ("ax", { $0.makeKey(); axFront() }),
    ("nsapp", { $0.makeKey(); NSApp.activate() }),
    ("ignoring", { $0.makeKey(); NSApp.activate(ignoringOtherApps: true) }),
    ("key-order", { $0.makeKeyAndOrderFront(nil); me.activate(); axFront() }),
    ("regardless", { $0.orderFrontRegardless(); $0.makeKey(); me.activate(); axFront() }),
    ("ax-raise", { window in
        window.makeKey()
        me.activate()
        DispatchQueue.global(qos: .userInteractive).async {
            let app = AXUIElementCreateApplication(getpid())
            var list: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
            for element in list as? [AXUIElement] ?? [] {
                AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }),
    ("server", { $0.makeKey(); axError = windowServerFront(UInt32($0.windowNumber), isKey: false) }),
    ("server-key", { $0.makeKey(); axError = windowServerFront(UInt32($0.windowNumber), isKey: true) }),
]

struct Trial { let window: String, ask: Int, isByHotkey: Bool, isParked: Bool }

func post(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
    for isDown in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }
}
@MainActor func pass(_ ms: Double, until isTrue: () -> Bool = { false }) {
    let end = nowMs() + ms
    while nowMs() < end, !isTrue() {
        // As NSApplication.run does it. Otherwise no key would arrive
        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.001), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
    }
}
func targetTyped() -> [Substring] { (try? String(contentsOfFile: "\(folder)/target.txt", encoding: .utf8))?.split(separator: "\n") ?? [] }

var hotkeyAt: Double?, onHotkey: (() -> Void)?

@MainActor func play(_ trial: Trial, _ window: Anchor, _ target: NSRunningApplication) -> String {
    let element = AXUIElementCreateApplication(target.processIdentifier)
    window.orderOut(nil)
    pass(50)
    for _ in 0 ..< 5 where NSWorkspace.shared.frontmostApplication != target || NSApp.isActive {
        target.activate()
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        pass(500) { NSWorkspace.shared.frontmostApplication == target && !NSApp.isActive }
    }
    let started = NSWorkspace.shared.frontmostApplication
    var list: CFTypeRef?
    AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &list)
    if let first = (list as? [AXUIElement])?.first {
        let screen = NSScreen.screens[0].frame
        var place = trial.isParked ? CGPoint(x: screen.width - 1, y: screen.height - 1) : CGPoint(x: 200, y: 200)
        AXUIElementSetAttributeValue(first, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &place)!)
    }
    window.orderBack(nil) // As in the app, long before the request
    pass(350)
    (Anchor.typed, axError, hotkeyAt) = ([], "-", nil)
    let before = targetTyped().count
    var asked = nowMs()
    if trial.isByHotkey {
        onHotkey = { asked = nowMs(); asks[trial.ask].does(window) }
        post(CGKeyCode(kVK_F13), [.maskCommand, .maskControl])
        pass(500) { hotkeyAt != nil }
        onHotkey = nil
        if hotkeyAt == nil { return "the hotkey was not heard" }
    } else {
        asks[trial.ask].does(window)
    }
    var isFront: Double?, isActive: Double?, isKey: Double?, isFirstTyped = false, lost = 0
    while nowMs() < asked + 900 {
        pass(1)
        let now = nowMs() - asked
        if NSWorkspace.shared.frontmostApplication == me { isFront = isFront ?? now } else if isFront != nil { lost += 1 }
        if NSApp.isActive { isActive = isActive ?? now }
        if NSApp.isActive, window.isKeyWindow { isKey = isKey ?? now }
        if now > 150, !isFirstTyped { isFirstTyped = true; post(CGKeyCode(kVK_ANSI_J)) }
    }
    post(CGKeyCode(kVK_ANSI_K))
    pass(200)
    let theirs = targetTyped().dropFirst(before)
    func who(_ key: Int) -> String { Anchor.typed.contains(UInt16(key)) ? "us" : theirs.contains("\(key)") ? "target" : "nobody" }
    func ms(_ time: Double?) -> String { time.map { String(Int($0)) } ?? "-" }
    let isVisible = window.occlusionState.contains(.visible)
    let onScreen = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]])?.contains { $0[kCGWindowNumber as String] as? Int == window.windowNumber } == true
    let start = started == target ? "" : " STARTED WITH \(started?.localizedName ?? "nobody")"
    return "\(ms(isFront))\t\(ms(isActive))\t\(ms(isKey))\t\(who(kVK_ANSI_J))\t\(who(kVK_ANSI_K))\t\(isVisible ? "visible" : "occluded")\t\(onScreen ? "listed" : "unlisted")\t\(axError)\tlost \(lost)\(start)"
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
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), hotkey: EventHotKeyRef?
    InstallEventHandler(GetApplicationEventTarget(), handler, 1, &spec, nil, nil)
    RegisterEventHotKey(UInt32(kVK_F13), UInt32(cmdKey | controlKey), EventHotKeyID(signature: 1, id: 1), GetApplicationEventTarget(), 0, &hotkey)
    write("# trusted \(AXIsProcessTrusted()), \(ProcessInfo.processInfo.operatingSystemVersionString), \(NSScreen.screens.map(\.frame)), calls \(setFront != nil) \(postRecord != nil) \(processForPid != nil)", to: "result.tsv")
    guard let target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.workspacemenu.lab.front.target").first else {
        return write("# no target", to: "result.tsv")
    }
    var trials: [Trial] = []
    for isByHotkey in [false, true] {
        for kind in kinds { trials.append(Trial(window: kind, ask: 0, isByHotkey: isByHotkey, isParked: true)) }
        for kind in ["tiny", "full-clear", "desk-faint"] {
            for ask in asks.indices.dropFirst() { trials.append(Trial(window: kind, ask: ask, isByHotkey: isByHotkey, isParked: true)) }
        }
        trials.append(Trial(window: "tiny", ask: 0, isByHotkey: isByHotkey, isParked: false))
    }
    let anchors = Dictionary(uniqueKeysWithValues: kinds.map { ($0, makeAnchor($0)) })
    write("window\task\ttrigger\ttarget\tfront ms\tactive ms\tkey ms\tkey at 150\tkey at 900\twindow is\tin the list\terror", to: "result.tsv")
    for _ in 0 ..< 4 {
        for trial in trials.shuffled() {
            let result = play(trial, anchors[trial.window]!, target)
            write("\(trial.window)\t\(asks[trial.ask].name)\t\(trial.isByHotkey ? "hotkey" : "none")\t\(trial.isParked ? "parked" : "in view")\t\(result)", to: "result.tsv")
        }
    }
    write("# done", to: "result.tsv")
}

if info["ProbeTarget"] != nil { runTarget() } else { MainActor.assumeIsolated { runProbe() } }
