@testable import AppBundle
import AppKit
import Common
import Testing

/// A mouse button that stands for a key does exactly what the key does, with whatever the configuration says at that moment.
@MainActor
@Suite(.serializedGlobally)
struct MouseBindingsTest {
    private func makeBench() async throws -> PassBench {
        let bench = try await PassBench()
        for (label, workspace) in [("a", "1"), ("b", "1"), ("c", "2")] { bench.window(label, on: workspace) }
        bench.refreshesFollow = true
        for name in ["2", "1"] { try await bench.show(name) }
        return bench
    }

    private func load(_ text: String) async {
        let parsed = parseConfig(text)
        #expect(parsed.errors.isEmpty)
        config.modes = parsed.config.modes
        config.keyMapping = parsed.config.keyMapping
        resetHotKeys()
        await activateMode_nonCancellable(activeMode)
    }

    private static let keys = """
        [mode.main.binding]
        alt-1 = 'workspace 1'
        alt-2 = 'workspace 2'
        alt-h = 'focus left'
        alt-l = 'focus right'
        alt-shift-semicolon = 'mode service'
        [mode.service.binding]
        esc = 'mode main'
        2 = ['workspace 2', 'mode main']
        """

    @Test func aButtonDoesWhatTheKeyDoes() async throws {
        let bench = try await makeBench()
        await load(Self.keys)
        #expect(bench["b"].focusWindow())
        #expect(workspaceMenuRunBinding("alt-h", mode: "main"))
        try await bench.settle()
        #expect(globalFocus.windowOrNil === bench["a"])
        TestKey.press("alt-l")
        try await bench.settle()
        #expect(globalFocus.windowOrNil === bench["b"])
        #expect(workspaceMenuRunBinding("alt-2", mode: "main"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2" && !bench["c"].isInCorner)
        try await bench.finish()
    }

    /// A swipe or a click on a number does what `aerospace workspace` does, without that program.
    @Test func toAWorkspaceInTheApp() async throws {
        let bench = try await makeBench()
        for (name, window) in [("2", "c"), ("2", "c"), ("1", "b")] {
            var hasSwitched: Bool?
            workspaceMenuSwitch(["workspace", "--", name]) { hasSwitched = $0 }
            try await bench.settle()
            #expect(hasSwitched == true && globalFocus.workspace.name == name && !bench[window].isInCorner)
        }
        var answers: [Bool] = []
        workspaceMenuSwitch(["workspace", "--", ""]) { answers.append($0) } // No name of a workspace
        TrayMenuModel.shared.isEnabled = false
        workspaceMenuSwitch(["workspace", "--", "2"]) { answers.append($0) }
        #expect(answers == [false, false])
        TrayMenuModel.shared.isEnabled = true
        #expect(globalFocus.workspace.name == "1")
        try await bench.finish()
    }

    /// A key of another mode runs without that mode, and one that starts a mode starts it.
    @Test func modes() async throws {
        let bench = try await makeBench()
        await load(Self.keys)
        #expect(workspaceMenuRunBinding("2", mode: "service"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2" && activeMode == mainModeId)
        #expect(!workspaceMenuHasBinding("2", mode: "main") && !workspaceMenuHasBinding("esc", mode: "gone"))
        #expect(workspaceMenuRunBinding("shift-alt-semicolon", mode: "main")) // Whichever way round
        try await bench.settle()
        #expect(activeMode == "service")
        // A main key works meanwhile, unlike on the keyboard
        #expect(workspaceMenuRunBinding("alt-1", mode: "main"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1" && activeMode == "service")
        #expect(workspaceMenuRunBinding("esc", mode: "service"))
        try await bench.settle()
        #expect(activeMode == mainModeId)
        try await bench.finish()
    }

    /// mouse-1: a held button has Escape while the mode begins whose way out it is.
    @Test(arguments: [false, true]) func escapeLeavesAModeThatBeganDuringAHold(isRenewed: Bool) async throws {
        let bench = try await makeBench()
        await load(Self.keys)
        TestKey.elsewhere = ["esc"]
        #expect(workspaceMenuRunBinding("alt-shift-semicolon", mode: "main"))
        try await bench.settle()
        #expect(activeMode == "service" && TestKey.taken == ["2"])
        TestKey.elsewhere = []
        if isRenewed { workspaceMenuRenewEscape() }
        #expect(TestKey.taken == (isRenewed ? ["esc", "2"] : ["2"]))
        TestKey.press("esc")
        try await bench.settle()
        #expect(activeMode == (isRenewed ? mainModeId : "service"))
        workspaceMenuRenewEscape() // Nothing to renew: main has no Escape, and must not get one
        #expect(!TestKey.taken.contains("esc") || !isRenewed)
        await activateMode_nonCancellable(mainModeId)
        try await bench.finish()
    }

    /// A button or a gesture with a command that no key of the config has.
    @Test func aCommandWithoutAKey() async throws {
        let bench = try await makeBench()
        await load("mode.main.binding.alt-9 = 'workspace 9'")
        #expect(bench["b"].focusWindow())
        #expect(workspaceMenuRunCommand("focus left"))
        try await bench.settle()
        #expect(globalFocus.windowOrNil === bench["a"])
        #expect(workspaceMenuRunCommand("move-node-to-workspace --focus-follows-window 2"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2" && globalFocus.windowOrNil === bench["a"])
        for wrong in ["focus nowhere", "exec-and-forget open -a Notes", "eval 'focus left'", "--help"] { #expect(!workspaceMenuRunCommand(wrong), "\(wrong)") }
        // Pressed, and paused before it ran
        #expect(workspaceMenuRunCommand("workspace 1"))
        TrayMenuModel.shared.isEnabled = false
        #expect(!workspaceMenuRunCommand("workspace 1"))
        await bench.pass(100)
        TrayMenuModel.shared.isEnabled = true
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2")
        try await bench.finish()
    }

    /// The tests run on somebody's Mac while they work on it: nobody's pointer jumps. No mouse stops at such a place by itself.
    @Test func noTestMovesTheRealPointer() async throws {
        let place = CGPoint(x: 611.40625, y: 433.59375)
        #expect(workspaceMenuMovePointer(place))
        try await Task.sleep(for: .milliseconds(100))
        #expect(CGEvent(source: nil)?.location != place)
    }

    /// The host hears of it first, then the pointer goes to the same place. No real event here.
    @Test func moveMouseGoesThroughOnePlace() async throws {
        let (move, told) = (workspaceMenuMovePointer, workspaceMenuPointerMoved)
        defer { (workspaceMenuMovePointer, workspaceMenuPointerMoved) = (move, told) }
        let bench = try await makeBench()
        var steps: [String] = []
        workspaceMenuPointerMoved = { steps.append("told \($0)") }
        workspaceMenuMovePointer = { steps.append("moved \($0)"); return true }
        let center = globalFocus.workspace.workspaceMonitorInfo.rect.center.asCGPoint
        #expect(workspaceMenuRunCommand("move-mouse monitor-force-center"))
        try await bench.settle()
        #expect(steps == ["told \(center)", "moved \(center)"])
        try await bench.finish()
    }

    @Test func aChangedOrRemovedKey() async throws {
        let bench = try await makeBench()
        await load(Self.keys)
        await load(Self.keys.replacingOccurrences(of: "alt-h = 'focus left'", with: "alt-h = 'workspace 2'"))
        #expect(workspaceMenuRunBinding("alt-h", mode: "main"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2")
        await load("mode.main.binding.alt-1 = 'workspace 1'")
        #expect(!workspaceMenuHasBinding("alt-h", mode: "main") && !workspaceMenuRunBinding("alt-h", mode: "main"))
        #expect(!workspaceMenuRunBinding("not a key", mode: "main"))
        try await bench.settle()
        #expect(globalFocus.workspace.name == "2")
        try await bench.finish()
    }

    @Test func nothingHappensWhilePaused() async throws {
        let bench = try await makeBench()
        await load(Self.keys)
        // Pressed, and paused before it ran
        #expect(workspaceMenuRunBinding("alt-2", mode: "main"))
        TrayMenuModel.shared.isEnabled = false
        #expect(!workspaceMenuRunBinding("alt-2", mode: "main"))
        await bench.pass(100)
        TrayMenuModel.shared.isEnabled = true
        try await bench.settle()
        #expect(globalFocus.workspace.name == "1")
        try await bench.finish()
    }
}
