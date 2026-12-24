// What this Mac offers the lab: displays, session, permissions, windows. Prints; changes nothing.
import AppKit
import ApplicationServices

for screen in NSScreen.screens {
    print("screen \(screen.localizedName) frame \(screen.frame) visible \(screen.visibleFrame) scale \(screen.backingScaleFactor) \(screen.maximumFramesPerSecond) Hz")
}
let session = CGSessionCopyCurrentDictionary() as? [String: Any]
print("session:", session?.filter { !$0.key.localizedCaseInsensitiveContains("name") } ?? "none")
print("locked:", session?["CGSSessionScreenIsLocked"] ?? "no")
print("accessibility for this shell:", AXIsProcessTrusted(), " screen recording:", CGPreflightScreenCaptureAccess(),
      " post events:", CGPreflightPostEventAccess(), " reduce motion:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
print("front app:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    print("window", w["kCGWindowOwnerName"] ?? "?", "layer", w["kCGWindowLayer"] ?? "?", w["kCGWindowBounds"].map { "\($0)".split(whereSeparator: \.isWhitespace).joined() } ?? "")
}
var t = [Double]()
for _ in 0..<200 { let a = CACurrentMediaTime(); _ = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID); t.append((CACurrentMediaTime() - a) * 1000) }
t.sort()
print(String(format: "window list read: median %.2f ms, 95%% %.2f ms, longest %.2f ms", t[100], t[190], t[199]))
