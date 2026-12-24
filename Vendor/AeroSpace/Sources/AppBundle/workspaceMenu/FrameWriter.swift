import AppKit
import Common

/// WorkspaceMenu: what writing a window's frame needs from its app. Every call is one Accessibility request.
protocol FrameTarget {
    /// `AXEnhancedUserInterface`. Nil when the app didn't answer in time.
    func readAnimates() -> Bool?
    /// False when the app didn't answer in time.
    func setAnimates(_ value: Bool) -> Bool
    func readFrame() -> Rect?
    /// False when the app didn't answer in time.
    func setSize(_ size: CGSize) -> Bool
    func setTopLeft(_ topLeft: Point)
}

/// WorkspaceMenu: what a size was asked for. The same size in another place, on another display or in another layout is
/// a new request.
struct SizeRequest: Equatable {
    let window: OpaqueWindowId
    let topLeft: Point?
    let size: CGSize
    var display: CGRect? = nil
    var layout: String? = nil
}

/// WorkspaceMenu: writes the frames of one app's windows without animation. Used on the app's Accessibility thread only.
///
/// Screen readers and other assistive programs switch `AXEnhancedUserInterface` on in the apps they look at. AppKit reads
/// it at the moment it handles a frame write: when it is on and the window moves 5 points or more, the window slides
/// there in a quarter of a second. Later writes don't stop a slide. So it goes off for the write and on again after it.
/// Those programs can switch it on again at any time, mostly when an app comes to the front. So the position is the
/// first thing sent after "off", and a size after it: redrawing in a new size takes the app long enough for them to get
/// in between, and a window that changes its size in place is better than one that travels. A workspace switch brings
/// the app to the front only after that (`CornerArrivals.waitToFocus`).
final class FrameWriter {
    /// The last answer, for when the app doesn't give one.
    private var lastAnimates = false
    /// It was on, and the app hasn't confirmed that it is on again. The next write makes up for it.
    private var owesAnimates = false
    /// Windows that answered a size with another one, as apps with a smallest size do, and how often in a row. After the
    /// second time the same request isn't sent again while the window keeps that size.
    private var refusedSizes: [OpaqueWindowId: (request: SizeRequest, took: CGSize, times: Int)] = [:]

    /// `moved` runs once the app has taken the position, and also the size if that had to change.
    func write(to app: some FrameTarget, _ topLeft: Point?, _ size: CGSize?, _ job: RunLoopJob, request: SizeRequest? = nil, moved: (() -> Void)? = nil) throws {
        let answer = app.readAnimates()
        if let answer { lastAnimates = answer }
        try job.checkCancellation()
        guard lastAnimates || owesAnimates else {
            // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
            //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
            if let size { _ = app.setSize(size) }
            try job.checkCancellation()
            guard let topLeft else { return }
            app.setTopLeft(topLeft)
            moved?()
            try job.checkCancellation()
            if let size { _ = app.setSize(size) }
            return
        }

        // Most passes ask for the frame a window already has. Leave the window and the attribute alone then. During a
        // slide the app answers with the end of it. An app that just didn't answer isn't asked again.
        let frame = answer == nil ? nil : app.readFrame()
        let hasSize = size.map { size in frame.map { $0.size.isAbout(size) } ?? false } ?? true
        let hasTopLeft = topLeft.map { topLeft in frame.map { $0.topLeftCorner.isAbout(topLeft) } ?? false } ?? true
        if let request, frame != nil, hasSize { refusedSizes[request.window] = nil }
        let isRefused = !hasSize && refusals(request, frame?.size) >= 2
        if (hasSize || isRefused) && hasTopLeft && !owesAnimates {
            moved?()
            return
        }
        try job.checkCancellation()

        owesAnimates = true
        _ = app.setAnimates(false)
        defer { owesAnimates = !app.setAnimates(true) }
        if let topLeft, !hasTopLeft {
            app.setTopLeft(topLeft)
        }
        if hasSize || isRefused { moved?() }
        try job.checkCancellation()
        guard let size, !isRefused else { return }
        let isAnswered = app.setSize(size) // Also when it has it already: it may not have fitted where the window was
        if hasSize { return }
        try job.checkCancellation()
        if frame != nil, let now = app.readFrame() {
            if let request {
                let times = refusals(request, now.size)
                refusedSizes[request.window] = isAnswered && !now.size.isAbout(size) ? (request, now.size, times + 1) : nil
            }
            // With its old size the window may not have fitted at the new place
            if let topLeft, !now.topLeftCorner.isAbout(topLeft) {
                _ = app.setAnimates(false)
                app.setTopLeft(topLeft)
            }
        }
        moved?()
    }

    private func refusals(_ request: SizeRequest?, _ size: CGSize?) -> Int {
        guard let request, let size, let last = refusedSizes[request.window],
              last.request == request, last.took.isAbout(size) else { return 0 }
        return last.times
    }
}

extension CGSize {
    fileprivate func isAbout(_ other: CGSize) -> Bool { abs(width - other.width) < 1 && abs(height - other.height) < 1 }
}

extension Point {
    fileprivate func isAbout(_ other: Point) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}

/// A window and its app, over Accessibility.
struct AxFrameTarget: FrameTarget {
    let app: AXUIElement
    let window: AXUIElement

    func readAnimates() -> Bool? {
        switch app.getIndividual(Ax.enhancedUserInterfaceAttr) {
            case .succ(let value): value
            case .fail: false
            case .timeout: nil
        }
    }
    func setAnimates(_ value: Bool) -> Bool {
        // Electron takes the value and answers "not implemented"
        app.setAndGetError(Ax.enhancedUserInterfaceAttr, value) != .cannotComplete
    }
    func readFrame() -> Rect? { getAxRect(window: window) }
    func setSize(_ size: CGSize) -> Bool { window.setAndGetError(Ax.sizeAttr, size) != .cannotComplete }
    func setTopLeft(_ topLeft: Point) { window.set(Ax.topLeftCornerAttr, topLeft) }
}
