import AppKit
import Common

// WorkspaceMenu: where the layout (layout/layoutRecursive.swift) will put the tiled windows of a workspace, without
// sending any frame. Windows of a hidden workspace get the size of their tile before anyone sees them.

extension Workspace {
    @MainActor var tiles: [(window: Window, rect: Rect)] {
        guard !floatsByMode, let monitor = nodeMonitorInfo, let area = tilingArea else { return [] }
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor).inner
        var result: [(window: Window, rect: Rect)] = []
        rootTilingContainer.place(in: area, gaps, &result)
        // A maximized window covers the others
        guard let index = result.firstIndex(where: { $0.window.isFullscreen && $0.window === rootTilingContainer.mostRecentWindowRecursive }) else { return result }
        result[index].rect = result[index].window.noOuterGapsInFullscreen ? monitor.visibleRect : monitor.visibleRectPaddedByOuterGaps
        return result
    }

    /// What the tiled windows share, as in `layoutWorkspace`.
    @MainActor var tilingArea: Rect? {
        guard let area = nodeMonitorInfo?.visibleRectPaddedByOuterGaps else { return nil }
        return Rect(topLeftX: area.topLeftX, topLeftY: area.topLeftY, width: area.width, height: area.height - 1)
    }
}

extension TilingContainer {
    /// How these children share this length: what their weights leave over, or take too much, is divided evenly.
    @MainActor func shares(of length: CGFloat, among children: [TreeNode]) -> [CGFloat] {
        let weights = children.map { $0.getWeight(orientation) }
        let extra = (length - weights.reduce(0, +)) / CGFloat(max(1, weights.count))
        return weights.map { $0 + extra }
    }

    @MainActor fileprivate func place(in rect: Rect, _ gaps: ResolvedGaps.Inner, _ result: inout [(window: Window, rect: Rect)]) {
        let children = inhabitedChildren, last = children.count - 1
        let length = orientation == .h ? rect.width : rect.height
        /// The part of `rect` from `start` along this container's direction.
        func part(_ start: CGFloat, _ length: CGFloat) -> Rect {
            orientation == .h ? Rect(topLeftX: rect.topLeftX + start, topLeftY: rect.topLeftY, width: length, height: rect.height)
                : Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY + start, width: rect.width, height: length)
        }
        func place(_ child: TreeNode, _ rect: Rect) {
            if let window = child as? Window { result.append((window, rect)) } else { (child as? TilingContainer)?.place(in: rect, gaps, &result) }
        }
        switch layout {
            case .tiles:
                let gap = CGFloat(gaps.get(orientation))
                var start: CGFloat = 0
                for (index, (child, share)) in zip(children, shares(of: length, among: children)).enumerated() {
                    let before = index == 0 ? 0 : gap / 2, after = index == last ? 0 : gap / 2
                    place(child, part(start + before, share - before - after))
                    start += share
                }
            case .accordion:
                guard let front = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return }
                let padding = CGFloat(config.accordionPadding)
                for (index, child) in children.enumerated() {
                    let (before, after): (CGFloat, CGFloat) = switch index {
                        case 0 where last == 0: (0, 0)
                        case 0: (0, padding)
                        case last: (padding, 0)
                        case front - 1: (0, 2 * padding)
                        case front + 1: (2 * padding, 0)
                        default: (padding, padding)
                    }
                    place(child, part(before, length - before - after))
                }
        }
    }
}
