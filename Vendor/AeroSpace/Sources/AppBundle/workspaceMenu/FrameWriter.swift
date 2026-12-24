import AppKit
import Common

/// WorkspaceMenu: what writing a window's frame needs from its app. Every call is one Accessibility request.
protocol FrameTarget {
    /// `AXEnhancedUserInterface`. Nil when the app didn't answer in time.
    func readAnimates() -> Bool?
    /// False when the app didn't answer in time.
    func setAnimates(_ value: Bool) -> Bool
    func readFrame() -> Rect?
    func setSize(_ size: CGSize)
    func setTopLeft(_ topLeft: Point)
}

/// WorkspaceMenu: writes the frames of one app's windows without animation. Used on the app's Accessibility thread only.
///
/// Screen readers and other assistive programs switch `AXEnhancedUserInterface` on in the apps they look at. AppKit reads
/// it at the moment it handles a frame write: when it is on and the window moves 5 points or more, the window slides
/// there in a quarter of a second. Later writes don't stop a slide. So it goes off for the write and on again after it.
/// Those programs can switch it on again at any time, often just when an app comes to the front, as the app being
/// switched to does. "Off" is therefore the last request before the one that must not slide.
final class FrameWriter {
    /// The last answer, for when the app doesn't give one.
    private var lastAnimates = false
    /// It was on, and the app hasn't confirmed that it is on again. The next write makes up for it.
    private var owesAnimates = false

    /// `moved` runs once the app has taken the position.
    func write(to app: some FrameTarget, _ topLeft: Point?, _ size: CGSize?, _ job: RunLoopJob, moved: (() -> Void)? = nil) throws {
        let answer = app.readAnimates()
        if let answer { lastAnimates = answer }
        try job.checkCancellation()
        guard lastAnimates || owesAnimates else {
            // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
            //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
            if let size { app.setSize(size) }
            try job.checkCancellation()
            guard let topLeft else { return }
            app.setTopLeft(topLeft)
            moved?()
            try job.checkCancellation()
            if let size { app.setSize(size) }
            return
        }

        // Most passes ask for the frame a window already has. Leave the window and the attribute alone then. During a
        // slide the app answers with the end of it. An app that just didn't answer isn't asked again.
        let frame = answer == nil ? nil : app.readFrame()
        let hasSize = size.map { size in frame.map { abs($0.width - size.width) < 1 && abs($0.height - size.height) < 1 } ?? false } ?? true
        let hasTopLeft = topLeft.map { topLeft in frame.map { abs($0.minX - topLeft.x) < 1 && abs($0.minY - topLeft.y) < 1 } ?? false } ?? true
        if hasSize && hasTopLeft && !owesAnimates {
            moved?()
            return
        }
        try job.checkCancellation()

        owesAnimates = true
        _ = app.setAnimates(false)
        defer { owesAnimates = !app.setAnimates(true) }
        // With the size it has already, the size request would only give others time to switch the attribute on
        if let size, !hasSize {
            app.setSize(size)
            try job.checkCancellation()
            if topLeft != nil { _ = app.setAnimates(false) }
        }
        guard let topLeft else { return }
        app.setTopLeft(topLeft)
        moved?()
        try job.checkCancellation()
        if let size { app.setSize(size) } // The size may not have fitted where the window was
    }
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
    func setSize(_ size: CGSize) { window.set(Ax.sizeAttr, size) }
    func setTopLeft(_ topLeft: Point) { window.set(Ax.topLeftCornerAttr, topLeft) }
}
