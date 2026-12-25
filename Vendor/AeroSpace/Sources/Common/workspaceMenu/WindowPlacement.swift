import CoreGraphics

// WorkspaceMenu: where each window is, for the host and the engine, and the geometry both need to never lose one
// off screen. Like LayoutShape.swift this depends on nothing but CoreGraphics, because the host's unit tests compile
// it without the engine. All rects use the engine's coordinates: top-left origin, global, the same as Accessibility.

/// What the engine knows about one window.
public struct WindowPlacement: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case normal, minimized, hiddenApp
        /// In a macOS native fullscreen space. Its frame belongs to macOS.
        case fullscreen
        case popup
    }

    public var id: UInt64
    public var pid: Int32
    public var bundleId: String?
    /// nil while the window is not bound to a workspace.
    public var workspace: String?
    public var workspaceVisible: Bool
    public var state: State
    public var floating: Bool
    /// Parked in a screen corner because its workspace is not visible.
    public var hiddenInCorner: Bool
    /// Where the window was before it was parked, as a fraction of `monitorFrame`'s size.
    public var hiddenPosition: CGPoint?
    /// The size a floating window had when it was hidden or last floated.
    public var floatingSize: CGSize?
    /// The tile it has, or will have once its workspace is shown.
    public var tileFrame: CGRect?
    /// The full frame and the visible frame (without menu bar and Dock) of the workspace's display.
    public var monitorFrame: CGRect?
    public var monitorVisibleFrame: CGRect?

    public init(id: UInt64, pid: Int32, bundleId: String? = nil, workspace: String? = nil, workspaceVisible: Bool = false,
                state: State = .normal, floating: Bool = false, hiddenInCorner: Bool = false,
                hiddenPosition: CGPoint? = nil, floatingSize: CGSize? = nil, tileFrame: CGRect? = nil,
                monitorFrame: CGRect? = nil, monitorVisibleFrame: CGRect? = nil) {
        self.id = id
        self.pid = pid
        self.bundleId = bundleId
        self.workspace = workspace
        self.workspaceVisible = workspaceVisible
        self.state = state
        self.floating = floating
        self.hiddenInCorner = hiddenInCorner
        self.hiddenPosition = hiddenPosition
        self.floatingSize = floatingSize
        self.tileFrame = tileFrame
        self.monitorFrame = monitorFrame
        self.monitorVisibleFrame = monitorVisibleFrame
    }
}

/// One display: its full frame and the part without the menu bar and Dock.
public struct ScreenArea: Equatable, Sendable {
    public var frame: CGRect
    public var visible: CGRect

    public init(frame: CGRect, visible: CGRect) {
        self.frame = frame
        self.visible = visible
    }
}

public enum WindowPlaces {
    /// A parked window keeps one point on screen; one that pushes back (iPhone Mirroring) stays within this
    /// distance of the edge, the same allowance the engine uses before parking it again.
    public static let sliver: CGFloat = 100
    /// The smallest size kept as is. Anything smaller was not a real frame.
    public static let minimumSize: CGFloat = 80

    // MARK: Geometry

    /// True when a window shows no more than a sliver on any display: parked in a corner, or left where a
    /// display used to be. A window that is simply small, or partly off one edge, is not stuck.
    public static func isStuck(_ frame: CGRect, screens: [CGRect]) -> Bool {
        guard frame.width > 0, frame.height > 0, !screens.isEmpty else { return false }
        return screens.allSatisfy { screen in
            let part = frame.intersection(screen)
            guard !part.isNull, part.width > 0, part.height > 0 else { return true }
            return part.width < min(frame.width, sliver) || part.height < min(frame.height, sliver)
        }
    }

    /// A size that fits inside `area`. Unknown or tiny sizes become two thirds of it.
    public static func reasonableSize(_ size: CGSize?, in area: CGRect) -> CGSize {
        guard let size, size.width >= minimumSize, size.height >= minimumSize else {
            return CGSize(width: (area.width * 2 / 3).rounded(), height: (area.height * 2 / 3).rounded())
        }
        return CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
    }

    /// Moves `rect` the least distance to lie inside `area`, shrinking it first when it is larger.
    public static func fit(_ rect: CGRect, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(rect.width, area.width), height: min(rect.height, area.height))
        let x = min(max(rect.minX, area.minX), area.maxX - size.width)
        let y = min(max(rect.minY, area.minY), area.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    public static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(size.width, area.width), height: min(size.height, area.height))
        return CGRect(x: (area.minX + (area.width - size.width) / 2).rounded(),
                      y: (area.minY + (area.height - size.height) / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// Where a window that is stuck belongs: at its recorded frame when that is on its display now, otherwise in
    /// the middle of the display at its own size.
    public static func home(_ size: CGSize, recorded: CGRect?, on area: ScreenArea) -> CGRect {
        if let recorded, !isStuck(recorded, screens: [area.frame]) { return fit(recorded, in: area.visible) }
        return centered(reasonableSize(size, in: area.visible), in: area.visible)
    }

    /// The home of a window that is stuck, when no engine can say which display it belongs to: the one it was recorded on,
    /// or the one it is nearest to. Nil for a window that is not stuck.
    public static func home(ofStuck frame: CGRect, recorded: CGRect?, on screens: [ScreenArea]) -> CGRect? {
        guard isStuck(frame, screens: screens.map(\.frame)) else { return nil }
        let place = recorded ?? frame
        func distance(_ screen: ScreenArea) -> (CGFloat, CGFloat) {
            let part = place.intersection(screen.frame), covered = part.isNull ? 0 : part.width * part.height
            let dx = max(screen.frame.minX - place.maxX, place.minX - screen.frame.maxX, 0)
            let dy = max(screen.frame.minY - place.maxY, place.minY - screen.frame.maxY, 0)
            return (-covered, dx + dy)
        }
        return screens.min { distance($0) < distance($1) }.map { home(frame.size, recorded: recorded, on: $0) }
    }

    /// Where a parked window belongs, on its workspace's display and inside the part of it windows may use: in its
    /// tile, or where a floating window was before the engine parked it. Without a saved position it is centred.
    public static func unparkedFrame(_ window: WindowPlacement, fallback: ScreenArea) -> CGRect {
        let monitor = window.monitorFrame ?? fallback.frame
        let area = window.monitorVisibleFrame ?? fallback.visible
        // Not a tile it had on another display
        if !window.floating, let tile = window.tileFrame, !isStuck(tile, screens: [area]) { return fit(tile, in: area) }
        let size = reasonableSize(window.floating ? window.floatingSize ?? window.tileFrame?.size
                                                  : window.tileFrame?.size ?? window.floatingSize, in: area)
        guard let position = window.hiddenPosition, position.x.isFinite, position.y.isFinite else {
            return centered(size, in: area)
        }
        let origin = CGPoint(x: monitor.minX + monitor.width * position.x, y: monitor.minY + monitor.height * position.y)
        let saved = CGRect(origin: origin, size: size)
        // Parked again before the engine saw it anywhere else: the saved spot is the corner itself.
        if isStuck(saved, screens: [monitor]) { return centered(size, in: area) }
        return fit(saved, in: area)
    }

    // MARK: Quit

    /// The frame each window gets when WorkspaceMenu quits normally, so the next start finds it as it was.
    /// - Parked windows go back to where they belong (`unparkedFrame`).
    /// - Visible tiled windows get their tile, also one that is still on its way out of its corner. Without a tile
    ///   they are centred at the size they had.
    /// - Visible floating windows, native fullscreen windows, popups, and minimized or hidden windows that are not
    ///   parked are left alone.
    public static func quitFrames(_ windows: [WindowPlacement], fallback: ScreenArea) -> [UInt64: CGRect] {
        var frames: [UInt64: CGRect] = [:]
        for window in windows {
            switch window.state {
                case .fullscreen, .popup: continue
                case .minimized, .hiddenApp: guard window.hiddenInCorner else { continue }
                case .normal: break
            }
            if window.hiddenInCorner {
                frames[window.id] = unparkedFrame(window, fallback: fallback)
            } else if !window.floating {
                let area = window.monitorVisibleFrame ?? fallback.visible
                frames[window.id] = window.tileFrame.map { fit($0, in: area) }
                    ?? centered(window.floatingSize.map { reasonableSize($0, in: area) } ?? area.size, in: area)
            }
        }
        return frames
    }
}
