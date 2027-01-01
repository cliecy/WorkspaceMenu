import AppKit
import Carbon
import Common

/// WorkspaceMenu: what happened in the last switches, for test builds. Off unless
/// `defaults write local.cliecy.WorkspaceMenu switchLog -bool YES` was set when the app started. App names, times and frames.
/// No titles, no pictures.
///
/// The main thread only makes the lines. A queue of its own writes them.
@MainActor
final class SwitchLog {
    static let shared: SwitchLog? = UserDefaults.standard.bool(forKey: "switchLog") ? SwitchLog() : nil

    private static let mostSwitches = 400
    private nonisolated static let mostBytes = 20_000_000

    private struct Switch {
        let began: Int
        var lines: [String] = []
        /// Since when a window is missing from the screen that should be there, and nothing else is.
        var fault: String?
    }

    private let files = Files()
    private var switches: [Switch] = []
    private var asked: [Int: (window: UInt32, at: Int)] = [:]
    private var commandAt = 0

    /// What came before a wish: how much of the time until then belongs to macOS, the command and the app in front. From `begun` on
    /// it is ours: the command starts, is done, the callbacks and rules have run, the windows are in the tree. Seconds since the Mac started.
    enum Step: String, CaseIterable { case key, heard, command, front, begun, done, rules, tree }
    private var steps: [Step: Double] = [:]

    func reached(_ step: Step) {
        let now = ProcessInfo.processInfo.systemUptime
        if step == .command { steps = steps.filter { $0.key == .key || $0.key == .heard } } // Of a command that wished for nothing
        if step == .heard { steps = [.key: GetCurrentEvent().map(GetEventTime) ?? now] }
        steps[step] = now
    }

    private func takeSteps() -> String {
        defer { steps = [:] }
        let now = ProcessInfo.processInfo.systemUptime
        return Step.allCases.compactMap { step in steps[step].map { "\(step) \(Int((now - $0) * 1000))" } }.joined(separator: ", ")
    }

    /// Something that led to no switch, such as a swipe that a row didn't take. It belongs to no command.
    func note(_ text: String) { files.append(["\(Self.clock()) \(text)"]) }

    func note(_ event: SwitchOwner.Event, _ actions: [SwitchOwner.Action], _ state: SwitchOwner.State, _ time: Int, _ name: (UInt32) -> String?) {
        func called(_ id: UInt32) -> String { "\(name(id) ?? "?")#\(id)" }
        if case .wish(let wish) = event, wish.focus != nil {
            if let last = switches.last { files.append(last.lines) }
            switches.append(Switch(began: time))
            if switches.count > Self.mostSwitches { switches.removeFirst() }
            commandAt = time
        }
        if switches.isEmpty { switches.append(Switch(began: time)) }
        var text: String
        switch event {
            case .wish(let wish):
                let scenes = wish.scenes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.workspace)[\($0.value.windows.map { called($0.window) }.joined(separator: " "))]" }
                text = "wish \(wish.number) \(scenes.joined(separator: " ")) focus \(wish.focus.map { "\($0) (ms before: \(takeSteps()))" } ?? "-") for \(Self.cause)"
            case .looked(let frames):
                text = "looked " + (frames.map { frames in
                    frames.sorted { $0.key < $1.key }.map { "\(called($0.key)) \($0.value.map(Self.text) ?? "-")" }.joined(separator: ", ")
                } ?? "unusable")
            case .answered(let number, let answer):
                let ask = asked[number]
                text = "answered \(number) \(ask.map { "\(called($0.window)) after \(time - $0.at) ms" } ?? "") \(answer)"
                if let ask, time - ask.at > 100 { fault("slow answer: \(called(ask.window)) \(time - ask.at) ms") }
                if case .moved = answer {} else { asked[number] = nil }
            default: text = "\(event)"
        }
        for action in actions {
            switch action {
                case .ask(let id, let frame, let sizing, let number):
                    asked[number] = (id, time)
                    text += "\n    → ask \(number) \(called(id)) \(Self.text(frame))\(sizing ? "" : " (place only)")"
                case .park(let id, _, let number):
                    asked[number] = (id, time)
                    text += "\n    → park \(number) \(called(id))"
                case .look, .wake: break
                default: text += "\n    → \(action)"
            }
        }
        switches[switches.count - 1].lines.append("\(Self.clock()) +\(time - commandAt) \(text)")
        if case .looked(.some) = event { judge(state, time, called) }
    }

    private func judge(_ state: SwitchOwner.State, _ time: Int, _ called: (UInt32) -> String) {
        for (id, window) in state.windows where window.isWanted {
            guard case .at = window.goal, window.reachedAt == nil else { continue }
            if window.tries >= SwitchOwner.Limit.tries, window.ask == nil { fault("given up: \(called(id))") }
        }
        // Later than 60 ms after the command, a display with windows to show has none of them, and no old one either
        guard time - commandAt > 60 else { return }
        for stage in state.stages where !stage.isOutOfSight {
            let ids = stage.scene?.windows.map(\.window) ?? []
            if ids.isEmpty { continue }
            let isAnyThere = state.windows.contains { _, window in
                window.display == stage.display.id && window.seen.map {
                    let part = stage.display.area.intersection($0)
                    return !part.isNull && part.width > 2 && part.height > 2
                } ?? false
            }
            if !isAnyThere { fault("no window on display \(stage.display.id) \(time - commandAt) ms after the command") }
        }
    }

    /// The first one of a switch. The rest of the switch is copied too, a second later.
    private func fault(_ text: String) {
        guard let index = switches.indices.last, switches[index].fault == nil else { return }
        switches[index].fault = text
        let began = switches[index].began
        Task.startUnstructured { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let found = self.switches.first(where: { $0.began == began }) else { return }
            self.files.keep(["", "FAULT \(text)"] + found.lines)
        }
    }

    /// What the engine lays out for. The names of notices only: a command or a window can tell more than belongs here.
    private static var cause: String {
        switch refreshSessionEvent {
            case .globalObserver(let name), .ax(let name): name
            case let event?: String("\(event)".prefix { $0.isLetter })
            case nil: "a step"
        }
    }

    private static func text(_ frame: CGRect) -> String { "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" }

    private static func clock() -> String {
        let ms = Int(Date().timeIntervalSince1970 * 1000) + TimeZone.current.secondsFromGMT() * 1000
        func part(_ unit: Int, _ count: Int) -> String { String(100 + ms / unit % count).suffix(2).description }
        return "\(part(3_600_000, 24)):\(part(60000, 60)):\(part(1000, 60)).\(String(1000 + ms % 1000).suffix(3))"
    }

    private final class Files: Sendable {
        private let queue = DispatchQueue(label: "SwitchLog", qos: .utility)
        private let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/WorkspaceMenu")

        init() { queue.async { [folder] in try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } }

        func append(_ lines: [String]) { write(lines, to: "switches.log", most: SwitchLog.mostBytes / 2, replacesOld: true) }
        func keep(_ lines: [String]) { write(lines, to: "switch-faults.log", most: SwitchLog.mostBytes, replacesOld: false) }

        /// Full: the file before it goes, or nothing more is written.
        private func write(_ lines: [String], to name: String, most: Int, replacesOld: Bool) {
            if lines.isEmpty { return }
            queue.async { [folder] in
                let file = folder.appendingPathComponent(name)
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                if size > most {
                    if !replacesOld { return }
                    let old = folder.appendingPathComponent("switches.old.log")
                    try? FileManager.default.removeItem(at: old)
                    try? FileManager.default.moveItem(at: file, to: old)
                }
                if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
                guard let handle = try? FileHandle(forWritingTo: file) else { return }
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
            }
        }
    }
}
