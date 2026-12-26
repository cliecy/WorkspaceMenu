import AppKit

/// The picture of a window that waits in its corner although part of its place in a scrolling row is in view.
public struct RowPicture: Equatable, Sendable {
    public var window: CGWindowID
    /// Where the window itself would stand, from the top left of the main display.
    public var frame: CGRect
    /// The usable part of its display. Nothing of the picture is ever outside.
    public var area: CGRect

    public init(window: CGWindowID, frame: CGRect, area: CGRect) {
        self.window = window
        self.frame = frame
        self.area = area
    }

    /// What of it is on screen.
    public var part: CGRect { frame.intersection(area) }
}

/// Everything that the pictures beside a scrolling row ask of macOS. Tests put a fake in its place.
@MainActor public protocol RowPicturing: AnyObject {
    /// Whether macOS lets us take pictures. Quick, and never asks the user.
    var isAllowed: Bool { get }
    /// Takes a new picture of this window and keeps it until `show` leaves the window out. False if there is none.
    func take(_ window: CGWindowID) async -> Bool
    /// These are up from now on, below every other window, as far as there is a picture of them, and no others. `keeping`: windows whose
    /// pictures may be needed in a moment. All others are forgotten.
    func show(_ pictures: [RowPicture], keeping: Set<CGWindowID>)
    /// A click on one, and the pointer that moves over one.
    var onPress: ((CGWindowID) -> Void)? { get set }
    var onMove: ((CGPoint) -> Void)? { get set }
    /// Its own windows, which the engine must ignore.
    var overlayWindows: Set<CGWindowID> { get }
}

/// The real one: a small window for each picture. They end with the app, however it ends.
@MainActor public final class RowPictures: RowPicturing {
    public static let shared = RowPictures()

    private struct Taken: @unchecked Sendable { let image: CGImage }
    private var images: [CGWindowID: Taken] = [:]
    /// Pictures that come after `show` has left the window out are dropped.
    private var wanted: Set<CGWindowID> = []
    private var panels: [CGWindowID: RowPanel] = [:]
    public var onPress: ((CGWindowID) -> Void)?
    public var onMove: ((CGPoint) -> Void)?

    private var isGranted = false
    private var askedAt = -TimeInterval.infinity

    /// The question takes macOS up to 30 ms, so it is asked elsewhere, and the answer counts from the next time on.
    public var isAllowed: Bool {
        guard windowCaptureDirect != nil else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - askedAt >= 2 {
            askedAt = now
            DispatchQueue.global(qos: .utility).async {
                let isGranted = ScreenCaptureAccess.shared.isGranted()
                DispatchQueue.main.async { self.isGranted = isGranted }
            }
        }
        return isGranted
    }

    public func take(_ window: CGWindowID) async -> Bool {
        wanted.insert(window)
        guard let capture = windowCaptureDirect else { return false }
        let taken: Taken? = await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async { answer.resume(returning: capture([window])?.first.map(Taken.init)) }
        }
        guard let taken, wanted.contains(window) else { return false }
        images[window] = taken
        panels[window]?.image = taken.image
        return true
    }

    public func show(_ pictures: [RowPicture], keeping: Set<CGWindowID>) {
        wanted = keeping.union(pictures.map(\.window))
        images = images.filter { wanted.contains($0.key) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var up: Set<CGWindowID> = []
        for picture in pictures {
            guard let image = images[picture.window]?.image, !picture.part.isEmpty else { continue }
            up.insert(picture.window)
            let panel = panels[picture.window] ?? RowPanel(press: { [weak self] in self?.onPress?(picture.window) }, move: { [weak self] in self?.onMove?($0) })
            panels[picture.window] = panel
            panel.image = image
            panel.show(picture)
        }
        for (window, panel) in panels where !up.contains(window) {
            panel.close()
            panels[window] = nil
        }
        CATransaction.commit()
        CATransaction.flush() // Before an app is asked to take the window itself away
    }

    public var overlayWindows: Set<CGWindowID> { Set(panels.values.map { CGWindowID(max($0.number, 0)) }) }
}

/// The window of one picture. It is only as large as the part that is in view, so it cannot reach another display.
@MainActor final class RowPanel {
    /// Below the windows of all apps, also those one step below normal, and above the desktop with its icons and widgets.
    static let level = NSWindow.Level(rawValue: -20)

    private let panel: NSPanel
    private let picture = CALayer()
    private var shown: RowPicture?

    init(press: @escaping () -> Void, move: @escaping (CGPoint) -> Void) {
        // Screenshots and shared screens show it like the window that it stands for. Our own pictures are of single windows
        // or of the desktop, whose windows lie far below this level (`ribbonProxyIsDesktop`), so none of them has it.
        panel = makeOverlayPanel(level: Self.level, ignoresMouseEvents: false, sharingType: .readOnly, collectionBehavior: [.ignoresCycle, .stationary])
        panel.title = "WorkspaceMenu Row"
        panel.setAccessibilityElement(false)
        panel.setAccessibilityHidden(true)
        let view = RowView(press: press, move: move), root = CALayer()
        root.masksToBounds = true
        view.layer = root
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        picture.contentsGravity = .resize
        root.addSublayer(picture)
        panel.contentView = view
    }

    var number: Int { panel.windowNumber }
    var frame: CGRect { panel.frame }
    var sharingType: NSWindow.SharingType { panel.sharingType }
    var pictureFrame: CGRect { picture.frame }

    var image: CGImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = image
            CATransaction.commit()
        }
    }

    func show(_ new: RowPicture) {
        if new != shown {
            shown = new
            let place = Self.places(new, primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
            panel.setFrame(place.window, display: false)
            picture.frame = place.picture
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Where the window goes, from the bottom left of the main display, and the whole picture in it.
    static func places(_ picture: RowPicture, primaryHeight: CGFloat) -> (window: CGRect, picture: CGRect) {
        let part = picture.part, frame = picture.frame
        return (CGRect(x: part.minX, y: primaryHeight - part.maxY, width: part.width, height: part.height),
            CGRect(x: frame.minX - part.minX, y: part.maxY - frame.maxY, width: frame.width, height: frame.height))
    }

    func close() {
        picture.contents = nil
        panel.orderOut(nil)
    }
}

private final class RowView: NSView {
    private let press: () -> Void
    private let move: (CGPoint) -> Void

    init(press: @escaping () -> Void, move: @escaping (CGPoint) -> Void) {
        (self.press, self.move) = (press, move)
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with _: NSEvent) { press() }
    override func mouseMoved(with _: NSEvent) { tell() }
    override func mouseEntered(with _: NSEvent) { tell() }

    private func tell() {
        let point = NSEvent.mouseLocation
        move(CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y))
    }
}
