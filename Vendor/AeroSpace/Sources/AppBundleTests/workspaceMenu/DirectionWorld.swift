@testable import AppBundle
import Common
import CoreGraphics
import Strip

/// What lies on a display, for the tests of direction keys. Lengths are shares, except in a row, where they are points.
indirect enum DirectionContent: Sendable {
    case none
    case one(String)
    case tree(Orientation, [DirectionContent], [CGFloat])
    /// An accordion, the front one first
    case stack([String])
    /// A scrolling row, and a column in view
    case row([(String, CGFloat)], showing: String)
    /// One of the windows is in full screen
    case full(String, in: DirectionContent)
    case float(String, CGRect, over: DirectionContent)

    static func h(_ parts: DirectionContent..., by shares: [CGFloat] = []) -> Self { .tree(.h, parts, shares.isEmpty ? parts.map { _ in 1 } : shares) }
    static func v(_ parts: DirectionContent..., by shares: [CGFloat] = []) -> Self { .tree(.v, parts, shares.isEmpty ? parts.map { _ in 1 } : shares) }
}

extension DirectionContent: ExpressibleByStringLiteral {
    init(stringLiteral value: String) { self = .one(value) }
}

/// Mirrored first, then turned by quarters
struct DirectionTurn: CustomStringConvertible {
    var isMirrored = false
    var quarters = 0
    var origin = CGPoint.zero

    static let all = [false, true].flatMap { mirrored in (0 ..< 4).map { DirectionTurn(isMirrored: mirrored, quarters: $0) } }
    var description: String { "\(isMirrored ? "mirrored, " : "")turned \(quarters)" }

    func callAsFunction(_ rect: CGRect) -> CGRect {
        var (x0, y0, x1, y1) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        if isMirrored { (x0, x1) = (-x1, -x0) }
        for _ in 0 ..< quarters { (x0, y0, x1, y1) = (-y1, x0, -y0, x1) }
        return CGRect(x: x0 - origin.x, y: y0 - origin.y, width: x1 - x0, height: y1 - y0)
    }

    func callAsFunction(_ direction: CardinalDirection) -> CardinalDirection {
        var result = direction
        if isMirrored, direction.orientation == .h { result = direction.opposite }
        for _ in 0 ..< quarters {
            result = switch result { case .right: .down; case .down: .left; case .left: .up; case .up: .right }
        }
        return result
    }

    /// Nil for a row that would stand upright
    func callAsFunction(_ content: DirectionContent) -> DirectionContent? {
        switch content {
            case .none, .one, .stack: return content
            case .row(let columns, let shown):
                if quarters % 2 == 1 { return nil }
                return isMirrored != (quarters == 2) ? .row(columns.reversed(), showing: shown) : content
            case .full(let name, let behind): return self(behind).map { .full(name, in: $0) }
            case .float(let name, let frame, let behind): return self(behind).map { .float(name, self(frame), over: $0) }
            case .tree(var orientation, let parts, var shares):
                var turned = parts.compactMap { self($0) }
                if turned.count < parts.count { return nil }
                if isMirrored, orientation == .h { turned.reverse(); shares.reverse() }
                for _ in 0 ..< quarters {
                    if orientation == .v { turned.reverse(); shares.reverse() }
                    orientation = orientation.opposite
                }
                return .tree(orientation, turned, shares)
        }
    }
}

/// Displays with windows in the engine's tree. A clock of its own for the way back.
@MainActor
final class DirectionWorld {
    private(set) var ids: [String: OpaqueWindowId] = [:]
    private let start = ContinuousClock.now
    var seconds = 0.0
    private(set) var displays: [(name: String, corner: CGPoint)]

    /// The first display is the main one. `order` is that of macOS' list.
    init(_ rects: [CGRect], _ contents: [DirectionContent], order: [Int]? = nil, stacks: Orientation = .v) {
        Self.clear()
        displays = rects.enumerated().map { (String(UnicodeScalar(UInt8(65 + $0))), $1.origin) }
        unsafe testMonitorInfos = (order ?? Array(rects.indices)).enumerated().map { place, index in
            makeTestMonitorInfo(id: place + 1, name: displays[index].name, rect: Rect(rects[index]))
        }
        rearrangeMonitorsForTests()
        config.gaps = .zero
        var rows: [String: WorkspaceMenuTilingLayout] = [:]
        for (index, content) in contents.enumerated() { if case .row = content { rows[workspace(index).name] = .scrolling } }
        workspaceMenuSetTilingLayouts(default: .free, workspaces: rows)
        for (index, content) in contents.enumerated() {
            let workspace = workspace(index)
            fill(workspace, content, rects[index], stacks)
        }
        DisplayPath.shared.reset()
        EngineTime.current = EngineTime(now: { [weak self, start] in start + .milliseconds(Int((self?.seconds ?? 0) * 1000)) }, sleep: EngineTime.real.sleep)
    }

    /// What the tests before left on other displays
    static func clear() {
        for workspace in Workspace.all { for child in workspace.children { child.unbindFromParent() } }
        let first = Workspace.get(byName: "setUpWorkspacesForTests")
        _ = mainMonitorInfo.setVisibleWorkspace(first)
        _ = first.focusWorkspace()
        EngineTime.current = .real
        setUpWorkspacesForTests()
    }

    /// From now on macOS has these. `heard`: the tree knows it already.
    func replug(_ rects: [(name: String, rect: CGRect)], heard: Bool = true) {
        displays = rects.map { ($0.name, $0.rect.origin) }
        unsafe testMonitorInfos = rects.enumerated().map { makeTestMonitorInfo(id: $0 + 1, name: $1.name, rect: Rect($1.rect)) }
        if heard { rearrangeMonitorsForTests() }
    }

    func workspace(_ index: Int) -> Workspace {
        globalUnsortedMonitorInfos.first { $0.corner == displays[index].corner }!.visibleWorkspace
    }

    func window(_ name: String) -> Window { Window.get(byId: ids[name]!)! }

    private func add(_ name: String, _ parent: NonLeafTreeNodeObject, weight: CGFloat = 1, _ frame: CGRect? = nil) -> TestWindow {
        let id = OpaqueWindowId(UInt64(ids.count + 1))
        ids[name] = id
        let window = TestWindow.new(id: id, parent: parent, adaptiveWeight: weight, rect: frame.map { Rect($0) })
        if let frame { SwitchDriver.shared.appears(window.number, at: Rect(frame)) }
        return window
    }

    private func fill(_ workspace: Workspace, _ content: DirectionContent, _ rect: CGRect, _ stacks: Orientation) {
        let root = workspace.rootTilingContainer
        switch content {
            case .none: break
            case .one(let name): _ = add(name, root)
            case .stack(let names):
                root.changeOrientation(stacks)
                root.layout = .accordion
                // The last one marked is in front
                for window in names.map({ add($0, root) }).reversed() { window.markAsMostRecentChild() }
            case .row(let columns, let shown):
                for (name, _) in columns { _ = add(name, root) }
                workspace.conformToLayout()
                for (name, width) in columns {
                    workspace.editStrip { strip in
                        strip.act(on: ids[name]!.rawId) {
                            guard let column = $0.focusedColumn else { return false }
                            return $0.resize(by: Double(width / rect.width) - $0.columns[column].width)
                        }
                    }
                }
                window(shown).markAsMostRecentChild()
                workspace.conformToLayout()
            case .tree(let orientation, let parts, let shares):
                root.changeOrientation(orientation)
                addParts(root, parts, shares, rect)
            case .full(let name, let behind):
                fill(workspace, behind, rect, stacks)
                window(name).isFullscreen = true
                window(name).markAsMostRecentChild()
            case .float(let name, let frame, let behind):
                fill(workspace, behind, rect, stacks)
                _ = add(name, workspace.floatingWindowsContainer, frame)
        }
    }

    private func put(_ content: DirectionContent, _ parent: TilingContainer, _ weight: CGFloat, _ rect: CGRect) {
        switch content {
            case .one(let name): _ = add(name, parent, weight: weight)
            case .tree(let orientation, let parts, let shares):
                addParts(TilingContainer(parent: parent, adaptiveWeight: weight, orientation, .tiles, index: INDEX_BIND_LAST), parts, shares, rect)
            case .stack(let names):
                let container = TilingContainer(parent: parent, adaptiveWeight: weight, parent.orientation.opposite, .accordion, index: INDEX_BIND_LAST)
                for window in names.map({ add($0, container) }).reversed() { window.markAsMostRecentChild() }
            default: break
        }
    }

    private func addParts(_ container: TilingContainer, _ parts: [DirectionContent], _ shares: [CGFloat], _ rect: CGRect) {
        let sum = shares.reduce(0, +)
        for (part, share) in zip(parts, shares) {
            var room = rect
            if container.orientation == .h { room.size.width *= share / sum } else { room.size.height *= share / sum }
            put(part, container, container.orientation == .h ? room.width : room.height, room)
        }
    }

    // MARK: Keys

    /// A window's name, or a display's for an empty one
    func focus(_ name: String) {
        if ids[name] != nil { _ = window(name).focusWindow() } else { _ = workspace(displays.firstIndex { $0.name == name }!).focusWorkspace() }
        bringStripsInLine()
    }

    @discardableResult func run(_ raw: String) async -> Bool {
        await parseCommand(raw).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue == 0
    }

    /// "B:b", or "B:-" for an empty display
    var now: String {
        let corner = globalFocus.workspace.workspaceMonitorInfo.corner, window = globalFocus.windowOrNil?.windowId
        return (displays.first { $0.corner == corner }?.name ?? "?") + ":" + (ids.first { $0.value == window }?.key ?? "-")
    }
}
