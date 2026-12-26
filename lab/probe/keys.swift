// How late, and how exactly, macOS says that a key went down. Then, on standard input's life, which app is in front.
//   keys measure | keys watch
import AppKit

func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!; e.flags = flags; e.post(tap: .cghidEventTap) }
let list = { (v: [Double]) in v.map { String(format: "%.0f", $0) }.joined(separator: " ") }
if CommandLine.arguments.last == "measure" {
    print("listen \(CGPreflightListenEventAccess()) ax \(AXIsProcessTrusted())")
    for (name, state) in [("combined session", CGEventSourceStateID.combinedSessionState), ("hid", .hidSystemState)] {
        var known: [Double] = [], count: [Double] = [], downs: [Double] = [], ups: [Double] = [], best: [Double] = [], changes: [Double] = []
        for i in 0..<24 {
            let before = CGEventSource.counterForEventType(state, eventType: .keyDown), t = now()
            key(90, true, []); usleep(8_000); key(90, false, [])
            // The moment it names for the last key, against the moment of the press; and how often that answer jumps
            var a = -1.0, c = -1.0, nearest = Double.infinity, last = Double.nan
            while now() - t < 1500 {
                let named = now() - CGEventSource.secondsSinceLastEventType(state, eventType: .keyDown) * 1000 - t
                if abs(named) < abs(nearest) { nearest = named }
                if a < 0, named > -5 { a = now() - t }
                if c < 0, CGEventSource.counterForEventType(state, eventType: .keyDown) != before { c = now() - t }
                if !last.isNaN, abs(named - last) > 20 { changes.append(now() - t) }
                last = named
                usleep(2_000)
            }
            known.append(a); count.append(c); best.append(nearest)
            var f = -1.0, g = -1.0
            let u = now(); key(55, true, .maskCommand)
            while now() - u < 1500, f < 0 { if CGEventSource.flagsState(state).contains(.maskCommand) { f = now() - u }; usleep(1_000) }
            let v = now(); key(55, false, [])
            while now() - v < 1500, g < 0 { if !CGEventSource.flagsState(state).contains(.maskCommand) { g = now() - v }; usleep(1_000) }
            downs.append(f); ups.append(g)
            usleep(UInt32(150_000 + (i % 12) * 37_000))
        }
        print("\(name):\n  time of the key right after, ms (-1 never): \(list(known))\n  nearest moment it ever named, ms from the press: \(list(best))\n  its answer jumped at, ms after the press: \(list(changes))")
        print("  count changed after, ms: \(list(count))\n  Command down in flagsState after: \(list(downs))\n  Command up: \(list(ups))")
    }
    exit(0)
}
setvbuf(stdout, nil, _IOLBF, 0)
var last = ""
func look(_ how: String, _ app: NSRunningApplication?) {
    let name = app?.bundleIdentifier ?? "-"
    if how == "front" { guard name != last else { return }; last = name }
    print("{\"e\":\"\(how)\",\"app\":\"\(name)\",\"t\":\(ProcessInfo.processInfo.systemUptime)}")
}
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { look("activated", $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) }
Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in look("front", NSWorkspace.shared.frontmostApplication) }
Thread { while readLine() != nil {}; exit(0) }.start()
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
