import AppKit
import Common
@testable import AppBundle

/// What a direction key has to do. The judge works it out right before the command runs, from the tree, from `DirectionRule` and
/// from its own memory of what the person used last and which way they came. Then it compares.
final class DirectionJudge: @unchecked Sendable {
    /// A command that has a direction, or goes from one display to another.
    struct Command {
        let name: String
        let key: CardinalDirection?
        /// `next` or `prev`: the displays from left to right.
        let step: Int?
        let options: Set<String>
        let isAboutDisplays: Bool
        /// It may end on another display.
        var mayCross: Bool { isAboutDisplays || options.contains("all-monitors-outer-frame") }

        init?(_ raw: String) {
            let words = raw.split(separator: " ").map(String.init)
            guard let name = words.first, ["focus", "move", "swap", "focus-monitor", "move-node-to-monitor", "move-workspace-to-monitor"].contains(name), let last = words.last else { return nil }
            (key, step) = (CardinalDirection(rawValue: last), ["next": 1, "prev": -1][last])
            if key == nil, step == nil { return nil }
            (self.name, options, isAboutDisplays) = (name, Set(words.dropFirst().dropLast()), name.hasSuffix("-monitor"))
        }
    }

    /// One thing that the command may do.
    struct Answer: Equatable, CustomStringConvertible {
        var display: UInt32
        /// One of these has the focus then. Empty: the workspace is. Nil: nobody can say which one.
        var windows: Set<UInt32>?
        /// The display of the window that had the focus before.
        var home: UInt32?

        var description: String {
            let windows = windows.map { $0.isEmpty ? "no window" : "window " + $0.sorted().map(String.init).joined(separator: " or ") } ?? "some window"
            return "\(windows) on display \(display)"
        }
    }

    /// How things were right before the command.
    struct Look {
        let command: Command
        let window: UInt32?
        let workspace: String
        let display: UInt32
        /// Nil: nobody can say.
        let answers: [Answer]?
        /// It is the way back.
        let isBack: Bool
        /// The window floats, and lay here.
        let isFree: Bool
        let frame: CGRect?
    }

    /// A window went over the edge with a key: from this display, and if it floated there, from this place. If it floats where it is
    /// now, the key back takes it there again, however much later, as long as nobody has moved it.
    private struct Trip {
        struct Leg {
            let key: CardinalDirection
            let from: UInt32
            let frame: CGRect?
        }
        var legs: [Leg]
        var isSure = true
    }

    private struct Step {
        let key: CardinalDirection
        let from: UInt32
        var window: UInt32?
        let to: UInt32
        var reached: UInt32?
    }

    private let mac: FakeMac
    /// The tab that shows now in the place of this one. The tree can still have the one before.
    var tab: (UInt32) -> UInt32 = { $0 }
    /// All that the trees have. For a moment that can be both of them, and then only the one that shows counts.
    private var tree: Set<UInt32> = []
    /// The way over the displays that the last keys took. Nil: nobody can say.
    private var path: [Step]? = []
    private var lastKey: Micro?, arrangement: [CGRect] = []
    private var count = 0, windows: [UInt32: Int] = [:], displays: [UInt32: Int] = [:]
    private var trips: [UInt32: Trip] = [:]
    /// Back at their old places since the last command.
    private(set) var returned: [UInt32: CGRect] = [:]
    static let pause = 10_000.ms

    init(_ mac: FakeMac) { self.mac = mac }

    // MARK: What was used last

    func uses(_ window: UInt32?, on display: UInt32?) {
        count += 1
        if let window { windows[window] = count }
        if let display { displays[display] = count }
    }

    /// They went on before they could see which of the two had the keys. Either can count as the one used last.
    func usesEither(_ one: UInt32, _ other: UInt32) {
        let times = [one, other].compactMap { windows[$0] }
        guard let newest = times.max() else { return }
        // Several keys in a row: any of those on the way
        for (window, time) in windows where times.contains(time) { windows[window] = newest }
    }

    /// Another tab is in front in the same place. For the person it is the window that it was.
    func changesTab(_ old: UInt32, _ new: UInt32) {
        windows[new] = windows[old] ?? windows[new]
        trips[new] = trips.removeValue(forKey: old)
        path = path?.map { step in
            var step = step
            if step.window == old { step.window = new }
            if step.reached == old { step.reached = new }
            return step
        }
    }

    /// Somebody or something has given this window another place or size, or may have.
    func touches(_ window: UInt32) { trips[window]?.isSure = false }

    /// Of those nobody has ever used, any.
    private func last(_ windows: Set<UInt32>) -> Set<UInt32> {
        guard let newest = windows.compactMap({ self.windows[$0] }).max() else { return windows }
        return windows.filter { self.windows[$0] == newest }
    }

    /// Of those never used: the main one, then the upper, then the left one.
    private func last(_ displays: [FakeMac.Display]) -> FakeMac.Display? {
        displays.max { a, b in
            let (x, y) = (self.displays[a.id] ?? 0, self.displays[b.id] ?? 0)
            if x != y { return x < y }
            if (a.frame.origin == .zero) != (b.frame.origin == .zero) { return b.frame.origin == .zero }
            return (a.frame.minY, a.frame.minX) > (b.frame.minY, b.frame.minX)
        }
    }

    // MARK: Before the command

    /// `focus`: the window with the keys. Nil: the workspace is empty. `isKnown`: everything that the person did before has arrived.
    @MainActor func looks(_ raw: String, _ window: UInt32?, on workspace: Workspace, _ display: UInt32, isKnown: Bool) -> Look? {
        guard let command = Command(raw) else { return nil }
        if command.key != nil {
            let now = mac.clock.now, frames = mac.toldDisplays.map(\.frame), time = lastKey.map { now - $0 } ?? 2 * Self.pause
            if frames != arrangement || time >= Self.pause { path = [] }
            if frames != arrangement { trips = [:] }
            // A moment before that nobody can say when exactly the command looks at the time
            if (Self.pause - 100.ms ..< Self.pause + 100.ms).contains(time) { path = nil }
            (lastKey, arrangement) = (now, frames)
        }
        returned = [:]
        tree = Set(Workspace.all.flatMap(\.allLeafWindowsRecursive).map(\.number))
        let back = back(command.key, window, display), isFree = window.map { isFree($0, in: workspace) } ?? false
        let answers = isKnown && path != nil && !isBetweenTabs && mac.toldDisplays == mac.displays ? answers(command, window, workspace, display, back) : nil
        let frame = isFree ? window.flatMap { mac.windows[$0] }.flatMap { $0.settles < mac.clock.now ? $0.own : nil } : nil
        return Look(command: command, window: window, workspace: workspace.name, display: display, answers: answers, isBack: back != nil, isFree: isFree, frame: frame)
    }

    @MainActor private func isFree(_ window: UInt32, in workspace: Workspace) -> Bool { leaves(workspace).first { id($0) == window }?.isFloating ?? false }

    private func back(_ key: CardinalDirection?, _ window: UInt32?, _ display: UInt32) -> Step? {
        guard let key, let last = path?.last, last.key == key.opposite, last.to == display, last.reached == window, mac.displays.contains(where: { $0.id == last.from }) else { return nil }
        return last
    }

    @MainActor private func answers(_ command: Command, _ window: UInt32?, _ workspace: Workspace, _ here: UInt32, _ back: Step?) -> [Answer]? {
        let stays = Answer(display: here, windows: window.map { [$0] } ?? [], home: here)
        if window == nil, ["move", "swap", "move-node-to-monitor"].contains(command.name) { return [stays] } // Nothing to move
        if let step = command.step {
            let row = mac.displays.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
            guard let index = row.firstIndex(where: { $0.id == here }) else { return nil }
            let next = command.options.contains("--wrap-around") ? (index + step + row.count) % row.count : index + step
            guard row.indices.contains(next) else { return [stays] }
            return [crossing(command, window, to: row[next].id, landing: space(on: row[next].id).map { [$0] } ?? lastUsed(on: row[next].id), here)]
        }
        guard let key = command.key else { return nil }
        let isInFullscreen = window != nil && space(on: here) == window
        if isInFullscreen {
            // It has a Space of its own, and nothing is beside it. What else than looking around makes sense there, nobody has said
            if !command.name.hasPrefix("focus") { return nil }
        } else if command.name == "move", let window, isFree(window, in: workspace) {
            // Nothing is beside it, so it goes over the edge at once. (The slots of a layout that isn't kept are the host's)
            if command.mayCross, let trip = trips[window], let leg = trip.legs.last, leg.key == key.opposite, mac.displays.contains(where: { $0.id == leg.from }) {
                return trip.isSure ? [Answer(display: leg.from, windows: [window], home: leg.from)] : nil
            }
        } else if !command.isAboutDisplays, let window, workspace.floatsByMode {
            if command.name != "focus" { return nil }
            // They lie where they like. Which one of those on that side it is, the rule doesn't say
            let others = loose(in: workspace).filter { $0.id != window }
            guard let own = mac.windows[window]?.own else { return nil }
            func ahead(_ frame: CGRect) -> CGFloat { (key.orientation == .h ? frame.midX - own.midX : frame.midY - own.midY) * (key.isPositive ? 1 : -1) }
            var beside = Set(others.filter { ahead($0.frame) > 1 }.map(\.id))
            if beside.isEmpty { beside = Set(others.filter { hypot($0.frame.midX - own.midX, $0.frame.midY - own.midY) <= 8 }.map(\.id)) }
            if !beside.isEmpty { return [Answer(display: here, windows: beside, home: here)] }
        } else if !command.isAboutDisplays, let window, command.name == "focus", command.mayCross, back != nil, front(of: workspace) == window {
            // It covers all the others here, so the way back leads out of it
        } else if !command.isAboutDisplays, let window {
            guard let tile = tile(window, in: workspace) else { return nil } // A free one: the engine puts it between the tiles first
            if workspace.floatingWindows.contains(where: { isThere($0.number) }) { return nil }
            if command.name == "move" {
                if movesInside(tile, key, workspace) { return [stays] }
            } else if let next = neighbour(of: tile, key) {
                return [Answer(display: here, windows: command.name == "focus" || command.options.contains("--swap-focus") ? [next] : [window], home: here)]
            }
        }
        if !command.mayCross {
            // At the edge it stays, or begins again at the other side of this workspace
            return command.options.contains("wrap-around-the-workspace") || command.options.contains("--wrap-around") ? [Answer(display: here, windows: nil, home: here)] : [stays]
        }
        // Only tiles can change places, and not one that covers the others
        if command.name == "swap", let window, front(of: workspace) == window { return [stays] }
        if let back {
            var landing = lands(on: back.from, from: start(command, window, here, key, slack: 0), key, command)
            if let left = back.window, isShown(left, on: back.from) { landing = [left] }
            return [crossing(command, window, to: back.from, landing: landing, here)]
        }
        // Rounding must not decide. Where it goes when it wraps around, the rule doesn't say
        let answers = [0, -1.5, 1.5].compactMap { slack -> Answer? in
            let start = start(command, window, here, key, slack: slack)
            guard let index = mac.displays.firstIndex(where: { $0.id == here }) else { return nil }
            let targets = DirectionRule.displays(mac.displays.map(\.frame), from: index, start, key).map { mac.displays[$0] }
            let wraps = command.options.contains("--wrap-around") || command.options.contains("wrap-around-all-monitors")
            guard let target = last(targets) ?? (wraps ? farthest(key.opposite, from: index) : nil), target.id != here else { return stays }
            return crossing(command, window, to: target.id, landing: lands(on: target.id, from: start, key, command), here)
        }
        return answers.isEmpty ? nil : answers
    }

    /// Where one gets with the same key again and again.
    @MainActor private func farthest(_ key: CardinalDirection, from here: Int) -> FakeMac.Display? {
        let frames = mac.displays.map(\.frame)
        var at = here, seen: Set = [here]
        while let next = last(DirectionRule.displays(frames, from: at, DirectionRule.start(nil, on: frames[at], key), key).filter { !seen.contains($0) }.map { mac.displays[$0] }),
              let index = mac.displays.firstIndex(where: { $0.id == next.id }) {
            at = index
            seen.insert(index)
        }
        return mac.displays[at]
    }

    private func crossing(_ command: Command, _ window: UInt32?, to display: UInt32, landing: Set<UInt32>, _ here: UInt32) -> Answer {
        let follows = command.options.contains("--focus-follows-window")
        switch command.name {
            case "move": return Answer(display: display, windows: window.map { [$0] }, home: display)
            case "move-node-to-monitor":
                guard let window else { return Answer(display: here, windows: [], home: here) }
                return follows ? Answer(display: display, windows: [window], home: display) : Answer(display: here, windows: nil, home: display)
            case "move-workspace-to-monitor": return Answer(display: display, windows: window.map { [$0] } ?? [], home: display)
            case "swap":
                guard let window, !landing.isEmpty else { return Answer(display: here, windows: window.map { [$0] } ?? [], home: here) }
                return command.options.contains("--swap-focus") ? Answer(display: here, windows: landing, home: display) : Answer(display: display, windows: [window], home: display)
            default: return Answer(display: display, windows: landing, home: here)
        }
    }

    // MARK: On the same workspace the tree decides

    /// The window in native fullscreen that covers this display. Without separate Spaces the other displays only go dark with it.
    private func space(on display: UInt32) -> UInt32? { mac.spaces[display].flatMap { mac.display(of: $0) == display ? $0.id : nil } }
    @MainActor private func id(_ window: Window) -> UInt32 { tab(window.number) }
    private func isDouble(_ window: UInt32) -> Bool { tab(window) != window && tree.contains(tab(window)) }
    /// The tab that shows is in a tree, but still as a window of its own, and not in the place of the tab before.
    @MainActor private var isBetweenTabs: Bool {
        Workspace.all.contains { workspace in
            workspace.allLeafWindowsRecursive.contains { old in
                guard isDouble(old.number), let index = old.ownIndex(in: .all), let new = old.parent?.children.firstIndex(where: { ($0 as? Window)?.number == tab(old.number) }) else { return isDouble(old.number) }
                return abs(index - new) > 1
            }
        }
    }
    private func isThere(_ window: UInt32) -> Bool { !isDouble(window) && mac.windows[tab(window)]?.isOnDesktop ?? false }
    @MainActor private func isThere(_ node: TreeNode) -> Bool { node.allLeafWindowsRecursive.contains { isThere($0.number) } }
    @MainActor private func leaves(_ node: TreeNode) -> [Window] { node.allLeafWindowsRecursive.filter { !isDouble($0.number) } }
    @MainActor private func tile(_ window: UInt32, in workspace: Workspace) -> Window? { leaves(workspace.rootTilingContainer).first { id($0) == window } }

    @MainActor private func neighbour(of tile: Window, _ key: CardinalDirection) -> UInt32? {
        var node: TreeNode = tile
        while let parent = node.parent as? TilingContainer {
            if parent.orientation == key.orientation, let next = beside(node, in: parent, key) { return nearest(in: next, key) }
            node = parent
        }
        return nil
    }

    @MainActor private func beside(_ node: TreeNode, in parent: TilingContainer, _ key: CardinalDirection) -> TreeNode? {
        guard let index = parent.children.firstIndex(where: { $0 === node }) else { return nil }
        return key.isPositive ? parent.children[(index + 1)...].first(where: isThere) : parent.children[..<index].last(where: isThere)
    }

    /// Where one comes in, or across the key's direction the one used last.
    @MainActor private func nearest(in node: TreeNode, _ key: CardinalDirection) -> UInt32? {
        if let window = node as? Window { return id(window) }
        let children = node.children.filter(isThere)
        if (node as? TilingContainer)?.orientation == key.orientation { return (key.isPositive ? children.first : children.last).flatMap { nearest(in: $0, key) } }
        let last = last(Set(children.flatMap { leaves($0).map { id($0) }.filter(isThere) }))
        return children.first { child in leaves(child).contains { last.contains(id($0)) } }.flatMap { nearest(in: $0, key) }
    }

    /// A window in a container can leave that first, except where the workspace keeps its layout.
    @MainActor private func movesInside(_ tile: Window, _ key: CardinalDirection, _ workspace: Workspace) -> Bool {
        if workspace.keptRecipe != nil { return neighbour(of: tile, key) != nil }
        guard let parent = tile.parent as? TilingContainer else { return false }
        if parent.orientation == key.orientation, beside(tile, in: parent, key) != nil { return true }
        var node: TreeNode = parent
        while let next = node.parent as? TilingContainer {
            if next.orientation == key.orientation { return true }
            node = next
        }
        return false
    }

    // MARK: On another display

    @MainActor private func plan() -> [FramePlan.Display] { FramePlan.make([:], held: nil, paused: false).displays }

    @MainActor private func start(_ command: Command, _ window: UInt32?, _ here: UInt32, _ key: CardinalDirection, slack: CGFloat) -> DirectionRule.Box {
        let display = mac.displays.first { $0.id == here }!.frame
        var frame: CGRect?
        if !command.isAboutDisplays, let window, let shown = plan().first(where: { $0.id == here }) {
            if let place = places(shown).first(where: { !isDouble($0.window.number) && id($0.window) == window }) {
                frame = place.frame
            } else if shown.stays.contains(where: { id($0.window) == window }) || shown.windows.contains(where: { id($0.window) == window && $0.source != .fullscreen }) {
                frame = mac.windows[window]?.own
            }
        }
        var start = DirectionRule.start(frame, on: display, key)
        if frame != nil { (start.top, start.bottom) = (start.top - slack, start.bottom + slack) }
        return start
    }

    /// Its tiles in view, except the one that covers the others. A row that glides counts as if it had come to rest.
    @MainActor private func places(_ shown: FramePlan.Display) -> [(window: Window, frame: CGRect)] {
        guard let row = RestingRow(on: shown.id) else {
            return shown.windows.filter { $0.source == .slot }.compactMap { place in place.size.map { (place.window, CGRect(origin: place.topLeft.asCGPoint, size: $0)) } }
        }
        let front = Set(shown.windows.filter { $0.source == .fullscreen }.map(\.window.number))
        return row.workspace.rootTilingContainer.allLeafWindowsRecursive.compactMap { window in
            front.contains(window.number) || row.isAway.contains(window.number) ? nil : row.frames[window.number].map { (window, $0) }
        }
    }

    @MainActor private func workspace(on display: UInt32) -> Workspace? { plan().first { $0.id == display }?.workspace }

    /// The windows of a workspace without a layout, the one used last first.
    @MainActor private func loose(in workspace: Workspace) -> [(id: UInt32, frame: CGRect)] {
        leaves(workspace).map { id($0) }.filter(isThere).sorted { (windows[$0] ?? 0, $1) > (windows[$1] ?? 0, $0) }.map { (id: $0, frame: mac.windows[$0]!.own) }
    }

    @MainActor private func isShown(_ window: UInt32, on display: UInt32) -> Bool {
        if let space = space(on: display) { return space == window }
        guard isThere(window), let workspace = workspace(on: display), let node = leaves(workspace).first(where: { id($0) == window }) else { return false }
        if node.isFloating { return true }
        let front = front(of: workspace)
        return front == nil || front == window
    }

    /// The window in full screen that covers the others, if there is one.
    @MainActor private func front(of workspace: Workspace) -> UInt32? {
        let tiles = workspace.rootTilingContainer.allLeafWindowsRecursive.filter { isThere($0.number) }, last = last(Set(tiles.map { id($0) }))
        return tiles.first { last == [id($0)] && $0.isFullscreen }.map { id($0) }
    }

    @MainActor private func lastUsed(on display: UInt32) -> Set<UInt32> {
        guard let workspace = workspace(on: display) else { return [] }
        return last(Set(leaves(workspace).map { id($0) }.filter(isThere)))
    }

    /// Where it lands on a display.
    @MainActor private func lands(on display: UInt32, from start: DirectionRule.Box, _ key: CardinalDirection, _ command: Command) -> Set<UInt32> {
        let newest = lastUsed(on: display), isSwap = command.name == "swap"
        // One in full screen is all that can be seen there
        if !isSwap, let space = space(on: display) { return [space] }
        guard !command.isAboutDisplays, !newest.isEmpty, let shown = plan().first(where: { $0.id == display }), let workspace = shown.workspace else { return newest }
        if workspace.floatsByMode, !isSwap { return last(DirectionRule.landing(loose: loose(in: workspace), from: start, key)) }
        let isOnTop = newest.count == 1 && leaves(workspace).contains { newest.contains(id($0)) && ($0.isFloating || $0.isFullscreen) }
        // It changes places with a tile, whatever lies on top of that
        if isOnTop, !isSwap { return newest }
        var tiles = places(shown).filter { isThere($0.window.number) && isInFront($0.window) }.map { (id: id($0.window), frame: $0.frame) }
        if shown.strip != nil, let area = mac.displays.first(where: { $0.id == display })?.area {
            let whole = tiles.filter { $0.frame.minX >= area.minX - 1.5 && $0.frame.maxX <= area.maxX + 1.5 }
            func part(_ frame: CGRect) -> CGFloat { min(frame.maxX, area.maxX) - max(frame.minX, area.minX) }
            let widest = tiles.map { part($0.frame) }.max() ?? 0
            tiles = whole.isEmpty ? tiles.filter { part($0.frame) >= widest - 1.5 } : whole
        }
        return tiles.isEmpty ? isSwap ? [] : newest : last(DirectionRule.landing(tiles, from: start, key))
    }

    /// Of windows on top of each other only the front one.
    @MainActor private func isInFront(_ window: Window) -> Bool {
        var node: TreeNode = window
        while let parent = node.parent as? TilingContainer {
            if parent.layout == .accordion {
                let last = last(Set(parent.children.flatMap { leaves($0).map { id($0) }.filter(isThere) }))
                if !leaves(node).contains(where: { last.contains(id($0)) }) { return false }
            }
            node = parent
        }
        return true
    }

    // MARK: After the command

    /// What is wrong, if anything. `window` has the focus now, and `home` is the display of the window that had it before.
    func ran(_ look: Look, display: UInt32, window: UInt32?, home: UInt32?) -> String? {
        let window = window.map(tab)
        defer { goesOn(look, to: display, window) }
        travels(look, to: home)
        guard let answers = look.answers else { return nil }
        let isRight = answers.contains { answer in
            answer.display == display && (answer.home == nil || look.window == nil || answer.home == home)
                && (answer.windows.map { windows in window.map(Set(windows.map(tab)).contains) ?? windows.isEmpty } ?? true)
        }
        if isRight { return nil }
        func text(_ window: UInt32?, _ display: UInt32) -> String { "\(window.map { "window \($0)" } ?? "no window") on display \(display)" }
        let gone = home != nil && look.window != nil && home != look.display ? ", which is on display \(home!) now" : ""
        var unique: [Answer] = []
        for answer in answers where !unique.contains(answer) { unique.append(answer) }
        return "from \(text(look.window, look.display))\(gone) to \(text(window, display)), not to \(unique.map(\.description).joined(separator: ", or "))\(look.isBack ? ", the way back" : "")"
    }

    private func travels(_ look: Look, to home: UInt32?) {
        guard let key = look.command.key, look.command.name == "move" || look.command.name == "move-node-to-monitor", let window = look.window.map(tab), let home, home != look.display else { return }
        // A tile has no place of its own. For that one only the way of the focus counts
        if let trip = trips[window], !trip.isSure || !look.isFree && trip.legs.last.map({ back($0.key.opposite, look.window, look.display)?.from != $0.from }) ?? true { trips[window] = nil }
        if let leg = trips[window]?.legs.last, leg.key == key.opposite, leg.from == home {
            trips[window]!.legs.removeLast()
            returned[window] = leg.frame
        } else {
            trips[window, default: Trip(legs: [])].legs.append(Trip.Leg(key: key, from: look.display, frame: look.frame))
        }
    }

    private func goesOn(_ look: Look, to display: UInt32, _ window: UInt32?) {
        guard let key = look.command.key, display != look.display, path != nil else { return }
        guard look.answers != nil else { return path = nil }
        if look.isBack { path!.removeLast(); return }
        let isFocus = look.command.name.hasPrefix("focus")
        path!.append(Step(key: key, from: look.display, window: isFocus ? look.window.map(tab) : nil, to: display, reached: window))
    }

    /// Something that nobody can follow has happened on the way.
    func losesWay() { path = nil }
}
