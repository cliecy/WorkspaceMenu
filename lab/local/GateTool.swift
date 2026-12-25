// Eyes and hands of lab/local/gate.sh, for a Mac in use. Never started by hand.
//   gatetool idle          seconds since a key, click or scroll, whether the screen is locked, displays, permissions
//   gatetool record        prints one JSON line per change; takes the commands below on standard input
//   gatetool order         the same for what is slow to read: the order of the windows, a cover, colours
//   gatetool burn <pid>    keeps one core busy until that process ends
// Commands: "track <window> ..." the windows to look at, "wm <pid>" the window manager, "own <pid> ..." the lab's own apps (nothing else is ever ended or clicked),
// "display x y w h" one line per display, "key <code> <tag>" Option and that key, "probe <tag>" the test key F20 while an own
// app is in front, "probe <tag> empty" while no window should have the keys, "click <x> <y> <tag>" on an own window,
// "rest on|off" looks only 4 times a second, "run <tag> <program> <arguments>", "end <pid>" asks an own app to quit, "leave" asks the window manager to quit,
// "assist <pid>" plays the second program that switches AXEnhancedUserInterface on after every activation,
// "points <display> x,y ..." where colours are read, counted from its corner, "quit".
// It never reads a window title. Colours come from a stream that contains the lab's own apps and the window manager's
// cover only; single points of it are read and the picture is dropped.
import AppKit
import ApplicationServices
import ScreenCaptureKit

func now() -> Double { ProcessInfo.processInfo.systemUptime }
let outLock = NSLock()
func emit(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
    data.append(10)
    outLock.withLock { FileHandle.standardOutput.write(data) }
}
func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

final class Shared: @unchecked Sendable {
    private let lock = NSLock()
    private var _rest = false, _wm: pid_t = 0, _own: Set<pid_t> = [], _tracked: Set<Int> = [], _displays: [CGRect] = [], _lastPost = 0.0
    var wm: pid_t { get { lock.withLock { _wm } } set { lock.withLock { _wm = newValue } } }
    var rest: Bool { get { lock.withLock { _rest } } set { lock.withLock { _rest = newValue } } }
    var tracked: Set<Int> { get { lock.withLock { _tracked } } set { lock.withLock { _tracked = newValue } } }
    var own: Set<pid_t> { get { lock.withLock { _own } } set { lock.withLock { _own = newValue } } }
    var displays: [CGRect] { get { lock.withLock { _displays } } set { lock.withLock { _displays = newValue } } }
    var lastPost: Double { get { lock.withLock { _lastPost } } set { lock.withLock { _lastPost = newValue } } }
}
let shared = Shared()
let mark: Int64 = 0x574D4C4142  // In every event this tool posts

// MARK: Is a person there?

let touches: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .flagsChanged]
func idle() -> Double { touches.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()! }
func locked() -> Bool {
    guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
    return (d["CGSSessionScreenIsLocked"] as? Int ?? 0) == 1 || (d["kCGSSessionOnConsoleKey"] as? Int ?? 1) == 0
}

/// Listens only. A key or click that no program posted comes from a person; which key it was is never looked at.
var tap: CFMachPort?
func watchPerson() {
    let mask = touches.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        } else if event.getIntegerValueField(.eventSourceUnixProcessID) == 0, now() - shared.lastPost > 0.05 {  // Not an echo of our own
            emit(["t": now(), "e": "person"])
        }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)
    if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
    // A touch that is younger than the last own event is a person's, with or without the tap.
    let timer = DispatchSource.makeTimerSource(queue: .global())
    timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
    timer.setEventHandler {
        let touched = now() - idle()
        if touched > max(shared.lastPost, began) + 0.3 { emit(["t": now(), "e": "person"]) }
        if locked() { emit(["t": now(), "e": "locked"]) }
        if shared.wm != 0, kill(shared.wm, 0) != 0 { emit(["t": now(), "e": "wm gone"]) }
    }
    timer.resume()
    personTimer = timer
}
let began = now()
var personTimer: DispatchSourceTimer?

// MARK: Windows

typealias FrontCall = @convention(c) (UnsafeMutableRawPointer) -> Int32
typealias PidCall = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32
typealias ConnectionCall = @convention(c) () -> Int32
typealias BoundsCall = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32
let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let frontCall = dlsym(skylight, "_SLPSGetFrontProcess").map { unsafeBitCast($0, to: FrontCall.self) }
let pidCall = dlsym(everywhere, "GetProcessPID").map { unsafeBitCast($0, to: PidCall.self) }
let connection = dlsym(skylight, "SLSMainConnectionID").map { unsafeBitCast($0, to: ConnectionCall.self)() }
let boundsCall = dlsym(skylight, "SLSGetWindowBounds").map { unsafeBitCast($0, to: BoundsCall.self) }
func frontPid() -> pid_t? {
    guard let frontCall, let pidCall else { return nil }
    var psn: UInt64 = 0, pid: pid_t = 0
    guard frontCall(&psn) == 0, pidCall(&psn, &pid) == 0 else { return nil }
    return pid
}

struct Seen { let id: Int, pid: Int, layer: Int, alpha: Double, rect: CGRect, on: Bool }
/// Front to back. Titles are not asked for.
func list(_ options: CGWindowListOption) -> [Seen] {
    (CGWindowListCopyWindowInfo([options, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
        guard let id = w["kCGWindowNumber"] as? Int, let pid = w["kCGWindowOwnerPID"] as? Int, let b = w["kCGWindowBounds"] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b) else { return nil }
        return Seen(id: id, pid: pid, layer: w["kCGWindowLayer"] as? Int ?? 0, alpha: w["kCGWindowAlpha"] as? Double ?? 1, rect: r,
                    on: (w["kCGWindowIsOnscreen"] as? Bool) ?? false)
    }
}
func ordinary(_ s: Seen) -> Bool { s.layer == 0 && s.rect.width > 80 && s.rect.height > 80 }

let perSecond: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return 1_000_000_000 * Double(base.denom) / Double(base.numer)
}()
func beRegular() {
    let ms = { (v: Double) in UInt32(v / 1000 * perSecond) }
    var policy = thread_time_constraint_policy_data_t(period: ms(3), computation: ms(1), constraint: ms(2), preemptible: 1)
    let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &policy) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            thread_policy_set(mach_thread_self(), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
        }
    }
}

/// Calls `look` in a fixed rhythm with the time of the look before, and says how even the rhythm was.
func regularly(_ every: Double, _ name: String, _ look: (Double, Double) -> Void) {
    beRegular()
    var last = now(), gaps: [Double] = [], nextReport = last + 5
    while true {
        let t = now()
        look(t, last)
        gaps.append((t - last) * 1000)
        if t - last > every + 0.005 { emit(["t": t, "e": "blind", "of": name, "ms": r1((t - last) * 1000)]) }
        last = t
        if t > nextReport {
            gaps.sort()
            emit(["t": t, "e": "rate", "of": name, "median": r1(gaps[gaps.count / 2]), "p99": r1(gaps[gaps.count * 99 / 100]), "max": r1(gaps.last!)])
            gaps = []; nextReport = t + 5
        }
        if shared.rest { usleep(250_000); last = now(); continue }  // Looking costs processor time, also in the window server
        let left = every - (now() - t)
        if left > 0 { mach_wait_until(mach_absolute_time() + UInt64(left * perSecond)) }
    }
}

/// Where the tracked windows are and which app is in front. In every event `p` is the look before: it happened after that.
func watchPlaces() {
    var before: [Int: [Int]] = [:], front: pid_t = -1
    regularly(0.003, "places") { t, p in
        var changed: [String: [Int]] = [:], gone: [Int] = []
        let tracked = shared.tracked
        for id in tracked {
            var r = CGRect.zero
            guard let connection, let boundsCall, boundsCall(connection, UInt32(id), &r) == 0 else {
                if before.removeValue(forKey: id) != nil { gone.append(id) }
                continue
            }
            let place = [0, Int(r.minX.rounded()), Int(r.minY.rounded()), Int(r.width.rounded()), Int(r.height.rounded()), 1]
            if before[id] != place { before[id] = place; changed[String(id)] = place }
        }
        for id in before.keys where !tracked.contains(id) { before[id] = nil; gone.append(id) }
        if !changed.isEmpty || !gone.isEmpty { emit(["t": t, "p": p, "e": "win", "w": changed, "gone": gone]) }
        if let pid = frontPid(), pid != front { front = pid; emit(["t": t, "p": p, "e": "front", "pid": Int(pid)]) }
    }
}

/// What only the whole list of windows says: which are on screen, which one is on top, whether a cover is up. It takes
/// several ms, so a process of its own does it and the places are never late because of it.
func watchOrder() {
    var top = -1, cover: Set<Int> = [], off: Set<Int> = []
    regularly(0.008, "order") { t, p in
        let shown = list(.optionOnScreenOnly), ids = Set(shown.filter { ordinary($0) && $0.alpha > 0 }.map(\.id))
        let away = shared.tracked.subtracting(ids)
        if away != off {
            emit(["t": t, "p": p, "e": "on", "w": Dictionary(uniqueKeysWithValues: away.symmetricDifference(off).map { (String($0), away.contains($0) ? 0 : 1) })])
            off = away
        }
        let wm = Int(shared.wm), own = shown.filter { $0.pid == wm && $0.layer > 0 && $0.alpha > 0.05 }
        for (d, display) in shared.displays.enumerated() {
            let covered = own.contains { let part = $0.rect.intersection(display); return !part.isNull && part.width * part.height > 0.6 * display.width * display.height }
            if covered != cover.contains(d) {
                if covered { cover.insert(d) } else { cover.remove(d) }
                emit(["t": t, "p": p, "e": "cover", "d": d, "on": covered])
            }
        }
        if let pid = frontPid() {
            var w = shown.first { ordinary($0) && $0.pid == Int(pid) }?.id
            // Some helpers have the keyboard with a window of one point. Then the topmost real window beside it counts.
            if w == nil, let dot = shown.first(where: { $0.layer == 0 && $0.pid == Int(pid) && min($0.rect.width, $0.rect.height) < 20 }),
               let display = shared.displays.first(where: { $0.insetBy(dx: -2, dy: -2).intersects(dot.rect) }) {
                w = shown.first { let part = $0.rect.intersection(display); return shared.tracked.contains($0.id) && ordinary($0) && part.width > 2 && part.height > 2 }?.id
            }
            if let w, w != top { top = w; emit(["t": t, "p": p, "e": "top", "w": w]) }
        }
    }
}

// MARK: Colours at single points

final class Eyes: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let lock = NSLock(), index: Int
    var points: [(Int, Int)] = [], last = "", stream: SCStream?, tries = 0, wanted = false, seeing = false
    init(_ index: Int) { self.index = index }
    func begin() async {
        lock.withLock { wanted = true; tries = 0 }
        await start()
    }
    func start() async {
        // Asking without the permission would bring up the system's question, so this only looks whether it is there.
        guard CGPreflightScreenCaptureAccess() else { return emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "no permission"]) }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let area = shared.displays[index], programs = shared.own.union([shared.wm])
            guard let display = content.displays.first(where: { $0.frame == area }) else { return emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "no display"]) }
            let apps = content.applications.filter { programs.contains($0.processID) }
            let c = SCStreamConfiguration()
            c.width = display.width; c.height = display.height
            c.pixelFormat = kCVPixelFormatType_32BGRA
            c.colorSpaceName = CGColorSpace.sRGB
            c.minimumFrameInterval = CMTime(value: 1, timescale: 120)
            c.showsCursor = false
            c.queueDepth = 6
            let s = SCStream(filter: SCContentFilter(display: display, including: apps, exceptingWindows: []), configuration: c, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "eyes", qos: .userInteractive))
            guard lock.withLock({ () -> Bool in if wanted { stream = s }; return wanted }) else { return }
            try await s.startCapture()
        } catch { lost(error) }
    }
    func stop() async {
        let s = lock.withLock { wanted = false; seeing = false; defer { stream = nil }; return stream }
        try? await s?.stopCapture()
        emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "switched off"])
    }
    /// macOS cuts such a stream off now and then, also while it starts. A few more tries, each said in the recording.
    func lost(_ error: Error) {
        let again = lock.withLock { () -> Bool in
            seeing = false; last = ""; stream = nil; tries += 1
            return wanted && tries < 8
        }
        emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "\((error as NSError).domain) \((error as NSError).code)", "again": again])
        if again { Task { try? await Task.sleep(for: .milliseconds(300)); await start() } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard lock.withLock({ self.stream === stream }) else { return }
        lost(error)
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // It works from its first picture on, not from the moment macOS says so
        let (points, first) = lock.withLock { () -> ([(Int, Int)], Bool) in
            guard self.stream === stream, buffer.imageBuffer != nil else { return ([], false) }
            defer { seeing = true }
            return (self.points, !seeing)
        }
        if first { emit(["t": now(), "e": "eyes", "d": index, "ok": true]) }
        guard !points.isEmpty, let image = buffer.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let bytes = CVPixelBufferGetBytesPerRow(image), w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
        let colors = points.map { x, y -> [Int] in
            guard x >= 0, y >= 0, x < w, y < h else { return [] }
            let p = base.advanced(by: y * bytes + x * 4).assumingMemoryBound(to: UInt8.self)
            return [Int(p[2]), Int(p[1]), Int(p[0])]
        }
        let text = "\(colors)"
        if text != last { last = text; emit(["t": CMTimeGetSeconds(buffer.presentationTimeStamp), "e": "seen", "d": index, "c": colors]) }
    }
}

// MARK: Hands

func post(_ e: CGEvent?) {
    e?.setIntegerValueField(.eventSourceUserData, value: mark)
    shared.lastPost = now()
    e?.post(tap: .cghidEventTap)
}
/// Not sent, but no reason to stop: a build that puts another app in front is a finding.
func skip(_ tag: String, _ why: String) { emit(["t": now(), "e": "unsent", "tag": tag, "why": why]) }
func refuse(_ tag: String, _ why: String) { emit(["t": now(), "e": "refused", "tag": tag, "why": why]) }
func press(_ code: CGKeyCode, option: Bool) {
    let source = CGEventSource(stateID: .hidSystemState)
    func key(_ k: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: k, keyDown: down)
        e?.flags = flags
        post(e)
    }
    if option { key(58, true, .maskAlternate) }
    key(code, true, option ? .maskAlternate : [])
    key(code, false, option ? .maskAlternate : [])
    if option { key(58, false, []) }
}
func click(_ p: CGPoint, _ tag: String) {
    // Whatever is drawn on top there has to be ours
    guard let s = list(.optionOnScreenOnly).first(where: { $0.alpha > 0 && $0.rect.contains(p) }), shared.own.contains(pid_t(s.pid)) else {
        return skip(tag, "another program's window is there")
    }
    emit(["t": now(), "e": "go", "tag": tag])
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        post(CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: p, mouseButton: .left))
    }
}
func setFlag(_ pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
}

func record(hands: Bool) {
    let waits = [5, 8, 12, 20, 35, 55, 80]
    var assisted: [pid_t: Int] = [:], eyes: [Eyes] = []
    let assistLock = NSLock()
    if hands { watchPerson() }
    let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "measuring")
    let sampler = Thread { if hands { watchPlaces() } else { watchOrder() } }
    sampler.qualityOfService = .userInteractive
    sampler.start()
    Thread {
        while let line = readLine() {
            let p = line.split(separator: line.contains("\t") ? "\t" : " ").map(String.init)  // Tabs where a path can have spaces
            switch p.first {
            case "rest": shared.rest = p[1] == "on"
            case "wm": shared.wm = pid_t(p[1])!
            case "track": shared.tracked = Set(p.dropFirst().compactMap { Int($0) })
            case "own": shared.own = Set(p.dropFirst().compactMap { pid_t($0) })
            case "display":
                eyes.append(Eyes(eyes.count))
                shared.displays.append(CGRect(x: Double(p[1])!, y: Double(p[2])!, width: Double(p[3])!, height: Double(p[4])!))
            case "eyes": for e in eyes { Task { await e.begin() } }
            case "blind": for e in eyes { Task { await e.stop() } }
            case "key":
                guard shared.wm != 0, kill(shared.wm, 0) == 0 else { refuse(p[2], "the window manager is not running"); break }
                emit(["t": now(), "e": "go", "tag": p[2]])
                press(CGKeyCode(UInt16(p[1])!), option: true)
            case "probe":
                guard p.count > 2 || frontPid().map({ shared.own.contains($0) }) == true else { skip(p[1], "another program is in front"); break }
                emit(["t": now(), "e": "go", "tag": p[1]])
                press(90, option: false)
            case "click": click(CGPoint(x: Double(p[1])!, y: Double(p[2])!), p[3])
            case "run":
                let process = Process(), tag = p[1]
                process.executableURL = URL(fileURLWithPath: p[2])
                process.arguments = Array(p.dropFirst(3))
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.terminationHandler = { emit(["t": now(), "e": "ran", "tag": tag, "status": Int($0.terminationStatus)]) }
                emit(["t": now(), "e": "go", "tag": tag])
                do { try process.run() } catch { emit(["t": now(), "e": "ran", "tag": tag, "status": -1]) }
            case "end":
                guard let pid = pid_t(p[1]), shared.own.contains(pid) else { refuse(p[1], "not an own app"); break }
                NSRunningApplication(processIdentifier: pid)?.terminate()
            case "leave": NSRunningApplication(processIdentifier: shared.wm)?.terminate(); shared.wm = 0
            case "assist":
                let pid = pid_t(p[1])!
                assistLock.withLock { assisted[pid] = 0 }
                setFlag(pid)
            case "points":
                let e = eyes[Int(p[1])!]
                e.lock.withLock { e.points = p.dropFirst(2).map { let c = $0.split(separator: ","); return (Int(c[0])!, Int(c[1])!) }; e.last = "" }
            case "quit": exit(0)
            default: break
            }
        }
        exit(0)  // The driver is gone
    }.start()
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) {
        guard let pid = ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
        let turn = assistLock.withLock { () -> Int? in assisted[pid]? += 1; return assisted[pid] }
        guard let turn else { return }
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(waits[turn % waits.count])) { setFlag(pid) }
    }
    emit(["t": now(), "e": "up", "tap": tap != nil])
    withExtendedLifetime(activity) { RunLoop.main.run() }
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "record": record(hands: true)
case "order": record(hands: false)
case "burn":
    let parent = pid_t(arguments[2])!
    var x = 1.0, next = 0.0
    while true { for _ in 0..<1_000_000 { x = (x * 1.0000001).truncatingRemainder(dividingBy: 7) + 1 }; if now() > next { next = now() + 0.5; if kill(parent, 0) != 0 || x < 0 { exit(0) } } }
default:
    let height = NSScreen.screens[0].frame.height
    let flip = { (r: CGRect) in [r.minX, height - r.maxY, r.width, r.height] }
    let displays: [[String: Any]] = NSScreen.screens.map {
        ["name": $0.localizedName, "screen": flip($0.frame), "area": flip($0.visibleFrame), "hz": $0.maximumFramesPerSecond]
    }
    let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "local.cliecy.WorkspaceMenu")
    emit(["idle": idle(), "locked": locked(), "displays": displays, "accessibility": AXIsProcessTrusted(), "pictures": CGPreflightScreenCaptureAccess(),
          "wm": wm.map { Int($0.processIdentifier) }, "app": wm.first?.bundleURL?.path ?? "", "macOS": ProcessInfo.processInfo.operatingSystemVersionString])
}
