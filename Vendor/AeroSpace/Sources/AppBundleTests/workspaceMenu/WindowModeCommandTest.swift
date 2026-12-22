@testable import AppBundle
import AppKit
import Common
import Foundation
import HotKey
import Testing

@MainActor private final class Recorder {
    var calls: [(command: String, action: String, workspace: String)] = []
    var count = 0
}

@MainActor
@Suite(.serializedGlobally)
struct WindowModeCommandTest {
    init() {
        setUpWorkspacesForTests()
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
        resetClosedWindowsCache()
        workspaceMenuActionHandler = nil
        workspaceMenuBindingsWillChange = nil
    }

    private func windowModeAction(_ raw: String) -> String? {
        if case .cmd(.cmd(let c)) = parseCommand(raw) { return (c as? WindowModeCommand)?.args.action.val }
        return nil
    }

    private func arrangeAction(_ raw: String) -> String? {
        if case .cmd(.cmd(let c)) = parseCommand(raw) { return (c as? ArrangeCommand)?.args.action.val }
        return nil
    }

    private func run(_ raw: String) async -> CmdResult {
        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    // MARK: - Parsing

    @Test func parseWindowModeAllActions() {
        for action in ["automatic", "on-demand", "native", "cycle", "toggle", "toggle-floating"] {
            assertNil(parseCommand("window-mode \(action)").errorOrNil)
            assertEquals(windowModeAction("window-mode \(action)"), action)
        }
    }

    @Test func parseWindowModeWithWorkspace() {
        assertNil(parseCommand("window-mode --workspace 3 cycle").errorOrNil)
        assertEquals(windowModeAction("window-mode --workspace 3 cycle"), "cycle")
    }

    @Test func parseWindowModeMissingAction() {
        let err = parseCommand("window-mode").errorOrNil
        #expect(err?.contains("Argument '<action>' is mandatory") == true, Comment(rawValue: "\(String(describing: err))"))
    }

    @Test func parseWindowModeExtraArg() {
        let err = parseCommand("window-mode cycle native").errorOrNil
        #expect(err?.contains("Unknown argument 'native'") == true, Comment(rawValue: "\(String(describing: err))"))
    }

    @Test func parseWindowModeUnknownFlag() {
        let err = parseCommand("window-mode --window-id 1 cycle").errorOrNil
        #expect(err?.contains("Unknown flag '--window-id'") == true, Comment(rawValue: "\(String(describing: err))"))
    }

    @Test func parseWindowModeDuplicateWorkspace() {
        let err = parseCommand("window-mode --workspace 1 --workspace 2 cycle").errorOrNil
        #expect(err?.contains("Duplicated flag") == true, Comment(rawValue: "\(String(describing: err))"))
    }

    @Test func parseWindowModeUnknownActionParses() {
        assertNil(parseCommand("window-mode bogus").errorOrNil)
        assertEquals(windowModeAction("window-mode bogus"), "bogus")
    }

    @Test func parseHelp() {
        testParseCommandHelp("window-mode --help")
        testParseCommandHelp("arrange -h")
    }

    @Test func parseArrange() {
        assertEquals(arrangeAction("arrange next"), "next")
        assertEquals(arrangeAction("arrange --workspace 2 my-layout"), "my-layout")
        assertEquals(arrangeAction("arrange undo"), "undo")
        let err = parseCommand("arrange").errorOrNil
        #expect(err?.contains("Argument '<action>' is mandatory") == true, Comment(rawValue: "\(String(describing: err))"))
    }

    @Test func actionsTableMatchesModes() {
        assertEquals(WindowModeCmdArgs.actions, ["automatic", "on-demand", "native", "cycle", "toggle", "toggle-floating"])
        assertTrue(Set(WorkspaceMenuWindowMode.allCases.map(\.rawValue)).isSubset(of: Set(WindowModeCmdArgs.actions)))
        assertEquals(WorkspaceMenuWindowMode.onDemand.rawValue, "on-demand")
        assertEquals(WindowModeCmdArgs.unifiedActions, ["keep-layout", "keep-layout-on", "keep-layout-off", "keep-layout-all",
                                                        "keep-layout-none", "keep-layout-all-toggle", "restore-previous"])
        assertTrue(Set(WindowModeCmdArgs.unifiedActions).isDisjoint(with: Set(WindowModeCmdArgs.actions)))
    }

    @Test func cmdKindRegistered() {
        assertEquals(CmdKind(rawValue: "window-mode"), .windowMode)
        assertEquals(CmdKind(rawValue: "arrange"), .arrange)
    }

    // MARK: - Running

    @Test func windowModeWithoutHandlerFails() async {
        let result = await run("window-mode cycle")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // 2
        assertEquals(result.stderr, ["window-mode is only available while WorkspaceMenu manages windows"])
        assertEquals(result.stdout, [])
    }

    @Test func arrangeWithoutHandlerFails() async {
        let result = await run("arrange next")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // 2
        assertEquals(result.stderr, ["arrange is only available while WorkspaceMenu manages windows"])
        assertEquals(result.stdout, [])
    }

    @Test func unknownActionNeverReachesHandler() async {
        let rec = Recorder()
        workspaceMenuActionHandler = { _, _, _ in rec.count += 1; return (true, "x") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("window-mode bogus")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // 2
        assertEquals(result.stderr, ["Unknown action 'bogus'. Possible values: keep-layout|keep-layout-on|keep-layout-off|keep-layout-all|keep-layout-none|keep-layout-all-toggle|restore-previous|automatic|on-demand|native|cycle|toggle|toggle-floating"])
        assertEquals(result.stdout, [])
        assertEquals(rec.count, 0)
    }

    @Test func handlerReceivesFocusedWorkspace() async {
        assertTrue(Workspace.get(byName: name).focusWorkspace())
        let rec = Recorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "done") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("window-mode on-demand")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["done"])
        assertEquals(result.stderr, [])
        assertEquals(rec.calls.count, 1)
        assertEquals(rec.calls.first?.command, "window-mode")
        assertEquals(rec.calls.first?.action, "on-demand")
        assertEquals(rec.calls.first?.workspace, name)
    }

    @Test func handlerReceivesWorkspaceFlag() async {
        assertTrue(Workspace.get(byName: "A").focusWorkspace())
        let rec = Recorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("arrange --workspace B next")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(rec.calls.count, 1)
        assertEquals(rec.calls.first?.command, "arrange")
        assertEquals(rec.calls.first?.action, "next")
        assertEquals(rec.calls.first?.workspace, "B")
        assertEquals(globalFocus.workspace.name, "A")
    }

    @Test func keepLayoutActionsReachTheHost() async {
        let rec = Recorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "") }
        defer { workspaceMenuActionHandler = nil }
        for action in WindowModeCmdArgs.unifiedActions {
            assertNil(parseCommand("window-mode \(action)").errorOrNil)
            assertEquals((await run("window-mode --workspace B \(action)")).exitCode.rawValue, 0)
        }
        assertEquals(rec.calls.map(\.action), WindowModeCmdArgs.unifiedActions)
        assertTrue(rec.calls.allSatisfy { $0.command == "window-mode" && $0.workspace == "B" })
    }

    @Test func arrangeForwardsArbitraryIds() async {
        let rec = Recorder()
        workspaceMenuActionHandler = { c, a, w in rec.calls.append((c, a, w)); return (true, "") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("arrange some-custom-id")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(rec.calls.count, 1)
        assertEquals(rec.calls.first?.command, "arrange")
        assertEquals(rec.calls.first?.action, "some-custom-id")
    }

    @Test func handlerEmptySuccessMessage() async {
        workspaceMenuActionHandler = { _, _, _ in (true, "") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("window-mode toggle")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, [])
    }

    @Test func handlerFailure() async {
        workspaceMenuActionHandler = { _, _, _ in (false, "nope") }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("window-mode native")
        assertEquals(result.exitCode.rawValue, BinaryExitCode.fail.rawValue) // 2
        assertEquals(result.stderr, ["nope"])
        assertEquals(result.stdout, [])
    }

    @Test func handlerAsyncSuspension() async {
        workspaceMenuActionHandler = { _, _, _ in
            await Task.yield()
            return (true, "ok")
        }
        defer { workspaceMenuActionHandler = nil }
        let result = await run("arrange next")
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["ok"])
    }

    // MARK: - Host API

    @Test func sessionNilBeforeEngineReady() async {
        assertEquals(workspaceMenuEngineReady, false)
        let rec = Recorder()
        let result: Int? = await workspaceMenuSession { rec.count += 1; return 1 }
        assertNil(result)
        assertEquals(rec.count, 0)
    }

    @Test func configuredShortcutsEmpty() {
        config.modes = [mainModeId: Mode(bindings: [:])]
        assertTrue(workspaceMenuConfiguredShortcuts().isEmpty)
    }

    @Test func configuredShortcutsAllModes() {
        let cmd = parseCommand("workspace 1").cmdOrDie
        let b1 = HotkeyBinding(.option, .h, cmd)
        let b2 = HotkeyBinding([.option, .shift], .j, cmd)
        let b3 = HotkeyBinding([], .f1, cmd)
        config.modes = [
            mainModeId: Mode(bindings: [b1.descriptionWithKeyCode: b1]),
            "service": Mode(bindings: [b2.descriptionWithKeyCode: b2, b3.descriptionWithKeyCode: b3]),
        ]
        let shortcuts = workspaceMenuConfiguredShortcuts()
        assertEquals(shortcuts.count, 3)
        let actual = Set(shortcuts.map { "\($0.keyCode)-\($0.modifiers)" })
        let expected: Set<String> = [
            "\(Key.h.carbonKeyCode)-\(NSEvent.ModifierFlags.option.rawValue)",
            "\(Key.j.carbonKeyCode)-\(NSEvent.ModifierFlags([.option, .shift]).rawValue)",
            "\(Key.f1.carbonKeyCode)-0",
        ]
        assertEquals(actual, expected)
    }

    @Test func bindingsWillChangeCalledOnModeActivation() async {
        let rec = Recorder()
        workspaceMenuBindingsWillChange = { rec.count += 1 }
        defer { workspaceMenuBindingsWillChange = nil }
        config.modes = [mainModeId: Mode(bindings: [:])]
        await activateMode_nonCancellable(mainModeId)
        assertEquals(rec.count, 1)
        await activateMode_nonCancellable(mainModeId)
        assertEquals(rec.count, 2)
    }

    @Test func windowModeLookup() {
        workspaceMenuSetWindowModes(default: .native, workspaces: ["a": .automatic, "c": .onDemand])
        defer { workspaceMenuSetWindowModes(default: .automatic, workspaces: [:]) }
        let a = Workspace.get(byName: "a")
        assertEquals(a.windowMode, .automatic)
        assertEquals(a.floatsByMode, false)
        let b = Workspace.get(byName: "b")
        assertEquals(b.windowMode, .native)
        assertEquals(b.floatsByMode, true)
        let c = Workspace.get(byName: "c")
        assertEquals(c.windowMode, .onDemand)
        assertEquals(c.floatsByMode, true)
    }

    @Test func setWindowModesResetsCacheOnlyOnChange() {
        defer { workspaceMenuSetWindowModes(default: .automatic, workspaces: [:]) }
        TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        workspaceMenuSetWindowModes(default: .automatic, workspaces: ["x": .native])
        cacheClosedWindowIfNeeded()
        assertTrue(isInClosedWindowsCache(1))

        // Same modes, different tiling preferences: the cache survives
        workspaceMenuSetWindowModes(default: .automatic, workspaces: ["x": .native], tiling: ["x": "v_accordion"])
        assertTrue(isInClosedWindowsCache(1))

        // Different default
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: ["x": .native])
        assertFalse(isInClosedWindowsCache(1))

        // Only one override changes
        cacheClosedWindowIfNeeded()
        assertTrue(isInClosedWindowsCache(1))
        workspaceMenuSetWindowModes(default: .onDemand, workspaces: ["x": .automatic])
        assertFalse(isInClosedWindowsCache(1))
    }

    // MARK: - CompletableFuture

    @Test func completableFutureTimeoutReturnsNil() {
        let f = CompletableFuture<Int>()
        let start = Date()
        assertNil(f.blockingGet(timeout: .milliseconds(100)))
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed >= 0.09, Comment(rawValue: "\(elapsed)"))
        #expect(elapsed < 1.0, Comment(rawValue: "\(elapsed)"))
    }

    @Test func completableFutureCompletedBeforeGet() {
        let f = CompletableFuture<Int>()
        f.complete(5)
        assertEquals(f.blockingGet(timeout: .seconds(1)), 5)
    }

    @Test func completableFutureCompletedFromOtherThread() {
        let f = CompletableFuture<Int>()
        let start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { f.complete(7) }
        assertEquals(f.blockingGet(timeout: .seconds(2)), 7)
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 1, Comment(rawValue: "\(elapsed)"))
    }

    @Test func completableFutureOptionalNil() {
        let f = CompletableFuture<Int?>()
        f.complete(nil)
        let r: Int?? = f.blockingGet(timeout: .seconds(1))
        assertTrue(r != nil) // the outer optional reports arrival
        assertTrue((r ?? 1) == nil) // the inner value is nil
    }

    @Test func completableFutureValueConsumedOnce() {
        let f = CompletableFuture<Int>()
        f.complete(3)
        assertEquals(f.blockingGet(timeout: .seconds(1)), 3)
        // The semaphore signal was consumed by the first get
        assertNil(f.blockingGet(timeout: .milliseconds(50)))
    }

    @Test func blockingGetStillWorks() {
        let f = CompletableFuture<Int>()
        f.complete(9)
        assertEquals(f.blockingGet(), 9)
    }
}
