#if INTEGRATED
import AppBundle
import AppKit
import Common

/// Connects the mode controller to the embedded AeroSpace engine in this process.
@MainActor
final class EmbeddedWindowEngine: WindowEngine {
    func install(default mode: WindowMode, workspaces: [String: WindowMode], tiling: [String: String]) {
        workspaceMenuSetWindowModes(default: Self.convert(mode), workspaces: workspaces.mapValues(Self.convert), tiling: tiling)
    }

    private static func convert(_ mode: WindowMode) -> WorkspaceMenuWindowMode {
        WorkspaceMenuWindowMode(rawValue: mode.rawValue) ?? .automatic
    }

    func installKeptLayouts(default layout: KeptLayout, workspaces: [String: KeptLayout]) {
        workspaceMenuSetTilingLayouts(default: Self.convert(layout), workspaces: workspaces.mapValues(Self.convert))
    }

    static func convert(_ layout: KeptLayout) -> WorkspaceMenuTilingLayout {
        switch layout {
        case .free: return .free
        case .shaped(let recipe): return .shaped(recipe)
        case .scrolling: return .scrolling
        }
    }

    static func convert(_ layout: WorkspaceMenuTilingLayout) -> KeptLayout {
        switch layout {
        case .free: return .free
        case .shaped(let recipe): return .shaped(recipe)
        case .scrolling: return .scrolling
        }
    }

    static func setSwitchStyle(_ style: SwitchStyle?) {
        workspaceMenuSetSwitchStyle(style.flatMap { WorkspaceMenuSwitchStyle(rawValue: $0.rawValue) })
    }

    static func setPointerStaysOnSwitch(_ stays: Bool) { workspaceMenuPointerStaysOnSwitch = stays }
    static var pointerFollowsFocus: Bool { workspaceMenuPointerFollowsFocus() }

    func promoteFocusedWindow() -> Bool { workspaceMenuPromoteFocusedWindow() }

    func scrolls(_ workspace: String) -> Bool { workspaceMenuScrolls(workspace) }

    func runStripAction(_ action: StripAction, workspace: String) -> Bool {
        WorkspaceMenuStripAction(rawValue: action.rawValue).map { workspaceMenuRunStripAction($0, workspace: workspace) } ?? false
    }

    func focusedWorkspace() -> String { workspaceMenuFocusedWorkspace() }

    func workspace(_ name: String) async -> EngineWorkspace? {
        guard let info = await workspaceMenuWorkspaceInfo(name) else { return nil }
        return EngineWorkspace(
            name: info.name, bounds: info.bounds, gapX: info.innerGapHorizontal, gapY: info.innerGapVertical,
            windows: info.windows.map { LayoutWindow(id: $0.id, frame: $0.frame, focused: $0.isFocused) },
            rootLayout: info.rootLayout)
    }

    func framesHidden(_ ids: Set<UInt64>, workspace: String) -> Bool {
        workspaceMenuFramesHidden(ids, workspace: workspace)
    }

    func setFrames(_ frames: [UInt64: CGRect], workspace: String) -> Int {
        workspaceMenuSetFrames(frames, workspace: workspace)
    }

    func setTiling(_ layout: String, workspace: String) -> Bool {
        workspaceMenuSetRootLayout(layout, workspace: workspace)
    }

    func atRest() async { await workspaceMenuWindowsAtRest() }

    var isMovingWindows: Bool { workspaceMenuIsMovingWindows }

    func windowsAside() -> [String: WindowsAside] { workspaceMenuWindowsAside().mapValues { WindowsAside(left: $0.left, right: $0.right) } }

    func handFloatedWindows() -> Set<UInt64> { workspaceMenuHandFloatedWindows() }

    func maximizedWindows() async -> [String: MaximizedWindow] {
        Dictionary(await workspaceMenuMaximizedWindows().map {
            ($0.workspace, MaximizedWindow(id: $0.id, app: $0.app, covered: $0.covered, focused: $0.focused,
                                           restorable: $0.restorable))
        }, uniquingKeysWith: { first, _ in first })
    }

    func list(_ arguments: [String]) async -> Data? { await workspaceMenuList(arguments) }

    func hasBinding(_ chord: ConfigChord) -> Bool { workspaceMenuHasBinding(chord.keys, mode: chord.mode) }
    func runBinding(_ chord: ConfigChord) { workspaceMenuRunBinding(chord.keys, mode: chord.mode) }
    func runCommand(_ command: String) { workspaceMenuRunCommand(command) }
    func switchWorkspace(_ arguments: [String], then: @escaping @MainActor (Bool) -> Void) { workspaceMenuSwitch(arguments, then: then) }
    func pressesKeys(isCommand: Bool) { workspaceMenuPressesKeys(isCommand: isCommand) }
    func renewEscape() { workspaceMenuRenewEscape() }
    func setRowGesture(_ isOn: Bool) { workspaceMenuSetRowGesture(isOn) }
    func fingersDown(at pointer: CGPoint) { workspaceMenuFingersDown(at: pointer) }

    func panRow(_ phase: RowPan, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint, time: TimeInterval) -> RowPanAnswer {
        let phase: StripPanPhase = switch phase {
        case .began: .began
        case .changed: .changed
        case .ended: .ended
        case .cancelled: .cancelled
        }
        return switch workspaceMenuStripPan(phase, translation: translation, velocity: velocity, at: pointer, time: time) {
        case .taken: .taken
        case .busy: .busy
        case .noRow: .noRow
        }
    }
    func noteSwipe(_ text: String) { workspaceMenuNoteSwipe(text) }
    static func pointerMoved(_ handler: @escaping @MainActor (CGPoint) -> Void) { workspaceMenuPointerMoved = handler }

    func noteRuleFloated(_ id: UInt64) { workspaceMenuNoteRuleFloated(id) }

    func canMoveWindows() -> Bool { workspaceMenuCanMoveWindows() }

    func confirmAccess() async -> Bool { await workspaceMenuConfirmAccess() }

    func refusedApps() -> [String] { workspaceMenuRefusedApps() }

    func toggleFloating() async -> FloatingToggle {
        switch await workspaceMenuToggleFocusedFloating() {
        case .floated: return .floated
        case .tiled: return .tiled
        case .excluded: return .excluded
        case .included: return .included
        case .noWindow: return .noWindow
        case .unsupported: return .unsupported
        }
    }

    func focusedWindowState() async -> FocusedWindowInfo {
        let info = await workspaceMenuFocusedWindowState()
        let state: FocusedWindowState
        switch info.state {
        case .none: state = .none
        case .tiled: state = .tiled
        case .floating: state = .floating
        case .excluded: state = .excluded
        case .arranged: state = .arranged
        case .unsupported: state = .unsupported
        }
        return FocusedWindowInfo(state: state, app: info.app, bundleId: info.bundleId,
                                 title: info.title.flatMap { $0.isEmpty ? nil : $0 })
    }

    func session(hotkey: Bool, _ body: @MainActor () async -> (ok: Bool, message: String)) async -> (ok: Bool, message: String)? {
        await workspaceMenuSession(hotkey: hotkey) { await body() }
    }
}

extension EmbeddedWindowEngine: WindowPlacesEngine {
    func placements() -> [WindowPlacement] { workspaceMenuWindowPlacements() }
    func arrangement() -> SavedArrangement { workspaceMenuArrangement() }
    func restore(_ saved: SavedArrangement?, sameSession: Bool) { workspaceMenuRestore(saved, sameSession: sameSession) }
    var isWaiting: Bool { workspaceMenuIsWaiting() }
    func stopWaiting() { workspaceMenuStopWaiting() }

    func restoreForQuit(_ frames: [UInt64: CGRect], timeout: TimeInterval) -> Int {
        workspaceMenuRestoreFramesForQuit(frames, timeout: timeout)
    }
}

extension StuckWindows {
    /// What to say, and the exit code.
    @MainActor static func bringBack() -> (message: String, code: Int32) {
        // Whoever is running parks windows in corners on purpose, and quitting it brings them back
        guard !EngineSession.externalRunning else { return ("AeroSpace is running. Quit it first.", 1) }
        guard EngineSession.takeLock() >= 0 else { return ("WorkspaceMenu is running. Quit it first: that brings the windows back too.", 1) }
        guard Permission.trusted else { return ("WorkspaceMenu may not move windows. Allow it in System Settings > Privacy & Security.", 1) }
        let recorder = WindowRecorder()
        let known = recorder.file.read().map { recorder.known(in: $0, ScreenLock.windowOwners()) } ?? []
        let recorded = Dictionary(known.compactMap { window in window.frame.map { (window.id, $0) } }, uniquingKeysWith: { first, _ in first })
        return ("Windows brought back: \(workspaceMenuBringWindowsBack(recorded: recorded, screens: ScreenGeometry.areas()))", 0)
    }
}
#endif
