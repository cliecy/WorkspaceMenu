import AppKit
import Common

@MainActor private var pointToMonitor: [Point: Monitor] = [:]
/// WorkspaceMenu: how often displays came, went or moved. Each time workspaces may have changed their display.
@MainActor private(set) var monitorRearrangements = 0

final class Monitor: TreeNode, NonLeafTreeNodeObject {
    fileprivate var _info: MonitorInfo
    var info: MonitorInfo { _info }

    @MainActor fileprivate init(_ info: MonitorInfo) {
        self._info = info
        super.init(parent: NilTreeNode.instance, adaptiveWeight: 0, index: 0)
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        info.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Monitor")
    }

    @MainActor static var all: [Monitor] { Array(pointToMonitor.values) }
}

@MainActor private func rearrangeMonitors() {
    monitorRearrangements += 1
    var newMonitorPoints = globalUnsortedMonitorInfos.grouped(by: { $0.rect.topLeftCorner }).mapValues { $0.singleOrNil().orDie() }

    var oldPointToMonitor = pointToMonitor
    pointToMonitor = [:]

    var newPointToClosestOldPoint = [Point: Point]()
    var oldPointToClosestNewPoint = [Point: Point]()

    for point in newMonitorPoints.keys {
        newPointToClosestOldPoint[point] = oldPointToMonitor.keys.minBy { ($0 - point).vectorLength }
    }

    for point in oldPointToMonitor.keys {
        oldPointToClosestNewPoint[point] = newMonitorPoints.keys.minBy { ($0 - point).vectorLength }
    }

    for (newPoint, closestOldPoint) in newPointToClosestOldPoint {
        if oldPointToClosestNewPoint[closestOldPoint] == newPoint { // Closest points of each other
            pointToMonitor[newPoint] = oldPointToMonitor.removeValue(forKey: closestOldPoint)
            pointToMonitor[newPoint].orDie()._info = newMonitorPoints.removeValue(forKey: newPoint).orDie()
        }
    }

    var monitors = oldPointToMonitor.values.sortedBy { $0.info.rect.topLeftCorner.vectorLength } // [Monitor]
    let monitorInfos = newMonitorPoints.values.sortedBy { $0.rect.topLeftCorner.vectorLength } // [MonitorInfo]

    let mainMonitor = pointToMonitor[Point(x: 0, y: 0)] ?? pointToMonitor.first?.value
    while monitors.count > monitorInfos.count, let mainMonitor {
        let monitor = monitors.removeLast()
        for child in monitor.children {
            switch child.nodeCases {
                case .floatingWindowsContainer,
                     .macosFullscreenWindowsContainer,
                     .macosHiddenAppsWindowsContainer,
                     .macosMinimizedWindowsContainer,
                     .macosPopupWindowsContainer,
                     .monitor,
                     .tilingContainer,
                     .window,
                     .workspace: illegalChildParentRelation(child: child, parent: monitor)
                case .workspacesContainer(let it):
                    for workspace in it.children {
                        workspace.bind(to: mainMonitor.getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    }
            }
        }
    }

    for j in monitors.indices {
        monitors[j]._info = monitorInfos.getOrNil(atIndex: j).orDie()
        pointToMonitor[monitors[j].info.rect.topLeftCorner] = monitors[j]
    }

    var i = monitors.count
    while let monitorInfo = monitorInfos.getOrNil(atIndex: i) {
        let monitor = Monitor(monitorInfo)
        monitors.append(monitor)
        pointToMonitor[monitor.info.rect.topLeftCorner] = monitor
        i += 1
    }
}

extension MonitorInfo {
    @MainActor var visibleWorkspace: Workspace { // todo revisit this API
        let monitor = toMonitorOrRearrangeMonitors()
        return monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: monitor)
    }

    @MainActor func toMonitorOrRearrangeMonitors() -> Monitor {
        if let existing = pointToMonitor[rect.topLeftCorner] {
            return existing
        }
        rearrangeMonitors() // If monitor configuration changed
        if let existing = pointToMonitor[rect.topLeftCorner] {
            return existing
        }
        // WorkspaceMenu: this display is gone, but the caller read it before it waited for something. Upstream tries
        // again forever. The nearest display stands in for it
        return pointToMonitor.minBy { ($0.key - rect.topLeftCorner).vectorLength }.orDie("No displays").value
    }

    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool { // todo revisit this API (new name: setVisibleWorkspace)
        let container = toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        return container.setVisibleWorkspace(workspace)
    }

    @MainActor func bindWorkspace(_ workspace: Workspace) -> Bool {
        return toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().bindWorkspace(workspace)
    }
}

/// Tests swap monitor layouts (one "Landscape" monitor for the one default monitor), so their setup rebuilds the
/// monitors from the current infos every time instead of waiting for a refresh to call gcMonitors().
@MainActor func rearrangeMonitorsForTests() {
    check(isUnitTest)
    rearrangeMonitors()
}

/// WorkspaceMenu: displays have come, gone or moved, and the tree doesn't know it yet.
@MainActor var haveMonitorsMoved: Bool { Set(pointToMonitor.keys) != Set(globalUnsortedMonitorInfos.map(\.rect.topLeftCorner)) }

@MainActor func gcMonitors() {
    let infos = globalUnsortedMonitorInfos
    // WorkspaceMenu: also when a display changes size or place while the number stays the same, such as the
    // built-in display taking over from an external one at (0, 0), or a new resolution. Upstream only compared
    // the count, so the engine kept laying windows out for a display that was gone, macOS pushed them back onto
    // the real one, and they shook between the two frames.
    let before = monitorGeometry(Monitor.all.map(\.info))
    let after = monitorGeometry(infos)
    if pointToMonitor.count != infos.count || before != after {
        rearrangeMonitors()
    }
}

/// Every display's frame and visible frame, in an order that doesn't depend on how the list was built.
private func monitorGeometry(_ infos: [MonitorInfo]) -> [[CGFloat]] {
    infos.map { info in
        let rect = info.rect, visible = info.visibleRect
        return [rect.topLeftX, rect.topLeftY, rect.width, rect.height,
                visible.topLeftX, visible.topLeftY, visible.width, visible.height]
    }.sorted { $0.lexicographicallyPrecedes($1) }
}
