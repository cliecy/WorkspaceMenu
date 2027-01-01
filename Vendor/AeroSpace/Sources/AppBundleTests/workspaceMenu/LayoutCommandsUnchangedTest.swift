@testable import AppBundle
import AppKit
import Common
import Testing

/// Every command that has its own meaning in a scrolling workspace, run in the five other layouts. What each did
/// was recorded before scrolling workspaces got their commands (at bb0122b).
@MainActor
@Suite(.serializedGlobally)
struct LayoutCommandsUnchangedTest {
    static let commands = [
        "focus left", "focus right", "focus down", "focus up",
        "move left", "move right", "move down", "move up", "move --boundaries all-monitors-outer-frame right",
        "join-with left", "join-with right", "join-with down", "split vertical", "split horizontal",
        "resize smart +50", "resize smart -50", "resize width +50", "resize width 300", "resize height -50", "resize smart-opposite +50",
        "fullscreen", "fullscreen off", "balance-sizes", "flatten-workspace-tree",
        "swap left", "swap right", "swap dfs-next --wrap-around",
        "layout floating tiling", "layout tiles accordion", "layout horizontal vertical", "layout accordion", "layout v_tiles",
        "move-node-to-workspace other", "move-node-to-monitor right",
    ]

    @Test func commandsInTheOtherLayoutsDoWhatTheyDid() async {
        let layouts: [(String, WorkspaceMenuTilingLayout)] = [
            ("free", .free), ("main", .shaped(.main)), ("even", .shaped(.evenSplit)), ("grid", .shaped(.grid(stacked: nil))),
            ("centered", .shaped(.centered(stacked: nil))),
        ]
        var lines: [String] = []
        for (title, layout) in layouts {
            for flatten in [true, false] {
                for command in Self.commands {
                    setUpWorkspacesForTests()
                    config.enableNormalizationFlattenContainers = flatten
                    unsafe testMonitorInfos = [
                        makeTestMonitorInfo(id: 1, name: "Left", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)),
                        makeTestMonitorInfo(id: 2, name: "Right", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)),
                    ]
                    rearrangeMonitorsForTests()
                    let ws = Workspace.get(byName: name)
                    _ = ws.focusWorkspace()
                    workspaceMenuSetTilingLayouts(default: .free, workspaces: [ws.name: layout])
                    let windows = (1 ... 4).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: ws.rootTilingContainer, adaptiveWeight: 400) }
                    ws.conformToLayout()
                    _ = windows[2].focusWindow()
                    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
                    let weights = windows.filter { $0.parent is TilingContainer }.map { "\($0.windowId.rawId):\(Int($0.hWeight.rounded()))x\(Int($0.vWeight.rounded()))" }
                    let tree = { "\(ws.rootTilingContainer.layoutDescription)".replacingOccurrences(of: "AppBundleTests.LayoutDescription.", with: "") }
                    let atOnce = tree()
                    ws.conformToLayout()
                    lines.append("\(title) \(flatten ? "flat" : "deep") \(command): \(result.exitCode.rawValue) \(atOnce) then \(tree()) \(tilingLayout(of: ws.name)) "
                        + "order \(workspaceMenuSlotOrder(ws.name)) focus \(globalFocus.windowOrNil?.windowId.rawId ?? 0) full \(windows.map { $0.isFullscreen ? 1 : 0 }) \(weights.joined(separator: " "))")
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["WM_RECORD"] {
            try? "// Written by LayoutCommandsUnchangedTest\nlet recordedLayoutCommands = \"\"\"\n\(lines.joined(separator: "\n"))\n\"\"\"\n".write(toFile: path, atomically: true, encoding: .utf8)
            return
        }
        let recorded = recordedLayoutCommands.split(separator: "\n").map(String.init)
        assertEquals(lines.count, 5 * 2 * Self.commands.count)
        for (now, before) in zip(lines, recorded) { assertEquals(now, before) }
        assertEquals(recorded.count, lines.count)
    }
}
