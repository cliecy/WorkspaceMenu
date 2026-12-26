import AppKit
import Common
import Strip

// WorkspaceMenu extension: scrolling workspaces, state and mirror.
//
// In a scrolling workspace the windows stand in columns on a strip that can be wider than the display. A
// `ColumnStrip` (Sources/Strip) holds the columns, their widths, the focus and where the view is. It is the truth;
// the tiling tree is its mirror: a root side by side, with a vertical container for each stack. So focus commands,
// window lists and moves to other workspaces work through the tree as in every other workspace.
//
// Each layout pass tells the strip which windows are tiled now and which one has focus (`sync`), and rebuilds the tree
// if it differs. Commands that would change the tree act on the strip instead (StripCommands.swift).
// The frames come from the strip too (FramePlan.swift). Columns out of view wait in the corner like the windows of a
// hidden workspace.

struct KeptStrip: Sendable {
    var strip: ColumnStrip
    /// Whether the workspace still is this strip, or was when its windows began to float. Otherwise another layout has
    /// tiled them since, and only the widths and stacks count, not the order.
    var isCurrent = true
    /// Its windows float because of the workspace's mode, or are not back after a restart, or were so until the next layout pass.
    var isWaiting = false
}

/// The strip of each workspace that scrolls or did. It outlives a change of layout, so that coming back gives back the
/// same columns.
@MainActor var strips: [String: KeptStrip] = [:]

/// The smallest sizes windows are known to take, zero where nothing is known (`SwitchDriver`). A column never asks for less.
@MainActor var smallestSizes: [UInt64: CGSize] = [:]

/// The widths of windows that stay narrower than their column, because their app wants it so (`SwitchDriver`).
@MainActor var narrowWidths: [UInt64: Double] = [:]

extension KeptStrip {
    /// As it was saved. Windows that are not back yet are away until then (`conformToStrip`).
    init?(_ saved: SavedScroll) {
        guard let data = try? JSONEncoder().encode(saved), let strip = try? JSONDecoder().decode(ColumnStrip.self, from: data) else { return nil }
        self.init(strip: strip, isWaiting: true)
    }

    /// For the file, with only these windows.
    func saved(_ windows: Set<UInt64>) -> SavedScroll? {
        var strip = strip
        strip.renumber { windows.contains($0) ? $0 : nil }
        return (try? JSONEncoder().encode(strip)).flatMap { try? JSONDecoder().decode(SavedScroll.self, from: $0) }
    }
}

/// The strip of a workspace that scrolls now.
@MainActor func scrollingStrip(of name: String) -> ColumnStrip? {
    tilingLayout(of: name) == .scrolling ? strips[name]?.strip : nil
}

extension Workspace {
    /// The row is in the hand, and a window has come that may be a tab in the place of another one. The next layout pass finds that out
    /// (`NativeTabs`). The steps until then go on with the columns there are: with one for the tab the focus would be on a stranger, and the
    /// row out of the hand.
    @MainActor var isPannedBeforeTabsAreKnown: Bool {
        guard scrolls, let kept = strips[name], kept.isCurrent, !kept.isWaiting, kept.strip.isPanned else { return false }
        return rootTilingContainer.allLeafWindowsRecursive.contains { kept.strip.lacksUnseen($0) }
    }

    /// Brings the strip in line with the windows, and the tree in line with the strip. `order` is the window order of
    /// the layout the workspace had until now, if it kept one.
    @MainActor func conformToStrip(order: [OpaqueWindowId]?) {
        // A window that opened in the background is the most recent one of the tree without having the focus.
        let focus = currentFocus.live
        let recent = focus.workspace === self && focus.windowOrNil?.nodeWorkspace === self ? focus.windowOrNil : mostRecentWindowRecursive
        if mostRecentWindowRecursive !== recent { recent?.markAsMostRecentChild() }
        normalizeContainers() // As for the other kept layouts: compare the tree in its normal form
        let root = rootTilingContainer
        let live = root.allLeafWindowsRecursive.filter { $0.lifeStatus.isInhabited }
        let ids = live.map(\.windowId.rawId), here = Set(ids)
        // Floating, in native fullscreen, minimized, of a hidden app, a tab in the background, or not back yet after a restart: they keep their places
        let away = Set((allLeafWindowsRecursive + macosMinimizedWindowsContainer.allLeafWindowsRecursive).map(\.windowId.rawId))
            .union(SavedPlaces.shared.missing.map(\.id)).subtracting(here)
        let focused = (recent?.windowId.rawId).flatMap { here.contains($0) ? $0 : nil }

        let kept = strips[name]
        var strip = if let kept, kept.isCurrent {
            kept.strip
        } else {
            ColumnStrip(order: (order?.map(\.rawId) ?? []).filter { here.contains($0) || away.contains($0) } + ids, focused: focused, portrait: isPortrait,
                        resuming: kept?.strip)
        }
        strip.sync(windows: ids, away: away, focused: focused, portrait: isPortrait)
        for window in live where window.isFullscreen { // Maximized under another layout, or brought along from there
            window.isFullscreen = false
            if !strip.isFullWidth(window.windowId.rawId) {
                strip.act(on: window.windowId.rawId) { $0.toggleFullWidth(portrait: isPortrait) }
            }
        }
        if strip.isPanned, !keepsPan(&strip, self) { strip.endPan() }
        strip.fit(on: stripScreen, minimumSizes: smallestSizes, narrow: narrowWidths, holdsView: isEdgeHeld(in: strip))
        strips[name] = KeptStrip(strip: strip)

        guard let shape = strip.shape else { return }
        let byId = Dictionary(live.map { ($0.windowId.rawId, $0) }, uniquingKeysWith: { first, _ in first })
        let windows = strip.order.compactMap { byId[$0] }
        if !root.matches(shape, windows) { rebuild(root, shape, windows) }
    }

    /// The order the next layout starts from after scrolling, places of floating windows included.
    @MainActor func takeStripOrder() -> [OpaqueWindowId]? {
        guard let kept = strips[name], kept.isCurrent else { return nil }
        strips[name]?.isCurrent = false
        return kept.strip.orderWithAway.map(OpaqueWindowId.init)
    }
}

extension ColumnStrip {
    /// It has no column for this window, and nobody knows yet whether it is a tab.
    @MainActor func lacksUnseen(_ window: Window) -> Bool { !contains(window.windowId.rawId) && NativeTabs.shared.isUnseen(window.windowId) }

    /// The tree of this strip. A stack that is alone is the root itself, as normalization leaves it. Slot i is window
    /// i of `order`. Nil without windows.
    var shape: LayoutShape? {
        if isEmpty { return nil }
        var first = 0
        return .tiles(vertical: false, weighted: columns.map { column in
            defer { first += column.windows.count }
            return LayoutShapePart(weight: column.width, shape: .run(vertical: true, from: first, count: column.windows.count))
        })
    }
}
