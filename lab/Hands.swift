// The hands for lab/features.py on a hosted Mac: posts mouse buttons, movement and keys as a device does, and says what apps get.
// A tap at the very end of the session's line hears only what no other program has held back.
// Input, each answered with {"e":"done","tag":…}: down <button> [modifiers] | up <button> [modifiers] | go <x> <y>
//   | move <dx> <dy> <steps> <ms per step> [button] | key <code> [modifiers]
//   | press <code> <modifiers> (as key; says which windows were in front, from the front, right before it and 30 ms after it)
//   | front (the windows in view, from the front) | windows (all there are) | dock <name> (where its icon in the Dock is) | command <code,code…> <ms between> <ms held after> (Command stays down over all of them) | note <distributed notification> | state | quit
import AppKit

guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted" else { print("Only for a hosted Mac"); exit(1) }
let lock = NSLock()
func say(_ event: String, _ more: [String: Any] = [:]) {
    var row = more
    row["t"] = ProcessInfo.processInfo.systemUptime
    row["e"] = event
    let line = try! JSONSerialization.data(withJSONObject: row, options: .sortedKeys) + Data("\n".utf8)
    lock.withLock { FileHandle.standardOutput.write(line) }
}
let source = CGEventSource(stateID: .hidSystemState)
source?.localEventsSuppressionInterval = 0
let names: [(String, CGKeyCode, CGEventFlags)] = [("ctrl", 59, .maskControl), ("alt", 58, .maskAlternate), ("shift", 56, .maskShift), ("cmd", 55, .maskCommand)]
func flags(_ text: String?) -> [(String, CGKeyCode, CGEventFlags)] { let some = (text ?? "").split(separator: "+").map(String.init); return names.filter { some.contains($0.0) } }
func pointer() -> CGPoint { CGEvent(source: nil)!.location }
func at(_ p: CGPoint) -> [Double] { [Double(p.x), Double(p.y)].map { ($0 * 10.0).rounded() / 10.0 } }

func button(_ n: Int, _ down: Bool, _ modifiers: String?) {
    let type: CGEventType = n == 0 ? (down ? .leftMouseDown : .leftMouseUp) : n == 1 ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .otherMouseDown : .otherMouseUp)
    let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: pointer(), mouseButton: CGMouseButton(rawValue: UInt32(n))!)!
    e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(n))
    e.setIntegerValueField(.mouseEventClickState, value: 1)
    e.flags = flags(modifiers).reduce(into: []) { $0.insert($1.2) }
    e.post(tap: .cghidEventTap)
}
/// Where the pointer goes to is where it is now plus the step, as with a real mouse. So it shows whether it was put back.
func move(_ dx: Double, _ dy: Double, _ held: Int?) {
    let p = pointer(), to = CGPoint(x: p.x + dx, y: p.y + dy)
    let type: CGEventType = held == nil ? .mouseMoved : held == 0 ? .leftMouseDragged : held == 1 ? .rightMouseDragged : .otherMouseDragged
    let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: CGMouseButton(rawValue: UInt32(held ?? 0))!)!
    if let held { e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(held)) }
    e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
    e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
    e.post(tap: .cghidEventTap)
}
func key(_ code: CGKeyCode, _ modifiers: String?) {
    let used = flags(modifiers)
    var now: CGEventFlags = []
    func post(_ code: CGKeyCode, _ down: Bool) { let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!; e.flags = now; e.post(tap: .cghidEventTap) }
    for m in used { now.insert(m.2); post(m.1, true) }
    post(code, true); post(code, false)
    for m in used.reversed() { now.remove(m.2); post(m.1, false) }
}

/// The ordinary windows of the window server, those in view from front to back, or all
func windows(all: Bool = false) -> [Int] {
    let some = CGWindowListCopyWindowInfo(all ? [.optionAll] : [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return some.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowNumber as String] as? Int }
}
func icon(_ name: String) -> [Double]? {
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
    let get = { (e: AXUIElement, key: String) -> CFTypeRef? in var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, key as CFString, &v); return v }
    for list in get(AXUIElementCreateApplication(dock.processIdentifier), kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        for item in get(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] where get(item, kAXTitleAttribute) as? String == name {
            guard let p = get(item, kAXPositionAttribute), let s = get(item, kAXSizeAttribute) else { continue }
            var at = CGPoint.zero, size = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &at)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            return [Double(at.x + size.width / 2), Double(at.y + size.height / 2)]
        }
    }
    return nil
}

let kinds: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .keyDown]
let heard: CGEventTapCallBack = { _, type, event, _ in
    if type == .keyDown { say("typed", ["code": event.getIntegerValueField(.keyboardEventKeycode), "flags": event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).rawValue]) }
    else if kinds.contains(type) {
        say("app", ["n": event.getIntegerValueField(.mouseEventButtonNumber), "down": [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(type), "at": at(event.location)])
    }
    return Unmanaged.passUnretained(event)
}
let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: kinds.reduce(0) { $0 | 1 << $1.rawValue }, callback: heard, userInfo: nil)
if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
say("up", ["tap": tap != nil])

Thread {
    while let line = readLine() {
        let p = line.split(separator: " ").map(String.init), tag = p[0]
        let word = { (i: Int) in p.indices.contains(i) ? p[i] : nil }
        var more: [String: Any] = ["tag": tag, "from": ProcessInfo.processInfo.systemUptime]
        switch word(1) {
        case "down": button(Int(p[2])!, true, word(3))
        case "up": button(Int(p[2])!, false, word(3))
        case "go":
            CGWarpMouseCursorPosition(CGPoint(x: Double(p[2])!, y: Double(p[3])!))
            CGAssociateMouseAndMouseCursorPosition(1)
        case "move":
            // How far the pointer got from where it was, at any look
            let start = pointer(), steps = Int(p[4])!
            var most = 0.0
            for i in 0..<steps {
                let part = { (total: Double) in (total * Double(i + 1) / Double(steps)).rounded() - (total * Double(i) / Double(steps)).rounded() }
                move(part(Double(p[2])!), part(Double(p[3])!), word(6).flatMap(Int.init))
                usleep(UInt32(p[5])! * 1000)
                let now = pointer()
                most = max(most, hypot(now.x - start.x, now.y - start.y))
            }
            more["most"] = (most * 10).rounded() / 10
        case "key": key(CGKeyCode(UInt16(p[2])!), word(3))
        case "press":
            more["before"] = windows()
            more["pressed"] = ProcessInfo.processInfo.systemUptime
            key(CGKeyCode(UInt16(p[2])!), word(3))
            usleep(30_000)
            more["after"] = windows()
        case "front": more["windows"] = windows()
        case "windows": more["windows"] = windows(all: true)
        case "dock": more["icon"] = icon(p.dropFirst(2).joined(separator: " ")) ?? []
        case "command":
            let post = { (code: Int, down: Bool, on: Bool) in
                let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
                e.flags = on ? .maskCommand : []
                e.post(tap: .cghidEventTap)
            }
            post(55, true, true)
            usleep(50_000)
            for (i, code) in p[2].split(separator: ",").compactMap({ Int($0) }).enumerated() {
                if i > 0 { usleep(UInt32(p[3])! * 1000) }
                post(code, true, true)
                post(code, false, true)
            }
            usleep(UInt32(p[4])! * 1000)
            post(55, false, false)
        case "note": DistributedNotificationCenter.default().postNotificationName(.init(p[2]), object: nil, userInfo: nil, deliverImmediately: true)
        case "state":
            for (name, state) in [("hid", CGEventSourceStateID.hidSystemState), ("session", .combinedSessionState)] {
                more[name] = (0..<8).filter { CGEventSource.buttonState(state, button: CGMouseButton(rawValue: UInt32($0))!) }
            }
        case "quit": exit(0)
        default: more["unknown"] = true
        }
        more["at"] = at(pointer())
        say("done", more)
    }
    exit(0)
}.start()
RunLoop.main.run()
