// The lab's eyes and hands. Runs only on hosted runners (see lab/README.md).
//   labtool info                    display, usable area and permissions as JSON
//   labtool record                  prints one JSON line per change; takes commands on standard input (below)
//   labtool assist <pid>            plays the second program: switches AXEnhancedUserInterface on in that app now, and
//                                   again 5 to 80 ms after each time it comes to the front
//   labtool flag <pid>              switches it on once
//   labtool ax <pid>                times every kind of Accessibility request the engine sends to that app, then moves
//                                   its window once with AXEnhancedUserInterface off and once with it on
// Recorder commands: "key <code> <tag>" presses Option and that key, "run <tag> <program> <arguments>" starts a command,
// "end <pid>" asks an app to quit,
// "points x,y x,y" sets where the picture of the screen is looked at, "quit".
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

// MARK: Front app as the window server sees it

typealias FrontCall = @convention(c) (UnsafeMutableRawPointer) -> Int32
typealias PidCall = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32
let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
let frontCall = (dlsym(everywhere, "_SLPSGetFrontProcess") ?? dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY), "_SLPSGetFrontProcess"))
    .map { unsafeBitCast($0, to: FrontCall.self) }
let pidCall = dlsym(everywhere, "GetProcessPID").map { unsafeBitCast($0, to: PidCall.self) }
func frontPid() -> pid_t? {
    guard let frontCall, let pidCall else { return nil }
    var psn: UInt64 = 0, pid: pid_t = 0
    guard frontCall(&psn) == 0, pidCall(&psn, &pid) == 0 else { return nil }
    return pid
}

// MARK: Recorder

func windowList() -> [Int: [Int]] {
    guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
    var out: [Int: [Int]] = [:]
    for w in list {
        guard (w["kCGWindowLayer"] as? Int) == 0, let id = w["kCGWindowNumber"] as? Int, let pid = w["kCGWindowOwnerPID"] as? Int,
              let b = w["kCGWindowBounds"] as? [String: Any],
              let x = b["X"] as? Double, let y = b["Y"] as? Double, let width = b["Width"] as? Double, let height = b["Height"] as? Double,
              width > 80, height > 80 else { continue }
        let seen = (w["kCGWindowIsOnscreen"] as? Bool) == true && (w["kCGWindowAlpha"] as? Double ?? 1) > 0
        out[id] = [pid, Int(x.rounded()), Int(y.rounded()), Int(width.rounded()), Int(height.rounded()), seen ? 1 : 0]
    }
    return out
}

// The full list costs too much to read every 3 ms while screen pictures are taken, so known windows are asked one by one.
typealias ConnectionCall = @convention(c) () -> Int32
typealias BoundsCall = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32
let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let connection = dlsym(skylight, "SLSMainConnectionID").map { unsafeBitCast($0, to: ConnectionCall.self)() }
let boundsCall = dlsym(skylight, "SLSGetWindowBounds").map { unsafeBitCast($0, to: BoundsCall.self) }

/// Asks the scheduler for a fixed 3 ms rhythm; ordinary threads are woken late on these small machines.
func beRegular() {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let ms = { (v: Double) in UInt32(v * 1_000_000 * Double(base.denom) / Double(base.numer)) }
    var policy = thread_time_constraint_policy_data_t(period: ms(3), computation: ms(1), constraint: ms(2), preemptible: 1)
    let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &policy) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            thread_policy_set(mach_thread_self(), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
        }
    }
}

/// The windows now: the whole list ten times a second, in between only where the known ones are.
func quickList(_ before: [Int: [Int]], _ nextFull: inout Double, _ t: Double) -> [Int: [Int]] {
    guard let connection, let boundsCall, t < nextFull, !before.isEmpty else { nextFull = t + 0.1; return windowList() }
    var out = before
    for (id, old) in before {
        var r = CGRect.zero
        guard boundsCall(connection, UInt32(id), &r) == 0 else { nextFull = 0; continue }
        out[id] = [old[0], Int(r.minX.rounded()), Int(r.minY.rounded()), Int(r.width.rounded()), Int(r.height.rounded()), old[5]]
    }
    return out
}

/// The topmost ordinary window of an app: in front is not enough when it is the wrong one of its windows.
func topWindow(_ pid: pid_t) -> Int? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.first { ($0["kCGWindowLayer"] as? Int) == 0 && ($0["kCGWindowOwnerPID"] as? Int) == Int(pid) }?["kCGWindowNumber"] as? Int
}

func sample() {
    var top = -1
    beRegular()
    var nextFull = 0.0
    var before: [Int: [Int]] = [:], front: pid_t = -1, last = now(), gaps: [Double] = [], nextReport = last + 5
    while true {
        let t = now()
        gaps.append((t - last) * 1000)
        // Said separately, so a switch in which the recorder was held up can be told from a clean one
        if t - last > 0.012 { emit(["t": t, "e": "blind", "ms": r1((t - last) * 1000)]) }
        last = t
        let full = nextFull
        let live = quickList(before, &nextFull, t)
        let changed = live.filter { before[$0.key] != $0.value }, gone = before.keys.filter { live[$0] == nil }
        if !changed.isEmpty || !gone.isEmpty {
            emit(["t": t, "e": "win", "w": Dictionary(uniqueKeysWithValues: changed.map { (String($0.key), $0.value) }), "gone": gone])
            before = live
        }
        if let pid = frontPid(), pid != front { front = pid; emit(["t": t, "e": "front", "pid": Int(pid)]) }
        if nextFull != full, let w = topWindow(front), w != top { top = w; emit(["t": t, "e": "top", "w": w]) }
        if t > nextReport {
            gaps.sort()
            emit(["t": t, "e": "rate", "median": r1(gaps[gaps.count / 2]), "p99": r1(gaps[gaps.count * 99 / 100]), "max": r1(gaps.last!), "quick": boundsCall != nil])
            gaps = []; nextReport = t + 5
        }
        let left = 0.003 - (now() - t)
        if left > 0 { mach_wait_until(mach_absolute_time() + UInt64(left * perSecond)) }
    }
}
let perSecond: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return 1_000_000_000 * Double(base.denom) / Double(base.numer)
}()

/// Looks at single points of every new picture of the screen, about 60 a second. Independent of the window list: it shows
/// what a person would see there.
final class Eyes: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let lock = NSLock()
    var points: [(Int, Int)] = [], last = "", stream: SCStream?
    func start() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return emit(["t": now(), "e": "eyes", "ok": false, "why": "no display"]) }
            let c = SCStreamConfiguration()
            c.width = display.width; c.height = display.height
            c.pixelFormat = kCVPixelFormatType_32BGRA
            c.colorSpaceName = CGColorSpace.sRGB
            c.minimumFrameInterval = CMTime(value: 1, timescale: 120)
            c.showsCursor = false
            c.queueDepth = 6
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: c, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "eyes", qos: .userInteractive))
            try await s.startCapture()
            stream = s
            emit(["t": now(), "e": "eyes", "ok": true])
        } catch { emit(["t": now(), "e": "eyes", "ok": false, "why": "\(error)"]) }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { emit(["t": now(), "e": "eyes", "ok": false, "why": "\(error)"]) }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let image = buffer.imageBuffer else { return }
        let shown = CMTimeGetSeconds(buffer.presentationTimeStamp)
        let points = lock.withLock { self.points }
        guard !points.isEmpty else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let row = CVPixelBufferGetBytesPerRow(image), w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
        let colors = points.map { x, y -> [Int] in
            guard x < w, y < h else { return [] }
            let p = base.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self)
            return [Int(p[2]), Int(p[1]), Int(p[0])]
        }
        let text = "\(colors)"
        if text != last { last = text; emit(["t": shown, "e": "seen", "c": colors]) }
    }
}

func press(_ code: CGKeyCode) {
    let source = CGEventSource(stateID: .hidSystemState), option: CGKeyCode = 58
    func post(_ key: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
    post(option, true, .maskAlternate); post(code, true, .maskAlternate)
    post(code, false, .maskAlternate); post(option, false, [])
}

func record() {
    let eyes = Eyes()
    Task { await eyes.start() }
    let sampler = Thread { sample() }
    sampler.qualityOfService = .userInteractive
    sampler.start()
    Thread {
        while let line = readLine() {
            let p = line.split(separator: " ").map(String.init)
            switch p.first {
            case "key":
                emit(["t": now(), "e": "go", "tag": p[2]])
                press(CGKeyCode(UInt16(p[1])!))
            case "run":
                let process = Process()
                process.executableURL = URL(fileURLWithPath: p[2])
                process.arguments = Array(p.dropFirst(3))
                process.standardOutput = FileHandle.nullDevice
                let tag = p[1]
                process.terminationHandler = { emit(["t": now(), "e": "ran", "tag": tag, "status": Int($0.terminationStatus)]) }
                emit(["t": now(), "e": "go", "tag": tag])
                do { try process.run() } catch { emit(["t": now(), "e": "ran", "tag": tag, "status": -1]) }
            case "end":
                NSRunningApplication(processIdentifier: pid_t(p[1])!)?.terminate()
                emit(["t": now(), "e": "end", "pid": Int(p[1])!])
            case "points":
                eyes.lock.withLock { eyes.points = p.dropFirst().map { let c = $0.split(separator: ","); return (Int(c[0])!, Int(c[1])!) }; eyes.last = "" }
            case "quit": exit(0)
            default: break
            }
        }
        exit(0)
    }.start()
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) {
        let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        emit(["t": now(), "e": "activated", "pid": Int(app?.processIdentifier ?? 0)])
    }
    RunLoop.main.run()
}

// MARK: The second program

func setFlag(_ pid: pid_t, _ on: Bool) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, on as CFBoolean)
}
func assist(_ pid: pid_t) {
    let waits = [5, 8, 12, 20, 35, 55, 80]
    var turn = 0
    setFlag(pid, true)
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) {
        guard ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == pid else { return }
        let wait = waits[turn % waits.count]
        turn += 1
        emit(["t": now(), "e": "assist", "pid": Int(pid), "wait": wait])
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(wait)) { setFlag(pid, true) }
    }
    RunLoop.main.run()
}

// MARK: Calibration

func calibrate(_ pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &value)
    guard let window = (value as? [AXUIElement])?.first else { return emit(["error": "no window"]) }
    func ms(_ body: () -> Void) -> Double {
        let times = (0..<7).map { _ in let t = now(); body(); return (now() - t) * 1000 }.sorted()
        return r1(times[3])
    }
    var point = CGPoint(x: 100, y: 120), size = CGSize(width: 640, height: 400), odd = false
    func write(_ name: String, _ v: AXValue) { AXUIElementSetAttributeValue(window, name as CFString, v) }
    var out: [String: Any] = [:]
    setFlag(pid, false)
    out["read flag"] = ms { var v: CFTypeRef?; AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &v) }
    out["set flag"] = ms { setFlag(pid, false) }
    out["read frame"] = ms { var v: CFArray?; AXUIElementCopyMultipleAttributeValues(window, ["AXPosition", "AXSize"] as CFArray, [], &v) }
    out["set position"] = ms { odd.toggle(); point.x = odd ? 100 : 130; write("AXPosition", AXValueCreate(.cgPoint, &point)!) }
    out["set size"] = ms { odd.toggle(); size.width = odd ? 640 : 680; write("AXSize", AXValueCreate(.cgSize, &size)!) }
    for on in [false, true] {
        point = CGPoint(x: 40, y: 60); write("AXPosition", AXValueCreate(.cgPoint, &point)!)
        usleep(600_000)
        setFlag(pid, on)
        var seen: [String] = [], first = 0.0, last = 0.0
        let done = DispatchSemaphore(value: 0)
        Thread {
            let end = now() + 0.8
            while now() < end {
                let own = windowList().filter { $0.value[0] == Int(pid) }.sorted { $0.key < $1.key }
                if !own.isEmpty {
                    let text = own.map { "\($0.value[1]),\($0.value[2])" }.joined(separator: " ")
                    if seen.last != text { seen.append(text); if seen.count > 1 { last = now() }; if seen.count == 2 { first = last } }
                }
                usleep(2000)
            }
            done.signal()
        }.start()
        usleep(50_000)
        point = CGPoint(x: 330, y: 260); write("AXPosition", AXValueCreate(.cgPoint, &point)!)
        done.wait()
        out[on ? "steps with flag" : "steps without flag"] = seen.count - 1
        out[on ? "slide ms with flag" : "slide ms without flag"] = r1(max(0, last - first) * 1000)
    }
    setFlag(pid, false)
    emit(out)
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "record": record()
case "assist": assist(pid_t(arguments[2])!)
case "flag": setFlag(pid_t(arguments[2])!, true)
case "ax": calibrate(pid_t(arguments[2])!)
default:
    let screen = NSScreen.screens[0], f = screen.frame, v = screen.visibleFrame
    emit(["screen": [f.minX, 0, f.width, f.height], "area": [v.minX, f.maxY - v.maxY, v.width, v.height], "scale": screen.backingScaleFactor,
          "displays": NSScreen.screens.count, "hz": screen.maximumFramesPerSecond, "accessibility": AXIsProcessTrusted(),
          "screenRecording": CGPreflightScreenCaptureAccess(), "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
          "macOS": ProcessInfo.processInfo.operatingSystemVersionString])
}
