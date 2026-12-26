@testable import AppBundle
import AppKit
import Common
import Testing

/// One arrangement whose frames are recorded in GoldenFrames.swift.
///
/// A rewrite of the layout uses the same cases: for each of `GoldenCase.all` make a `PassBench` with `makeBench()`,
/// call `prepare`, compute the frames its own way instead of `bench.onePass()`, and give them to `GoldenFrames.differences`.
/// After `prepare` the tree, the focus and the displays are what the pass will find. Window modes and kept layouts are
/// applied by the pass itself (`enforceWorkspaceWindowModes`, `conformWorkspaceLayouts`).
struct GoldenCase: Sendable, CustomTestStringConvertible {
    let name: String
    let displays: [BenchDisplay]
    var gaps = false
    /// Everything up to the pass whose frames count.
    let prepare: @MainActor @Sendable (PassBench) async throws -> Void

    var testDescription: String { name }

    @MainActor func makeBench() async throws -> PassBench {
        try await PassBench(displays, gaps: gaps ? Gaps(inner: .init(vertical: 10, horizontal: 14), outer: .init(left: 8, bottom: 6, top: 12, right: 20)) : .zero)
    }
}

/// What one window was asked for. Nil parts were not asked for.
struct GoldenFrame: Equatable {
    var topLeft: Point?
    var size: CGSize?
}

@MainActor
enum GoldenFrames {
    /// How far a frame may be from the recorded one, in points.
    nonisolated static let tolerance: CGFloat = 0.5

    static let recorded: [String: [String: GoldenFrame]] = Dictionary(uniqueKeysWithValues: goldenFrames.split(separator: "\n").map { line in
        let parts = line.split(separator: ": ", maxSplits: 1)
        let frames = parts[1].split(separator: "; ").map { text -> (String, GoldenFrame) in
            let words = text.split(separator: " ")
            func numbers(_ text: Substring, _ separator: Character) -> [CGFloat] { text.split(separator: separator).map { CGFloat(Double($0)!) } }
            var frame = GoldenFrame()
            for word in words.dropFirst() where word != "stays" {
                if word.contains(",") { let n = numbers(word, ","); frame.topLeft = Point(x: n[0], y: n[1]) }
                if word.contains("x") { let n = numbers(word, "x"); frame.size = CGSize(width: n[0], height: n[1]) }
            }
            return (String(words[0]), frame)
        }
        return (String(parts[0]), Dictionary(uniqueKeysWithValues: frames))
    })

    /// Where the frames are not the recorded ones, in words. Empty when all are.
    static func differences(_ name: String, _ frames: [String: GoldenFrame]) -> [String] {
        guard let golden = recorded[name] else { return ["\(name) is not recorded"] }
        return Set(golden.keys).union(frames.keys).sorted().compactMap { window in
            let old = golden[window], new = frames[window]
            func isNear(_ a: CGFloat?, _ b: CGFloat?) -> Bool {
                if let a, let b { abs(a - b) <= tolerance } else { a == nil && b == nil }
            }
            if let old, let new, isNear(old.topLeft?.x, new.topLeft?.x), isNear(old.topLeft?.y, new.topLeft?.y),
               isNear(old.size?.width, new.size?.width), isNear(old.size?.height, new.size?.height) { return nil }
            return "\(name): \(window) was \(old.map(text) ?? "missing"), is \(new.map(text) ?? "missing")"
        }
    }

    /// What the engine asked for since `bench.forgetAsked()`.
    static func asked(_ bench: PassBench) -> [String: GoldenFrame] {
        Dictionary(uniqueKeysWithValues: bench.windows.map { ($0.label, GoldenFrame(topLeft: $0.asked.topLeft, size: $0.asked.size)) })
    }

    static func text(_ frame: GoldenFrame) -> String {
        func text(_ value: CGFloat) -> String {
            let rounded = (value * 100).rounded() / 100
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(Double(rounded))
        }
        let parts = [frame.topLeft.map { "\(text($0.x)),\(text($0.y))" }, frame.size.map { "\(text($0.width))x\(text($0.height))" }].compactMap(\.self)
        return parts.isEmpty ? "stays" : parts.joined(separator: " ")
    }

    static func line(_ name: String, _ frames: [String: GoldenFrame]) -> String {
        "\(name): " + frames.sorted { $0.key < $1.key }.map { "\($0.key) \(text($0.value))" }.joined(separator: "; ")
    }

    static func save(_ lines: [String]) throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "GoldenFrames.swift")
        let old = try String(contentsOf: file, encoding: .utf8)
        let head = old.prefix(upTo: old.range(of: "\"\"\"\n")!.upperBound)
        try (head + lines.joined(separator: "\n") + "\n\"\"\"\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Today's frames: the five layouts, custom layouts, both display shapes, gaps, fullscreen, free windows, two displays,
/// the Dock on each side and the places where hidden windows are parked.
@MainActor
@Suite(.serializedGlobally)
struct GoldenFramesTest {
    @Test func theFramesAreTheRecordedOnes() async throws {
        let isRecording = ProcessInfo.processInfo.environment["WM_RECORD_GOLDEN"] == "1"
        #expect(Set(GoldenCase.all.map(\.name)).count == GoldenCase.all.count, "Two cases have the same name")
        var lines: [String] = []
        var differences: [String] = []
        for golden in GoldenCase.all {
            let bench = try await golden.makeBench()
            try await golden.prepare(bench)
            bench.forgetAsked()
            try await bench.onePass()
            var frames = GoldenFrames.asked(bench)
            // Nobody asks a window that is where it belongs
            for window in bench.windows where !isRecording && frames[window.label] == GoldenFrame() {
                guard let golden = GoldenFrames.recorded[golden.name]?[window.label] else { continue }
                frames[window.label] = GoldenFrame(topLeft: golden.topLeft.map { _ in window.frame.topLeftCorner }, size: golden.size.map { _ in window.frame.size })
            }
            for window in bench.windows where !isRecording {
                guard let old = GoldenFrames.recorded[golden.name]?[window.label] else { continue }
                if old.size != nil, frames[window.label]?.size == nil { frames[window.label]?.size = window.frame.size } // It had it
                // It keeps its size, or takes that of its slot where nobody sees it
                if old.size == nil, window.isInCorner || frames[window.label]?.size == window.frame.size { frames[window.label]?.size = nil }
                // macOS has put it out of sight, and any such place will do
                if window.isInCorner, window.asked.topLeft == nil { frames[window.label]?.topLeft = old.topLeft }
            }
            lines.append(GoldenFrames.line(golden.name, frames))
            if !isRecording { differences += GoldenFrames.differences(golden.name, frames) }
            try await bench.finish()
        }
        if isRecording {
            try GoldenFrames.save(lines)
            Issue.record("Recorded \(lines.count) cases in GoldenFrames.swift. Read the diff, then run again without WM_RECORD_GOLDEN.")
            return
        }
        #expect(differences.isEmpty, "\(differences.joined(separator: "\n"))")
        let gone = Set(GoldenFrames.recorded.keys).subtracting(GoldenCase.all.map(\.name)).sorted()
        #expect(gone.isEmpty, "Recorded, but no longer a case: \(gone)")
    }

    @Test func aFrameHalfAPointOffIsFineAndMoreIsNot() throws {
        let (name, frames) = try #require(GoldenFrames.recorded.first { $0.value.contains { $0.value.size != nil } })
        let window = try #require(frames.first { $0.value.size != nil }).key
        var near = frames, far = frames, missing = frames
        near[window]!.size!.width += 0.45
        far[window]!.size!.width += 0.6
        missing[window] = nil
        #expect(GoldenFrames.differences(name, near).isEmpty)
        #expect(GoldenFrames.differences(name, far).count == 1)
        #expect(GoldenFrames.differences(name, missing).count == 1)
    }
}

// MARK: - Cases

extension GoldenCase {
    static let all: [GoldenCase] = layouts + turned + custom + freeTrees + fullscreen + freeWindows + twoDisplays + parking

    @MainActor private static func keep(_ layouts: [String: LayoutRecipe]) {
        workspaceMenuSetTilingLayouts(default: .free, workspaces: layouts.mapValues { .shaped($0) })
    }

    @MainActor private static func open(_ bench: PassBench, _ count: Int, on workspace: String, prefix: String = "w") {
        for i in 1 ... count { bench.window("\(prefix)\(i)", on: workspace) }
    }

    /// Runs a command, waits, and lets the engine see what is in front now.
    @MainActor private static func run(_ bench: PassBench, _ commands: String...) async throws {
        for command in commands { bench.command(command); try await bench.settle(); try await bench.onePass() }
    }

    /// The window is in front, and the engine knows.
    @MainActor private static func focus(_ bench: PassBench, _ window: BenchWindow) {
        bench.click(window)
        #expect(window.focusWindow())
    }

    private static let shapes: [(String, [BenchDisplay])] = [("wide", .one), ("tall", .portrait)]

    /// The five layouts of the panel, with one to five windows.
    private static var layouts: [GoldenCase] {
        let five: [(String, LayoutRecipe?)] = [
            ("free tiling", nil), ("main window", .followScreen), ("even split", .evenSplit),
            ("grid", .grid(stacked: nil)), ("centered main", .centered(stacked: nil)),
        ]
        return five.flatMap { name, recipe in
            shapes.flatMap { shape, displays in
                [false, true].flatMap { gaps in
                    (1 ... 5).map { count in
                        GoldenCase(name: "\(name), \(shape)\(gaps ? ", gaps" : ""), \(count)", displays: displays, gaps: gaps) { bench in
                            if let recipe { keep(["1": recipe]) }
                            open(bench, count, on: "1")
                        }
                    }
                }
            }
        }
    }

    /// Directions the user fixed, and Maximize all.
    private static var turned: [GoldenCase] {
        let recipes: [(String, LayoutRecipe)] = [
            ("columns", .columns), ("rows", .rows), ("main left", .main), ("main top", .mainTop),
            ("grid across", .grid(stacked: false)), ("grid stacked", .grid(stacked: true)),
            ("centered across", .centered(stacked: false)), ("centered stacked", .centered(stacked: true)), ("maximize", .maximize),
        ]
        return recipes.flatMap { name, recipe in
            shapes.map { shape, displays in
                GoldenCase(name: "fixed \(name), \(shape), gaps, 4", displays: displays, gaps: true) { bench in
                    keep(["1": recipe])
                    open(bench, 4, on: "1")
                    focus(bench, bench.windows[1])
                }
            }
        }
    }

    private static var custom: [GoldenCase] {
        let slots = [CGRect(x: 0, y: 0, width: 0.3, height: 1), CGRect(x: 0.3, y: 0, width: 0.7, height: 0.4), CGRect(x: 0.3, y: 0.4, width: 0.7, height: 0.6)]
        let recipes: [(String, LayoutRecipe)] = [("custom slots", .customSlots(slots)), ("custom columns", .customColumns([1, 2, 1]))]
        return recipes.flatMap { name, recipe in
            shapes.flatMap { shape, displays in
                [2, 3, 5].map { count in // Fewer than slots, as many, more
                    GoldenCase(name: "\(name), \(shape), gaps, \(count)", displays: displays, gaps: true) { bench in
                        keep(["1": recipe])
                        open(bench, count, on: "1")
                    }
                }
            }
        }
    }

    /// Trees the user built or resized.
    private static var freeTrees: [GoldenCase] {
        shapes.flatMap { shape, displays in
            [
                GoldenCase(name: "free nested, \(shape), gaps", displays: displays, gaps: true) { bench in
                    open(bench, 5, on: "1")
                    let root = Workspace.get(byName: "1").rootTilingContainer
                    let stack = TilingContainer(parent: root, adaptiveWeight: 1, root.orientation.opposite, .tiles, index: INDEX_BIND_LAST)
                    let deck = TilingContainer(parent: stack, adaptiveWeight: 1, root.orientation, .accordion, index: INDEX_BIND_LAST)
                    bench.windows[1].bind(to: stack, adaptiveWeight: 2, index: 0)
                    for window in bench.windows[2...] { window.bind(to: deck, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
                    bench.windows[3].markAsMostRecentChild()
                },
                GoldenCase(name: "free resized, \(shape), gaps", displays: displays, gaps: true) { bench in
                    open(bench, 3, on: "1")
                    focus(bench, bench.windows[1])
                    try await bench.onePass()
                    try await run(bench, "resize smart +120")
                },
                GoldenCase(name: "main window resized, \(shape), gaps", displays: displays, gaps: true) { bench in
                    keep(["1": .followScreen])
                    open(bench, 3, on: "1")
                    focus(bench, bench.windows[0])
                    try await bench.onePass()
                    try await run(bench, "resize smart +150")
                    bench.window("w4", on: "1") // The main window keeps its share
                },
            ]
        }
    }

    private static var fullscreen: [GoldenCase] {
        shapes.flatMap { shape, displays in
            [("fullscreen", "fullscreen on"), ("fullscreen without outer gaps", "fullscreen on --no-outer-gaps")].map { name, command in
                GoldenCase(name: "\(name), \(shape), gaps", displays: displays, gaps: true) { bench in
                    keep(["1": .followScreen])
                    open(bench, 3, on: "1")
                    focus(bench, bench.windows[1])
                    try await run(bench, command)
                }
            } + [
                GoldenCase(name: "fullscreen ended by another window, \(shape), gaps", displays: displays, gaps: true) { bench in
                    keep(["1": .followScreen])
                    open(bench, 3, on: "1")
                    focus(bench, bench.windows[1])
                    try await run(bench, "fullscreen on")
                    focus(bench, bench.windows[2])
                },
                GoldenCase(name: "fullscreen coming back, \(shape), gaps", displays: displays, gaps: true) { bench in
                    keep(["1": .followScreen])
                    open(bench, 3, on: "1")
                    focus(bench, bench.windows[1])
                    try await run(bench, "fullscreen on", "workspace 2")
                    #expect(Workspace.get(byName: "1").focusWorkspace())
                },
            ]
        }
    }

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Rect {
        Rect(topLeftX: x, topLeftY: y, width: width, height: height)
    }

    private static var freeWindows: [GoldenCase] {
        [
            GoldenCase(name: "free windows that stay, wide", displays: .one) { bench in
                workspaceMenuSetWindowModes(default: .native, workspaces: [:])
                bench.window("a", on: "1", at: rect(100, 100, 700, 500))
                bench.window("b", on: "1", at: rect(1500, 800, 700, 500))
            },
            GoldenCase(name: "free windows coming back, wide", displays: .one) { bench in
                workspaceMenuSetWindowModes(default: .native, workspaces: [:])
                bench.window("a", on: "1", at: rect(100, 100, 700, 500))
                bench.window("b", on: "1", at: rect(1500, 800, 700, 500))
                bench.window("c", on: "2", at: rect(300, 200, 640, 480))
                try await run(bench, "workspace 2")
                #expect(Workspace.get(byName: "1").focusWorkspace())
            },
            GoldenCase(name: "free window over a layout coming back, tall, gaps", displays: .portrait, gaps: true) { bench in
                keep(["1": .followScreen])
                open(bench, 3, on: "1")
                bench.window("free", on: "1", floating: true, at: rect(200, 900, 500, 400))
                try await run(bench, "workspace 2")
                #expect(Workspace.get(byName: "1").focusWorkspace())
            },
            GoldenCase(name: "free window on the wrong display, two displays", displays: .wideAndTall) { bench in
                #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
                bench.window("home", on: "2", floating: true, at: rect(2000, 100, 500, 400))
                bench.window("away", on: "2", floating: true, at: rect(480, 340, 500, 400))
            },
            GoldenCase(name: "free window moved to a hidden workspace, two displays", displays: .wideAndTall) { bench in
                #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
                _ = bench.displays[1].bindWorkspace(Workspace.get(byName: "3"))
                let window = bench.window("a", on: "1", floating: true, at: rect(480, 340, 500, 400))
                try await bench.onePass()
                window.bindAsFloatingWindow(to: Workspace.get(byName: "3"))
                try await bench.onePass()
                #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "3")))
            },
            GoldenCase(name: "a free window that was floated from a layout, wide, gaps", displays: .one, gaps: true) { bench in
                keep(["1": .followScreen])
                open(bench, 4, on: "1")
                focus(bench, bench.windows[1])
                try await run(bench, "layout floating")
            },
        ]
    }

    private static var twoDisplays: [GoldenCase] {
        let arrangements: [(String, [BenchDisplay])] = [("side by side", .sideBySide), ("wide and tall", .wideAndTall)]
        return arrangements.flatMap { name, displays in
            [false, true].map { gaps in
                GoldenCase(name: "two displays, \(name)\(gaps ? ", gaps" : "")", displays: displays, gaps: gaps) { bench in
                    keep(["1": .followScreen, "2": .grid(stacked: nil)])
                    #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
                    open(bench, 3, on: "1", prefix: "a")
                    open(bench, 3, on: "2", prefix: "b")
                    bench.window("free", on: "2", floating: true, at: rect(2100, 200, 500, 400))
                }
            } + [
                GoldenCase(name: "a workspace moved to the other display, \(name)", displays: displays) { bench in
                    keep(["1": .followScreen])
                    open(bench, 3, on: "1", prefix: "a")
                    try await bench.onePass()
                    try await run(bench, "move-workspace-to-monitor --wrap-around next")
                },
                GoldenCase(name: "the second display was removed, \(name)", displays: displays) { bench in
                    keep(["1": .followScreen, "2": .followScreen])
                    #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2")))
                    open(bench, 2, on: "1", prefix: "a")
                    open(bench, 2, on: "2", prefix: "b")
                    try await bench.onePass()
                    bench.setDisplays(.one)
                    gcMonitors()
                },
            ]
        }
    }

    /// Where the windows of a hidden workspace go, and the layout beside the Dock.
    private static var parking: [GoldenCase] {
        let arrangements: [(String, [BenchDisplay])] = [
            ("wide", .one), ("tall", .portrait), ("Dock left", .dock(.left)), ("Dock right", .dock(.right)), ("Dock bottom", .dock(.bottom)),
            ("side by side", .sideBySide), ("wide and tall", .wideAndTall),
            ("one above the other", [.wide, BenchDisplay(2, "Below", x: 200, y: 1080, 1512, 982)]),
        ]
        return arrangements.map { name, displays in
            GoldenCase(name: "parked, \(name)", displays: displays) { bench in
                keep(["1": .followScreen, "3": .followScreen])
                if displays.count > 1 { #expect(bench.displays[1].setVisibleWorkspace(Workspace.get(byName: "2"))) }
                bench.window("hidden", on: "1")
                bench.window("hiddenFree", on: "1", floating: true, at: rect(300, 300, 600, 500))
                open(bench, 2, on: "3", prefix: "shown")
                try await bench.onePass()
                if displays.count > 1 {
                    #expect(bench.displays[1].bindWorkspace(Workspace.get(byName: "4")))
                    bench.window("hiddenThere", on: "4", at: rect(bench.displays[1].rect.minX + 100, bench.displays[1].rect.minY + 100, 600, 500))
                }
                #expect(bench.displays[0].bindWorkspace(Workspace.get(byName: "3")) && Workspace.get(byName: "3").focusWorkspace())
            }
        } + [
            GoldenCase(name: "paused shows everything, wide", displays: .one) { bench in
                keep(["1": .followScreen, "2": .evenSplit])
                open(bench, 2, on: "1", prefix: "a")
                open(bench, 2, on: "2", prefix: "b")
                bench.window("free", on: "2", floating: true, at: rect(300, 300, 600, 500))
                try await bench.onePass()
                try await run(bench, "workspace 2", "workspace 1")
                TrayMenuModel.shared.isEnabled = false
            },
        ]
    }
}
