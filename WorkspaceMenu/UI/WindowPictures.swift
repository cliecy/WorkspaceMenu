import AppKit
import ScreenCaptureKit

// Pictures of the windows on the workspace the Panel shows. Off until the user turns them on, because macOS asks
// for Screen Recording. One still of each window per opening of the Panel, taken when its workspace is first shown.
// A stream would also put a large recording button in the menu bar.
//
// Pictures live only in memory: never on disk, in logs or in the health report. Closing the Panel drops them.

/// Takes one still of a window without showing it, moving it or changing focus.
protocol WindowPictureSource: Sendable {
    /// Nil when the window can't be captured (closed, protected, minimized) or shows nothing.
    func picture(of window: UInt64) async -> CGImage?
    /// Forgets what it knows about windows, so the next picture reads their current sizes.
    func reset() async
}

@MainActor
final class WindowImages: ObservableObject {
    @Published fileprivate(set) var byWindow: [UInt64: CGImage] = [:]
}

@MainActor
final class WindowPictures: ObservableObject {
    static let enabledKey = "workspaceMenu.windowPictures"
    static let offerHiddenKey = "workspaceMenu.windowPicturesOfferHidden"
    static let askedKey = "workspaceMenu.windowPicturesAsked"
    /// More windows than this keep their icons; nobody tells that many apart by picture.
    static let maxWindows = 24

    enum Status: Equatable { case off, needsPermission, on }

    /// The user's choice. Says nothing about the permission.
    @Published private(set) var enabled: Bool
    /// The Panel stops offering pictures after "Not now". Settings still has the switch.
    @Published private(set) var offerHidden: Bool
    /// Published on its own, so new pictures redraw the pictures and not every card, or the Panel would stutter.
    let shown = WindowImages()
    private(set) var images: [UInt64: CGImage] {
        get { shown.byWindow }
        set { shown.byWindow = newValue }
    }

    /// Whether macOS allows it. Never asks the user.
    var access: () -> Bool = { CGPreflightScreenCaptureAccess() }
    /// Shows the system prompt. Only `allow` calls it, after a click that says what it is for.
    var request: () -> Void = { if !RealMac.isLeftAlone { _ = CGRequestScreenCaptureAccess() } }
    var source: WindowPictureSource = ScreenCaptureSource()
    /// The windows' sizes, which macOS tells without any permission.
    var sizes: ([UInt64]) -> [UInt64: CGSize] = WindowPictures.windowSizes
    /// How long to wait before the one retry of windows that gave no picture, for example because they just opened.
    var retryDelay: Duration = .milliseconds(500)

    private let defaults: UserDefaults
    private var wanted: [UInt64] = []
    /// How often each window was tried since the Panel opened.
    private var tries: [UInt64: Int] = [:]
    /// Taken but not shown yet: they appear together, or the Panel would redraw for every window.
    private var taken: [UInt64: CGImage] = [:]
    private var shapes: [UInt64: CGFloat] = [:]
    /// The running round. Tests wait for it to end.
    private(set) var task: Task<Void, Never>?
    /// The round is waiting to try windows again; a new window doesn't have to wait with them.
    private var waiting = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        offerHidden = defaults.bool(forKey: Self.offerHiddenKey)
    }

    var status: Status { !enabled ? .off : access() ? .on : .needsPermission }
    var capturing: Bool { task != nil }

    /// Turns pictures on after the user asked for them. The first time this also asks macOS, which puts WorkspaceMenu
    /// in the list; every time it opens the privacy pane with the guide, as for Accessibility.
    func allow(openSettings: () -> Void) {
        setEnabled(true)
        askAccess(openSettings: openSettings)
    }

    /// The same for something else that needs pictures of windows, without turning them on in the Panel.
    func askAccess(openSettings: () -> Void) {
        guard !access() else { return }
        if !defaults.bool(forKey: Self.askedKey) {
            defaults.set(true, forKey: Self.askedKey)
            request()
        }
        openSettings()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        run()
    }

    /// "Not now" in the Panel.
    func hideOffer() {
        offerHidden = true
        defaults.set(true, forKey: Self.offerHiddenKey)
        setEnabled(false)
    }

    /// The windows on show while the Panel is open. Takes the pictures that are missing and keeps the others.
    func show(_ windows: [UInt64]) {
        wanted = Array(windows.prefix(Self.maxWindows))
        run()
    }

    /// The Panel closed: stop and drop every picture.
    func stop() {
        wanted = []
        drop()
    }

    /// Width divided by height of each window, read once per opening, so the cards have their final widths before
    /// the pictures arrive and don't move while a window is resized.
    func shape(of windows: [UInt64]) -> [CGFloat] {
        let unknown = windows.filter { shapes[$0] == nil }
        if !unknown.isEmpty {
            let sizes = sizes(unknown)
            for id in unknown {
                let size = sizes[id] ?? .zero
                shapes[id] = size.width > 1 && size.height > 1 ? size.width / size.height : 1.5
            }
        }
        return windows.map { shapes[$0] ?? 1.5 }
    }

    nonisolated static func windowSizes(_ windows: [UInt64]) -> [UInt64: CGSize] {
        var ids = windows.compactMap { CGWindowID(exactly: $0) }.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &ids, ids.count, nil),
              let list = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] else { return [:] }
        var result: [UInt64: CGSize] = [:]
        for window in list {
            if let id = window[kCGWindowNumber] as? UInt64, let bounds = window[kCGWindowBounds] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds) { result[id] = rect.size }
        }
        return result
    }

    private func drop() {
        task?.cancel()
        task = nil
        waiting = false
        tries = [:]
        taken = [:]
        shapes = [:]
        if !images.isEmpty { images = [:] }
        let source = source
        Task { await source.reset() }
    }

    private func showTaken() {
        guard !taken.isEmpty else { return }
        images.merge(taken) { $1 }
        taken = [:]
    }

    /// Windows on show without a picture that were tried this often.
    private func missing(tried count: Int) -> [UInt64] {
        wanted.filter { tries[$0, default: 0] == count && images[$0] == nil && taken[$0] == nil }
    }

    /// Starts the round if there is something to do. A running one is left alone and picks up what changed, or
    /// the window it is busy with would be captured twice.
    private func run() {
        guard enabled, access() else { return drop() }
        // Once granted, macOS doesn't prompt again: if the permission goes later, `allow` opens the privacy pane.
        if !defaults.bool(forKey: Self.askedKey) { defaults.set(true, forKey: Self.askedKey) }
        let new = !missing(tried: 0).isEmpty
        if !new { showTaken() }
        if waiting, new {
            task?.cancel()
            task = nil
            waiting = false
        }
        guard task == nil, new || !missing(tried: 1).isEmpty else { return }
        let source = source
        task = Task { [weak self] in
            await source.reset()
            while let self, !Task.isCancelled {
                if let window = missing(tried: 0).first {
                    guard await take(window) else { return }
                } else if !missing(tried: 1).isEmpty {
                    showTaken()
                    waiting = true
                    try? await Task.sleep(for: retryDelay)
                    guard !Task.isCancelled else { return }
                    waiting = false
                    guard goesOn() else { return }
                    await source.reset()
                    for window in missing(tried: 1) {
                        guard await take(window) else { return }
                    }
                } else {
                    showTaken()
                    task = nil
                    return
                }
            }
        }
    }

    /// False when the round is over: the Panel closed or the permission went away.
    private func take(_ window: UInt64) async -> Bool {
        guard goesOn() else { return false }
        let picture = await source.picture(of: window)
        guard goesOn() else { return false }
        tries[window, default: 0] += 1
        taken[window] = picture
        return true
    }

    /// Checked on both sides of every capture, because either can change while the round waits for something else.
    private func goesOn() -> Bool {
        guard !Task.isCancelled else { return false }
        guard access() else {
            drop()
            return false
        }
        return true
    }
}

/// ScreenCaptureKit stills. A filter for a single window works for covered windows and for windows parked off screen.
actor ScreenCaptureSource: WindowPictureSource {
    /// Enough for a card at 2x.
    private static let maxPixels = CGSize(width: 880, height: 420)
    private var windows: [CGWindowID: SCWindow]?

    func reset() {
        windows = nil
    }

    func picture(of window: UInt64) async -> CGImage? {
        guard let id = CGWindowID(exactly: window) else { return nil }
        // Read the list once per round, and again for a window that opened since.
        if windows?[id] == nil {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                  !Task.isCancelled else { return nil }
            windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        }
        guard let target = windows?[id], target.frame.width > 1, target.frame.height > 1 else { return nil }
        let scale = min(Self.maxPixels.width / target.frame.width, Self.maxPixels.height / target.frame.height, 2)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(target.frame.width * scale))
        configuration.height = max(1, Int(target.frame.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        guard !Task.isCancelled, let image = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration) else { return nil }
        return Self.isBlank(image) ? nil : image
    }

    /// One flat colour or nothing at all, as from a protected window: the icon says more.
    static func isBlank(_ image: CGImage) -> Bool {
        let side = 24
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return false }
        let bytes = UnsafeRawBufferPointer(start: data, count: side * side * 4)
        // Skip the outer cells, which rounded corners and scaling blend.
        var low = [UInt8](repeating: 255, count: 4), high = [UInt8](repeating: 0, count: 4)
        for y in 2..<(side - 2) {
            for x in 2..<(side - 2) {
                for channel in 0..<4 {
                    let value = bytes[(y * side + x) * 4 + channel]
                    low[channel] = min(low[channel], value)
                    high[channel] = max(high[channel], value)
                }
            }
        }
        return zip(low, high).allSatisfy { $1 - $0 < 6 }
    }
}

extension L {
    static var showWindowPictures: String { tr("Show window pictures", "显示窗口画面") }
    static var offerWindowPictures: String { tr("Show window pictures…", "显示窗口画面…") }
    static var windowPicturesNeedPermission: String {
        tr("Window pictures need Screen Recording…", "窗口画面需要「录屏」权限…")
    }
    static var windowPicturesWhy: String {
        tr("macOS will ask to allow Screen Recording, so the cards can show what is in each window. Each time you open the panel, it takes one picture of every window in the workspace you look at. The pictures stay in memory and are dropped when the panel closes. A scrolling row uses pictures too.",
           "macOS 会请你允许「录屏」，这样卡片才能显示窗口里的内容。每次打开面板，只给你正在看的工作区里每个窗口拍一张。画面只留在内存里，面板关上就丢掉。卷轴里的整排窗口也会用到画面。")
    }
    static var windowPicturesRestart: String {
        tr("macOS may ask you to reopen WorkspaceMenu afterwards. macOS shows a small dot by the clock for about ten seconds after pictures are taken.",
           "允许后，macOS 可能要求重新打开 WorkspaceMenu。拍完画面后，时钟旁的小圆点会停留十秒左右。")
    }
    static var allowWindowPictures: String { tr("Show pictures and ask macOS", "显示画面并请求权限") }
    static var openScreenRecording: String { tr("Open Screen Recording settings", "打开「录屏」设置") }
    static var notNow: String { tr("No thanks", "不用了") }
}
