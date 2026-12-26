// Does anything end the slide of a window that was moved while AXEnhancedUserInterface was on?
//   endslide <pid> <label> <times>      the app has one window. Only for a hosted Mac: it moves that window about.
// One line per try: the variant, what the app says its place is right before the variant's requests, when they were done,
// when the window stood at its last place for good, how many places it was seen at after the requests, and the track.
// All times in ms, counted from the answer to the first position.
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow") func windowNumber(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
func pause(_ ms: Double) { usleep(UInt32(max(0, ms) * 1000)) }
setvbuf(stdout, nil, _IOLBF, 0)

let a = CommandLine.arguments, pid = pid_t(a[1])!, label = a[2], times = Int(a[3])!
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else { print("Only for a hosted Mac"); exit(1) }
guard AXIsProcessTrusted() else { print("\(label): no Accessibility permission"); exit(1) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 2)
var found: CFTypeRef?
AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &found)
guard let window = (found as? [AXUIElement])?.first else { print("\(label): no window"); exit(1) }
AXUIElementSetMessagingTimeout(window, 2)
var id: CGWindowID = 0
_ = windowNumber(window, &id)

let flagName = "AXEnhancedUserInterface" as CFString
@discardableResult func flag(_ on: Bool) -> AXError { AXUIElementSetAttributeValue(app, flagName, on as CFBoolean) }
func isOn() -> String {
    var v: CFTypeRef?
    let e = AXUIElementCopyAttributeValue(app, flagName, &v)
    return e == .success ? ((v as? Bool) == true ? "on" : "off") : "error \(e.rawValue)"
}
@discardableResult func place(_ p: CGPoint) -> AXError {
    var p = p
    return AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &p)!)
}
@discardableResult func size(_ s: CGSize) -> AXError {
    var s = s
    return AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &s)!)
}
func own() -> CGPoint {
    var v: CFTypeRef?, p = CGPoint(x: -1, y: -1)
    if AXUIElementCopyAttributeValue(window, "AXPosition" as CFString, &v) == .success { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    return p
}
func ownSize() -> CGSize {
    var v: CFTypeRef?, s = CGSize.zero
    if AXUIElementCopyAttributeValue(window, "AXSize" as CFString, &v) == .success { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return s
}
func seen() -> CGRect {
    let ids = [UnsafeRawPointer(bitPattern: UInt(id))].withUnsafeBufferPointer { CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), 1, nil)! }
    let row = (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first
    return (row?["kCGWindowBounds"] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .null
}

/// Looks on a thread of its own, about every 2 ms, and keeps each new place.
final class Track: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [(Double, CGRect)] = [], isOver = false
    func begin() {
        Thread { [self] in
            while !lock.withLock({ isOver }) {
                let r = seen(), t = now()
                lock.withLock { if rows.last?.1 != r { rows.append((t, r)) } }
                pause(2)
            }
        }.start()
    }
    func end() -> [(Double, CGRect)] { lock.withLock { isOver = true; return rows } }
}

let home = CGPoint(x: 60, y: 60), corner = CGPoint(x: 900, y: 640), other = CGPoint(x: 400, y: 60), usual = ownSize()
/// name, flag for the first position, wait after its answer, requests
let variants: [(String, Bool, Double, () -> Void)] = [
    ("flag off, nothing more", false, 0, {}),
    ("flag on, nothing more", true, 0, {}),
    ("60: off", true, 60, { flag(false) }),
    ("0: off, same place", true, 0, { flag(false); place(corner) }),
    ("20: off, same place", true, 20, { flag(false); place(corner) }),
    ("60: off, same place", true, 60, { flag(false); place(corner) }),
    ("60: off, same place, 20 later again", true, 60, { flag(false); place(corner); pause(20); place(corner) }),
    ("60: off, 1 point beside, same place", true, 60, { flag(false); place(CGPoint(x: corner.x - 1, y: corner.y)); place(corner) }),
    ("60: off, other place", true, 60, { flag(false); place(other) }),
    ("60: off, same size", true, 60, { flag(false); size(usual) }),
    ("60: off, 10 smaller, usual size", true, 60, { flag(false); size(CGSize(width: usual.width - 10, height: usual.height)); size(usual) }),
    ("60: off, 10 smaller, same place, usual size", true, 60, { flag(false); size(CGSize(width: usual.width - 10, height: usual.height)); place(corner); size(usual) }),
    ("60: still on, same place", true, 60, { place(corner) }),
    ("60: still on, 1 point beside", true, 60, { place(CGPoint(x: corner.x - 1, y: corner.y)) }),
    ("60: off, where it is, same place", true, 60, { flag(false); place(own()); place(corner) }),
]
let r = { (v: CGFloat) in Int(v.rounded()) }
print("\(label): window \(id), \(r(usual.width))x\(r(usual.height)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
for turn in 0 ..< times {
    for (name, isOnFirst, wait, requests) in variants {
        flag(false); size(usual); place(home); pause(500)
        flag(isOnFirst)
        let before = isOn(), track = Track()
        track.begin(); pause(30)
        let sent = now(), error = place(corner), start = now()
        while now() < start + wait { usleep(200) }
        let said = wait > 0 ? own() : .zero, asked = now()
        requests()
        let done = now()
        pause(700)
        let rows = track.end(), after = rows.filter { $0.0 > done }
        let last = rows.last!
        let text = rows.filter { $0.0 >= sent - 5 }.map { "\(r($0.0 - start)):\(r($0.1.minX)),\(r($0.1.minY))" }.joined(separator: " ")
        print("\(label) | \(name) | turn \(turn) | flag was \(before), error \(error.rawValue), answer after \(r(start - sent)) | says \(r(said.x)),\(r(said.y)) | asked \(r(asked - start)) done \(r(done - start)) | rests at \(r(last.0 - start)) in \(r(last.1.minX)),\(r(last.1.minY)), app says \(r(own().x)),\(r(own().y)) | \(after.count) places after | \(text)")
    }
}

// A busy app: do "off" and the position wait in its queue in order when nobody waits for the answers, and is a limit of 1 ms kept?
for turn in 0 ..< times {
    for limit in [1.0, 5.0] {
        flag(false); size(usual); place(home); pause(500); flag(true)
        let track = Track()
        track.begin(); pause(30)
        kill(pid, SIGSTOP); pause(20)
        AXUIElementSetMessagingTimeout(app, Float(limit / 1000)); AXUIElementSetMessagingTimeout(window, Float(limit / 1000))
        let t0 = now(), e1 = flag(false), t1 = now(), e2 = place(corner), t2 = now()
        AXUIElementSetMessagingTimeout(app, 2); AXUIElementSetMessagingTimeout(window, 2)
        pause(60)
        let woken = now()
        kill(pid, SIGCONT); pause(700)
        let rows = track.end().filter { $0.0 >= woken }
        print("\(label) | stopped app, limit \(limit) | turn \(turn) | off: error \(e1.rawValue) after \(((t1 - t0) * 100).rounded() / 100), place: error \(e2.rawValue) after \(((t2 - t1) * 100).rounded() / 100) | after waking: flag \(isOn()), \(rows.map { "\(r($0.0 - woken)):\(r($0.1.minX)),\(r($0.1.minY))" }.joined(separator: " "))")
    }
}
flag(false)
