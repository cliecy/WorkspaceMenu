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
