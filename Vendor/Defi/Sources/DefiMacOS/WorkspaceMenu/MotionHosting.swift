import CoreGraphics
import Foundation

/// The only door to Defi's motion code. All frames are global with the origin at the top left, as in the engine.
@MainActor public protocol MotionHosting: AnyObject {
    /// Smooth motion as the user set it. Off drops every picture.
    var enabled: Bool { get set }

    /// Covers each display with pictures that slide to their new places, before any window is written.
    /// One answer per display. After `deadline` nothing starts any more and the answer is plain.
    /// Call it again whenever a target changes: a running motion bends to the new plan.
    func begin(_ plans: [MotionPlan], in scene: MotionScene, deadline: ContinuousClock.Instant) async
        -> [CGDirectDisplayID: MotionAnswer]

    /// Pictures of what the display shows, for the fingers to move. `plan.windows` are those of the row at their places in it
    /// (`now` and `asked` are the same), also the ones out of view, and with the role `still` those that stay where they are.
    /// Answers how far right of these places the row is drawn at first: a motion that still runs goes on from where it is. Nil: no
    /// pictures. Until the next `begin` or `cancel` on this display only `travel` moves them.
    func hold(_ plan: MotionPlan, in scene: MotionScene, deadline: ContinuousClock.Instant) async -> CGFloat?

    /// The fingers have the row this far right of where it was drawn when `hold` answered. `time` is when they were there, in
    /// seconds since the start of the Mac.
    func travel(_ points: CGFloat, on display: CGDirectDisplayID, at time: TimeInterval)

    /// The fingers have let go, with this speed in points per second, positive to the right. The next `begin` goes on from there.
    /// It is never refused for being late: without the pictures the row would jump.
    func letGo(_ display: CGDirectDisplayID, velocity: CGFloat)

    /// Three fingers have come down: pictures of these windows that are older than the last input are taken again, at most three.
    func freshen(_ windows: [MotionWindow])

    /// Ends the motion on one display, or on all of them (nil). `fading` takes 60 ms instead of one frame.
    /// For what only the engine knows: a pause, the start of a drag. The host itself watches displays, lock, sleep and quit.
    func cancel(_ reason: String, on display: CGDirectDisplayID?, fading: Bool)

    /// The engine is done under this cover: every window is in place, or will not get there. The cover goes as soon
    /// as its own pictures stand still, even if Defi goes on waiting for a window. A new `begin` takes this back.
    func land(_ display: CGDirectDisplayID)

    /// The order of the windows has changed, or is about to. The pictures that are up follow it at once.
    func restack(_ scene: MotionScene)

    /// Tells which windows exist, on every workspace, so that their pictures and icons are ready. Cheap; call it after each layout.
    /// `isAll` false: no other window may have a picture that lasts. Those of the others are dropped.
    func noteWindows(_ windows: [MotionWindow], isAll: Bool)

    /// The displays or their arrangement may have changed. The host also notices this by itself.
    /// Without a real change a running motion goes on.
    func displaysChanged()

    /// Displays that show a fullscreen Space: they answer plain.
    func setFullscreenDisplays(_ displays: Set<CGDirectDisplayID>)

    /// How far right of their places the pictures of a strip that scrolls are drawn right now. Nil without a cover.
    func shift(on display: CGDirectDisplayID) async -> CGFloat?

    /// Why every display answers plain at the moment, one of `MotionReason`. Nil: motion can run.
    /// It is what the host last heard, so it is quick, and it never asks for a permission.
    var standstill: String? { get }

    /// Pictures are travelling on some display.
    nonisolated var isMoving: Bool { get }

    /// The cover is up on this display, moving or not. Real windows below it cannot be seen.
    nonisolated func isCovered(_ display: CGDirectDisplayID) -> Bool

    /// Nothing travels any more on any display. The cover may still be up.
    var onStill: (@MainActor () -> Void)? { get set }

    /// The cover is gone from this display. Comes exactly once for each cover, however it ended.
    var onLifted: (@MainActor (CGDirectDisplayID) -> Void)? { get set }

    /// The overlay's own windows, which the engine must ignore.
    var overlayWindows: Set<CGWindowID> { get }

    /// Counts and reasons only: no titles, no app names.
    func health() -> MotionHealth
}

extension MotionHosting {
    /// With the usual 12 ms to start.
    public func begin(_ plans: [MotionPlan], in scene: MotionScene) async -> [CGDirectDisplayID: MotionAnswer] {
        await begin(plans, in: scene, deadline: .now + .milliseconds(12))
    }
}

public struct MotionWindow: Sendable {
    public enum Role: Sendable { case arrives, leaves, moves, still, opens }

    /// The window server's number: `MacApp.nativeWindowId(of:)`, never `OpaqueWindowId`.
    public var id: CGWindowID
    public var pid: Int32
    public var bundleId: String
    /// Where it is, from the same window list as `MotionScene.onScreen`.
    public var now: CGRect
    /// The frame the engine is about to write. Its parking place if it leaves.
    public var asked: CGRect
    public var role: Role

    public init(id: CGWindowID, pid: Int32, bundleId: String, now: CGRect, asked: CGRect, role: Role) {
        self.id = id
        self.pid = pid
        self.bundleId = bundleId
        self.now = now
        self.asked = asked
        self.role = role
    }
}

public struct MotionPlan: Sendable {
    /// `travel` is the way the pictures go: a negative `dy` moves them up.
    public enum Kind: Sendable, Equatable {
        /// The old windows leave and the new ones follow, one display height (or width) apart. Only the direction of `travel` counts.
        case workspace(travel: CGVector)
        /// The strip scrolls by exactly `travel` points. Zero when nothing scrolls.
        case strip(travel: CGVector)
        /// Windows trade places. A resized app gets up to 130 ms to redraw first.
        case layout
    }

    public var display: CGDirectDisplayID
    public var kind: Kind
    /// Every window that is visible on this display before or after.
    public var windows: [MotionWindow]
    public var focused: CGWindowID?

    public init(display: CGDirectDisplayID, kind: Kind, windows: [MotionWindow], focused: CGWindowID?) {
        self.display = display
        self.kind = kind
        self.windows = windows
        self.focused = focused
    }
}

/// What holds for all displays when a motion starts.
public struct MotionScene: Sendable {
    /// One row of the window list.
    public struct Row: Sendable, Equatable {
        public var id: CGWindowID
        public var pid: Int32
        /// `kCGWindowLayer`: 0 for ordinary windows, 3 for always-on-top ones. The main window of some apps is on -1.
        public var layer: Int
        public var frame: CGRect

        public init(id: CGWindowID, pid: Int32, layer: Int, frame: CGRect) {
            self.id = id
            self.pid = pid
            self.layer = layer
            self.frame = frame
        }
    }

    /// Every window on screen, front to back, from one fresh read.
    public var onScreen: [Row]
    /// Every window the engine knows, on every workspace. An ordinary window that is not here is drawn standing still.
    public var managed: Set<CGWindowID>
    /// Gone at the first frame, neither sliding nor standing still.
    public var hideAtOnce: Set<CGWindowID>
    /// Minimized, or of a hidden app: they get no closing animation.
    public var closed: Set<CGWindowID>
    public var floating: Set<CGWindowID>
    /// Comes to the front with this change, and `onScreen` doesn't show that yet.
    public var raised: CGWindowID?

    public init(
        onScreen: [Row], managed: Set<CGWindowID>, hideAtOnce: Set<CGWindowID> = [],
        closed: Set<CGWindowID> = [], floating: Set<CGWindowID> = [], raised: CGWindowID? = nil
    ) {
        self.onScreen = onScreen
        self.managed = managed
        self.hideAtOnce = hideAtOnce
        self.closed = closed
        self.floating = floating
        self.raised = raised
    }

    /// Front to back, as the windows will lie once everything is done. A window that is raised stays in its layer.
    var order: [CGWindowID] {
        guard let raised else { return onScreen.map(\.id) }
        let layer = onScreen.first { $0.id == raised }?.layer ?? 0
        let others = onScreen.filter { $0.id != raised }
        return others.filter { $0.layer > layer }.map(\.id) + [raised] + others.filter { $0.layer <= layer }.map(\.id)
    }
}

public enum MotionAnswer: Equatable, Sendable {
    /// The pictures are on screen: write the windows now, and hide the old ones at once.
    case covered
    /// Nothing covers the display: switch as without motion. The reason is one of `MotionReason`.
    case plain(String)
}

/// Why a display answers plain, or why a motion ended.
public enum MotionReason {
    public static let off = "off"
    public static let locked = "locked"
    public static let asleep = "asleep"
    public static let quitting = "quitting"
    public static let reduceMotion = "reduce motion"
    public static let lowPower = "low power"
    public static let permission = "no screen recording permission"
    public static let captureCall = "capture call missing"
    public static let fullscreen = "fullscreen"
    public static let display = "display not ready"
    public static let displays = "displays changed"
    public static let wallpaper = "wallpaper of another Space"
    public static let noPictures = "no pictures yet"
    public static let nothingMoves = "nothing moves"
    public static let late = "late"
    public static let landed = "landed without a window"
    public static let watchdog = "watchdog"
    public static let held = "the fingers have it already"
}

public struct MotionHealth: Equatable, Sendable {
    /// "ready", or the reason why every display answers plain at the moment.
    public var state: String
    /// Displays covered, since the app started.
    public var covered: Int
    /// Plain answers by reason, since the app started.
    public var plain: [String: Int]
    /// Covers that had to be taken away because they stayed too long. Should be 0.
    public var watchdog: Int
    /// System calls this macOS does not have.
    public var missingCalls: [String]
    /// Memory held by window and wallpaper pictures.
    public var pictureBytes: Int
}
