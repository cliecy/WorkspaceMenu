// Eyes and hands of lab/local/gate.sh, for a Mac in use. Never started by hand.
//   gatetool idle          seconds since a key, click or scroll, whether the screen is locked, displays, permissions
//   gatetool record        prints one JSON line per change; takes the commands below on standard input
//   gatetool order         the same for what is slow to read: the order of the windows, a cover, colours
//   gatetool burn <pid>    keeps one core busy until that process ends
// Commands: "track <window> ..." the windows to look at, "wm <pid>" the window manager, "own <pid> ..." the lab's own apps (nothing else is ever ended or clicked),
// "hold on|off" keeps Option down between keys (let go by itself after 3 s and at the end), "tap <tag>" presses Option alone twice,
// "chord <code> <alt+shift+ctrl> <tag>" the same with other modifiers, only while an own app is in front, or with "empty" after the tag for the window manager's own keys on an empty workspace,
// "display x y w h" one line per display, "key <code> <tag>" Option and that key, "probe <tag>" the test key F20 while an own
// app is in front, "probe <tag> empty" while no window should have the keys, "click <x> <y> <tag>" on an own window,
// "command <code>,<code> ... <tag> <ms>" those keys with Command held down until so long after the last one (100), only while an own app is in front, "say <app> <word>" tells a test
// app to do something with its windows (LabApp.swift),
// "menu <tag>" hides the own app in front with two clicks: on its name in the menu bar and on Hide,
// "rest on|off" looks only 4 times a second, "run <tag> <program> <arguments>", "end <pid>" asks an own app to quit, "leave" asks the window manager to quit,
// "assist <pid>" plays the second program that switches AXEnhancedUserInterface on after every activation,
// "points <display> x,y ..." where colours are read, counted from its corner, "quit".
// It reads no window titles, only what the window manager calls its own overlays. Colours come from a stream that contains
// the lab's own apps, the window manager and the wallpaper only; single points of it are read and the picture is dropped.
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

struct Seen { let id: Int, pid: Int, layer: Int, alpha: Double, rect: CGRect, on: Bool, name: String }
let restingOverlay = "WorkspaceMenu Motion"  // Always there, lets clicks through
/// Front to back. Only the window manager's own windows get a name; nobody else's title is looked at.
func list(_ options: CGWindowListOption, wm: Int = Int(shared.wm)) -> [Seen] {
    return (CGWindowListCopyWindowInfo([options, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
        guard let id = w["kCGWindowNumber"] as? Int, let pid = w["kCGWindowOwnerPID"] as? Int, let b = w["kCGWindowBounds"] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b) else { return nil }
        return Seen(id: id, pid: pid, layer: w["kCGWindowLayer"] as? Int ?? 0, alpha: w["kCGWindowAlpha"] as? Double ?? 1, rect: r,
                    on: (w["kCGWindowIsOnscreen"] as? Bool) ?? false, name: pid == wm ? w["kCGWindowName"] as? String ?? "" : "")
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
    var top = -1, cover: Set<[Int]> = [], off: Set<Int> = [], above: Set<Int> = [], order: [Int] = []
    regularly(0.008, "order") { t, p in
        let wm = Int(shared.wm)  // Once per look, or the first look has windows of it without their names
        let shown = list(.optionOnScreenOnly, wm: wm), ids = Set(shown.filter { ordinary($0) && $0.alpha > 0 }.map(\.id))
        let away = shared.tracked.subtracting(ids)
        if away != off {
            emit(["t": t, "p": p, "e": "on", "w": Dictionary(uniqueKeysWithValues: away.symmetricDifference(off).map { (String($0), away.contains($0) ? 0 : 1) })])
            off = away
        }
        let own = shown.filter { $0.pid == wm && $0.layer > 0 && $0.alpha > 0.05 }
        var now: Set<[Int]> = []
        for (d, display) in shared.displays.enumerated() {
            for w in own {
                let part = w.rect.intersection(display), key = [d, w.id]
                guard !part.isNull, part.width * part.height > 0.6 * display.width * display.height else { continue }
                now.insert(key)
                if !cover.contains(key) { emit(["t": t, "p": p, "e": "cover", "d": d, "w": w.id, "on": true, "name": w.name, "layer": w.layer]) }
            }
        }
        for key in cover.subtracting(now) { emit(["t": t, "p": p, "e": "cover", "d": key[0], "w": key[1], "on": false]) }
        cover = now
        // The test apps' windows and the window manager's own ones, front to back: what lay over what in a picture
        let stacked = shown.filter { shared.tracked.contains($0.id) || ($0.pid == wm && $0.layer > 0 && $0.alpha > 0.05 && $0.rect.width > 80 && $0.rect.height > 80) }.map(\.id)
        if stacked != order { order = stacked; emit(["t": t, "p": p, "e": "order", "w": stacked]) }
        // Panels and overlays of other programs: only that they are there
        let others = Set(shown.filter { $0.pid != wm && $0.layer > 0 && $0.alpha > 0.05 && $0.rect.width > 80 && $0.rect.height > 40 }.map(\.id))
        if others != above { above = others; emit(["t": t, "p": p, "e": "above", "w": others.sorted()]) }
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
    var points: [(Int, Int)] = [], last = "", stream: SCStream?, tries = 0, turn = 0, wanted = false, seeing = false, wallpaper = false
    /// The programs in the pictures. `asked`: those of a filter that no picture was made with yet, and since when it is in use.
    var used: Set<pid_t> = [], asked: (programs: Set<pid_t>, since: Double)?, work: Task<Void, Never>?
    init(_ index: Int) { self.index = index }
    func begin() async {
        let turn = lock.withLock { () -> Int in wanted = true; tries = 0; self.turn += 1; return self.turn }
        await start(turn)
    }
    func start(_ turn: Int) async {
        guard lock.withLock({ wanted && self.turn == turn }) else { return }
        // Asking without the permission would bring up the system's question, so this only looks whether it is there.
        // macOS says no for a moment now and then although it is allowed, so a no is asked again like a broken stream.
        guard CGPreflightScreenCaptureAccess() else { return lost(NSError(domain: "no permission", code: 0), nil, turn) }
        var made: SCStream?
        do {
            guard let (filter, display, programs, behind) = try await look() else { return emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "no display"]) }
            let c = SCStreamConfiguration()
            c.width = display.width; c.height = display.height
            c.pixelFormat = kCVPixelFormatType_32BGRA
            c.colorSpaceName = CGColorSpace.sRGB
            c.minimumFrameInterval = CMTime(value: 1, timescale: 120)
            c.showsCursor = false
            c.queueDepth = 6
            let s = SCStream(filter: filter, configuration: c, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "eyes", qos: .userInteractive))
            guard lock.withLock({ () -> Bool in
                guard wanted, self.turn == turn else { return false }
                stream = s; wallpaper = behind; used = programs; asked = (programs, 0)
                return true
            }) else { return }
            made = s
            try await s.startCapture()
        } catch { lost(error, made, turn) }
    }
    /// What the pictures may show now: (filter, display, the programs of ours that macOS knows already, whether the wallpaper is in it)
    func look() async throws -> (SCContentFilter, SCDisplay, Set<pid_t>, Bool)? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let area = shared.displays[index], programs = shared.own.union([shared.wm])
        guard let display = content.displays.first(where: { $0.frame == area }) else { return nil }
        // The wallpaper is a window far below all others; which program has it depends on the macOS version. Not the
        // Finder: its desktop shows file names. Other windows of the same program stay out.
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        let low = content.windows.filter { $0.windowLayer < icons && $0.frame.intersects(area) }
        let owners = Set(low.compactMap { $0.owningApplication?.processID })
        let behind = content.applications.filter { owners.contains($0.processID) && $0.bundleIdentifier != "com.apple.finder" && !programs.contains($0.processID) }
        let others = content.windows.filter { w in w.windowLayer >= icons && behind.contains { $0.processID == w.owningApplication?.processID } }
        emit(["t": now(), "e": "behind", "d": index, "of": Array(Set(low.map { "\($0.owningApplication?.bundleIdentifier ?? "no program") on layer \($0.windowLayer)" })).sorted(), "taken": behind.map(\.bundleIdentifier)])
        let ours = content.applications.filter { programs.contains($0.processID) }
        return (SCContentFilter(display: display, including: ours + behind, exceptingWindows: others), display, Set(ours.map(\.processID)), !behind.isEmpty)
    }
    /// A new test app, or the window manager after a restart, is in no picture until the filter has it. One change after
    /// the other, or an older one could end last.
    func refresh() {
        lock.withLock {
            let before = work
            work = Task {
                await before?.value
                await change()
            }
        }
    }
    func change() async {
        for _ in 0..<10 {
            let missing = { shared.own.union([shared.wm]).filter { $0 != 0 && kill($0, 0) == 0 } }
            guard let s = lock.withLock({ wanted ? stream : nil }), !lock.withLock({ used }).isSuperset(of: missing()) else { return }
            do {
                if let (filter, _, programs, behind) = try await look(), programs.isSuperset(of: missing()) {
                    try await s.updateContentFilter(filter)
                    lock.withLock {
                        guard stream === s else { return }
                        used = programs; wallpaper = behind; asked = (programs, now()); last = ""
                    }
                    return
                }
            } catch {
                emit(["t": now(), "e": "filter", "d": index, "ok": false, "why": "\((error as NSError).domain) \((error as NSError).code)"])
            }
            try? await Task.sleep(for: .milliseconds(100))  // macOS does not know the new program yet
        }
    }
    func stop() async {
        let s = lock.withLock { wanted = false; turn += 1; seeing = false; defer { stream = nil }; return stream }
        try? await s?.stopCapture()
        emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "switched off"])
    }
    /// macOS cuts such a stream off now and then, also while it starts. A few more tries, each said in the recording.
    /// Both the start and the stream itself can say so; only the first counts, or two streams would run afterwards.
    func lost(_ error: Error, _ of: SCStream?, _ turn: Int) {
        let next = lock.withLock { () -> Bool? in
            guard self.turn == turn, of == nil || stream === of else { return nil }
            seeing = false; last = ""; stream = nil; tries += 1
            return wanted && tries < 8
        }
        guard let again = next else { return }
        emit(["t": now(), "e": "eyes", "d": index, "ok": false, "why": "\((error as NSError).domain) \((error as NSError).code)", "again": again])
        if again { Task { try? await Task.sleep(for: .milliseconds(300)); await start(turn) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lost(error, stream, lock.withLock { turn })
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // It works from its first picture on, not from the moment macOS says so
        let made = CMTimeGetSeconds(buffer.presentationTimeStamp)
        let (points, first, wallpaper, programs) = lock.withLock { () -> ([(Int, Int)], Bool, Bool, Set<pid_t>?) in
            guard self.stream === stream, buffer.imageBuffer != nil else { return ([], false, false, nil) }
            defer { seeing = true }
            guard let asked, made > asked.since else { return (self.points, !seeing, self.wallpaper, nil) }
            self.asked = nil
            return (self.points, !seeing, self.wallpaper, asked.programs)
        }
        if first { emit(["t": now(), "e": "eyes", "d": index, "ok": true, "wallpaper": wallpaper]) }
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
        // The first picture with these programs in it, after its colours
        defer { if let programs { emit(["t": made, "e": "filter", "d": index, "ok": true, "own": programs.map { Int($0) }]) } }
        if text != last { last = text; emit(["t": made, "e": "seen", "d": index, "c": colors]) }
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
func key(_ k: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: k, keyDown: down)
    e?.flags = flags
    post(e)
}
let handLock = NSLock()
var held = 0, holds = 0  // Which hold is on, 0 for none
func hold(_ down: Bool, only: Int? = nil) {
    handLock.withLock {
        guard down != (held != 0), only == nil || only == held else { return }
        if down { holds += 1 }
        held = down ? holds : 0
        key(58, down, down ? .maskAlternate : [])
        let this = held
        if down { DispatchQueue.global().asyncAfter(deadline: .now() + 3) { hold(false, only: this) } }  // Never left down on somebody's Mac
    }
}
let modifiers: [(name: String, code: CGKeyCode, flag: CGEventFlags)] = [("ctrl", 59, .maskControl), ("alt", 58, .maskAlternate), ("shift", 56, .maskShift)]
func chord(_ code: CGKeyCode, _ names: [String]) {
    handLock.withLock {
        let used = modifiers.filter { names.contains($0.name) }
        var flags: CGEventFlags = []
        for m in used { flags.insert(m.flag); key(m.code, true, flags) }
        key(code, true, flags)
        key(code, false, flags)
        for m in used.reversed() { flags.remove(m.flag); key(m.code, false, flags) }
    }
}
func command(_ codes: [CGKeyCode], held: Int) {
    handLock.withLock {
        key(55, true, .maskCommand)
        for (i, code) in codes.enumerated() {
            usleep(50_000)
            key(code, true, .maskCommand)
            key(code, false, .maskCommand)
            usleep(i == codes.count - 1 ? UInt32(held) * 1000 : 100_000)
        }
        key(55, false, [])
    }
}
func press(_ code: CGKeyCode, option: Bool) {
    handLock.withLock {
        let own = option && held == 0
        if own { key(58, true, .maskAlternate) }
        key(code, true, option ? .maskAlternate : [])
        key(code, false, option ? .maskAlternate : [])
        if own { key(58, false, []) }
    }
}
func click(_ p: CGPoint, _ tag: String) {
    // Whatever is drawn on top there has to be ours
    let there = list(.optionOnScreenOnly).first { $0.alpha > 0 && $0.rect.contains(p) && $0.name != restingOverlay }
    guard let there, shared.own.contains(pid_t(there.pid)) else {
        let program = there.flatMap { NSRunningApplication(processIdentifier: pid_t($0.pid))?.localizedName } ?? "an unknown program"
        return skip(tag, there.map { "a window of \(program) (layer \($0.layer)) is on top there" } ?? "no window is there")
    }
    emit(["t": now(), "e": "go", "tag": tag])
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        post(CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: p, mouseButton: .left))
    }
}
/// Hides the app in front as a person does with the mouse. Every click only goes where macOS says that app's own menu is.
func hideByMenu(_ tag: String) {
    guard let pid = frontPid(), shared.own.contains(pid) else { return skip(tag, "another program is in front") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    func read(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
    }
    func children(_ e: AXUIElement) -> [AXUIElement] { read(e, "AXChildren") as? [AXUIElement] ?? [] }
    /// The middle of it, if what lies there belongs to this app.
    func middle(_ e: AXUIElement) -> CGPoint? {
        var origin = CGPoint.zero, size = CGSize.zero, there: AXUIElement?, owner: pid_t = 0
        guard let p = read(e, "AXPosition"), let s = read(e, "AXSize"), AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        let point = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &there) == .success, let there,
              AXUIElementGetPid(there, &owner) == .success, owner == pid, frontPid() == pid else { return nil }
        return point
    }
    func click(_ p: CGPoint) {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            post(CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: p, mouseButton: .left))
        }
    }
    // The first one is the Apple menu
    guard let bar = read(app, "AXMenuBar"), let title = children(bar as! AXUIElement).dropFirst().first, let name = middle(title) else { return skip(tag, "its name in the menu bar was not found") }
    handLock.withLock {
        click(name)
        for _ in 0..<20 {
            usleep(50_000)
            let item = children(title).first.map(children)?.first { read($0, "AXMenuItemCmdChar") as? String == "H" }
            if let item, let hide = middle(item) {
                usleep(200_000)
                emit(["t": now(), "e": "go", "tag": tag])
                return click(hide)
            }
        }
        if frontPid() == pid { key(53, true, []); key(53, false, []) }  // Escape closes the menu again
        skip(tag, "Hide was not found in its menu")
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
            case "wm":
                shared.wm = pid_t(p[1])!
                if shared.wm != 0 { for e in eyes { e.refresh() } }
            case "track": shared.tracked = Set(p.dropFirst().compactMap { Int($0) })
            case "own": shared.own = Set(p.dropFirst().compactMap { pid_t($0) })
                for e in eyes { e.refresh() }
            case "display":
                eyes.append(Eyes(eyes.count))
                shared.displays.append(CGRect(x: Double(p[1])!, y: Double(p[2])!, width: Double(p[3])!, height: Double(p[4])!))
            case "eyes": for e in eyes { Task { await e.begin() } }
            case "blind": for e in eyes { Task { await e.stop() } }
            case "key":
                guard shared.wm != 0, kill(shared.wm, 0) == 0 else { refuse(p[2], "the window manager is not running"); break }
                emit(["t": now(), "e": "go", "tag": p[2]])
                press(CGKeyCode(UInt16(p[1])!), option: true)
            case "chord":
                guard shared.wm != 0, kill(shared.wm, 0) == 0 else { refuse(p[3], "the window manager is not running"); break }
                guard p.count > 4 || frontPid().map({ shared.own.contains($0) }) == true else { skip(p[3], "another program is in front"); break }
                emit(["t": now(), "e": "go", "tag": p[3]])
                chord(CGKeyCode(UInt16(p[1])!), p[2].split(separator: "+").map(String.init))
            case "command":  // Command stays down over all of them, so Tab after W is one gesture
                guard frontPid().map({ shared.own.contains($0) }) == true else { skip(p[2], "another program is in front"); break }
                emit(["t": now(), "e": "go", "tag": p[2]])
                command(p[1].split(separator: ",").map { CGKeyCode(UInt16($0)!) }, held: p.count > 3 ? min(1000, Int(p[3])!) : 100)
            case "menu": hideByMenu(p[1])
            case "say":
                DistributedNotificationCenter.default().postNotificationName(.init("lab.gate.\(p[1])"), object: p[2], userInfo: nil, deliverImmediately: true)
            case "stack":  // The tracked windows on screen, front to back
                emit(["t": now(), "e": "stack", "tag": p[1], "w": list(.optionOnScreenOnly).filter { shared.tracked.contains($0.id) && $0.alpha > 0 }.map(\.id)])
            case "hold":
                guard p[1] == "off" || (shared.wm != 0 && kill(shared.wm, 0) == 0) else { refuse("hold", "the window manager is not running"); break }
                hold(p[1] == "on")
            case "tap":
                emit(["t": now(), "e": "go", "tag": p[1]])
                for _ in 0..<2 { hold(true); usleep(40_000); hold(false); usleep(80_000) }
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
            case "quit": hold(false); exit(0)
            default: break
            }
        }
        hold(false)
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
