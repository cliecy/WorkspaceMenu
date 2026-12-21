@testable import AppBundle
import Common
import Testing

/// `workspaceMenuShowsStackedWindows` tells the host when an Auto-tile workspace shows windows on top of each
/// other because a container uses the accordion layout, for example after `layout tiles accordion`.
@MainActor
@Suite(.serializedGlobally)
struct StackedWindowsTest {
    init() { setUpWorkspacesForTests() }

    @Test func rootAccordionWithTwoWindowsIsStacked() {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        #expect(!workspaceMenuShowsStackedWindows(name))
        workspace.rootTilingContainer.layout = .accordion
        #expect(workspaceMenuShowsStackedWindows(name))
    }

    @Test func singleWindowInAccordionIsNotStacked() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        workspace.rootTilingContainer.layout = .accordion
        #expect(!workspaceMenuShowsStackedWindows(name))
    }

    @Test func nestedAccordionIsStacked() {
        let workspace = Workspace.get(byName: name)
        var nested: TilingContainer!
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            nested = TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        #expect(!workspaceMenuShowsStackedWindows(name))
        nested.layout = .accordion
        #expect(workspaceMenuShowsStackedWindows(name))
    }

    @Test func onlyAutomaticWorkspacesAndKnownNames() {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        workspace.rootTilingContainer.layout = .accordion
        workspaceMenuSetWindowModes(default: .automatic, workspaces: [name: .onDemand], tiling: [:])
        #expect(!workspaceMenuShowsStackedWindows(name))
        #expect(!workspaceMenuShowsStackedWindows("no such workspace"))
    }
}
