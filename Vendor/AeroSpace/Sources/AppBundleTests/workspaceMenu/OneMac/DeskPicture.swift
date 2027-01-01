import AppKit
import Common
@testable import AppBundle

/// What a restart has to bring back, as the engine has it: which windows are on which workspace, in what order and size, which of them float or
/// are maximized, what each display shows, and what has the focus.
@MainActor struct DeskPicture {
    private struct Space: Equatable {
        var display: UInt32
        var isShown: Bool
        /// The tree or the row in words, without sizes, and the share that each part has of its container, in the same order.
        var shape: String, shares: [CGFloat]
        var tiled: Set<UInt32>, free: Set<UInt32>
        /// Those in a Space of their own, and those of a hidden app.
        var away: Set<UInt32>

        func has(_ window: UInt32) -> Bool { tiled.contains(window) || free.contains(window) || away.contains(window) }
    }

    private var spaces: [String: Space] = [:]
    private let focus: (workspace: String, window: UInt32?)
    /// The keys were with it. If they were still elsewhere, a program that starts begins where they are, and that is right.
    private let isSettled: Bool

    init(_ mac: FakeMac) {
        focus = (globalFocus.workspace.name, globalFocus.windowOrNil?.number)
        isSettled = mac.keyWindow?.id == focus.window
        for workspace in Workspace.all {
            var shares: [CGFloat] = [], tiled: Set<UInt32> = []
            func shape(_ node: TreeNode) -> String {
                if let window = node as? Window {
                    tiled.insert(window.number)
                    return "\(window.number)\(window.isFullscreen ? " maximized" : "")"
                }
                guard let container = node as? TilingContainer else { return "" }
                let sizes = container.children.map { $0.getWeight(container.orientation) }, all = sizes.reduce(0, +)
                if container.layout == .tiles, all > 0, sizes.count > 1 { shares += sizes.map { $0 / all } }
                return "\(container.layout == .accordion ? "stack" : container.orientation == .h ? "row" : "column")(\(container.children.map(shape).joined(separator: ", ")))"
            }
            var text = shape(workspace.rootTilingContainer)
            // It gets its layout again with the second window, whatever its container is until then
            if workspace.keptRecipe != nil, tiled.count == 1 { text = "only(\(tiled.first!))" }
            if workspace.scrolls, let strip = scrollingStrip(of: workspace.name) {
                text = strip.columns.map { "\($0.windows)" }.joined(separator: " ")
                shares = strip.columns.map { CGFloat($0.width) }
            }
            spaces[workspace.name] = Space(
                display: UInt32(workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId), isShown: workspace.isVisible, shape: text, shares: shares,
                tiled: tiled, free: Set(workspace.floatingWindows.map(\.number)),
                away: Set(workspace.allLeafWindowsRecursive.map(\.number)).subtracting(tiled).subtracting(workspace.floatingWindows.map(\.number)),
            )
        }
    }

    func home(of window: UInt32) -> String? { spaces.first { $0.value.has(window) }?.key }

    /// `windows`: those that were there before, and still are.
    func changes(since before: DeskPicture, with windows: [UInt32]) -> [String] {
        var result: [String] = []
        for window in windows.sorted() {
            guard let old = before.home(of: window) else { continue }
            let new = home(of: window)
            if new != old { result.append("window \(window) was on workspace \(old) and is on \(new ?? "none")") }
        }
        for (name, old) in before.spaces.sorted(by: { $0.key < $1.key }) where !(old.tiled.isEmpty && old.free.isEmpty) {
            guard let new = spaces[name], new.tiled.union(new.free) == old.tiled.union(old.free) else { continue }
            if new.free != old.free { result.append("on workspace \(name) \(old.free.sorted()) floated, and now \(new.free.sorted())"); continue }
            if new.shape != old.shape { result.append("workspace \(name) was \(old.shape) and is \(new.shape)"); continue }
            func text(_ shares: [CGFloat]) -> String { shares.map { String(format: "%.2f", $0) }.joined(separator: " ") }
            if new.shares.count != old.shares.count || zip(new.shares, old.shares).contains(where: { abs($0 - $1) > 0.02 }) {
                result.append("on workspace \(name) \(old.shape) had the shares \(text(old.shares)), and now \(text(new.shares))")
            }
        }
        for (name, old) in before.spaces.sorted(by: { $0.key < $1.key }) where old.isShown {
            let new = spaces.first { $0.value.isShown && $0.value.display == old.display }?.key
            if new != name { result.append("display \(old.display) showed workspace \(name) and shows \(new ?? "none")") }
        }
        if !before.isSettled { return result }
        if focus.workspace != before.focus.workspace { result.append("the focus was on workspace \(before.focus.workspace) and is on \(focus.workspace)") } else
        if focus.window != before.focus.window, before.focus.window.map(windows.contains) ?? true { result.append("the focus was in window \(before.focus.window.map { "\($0)" } ?? "none") and is in \(focus.window.map { "\($0)" } ?? "none")") }
        return result
    }
}
