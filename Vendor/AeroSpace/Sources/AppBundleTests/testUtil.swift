@testable import AppBundle
import AppKit
import Common
import Foundation
import HotKey
import Testing

let projectRoot: URL = {
    var url = URL(filePath: #filePath).absoluteURL
    check(FileManager.default.fileExists(atPath: url.path))
    while !FileManager.default.fileExists(atPath: url.appending(component: "UPSTREAM.md").path) {
        url.deleteLastPathComponent()
    }
    return url
}()

var name: String { Test.current.orDie().name }

extension Trait where Self == SerializedGloballyTrait {
    // todo: make tests parallel
    static var serializedGlobally: Self { SerializedGloballyTrait() }
}

struct SerializedGloballyTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    @concurrent func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        try await runExclusively(function)
    }
}

@MainActor private var previousTestCompletion: Task<Void, Never>? = nil

// todo: that's a cool serialization trick AI came up with.
// - I need to think if I need to serialize refreshing sessions like this
// - I also need to understand how it relates to AwaitableOneTimeLatch
@MainActor private func runExclusively(_ body: @concurrent @Sendable () async throws -> Void) async throws {
    let previous = previousTestCompletion
    let (completion, completionContinuation) = AsyncStream.makeStream(of: Never.self)
    previousTestCompletion = Task.startUnstructured { for await _ in completion {} }
    defer { completionContinuation.finish() }
    await previous?.value
    try await body()
}

@MainActor
func setUpWorkspacesForTests() {
    unsafe testMonitorInfos = defaultTestMonitorInfos
    rearrangeMonitorsForTests() // Moves workspaces of monitors added by previous tests back to the main monitor
    config = defaultConfig
    configUrl = defaultConfigUrl
    config.enableNormalizationFlattenContainers = false // Make layout tests more predictable
    config.enableNormalizationOppositeOrientationForNestedContainers = false // Make layout tests more predictable
    config.defaultRootContainerOrientation = .horizontal // Make default layout predictable

    // Don't create any bindings and workspaces for tests
    resetHotKeys()
    TestKey.all = [:]
    TestKey.elsewhere = []
    makeBindingKey = { TestKey($0, $1) }
    activeMode = mainModeId
    config.modes = [mainModeId: Mode(bindings: [:])]
    config.persistentWorkspaces = []

    for workspace in Workspace.all {
        for child in workspace.children {
            child.unbindFromParent()
        }
    }
    // Windows that an earlier test left there have the same numbers as those of this one
    for child in macosMinimizedWindowsContainer.children + macosPopupWindowsContainer.children { child.unbindFromParent() }
    FocusOwner.shared.reset()
    FocusOwner.shared.insist = { _ in } // Tests bring nothing to the front
    FocusOwner.shared.appInFront = { nil }
    FocusOwner.shared.windows = { $0(nil) }
    FocusOwner.shared.app = { _ in TestApp.shared }
    FocusOwner.shared.isNoApp = { _ in false }
    FocusOwner.shared.isNewApp = { _ in false }
    DisplayPath.shared.reset()
    FloatingMoves.shared.reset()
    workspaceMenuMoveSlotHandler = nil
    resetHoverForTests()
    check(Workspace.get(byName: "setUpWorkspacesForTests").focusWorkspace())
    Workspace.garbageCollectUnusedWorkspaces()
    check(globalFocus.workspace.isEffectivelyEmpty)
    check(globalFocus.workspace === Workspace.all.singleOrNil(), Workspace.all.map(\.description).joined(separator: ", "))
    check(mainMonitorInfo.setVisibleWorkspace(globalFocus.workspace))

    TestApp.shared.focusedWindow = nil
    TestApp.shared.windows = []

    global_layoutForNextDetectedWindow = nil

    // WorkspaceMenu window modes are global too: a mode left over from another suite would float windows here.
    workspaceMenuSetWindowModes(default: .automatic, workspaces: [:], tiling: [:])
    workspaceMenuActionHandler = nil
    workspaceMenuOnDemandWindowAdded = nil
    resetWorkspaceMonitorShapesForTests()
    resetTilingLayoutsForTests()
    smallestSizes = [:]
    narrowWidths = [:]
    displaysClipWindows = { true }
    unsafe mouseForTests = mouseAtRest
    picturesPerSecond = { _ in 60 }
    makeRowDisplayLink = { _, _ in nil }
    swipesPictures = false
    rowGestureIsOn = true
    resetPanForTests()
    RowGlides.shared.end()
    SwitchMotion.reducesMotion = { false }
    resetWorkspaceWindowSetsForTests()
    resetFloatingOriginsForTests()
    RefusedApps.shared.reset()
    WindowPermission.shared = WindowPermission(refused: .shared)
    workspaceMenuShortcutRefused = nil
    RefreshOwner.shared.reset()
    RowFill.shared.end()
    RowFill.shared = RowFill(FakeRowPictures(isAllowed: false))
    SwitchDriver.shared = SwitchDriver(.none)
    nativeTabsServerForTests = nil
    NativeTabs.shared.reset()
    SavedPlaces.resetForTests()
    LeftPlaces.resetForTests()
    workspaceMenuArrangementNoted = nil
}

/// A key that the engine has taken from all apps. It doesn't reach the Mac that runs the tests.
@MainActor
final class TestKey: BindingKey {
    static var all: [String: TestKey] = [:]
    static var taken: Set<String> { Set(all.values.filter(\.isRegistered).map(\.name)) }
    /// Keys that another shortcut has. macOS gives each of them only once, and tells nobody when it is free again.
    static var elsewhere: Set<String> = []

    let name: String
    var isEnabled = true { didSet { isRegistered = isEnabled && !Self.elsewhere.contains(name) } }
    private var isRegistered = true
    private let pressed: () -> Void

    init(_ binding: HotkeyBinding, _ pressed: @escaping () -> Void) {
        name = binding.descriptionWithKeyNotation
        self.pressed = pressed
        isRegistered = !Self.elsewhere.contains(name)
        Self.all[name] = self
    }

    /// The app in front gets it if the engine hasn't taken it.
    static func press(_ name: String) {
        if let key = all[name], key.isRegistered { key.pressed() }
    }
}

extension ParsedCmd {
    var errorOrNil: String? {
        return switch self {
            case .failure(let e): e.msg
            case .cmd, .help: nil
        }
    }

    var cmdOrDie: T { cmdOrNil ?? dieT("\(self)") }
}

func testParseCommandFail(_ command: String, msg expectedMsg: String, exitCode expectedExitCode: Int32, sourceLocation: SourceLocation = #_sourceLocation) {
    let parsed = parseCommand(command)
    switch parsed {
        case .cmd(let command): Issue.record(Comment(rawValue: "\(command) isn't supposed to be parcelable"))
        case .help: die() // todo test help
        case .failure(let failure):
            assertEquals(failure, .init(expectedMsg, expectedExitCode), sourceLocation: sourceLocation)
    }
}

extension WorkspaceCmdArgs {
    init(target: WorkspaceTarget, autoBackAndForth: Bool? = nil, wrapAround: Bool? = nil) {
        self = WorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._autoBackAndForth = autoBackAndForth
        self._wrapAround = wrapAround
    }
}

extension MoveNodeToWorkspaceCmdArgs {
    init(target: WorkspaceTarget, wrapAround: Bool? = nil) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(target)
        self._wrapAround = wrapAround
    }

    init(workspace: String) {
        self = MoveNodeToWorkspaceCmdArgs(rawArgs: [])
        self.target = .initialized(.direct(.parse(workspace).getOrDie()))
    }
}

extension HotkeyBinding {
    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>) {
        let descriptionWithKeyNotation = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.init(modifiers, keyCode, commands, descriptionWithKeyNotation: descriptionWithKeyNotation)
    }
}

extension FocusCommand {
    static func new(direction: CardinalDirection) -> FocusCommand {
        FocusCommand(args: FocusCmdArgs(rawArgs: [], cardinalOrDfsDirection: .direction(direction)))
    }
}

func parseCommand(_ raw: String) -> ParsedCmd<Shell<any Command>> { parseCommand(raw, allowExecAndForget: true, allowEval: true) }

/// Plans the visible workspaces and gives the windows of this one their frames. The apps do as they are told.
@MainActor
func layOut(_ workspace: Workspace) async throws {
    var known: FramePlan.Knowledge = [:]
    for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) {
        known[window.windowId] = FramePlan.Known(seen: try await window.getAxRect(.nonCancellable))
    }
    let plan = FramePlan.make(known, held: nil, paused: false)
    check(plan.store())
    for shown in plan.displays.flatMap(\.windows) where shown.workspace === workspace { shown.window.setAxFrame(shown.topLeft, shown.size) }
}

/// Nobody touches it. Otherwise a test would see the button that whoever sits at this Mac is pressing.
let mouseAtRest = (isLeftButtonDown: false, location: Point(x: 0, y: 0))
