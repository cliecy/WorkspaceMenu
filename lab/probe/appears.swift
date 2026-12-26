// How long after macOS tells of a new window the window list says that it is on screen.
//   appears <pid> <app name> <times> <label>   the app is a test app (lab/LabApp.swift) that opens a window when told
// One line per window. Times in ms: `created` and `focused` count from the moment the app was told to open it, `seen` is
// the first look that has it on screen and `before` the look before that; so it came on screen between those two.
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow") func windowNumber(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

let a = CommandLine.arguments, pid = pid_t(a[1])!, name = a[2], times = Int(a[3])!, label = a[4]
guard AXIsProcessTrusted() else { print("\(label): no Accessibility permission"); exit(1) }

final class Notes: @unchecked Sendable {
    let lock = NSLock()
    var created: [CGWindowID: Double] = [:], focused: [CGWindowID: Double] = [:], seen: [CGWindowID: (Double, Double, String)] = [:], known: Set<CGWindowID> = [], looks: [Double] = []
}
let notes = Notes()

// The looks, on a thread of their own
Thread {
    var last = now()
    while true {
        let t = now()
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let end = now()
        notes.lock.withLock {
            for r in rows where r["kCGWindowOwnerPID"] as? Int == Int(pid) {
                guard let id = r["kCGWindowNumber"] as? Int, notes.known.insert(CGWindowID(id)).inserted else { continue }
                let b = r["kCGWindowBounds"] as? [String: Any] ?? [:], v = { (k: String) in Int((b[k] as? Double) ?? 0) }
                notes.seen[CGWindowID(id)] = (end, last, "\(v("X")),\(v("Y")) \(v("Width"))x\(v("Height")) alpha \(r["kCGWindowAlpha"] as? Double ?? -1)")
            }
            notes.looks.append(end - t)
        }
        last = t
        usleep(500)
    }
}.start()

var observer: AXObserver?
let heard: AXObserverCallback = { _, element, notification, _ in
    let t = now()
    var id: CGWindowID = 0
    guard windowNumber(element, &id) == .success else { return }
    notes.lock.withLock {
        if notification as String == kAXWindowCreatedNotification { if notes.created[id] == nil { notes.created[id] = t } }
        else if notes.focused[id] == nil { notes.focused[id] = t }
    }
}
let app = AXUIElementCreateApplication(pid)
guard AXObserverCreate(pid, heard, &observer) == .success, let observer else { print("\(label): no observer"); exit(1) }
for n in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
    let e = AXObserverAddNotification(observer, app, n as CFString, nil)
    if e != .success { print("\(label): \(n) refused, \(e.rawValue)") }
}
CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
func wait(_ ms: Double) { CFRunLoopRunInMode(.defaultMode, ms / 1000, false) }
func say(_ word: String) { DistributedNotificationCenter.default().postNotificationName(.init("lab.gate.\(name)"), object: word, userInfo: nil, deliverImmediately: true) }

NSRunningApplication(processIdentifier: pid)?.activate(options: [])
wait(1000)
print("label,try,window,created,focused,before,seen,place")
for i in 1...times {
    wait(Double(i * 7 % 23))  // Not in step with the display
    let old = notes.lock.withLock { notes.known }, t = now()
    say("open")
    wait(1500)
    let line = notes.lock.withLock { () -> String in
        let ids = Set(notes.created.keys).union(notes.seen.keys).union(notes.focused.keys).filter { !old.contains($0) && ((notes.created[$0] ?? notes.seen[$0]?.0 ?? 0) >= t) }
        guard let id = ids.sorted().last else { return "\(label),\(i),none" }
        let ms = { (v: Double?) in v.map { String(format: "%.1f", $0 - t) } ?? "-" }, s = notes.seen[id]
        return "\(label),\(i),\(id),\(ms(notes.created[id])),\(ms(notes.focused[id])),\(ms(s?.1)),\(ms(s?.0)),\(s?.2 ?? "-")"
    }
    print(line)
    say("close")
    wait(400)
}
let looks = notes.lock.withLock { notes.looks.sorted() }
print("\(label): one look took \(String(format: "%.1f", looks[looks.count / 2])) ms (median), \(String(format: "%.1f", looks[looks.count * 99 / 100])) ms (99 %)")
