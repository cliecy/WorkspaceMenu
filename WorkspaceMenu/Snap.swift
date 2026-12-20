import AppKit
import ApplicationServices

// Moom-style drag-to-snap for Arrange by layout workspaces:
// - Drag any window near a screen edge or corner to snap into the matching slot of the workspace's
//   configured layout (or classic halves / quarters / maximize for maximize & cascade layouts).
// - Hold ⌥ (Option) while dragging to reveal every slot of the workspace's layout at once and drop
//   directly into any slot.
// - Never interferes with text selection, scrolling, or window resizing: activates only once the
//   focused window's AX position moves while its AX size remains unchanged.

/// Pure geometry and slot matching for drag-to-snap. All coordinates use global top-left (AX) space
/// unless explicitly converted to AppKit bottom-left coordinates.
enum SnapMath {
    enum Zone: Equatable {
        case left, right, top, bottom
        case topLeft, topRight, bottomLeft, bottomRight
    }

    enum Direction: String, Equatable, Sendable {
        case left, right, up, down
    }

    struct MoveResult: Equatable {
        var frames: [UInt64: CGRect]
        var label: String
        var swapped: Bool
    }

    struct Target: Equatable {
        var rect: CGRect
        var title: String
        var slotIndex: Int?
    }

    struct Preview: Equatable {
        var slots: [CGRect]
        var active: Target?
        var allSlotsMode: Bool
    }

    /// Trigger distances in points from the workspace's usable bounds.
    static let edgeMargin: CGFloat = 20
    static let cornerMargin: CGFloat = 72
    /// Generous top overshoot so dragging against the menu bar always registers.
    static let topOvershoot: CGFloat = 44

    static func axPoint(fromAppKit point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func appKitRect(fromAX rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Concrete slot rectangles for a workspace's layout when dragging a window, inside the workspace's
    /// outer & inner gaps. Returns empty for layouts without fixed edge slots (maximize, cascade).
    static func layoutSlots(_ spec: LayoutSpec, windowCount: Int, bounds: CGRect,
                            gapX: CGFloat, gapY: CGFloat) -> [CGRect] {
        guard bounds.size.width > 0, bounds.size.height > 0 else { return [] }
        let slotCount: Int
        switch spec.kind {
        case .maximize, .cascade:
            return []
        case .custom:
            if let cols = spec.columns, !cols.isEmpty {
                slotCount = cols.count
            } else if let explicit = spec.slots, !explicit.isEmpty {
                slotCount = explicit.count
            } else {
                return []
            }
        case .columns:
            slotCount = max(2, min(max(windowCount, 2), 4))
        case .rows:
            slotCount = max(2, min(max(windowCount, 2), 3))
        case .grid:
            slotCount = windowCount <= 2 ? 2 : 4
        case .main, .mainTop:
            slotCount = max(2, min(max(windowCount, 2), 3))
        case .centered:
            slotCount = 3
        }
        return LayoutMath.slots(spec, count: slotCount).map {
            LayoutMath.place($0, in: bounds, gapX: gapX, gapY: gapY)
        }
    }

    /// Classic Moom fallback slots (left half, right half) used when holding ⌥ on maximize/cascade layouts.
    static func classicSlots(bounds: CGRect, gapX: CGFloat, gapY: CGFloat) -> [CGRect] {
        let units = [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        return units.map { LayoutMath.place($0, in: bounds, gapX: gapX, gapY: gapY) }
    }

    /// Detects whether the cursor is in an edge or corner trigger zone of `bounds` (AX top-left coordinates).
    static func edgeZone(cursor: CGPoint, bounds: CGRect) -> Zone? {
        guard bounds.size.width > 0, bounds.size.height > 0 else { return nil }
        let withinX = cursor.x >= bounds.minX - edgeMargin && cursor.x <= bounds.maxX + edgeMargin
        let withinY = cursor.y >= bounds.minY - topOvershoot && cursor.y <= bounds.maxY + edgeMargin
        guard withinX && withinY else { return nil }

        let nearLeft = cursor.x <= bounds.minX + edgeMargin
        let nearRight = cursor.x >= bounds.maxX - edgeMargin
        let nearTop = cursor.y <= bounds.minY + edgeMargin
        let nearBottom = cursor.y >= bounds.maxY - edgeMargin

        let inLeftCornerBand = cursor.x <= bounds.minX + cornerMargin
        let inRightCornerBand = cursor.x >= bounds.maxX - cornerMargin
        let inTopCornerBand = cursor.y <= bounds.minY + cornerMargin
        let inBottomCornerBand = cursor.y >= bounds.maxY - cornerMargin

        if (nearLeft && inTopCornerBand) || (nearTop && inLeftCornerBand) { return .topLeft }
        if (nearRight && inTopCornerBand) || (nearTop && inRightCornerBand) { return .topRight }
        if (nearLeft && inBottomCornerBand) || (nearBottom && inLeftCornerBand) { return .bottomLeft }
        if (nearRight && inBottomCornerBand) || (nearBottom && inRightCornerBand) { return .bottomRight }
        if nearLeft { return .left }
        if nearRight { return .right }
        if nearTop { return .top }
        if nearBottom { return .bottom }
        return nil
    }

    /// Classic Moom rect & title for an edge or corner zone.
    static func classicTarget(for zone: Zone, bounds: CGRect, gapX: CGFloat, gapY: CGFloat) -> Target {
        let unit: CGRect
        let title: String
        switch zone {
        case .left:
            unit = CGRect(x: 0, y: 0, width: 0.5, height: 1)
            title = tr("Left half", "左半屏")
        case .right:
            unit = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
            title = tr("Right half", "右半屏")
        case .top:
            unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            title = tr("Maximize", "最大化")
        case .bottom:
            unit = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
            title = tr("Bottom half", "下半屏")
        case .topLeft:
            unit = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
            title = tr("Top left", "左上四分之一")
        case .topRight:
            unit = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
            title = tr("Top right", "右上四分之一")
        case .bottomLeft:
            unit = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
            title = tr("Bottom left", "左下四分之一")
        case .bottomRight:
            unit = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
            title = tr("Bottom right", "右下四分之一")
        }
        return Target(rect: LayoutMath.place(unit, in: bounds, gapX: gapX, gapY: gapY), title: title, slotIndex: nil)
    }

    /// Picks the best slot of `slots` for an edge or corner zone.
    static func slotIndex(for zone: Zone, in slots: [CGRect], cursor: CGPoint, bounds: CGRect) -> Int? {
        guard !slots.isEmpty else { return nil }
        let anchor: CGPoint
        switch zone {
        case .topLeft: anchor = CGPoint(x: bounds.minX, y: bounds.minY)
        case .topRight: anchor = CGPoint(x: bounds.maxX, y: bounds.minY)
        case .bottomLeft: anchor = CGPoint(x: bounds.minX, y: bounds.maxY)
        case .bottomRight: anchor = CGPoint(x: bounds.maxX, y: bounds.maxY)
        case .left: anchor = CGPoint(x: bounds.minX, y: min(max(cursor.y, bounds.minY), bounds.maxY))
        case .right: anchor = CGPoint(x: bounds.maxX, y: min(max(cursor.y, bounds.minY), bounds.maxY))
        case .top: anchor = CGPoint(x: min(max(cursor.x, bounds.minX), bounds.maxX), y: bounds.minY)
        case .bottom: anchor = CGPoint(x: min(max(cursor.x, bounds.minX), bounds.maxX), y: bounds.maxY)
        }
        // Prefer a slot whose expanded frame touches the anchor point; otherwise pick the nearest slot.
        let touchTol: CGFloat = 24
        let touching = slots.indices.filter { slots[$0].insetBy(dx: -touchTol, dy: -touchTol).contains(anchor) }
        let candidates = touching.isEmpty ? Array(slots.indices) : touching
        return candidates.min { a, b in
            distanceSquared(anchor, to: slots[a]) < distanceSquared(anchor, to: slots[b])
        }
    }

    private static func distanceSquared(_ point: CGPoint, to rect: CGRect) -> CGFloat {
        let cx = min(max(point.x, rect.minX), rect.maxX)
        let cy = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - cx
        let dy = point.y - cy
        // Break ties by distance to rect center so overlapping or adjacent edges pick cleanly.
        let edgeDist = dx * dx + dy * dy
        let centerDx = point.x - rect.midX
        let centerDy = point.y - rect.midY
        return edgeDist * 1000 + (centerDx * centerDx + centerDy * centerDy) * 0.001
    }

    static func slotTitle(layout: LayoutSpec, index: Int) -> String {
        tr("\(layout.title) · Slot \(index + 1)", "\(layout.title) · 槽位 \(index + 1)")
    }

    /// Quartz includes the top and left boundaries, excluding the bottom and right.
    static func containsPointer(_ point: CGPoint, in frame: CGRect) -> Bool {
        point.x >= frame.minX && point.x < frame.maxX && point.y > frame.minY && point.y <= frame.maxY
    }

    /// The engine only established ownership on the starting display. Never extend an edge's
    /// overshoot or Option's nearest slot onto another display, even for a one-pixel crossing.
    static func dragPreview(point: CGPoint, source: CGRect, primaryHeight: CGFloat, bounds: CGRect,
                            spec: LayoutSpec, windowCount: Int, gapX: CGFloat, gapY: CGFloat,
                            optionHeld: Bool) -> Preview? {
        guard containsPointer(point, in: source) else { return nil }
        return resolve(cursor: axPoint(fromAppKit: point, primaryHeight: primaryHeight),
                       bounds: bounds, spec: spec, windowCount: windowCount,
                       gapX: gapX, gapY: gapY, showAllSlots: optionHeld)
    }

    /// Computes the snap preview for the current cursor position while dragging a window.
    static func resolve(cursor: CGPoint, bounds: CGRect, spec: LayoutSpec, windowCount: Int,
                        gapX: CGFloat, gapY: CGFloat, showAllSlots: Bool) -> Preview? {
        guard bounds.size.width > 0, bounds.size.height > 0 else { return nil }
        let workspaceSlots = layoutSlots(spec, windowCount: windowCount, bounds: bounds, gapX: gapX, gapY: gapY)

        if showAllSlots {
            let slots = workspaceSlots.isEmpty ? classicSlots(bounds: bounds, gapX: gapX, gapY: gapY) : workspaceSlots
            guard !slots.isEmpty else { return nil }
            let hit = slots.firstIndex { $0.contains(cursor) }
                ?? slots.indices.min { distanceSquared(cursor, to: slots[$0]) < distanceSquared(cursor, to: slots[$1]) }
                .flatMap { distanceSquared(cursor, to: slots[$0]) <= 36 * 36 * 1000 ? $0 : nil }
            let active: Target? = hit.map { index in
                let title = workspaceSlots.isEmpty
                    ? (index == 0 ? tr("Left half", "左半屏") : tr("Right half", "右半屏"))
                    : slotTitle(layout: spec, index: index)
                return Target(rect: slots[index], title: title, slotIndex: index)
            }
            return Preview(slots: slots, active: active, allSlotsMode: true)
        }

        guard let zone = edgeZone(cursor: cursor, bounds: bounds) else { return nil }
        // Top-center always maximizes unless the workspace explicitly uses Rows (where top edge is row 1).
        if zone == .top, spec.kind != .rows {
            let maxTarget = Target(rect: bounds, title: tr("Maximize", "最大化"), slotIndex: nil)
            return Preview(slots: workspaceSlots, active: maxTarget, allSlotsMode: false)
        }
        if !workspaceSlots.isEmpty, let index = slotIndex(for: zone, in: workspaceSlots, cursor: cursor, bounds: bounds) {
            let target = Target(rect: workspaceSlots[index], title: slotTitle(layout: spec, index: index), slotIndex: index)
            return Preview(slots: workspaceSlots, active: target, allSlotsMode: false)
        }
        let target = classicTarget(for: zone, bounds: bounds, gapX: gapX, gapY: gapY)
        return Preview(slots: workspaceSlots, active: target, allSlotsMode: false)
    }

    /// Moves or swaps the focused window in `direction` across the workspace's layout slots.
    /// Returns nil when the focused window is already at the edge slot in that direction.
    static func moveSlot(direction: Direction, windows: [LayoutWindow], bounds: CGRect,
                         spec: LayoutSpec, gapX: CGFloat, gapY: CGFloat) -> MoveResult? {
        guard bounds.size.width > 0, bounds.size.height > 0,
              let focused = windows.first(where: \.focused) else { return nil }

        let workspaceSlots = layoutSlots(spec, windowCount: windows.count, bounds: bounds, gapX: gapX, gapY: gapY)
        if workspaceSlots.isEmpty {
            // Maximize / Cascade fallback: snap focused window to the directional half.
            let unit: CGRect
            let label: String
            switch direction {
            case .left:
                unit = CGRect(x: 0, y: 0, width: 0.5, height: 1)
                label = tr("Left half", "左半屏")
            case .right:
                unit = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
                label = tr("Right half", "右半屏")
            case .up:
                unit = CGRect(x: 0, y: 0, width: 1, height: 0.5)
                label = tr("Top half", "上半屏")
            case .down:
                unit = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
                label = tr("Bottom half", "下半屏")
            }
            let target = LayoutMath.place(unit, in: bounds, gapX: gapX, gapY: gapY)
            if approximatelySame(focused.frame, target) { return nil }
            return MoveResult(frames: [focused.id: target], label: label, swapped: false)
        }

        let currentSlot = matchingSlot(for: focused.frame, in: workspaceSlots, bounds: bounds)
        let originRect = currentSlot.map { workspaceSlots[$0] } ?? focused.frame
        let origin = CGPoint(x: originRect.midX, y: originRect.midY)

        var overlapping: [(index: Int, score: CGFloat)] = []
        var anyInDirection: [(index: Int, score: CGFloat)] = []
        for (index, slot) in workspaceSlots.enumerated() where index != currentSlot {
            let primary: CGFloat
            let cross: CGFloat
            let perpOverlap: Bool
            switch direction {
            case .left:
                primary = origin.x - slot.midX
                cross = abs(slot.midY - origin.y)
                perpOverlap = min(originRect.maxY, slot.maxY) > max(originRect.minY, slot.minY)
            case .right:
                primary = slot.midX - origin.x
                cross = abs(slot.midY - origin.y)
                perpOverlap = min(originRect.maxY, slot.maxY) > max(originRect.minY, slot.minY)
            case .up:
                primary = origin.y - slot.midY
                cross = abs(slot.midX - origin.x)
                perpOverlap = min(originRect.maxX, slot.maxX) > max(originRect.minX, slot.minX)
            case .down:
                primary = slot.midY - origin.y
                cross = abs(slot.midX - origin.x)
                perpOverlap = min(originRect.maxX, slot.maxX) > max(originRect.minX, slot.minX)
            }
            guard primary > 4 else { continue }
            let score = primary + 2.5 * cross
            anyInDirection.append((index, score))
            if perpOverlap { overlapping.append((index, score)) }
        }

        let targetIndex: Int?
        if let best = (overlapping.isEmpty ? anyInDirection : overlapping).min(by: { $0.score < $1.score }) {
            targetIndex = best.index
        } else if currentSlot == nil {
            // Unaligned window (e.g. maximized or free-dragged): snap into the edge slot in `direction`.
            targetIndex = workspaceSlots.indices.min { a, b in
                edgeOrder(workspaceSlots[a], direction: direction, reference: origin)
                    < edgeOrder(workspaceSlots[b], direction: direction, reference: origin)
            }
        } else {
            return nil
        }

        guard let target = targetIndex else { return nil }
        let targetRect = workspaceSlots[target]
        if let current = currentSlot, current != target,
           let occupant = windows.first(where: { other in
               other.id != focused.id
                   && (matchingSlot(for: other.frame, in: workspaceSlots, bounds: bounds)
                       ?? nearestSlot(for: other.frame, in: workspaceSlots)) == target
           })
        {
            return MoveResult(
                frames: [focused.id: targetRect, occupant.id: workspaceSlots[current]],
                label: slotTitle(layout: spec, index: target),
                swapped: true
            )
        }
        if approximatelySame(focused.frame, targetRect) { return nil }
        return MoveResult(
            frames: [focused.id: targetRect],
            label: slotTitle(layout: spec, index: target),
            swapped: false
        )
    }

    private static func approximatelySame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 12 && abs(a.minY - b.minY) <= 12
            && abs(a.width - b.width) <= 24 && abs(a.height - b.height) <= 24
    }

    private static func matchingSlot(for frame: CGRect, in slots: [CGRect], bounds: CGRect) -> Int? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let exact = slots.indices.compactMap { index -> (Int, CGFloat)? in
            let slot = slots[index]
            let wTol = max(48, slot.width * 0.25)
            let hTol = max(48, slot.height * 0.25)
            guard slot.contains(center),
                  abs(frame.width - slot.width) <= wTol,
                  abs(frame.height - slot.height) <= hTol else { return nil }
            let dx = center.x - slot.midX
            let dy = center.y - slot.midY
            return (index, dx * dx + dy * dy)
        }.min(by: { $0.1 < $1.1 })?.0
        if let exact { return exact }

        // Apps with large minimum widths/heights (e.g. Finder ~580pt in a narrow column) still sit anchored
        // at their slot's top-left corner; match by top-left corner unless the window fills the full workspace
        // along an axis where the slot does not (so a maximized window isn't mistaken for Slot 1).
        return slots.indices.compactMap { index -> (Int, CGFloat)? in
            let slot = slots[index]
            let fillsFullW = frame.width >= bounds.width - 48 && slot.width < bounds.width - 48
            let fillsFullH = frame.height >= bounds.height - 48 && slot.height < bounds.height - 48
            guard !fillsFullW, !fillsFullH else { return nil }
            let dx = frame.minX - slot.minX
            let dy = frame.minY - slot.minY
            guard abs(dx) <= 24, abs(dy) <= 24 else { return nil }
            return (index, dx * dx + dy * dy)
        }.min(by: { $0.1 < $1.1 })?.0
    }

    private static func nearestSlot(for frame: CGRect, in slots: [CGRect]) -> Int? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let index = slots.indices.min(by: { a, b in
            let da = hypot(center.x - slots[a].midX, center.y - slots[a].midY)
            let db = hypot(center.x - slots[b].midX, center.y - slots[b].midY)
            return da < db
        }) else { return nil }
        return slots[index].contains(center) ? index : nil
    }

    private static func edgeOrder(_ slot: CGRect, direction: Direction, reference: CGPoint) -> (CGFloat, CGFloat) {
        switch direction {
        case .left: return (slot.midX, abs(slot.midY - reference.y))
        case .right: return (-slot.midX, abs(slot.midY - reference.y))
        case .up: return (slot.midY, abs(slot.midX - reference.x))
        case .down: return (-slot.midY, abs(slot.midX - reference.x))
        }
    }
}

// MARK: - Overlay window

@MainActor
private final class SnapOverlayView: NSView {
    var slots: [CGRect] = []
    var activeRect: CGRect?
    var title: String = ""
    var hint: String = ""
    var allSlotsMode = false

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = dark ? NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 1)
                          : NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1)
        let ink = dark ? NSColor.white : NSColor.black

        // Draw faint outlines for every slot of the workspace's layout so the user sees how the snap fits.
        for (index, slot) in slots.enumerated() {
            let isActive = activeRect.map { $0.equalTo(slot) } ?? false
            if isActive { continue }
            let path = NSBezierPath(roundedRect: slot.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
            ink.withAlphaComponent(allSlotsMode ? 0.08 : 0.04).setFill()
            path.fill()
            ink.withAlphaComponent(allSlotsMode ? 0.28 : 0.14).setStroke()
            path.lineWidth = 1
            if !allSlotsMode {
                let dash: [CGFloat] = [5, 4]
                path.setLineDash(dash, count: dash.count, phase: 0)
            }
            path.stroke()
            if allSlotsMode {
                let num = "\(index + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .semibold),
                    .foregroundColor: ink.withAlphaComponent(0.35),
                ]
                let size = num.size(withAttributes: attrs)
                num.draw(at: NSPoint(x: slot.midX - size.width / 2, y: slot.midY - size.height / 2), withAttributes: attrs)
            }
        }

        // Draw the active highlighted snap region and its label badge.
        guard let active = activeRect else { return }
        let highlight = NSBezierPath(roundedRect: active.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        accent.withAlphaComponent(dark ? 0.22 : 0.16).setFill()
        highlight.fill()
        accent.withAlphaComponent(dark ? 0.85 : 0.78).setStroke()
        highlight.lineWidth = 2
        highlight.stroke()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: dark ? NSColor.white : NSColor(white: 0.08, alpha: 1),
        ]
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.65),
        ]
        let titleSize = (title as NSString).size(withAttributes: titleAttrs)
        let hintSize = hint.isEmpty ? .zero : (hint as NSString).size(withAttributes: hintAttrs)
        let pillWidth = max(titleSize.width, hintSize.width) + 28
        let pillHeight = titleSize.height + (hint.isEmpty ? 0 : hintSize.height + 3) + 16
        let pillRect = NSRect(x: active.midX - pillWidth / 2, y: active.midY - pillHeight / 2,
                              width: pillWidth, height: pillHeight)
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: 10, yRadius: 10)
        (dark ? NSColor(white: 0.11, alpha: 0.88) : NSColor(white: 0.98, alpha: 0.92)).setFill()
        pill.fill()
        ink.withAlphaComponent(0.14).setStroke()
        pill.lineWidth = 1
        pill.stroke()

        if hint.isEmpty {
            (title as NSString).draw(
                at: NSPoint(x: pillRect.midX - titleSize.width / 2, y: pillRect.midY - titleSize.height / 2),
                withAttributes: titleAttrs)
        } else {
            (title as NSString).draw(
                at: NSPoint(x: pillRect.midX - titleSize.width / 2, y: pillRect.maxY - 8 - titleSize.height),
                withAttributes: titleAttrs)
            (hint as NSString).draw(
                at: NSPoint(x: pillRect.midX - hintSize.width / 2, y: pillRect.minY + 8),
                withAttributes: hintAttrs)
        }
    }
}

@MainActor
private final class SnapOverlayWindow {
    private let window: NSWindow
    private let canvas = SnapOverlayView()

    init() {
        window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.contentView = canvas
    }

    func show(preview: SnapMath.Preview, on screenFrame: NSRect, primaryHeight: CGFloat) {
        let localSlots = preview.slots.map { slot -> CGRect in
            let r = SnapMath.appKitRect(fromAX: slot, primaryHeight: primaryHeight)
            return r.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        }
        let localActive: CGRect? = preview.active.map { target in
            let r = SnapMath.appKitRect(fromAX: target.rect, primaryHeight: primaryHeight)
            return r.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        }
        canvas.slots = localSlots
        canvas.activeRect = localActive
        canvas.title = preview.active?.title ?? ""
        canvas.hint = preview.allSlotsMode
            ? ""
            : tr("Hold ⌥ to pick any layout slot", "按住 ⌥ 可选任意布局槽位")
        canvas.allSlotsMode = preview.allSlotsMode
        window.setFrame(screenFrame, display: false)
        canvas.frame = NSRect(origin: .zero, size: screenFrame.size)
        canvas.needsDisplay = true
        if !window.isVisible {
            window.alphaValue = 0
            window.orderFrontRegardless()
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                window.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    window.animator().alphaValue = 1
                }
            }
        }
    }

    func hide() {
        guard window.isVisible else { return }
        window.orderOut(nil)
    }
}

// MARK: - Global drag monitor

/// Watches mouse drags in Arrange-by-layout workspaces and shows Moom-style snap targets aligned to the
/// workspace's layout. Zero-overhead while idle; never intercepts or blocks normal mouse events.
@MainActor
final class DragSnapController {
    private let modes: WindowModeController
    private let overlay = SnapOverlayWindow()
    private var monitors: [Any] = []
    private var enabledCheck: () -> Bool = { false }
    private var onSnap: (WindowModeController.Outcome, String) -> Void = { _, _ in }

    /// True while the user is actively dragging a window with snap tracking engaged.
    private(set) var isDragging = false

    private struct DragCandidate {
        var pid: pid_t
        var axWindow: AXUIElement
        var initialOrigin: CGPoint
        var initialSize: CGSize
    }

    private struct ActiveDrag {
        var workspace: String
        var windowId: UInt64
        var previousFrame: CGRect
        var bounds: CGRect
        var gapX: CGFloat
        var gapY: CGFloat
        var spec: LayoutSpec
        var windowCount: Int
        var screenFrame: NSRect
        var primaryHeight: CGFloat
        var lastPreview: SnapMath.Preview?
    }

    private var sourceScreen: NSScreen?
    private var generation = 0
    private var armed = false
    private var candidate: DragCandidate?
    private var active: ActiveDrag?
    private var loading = false
    private var lastUpdate: TimeInterval = 0

    init(modes: WindowModeController) {
        self.modes = modes
    }

    func start(enabled: @escaping () -> Bool, onSnap: @escaping (WindowModeController.Outcome, String) -> Void) {
        stop()
        self.enabledCheck = enabled
        self.onSnap = onSnap
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }
        let drag = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            let option = event.modifierFlags.contains(.option)
            MainActor.assumeIsolated { self?.mouseDragged(optionHeld: option) }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }
        let flags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let option = event.modifierFlags.contains(.option)
            MainActor.assumeIsolated {
                guard let self, self.active != nil else { return }
                self.updateOverlay(optionHeld: option)
            }
        }
        monitors = [down, drag, up, flags].compactMap { $0 }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        reset()
    }

    private func reset() {
        generation += 1
        sourceScreen = nil
        armed = false
        loading = false
        isDragging = false
        candidate = nil
        active = nil
        overlay.hide()
    }

    private func mouseDown() {
        reset()
        guard enabledCheck(), modes.settings.dragSnap, AXIsProcessTrusted() else { return }
        let point = NSEvent.mouseLocation
        sourceScreen = NSScreen.screens.first { SnapMath.containsPointer(point, in: $0.frame) }
        armed = true
        candidate = readFocusedWindow()
    }

    private func mouseDragged(optionHeld: Bool) {
        guard armed else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastUpdate < 0.016 { return }
        lastUpdate = now

        if active != nil {
            updateOverlay(optionHeld: optionHeld)
            return
        }
        guard !loading else { return }

        guard let current = readFocusedWindow() else { return }
        // Clicking an unfocused window's titlebar focuses it after mouseDown; capture it on first drag.
        if candidate == nil || candidate!.pid != current.pid || !CFEqual(candidate!.axWindow, current.axWindow) {
            candidate = current
            return
        }
        guard let start = candidate else { return }
        let moved = hypot(current.initialOrigin.x - start.initialOrigin.x, current.initialOrigin.y - start.initialOrigin.y)
        let resized = abs(current.initialSize.width - start.initialSize.width) > 1
            || abs(current.initialSize.height - start.initialSize.height) > 1
        // Resizing or clicking inside a window (text selection, scrollbar) never activates snap.
        if resized {
            armed = false
            return
        }
        guard moved >= 5 else { return }

        // Confirmed window move drag: load the current workspace's layout & bounds once.
        loading = true
        isDragging = true
        let initialFrame = CGRect(origin: start.initialOrigin, size: start.initialSize)
        let token = generation
        Task { @MainActor [weak self] in
            await self?.beginDrag(token: token, initialFrame: initialFrame, optionHeld: optionHeld)
        }
    }

    private func beginDrag(token: Int, initialFrame: CGRect, optionHeld: Bool) async {
        guard token == generation else { return }
        defer { if token == generation { loading = false } }
        guard armed, let engine = modes.engine else {
            reset()
            return
        }
        let ws = engine.focusedWorkspace()
        guard modes.settings.mode(for: ws) == .onDemand,
              let state = await engine.workspace(ws),
              let focused = state.windows.first(where: \.focused) else {
            if token == generation { reset() }
            return
        }
        guard token == generation, let sourceScreen, let primaryHeight = NSScreen.screens.first?.frame.height else { return }
        let screenFrame = sourceScreen.frame
        let bounds = SnapMath.appKitRect(fromAX: state.bounds, primaryHeight: primaryHeight)
        guard screenFrame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) else {
            reset()
            return
        }
        active = ActiveDrag(
            workspace: ws,
            windowId: focused.id,
            previousFrame: initialFrame,
            bounds: state.bounds,
            gapX: state.gapX,
            gapY: state.gapY,
            spec: modes.preferredLayout(ws, bounds: state.bounds),
            windowCount: max(state.windows.count, 1),
            screenFrame: screenFrame,
            primaryHeight: primaryHeight,
            lastPreview: nil
        )
        updateOverlay(optionHeld: optionHeld)
    }

    private func preview(_ drag: ActiveDrag, optionHeld: Bool) -> SnapMath.Preview? {
        guard enabledCheck(), modes.settings.dragSnap, modes.settings.mode(for: drag.workspace) == .onDemand,
              modes.engine?.focusedWorkspace() == drag.workspace, let sourceScreen,
              NSScreen.screens.contains(sourceScreen), sourceScreen.frame == drag.screenFrame,
              NSScreen.screens.first?.frame.height == drag.primaryHeight else { return nil }
        return SnapMath.dragPreview(point: NSEvent.mouseLocation, source: drag.screenFrame,
                                    primaryHeight: drag.primaryHeight, bounds: drag.bounds, spec: drag.spec,
                                    windowCount: drag.windowCount, gapX: drag.gapX, gapY: drag.gapY,
                                    optionHeld: optionHeld)
    }

    private func updateOverlay(optionHeld: Bool) {
        guard var drag = active else { return }
        let preview = preview(drag, optionHeld: optionHeld)
        guard preview != drag.lastPreview else { return }
        drag.lastPreview = preview
        active = drag
        if let preview {
            overlay.show(preview: preview, on: drag.screenFrame, primaryHeight: drag.primaryHeight)
        } else {
            overlay.hide()
        }
    }

    private func mouseUp() {
        // lastPreview is only a drawing cache. A release can beat the next throttled drag event.
        defer { reset() }
        guard let drop = active,
              let target = preview(drop, optionHeld: NSEvent.modifierFlags.contains(.option))?.active else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.modes.snapWindow(
                id: drop.windowId,
                to: target.rect,
                label: target.title,
                workspace: drop.workspace,
                previousFrame: drop.previousFrame
            )
            self.onSnap(outcome, drop.workspace)
        }
    }

    private func readFocusedWindow() -> DragCandidate? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
              let ref = focusedRef, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let window = unsafeBitCast(ref, to: AXUIElement.self)
        guard let origin = axPoint(window, kAXPositionAttribute),
              let size = axSize(window, kAXSizeAttribute) else { return nil }
        return DragCandidate(pid: app.processIdentifier, axWindow: window, initialOrigin: origin, initialSize: size)
    }

    private func axPoint(_ element: AXUIElement, _ attr: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    private func axSize(_ element: AXUIElement, _ attr: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), .cgSize, &size) ? size : nil
    }
}
