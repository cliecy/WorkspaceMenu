import AppKit

// Can a program that listens to no keys tell a ⌘Tab from a ⌘V, once both are over? Asks macOS for the time of the last events, before and after
// each, and notes when another app is in front. Only on a hosted Mac.

func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
let source = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) {
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)!
    event.flags = flags
    event.post(tap: .cghidEventTap)
}
let states: [(String, CGEventSourceStateID)] = [("hid", .hidSystemState), ("session", .combinedSessionState)]
let kinds: [(String, CGEventType)] = [("down", .keyDown), ("up", .keyUp), ("flags", .flagsChanged)]
func lasts() -> [Double] { states.flatMap { state in kinds.map { now() - CGEventSource.secondsSinceLastEventType(state.1, eventType: $0.1) * 1000 } } }
func counts() -> [Int] { states.flatMap { state in kinds.map { Int(CGEventSource.counterForEventType(state.1, eventType: $0.1)) } } }
var frontAt: Double?, frontName = ""
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { note in
    frontAt = now()
    frontName = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName ?? "?"
}
func text(_ value: Double) -> String { String(format: "%.0f", value) }
var out = "columns after Command went up, ms since Command went down: hid down/up/flags, session down/up/flags; then how many more events of each\n"
let command: CGKeyCode = 55
for (name, code, held) in [("Tab", 48, 30), ("Tab", 48, 100), ("Tab", 48, 400), ("V", 9, 30), ("V", 9, 100), ("C", 8, 30), ("grave", 50, 30)] as [(String, CGKeyCode, Int)] {
    for _ in 1 ... 10 {
        frontAt = nil
        frontName = ""
        wait(1.2)
        let before = counts(), start = now()
        key(command, true, .maskCommand); wait(0.02)
        key(code, true, .maskCommand); wait(0.015)
        key(code, false, .maskCommand); wait(Double(held) / 1000)
        key(command, false, [])
        let up = now()
        frontAt = nil
        wait(0.006)
        let early = lasts()
        wait(0.6)
        let after = lasts(), more = zip(counts(), before).map { $0 - $1 }
        out += "\(name) held \(held): up at \(text(up - start)); early \(early.map { text($0 - start) }.joined(separator: " ")); late \(after.map { text($0 - start) }.joined(separator: " ")); more \(more); front \(frontAt.map { text($0 - up) + " ms after up, " + frontName } ?? "none")\n"
    }
}
try! (out + "# done\n").write(toFile: "/tmp/front/result.txt", atomically: true, encoding: .utf8)
exit(0)
