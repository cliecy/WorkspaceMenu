import AppKit

/// The tests run on somebody's Mac while they work on it. What reaches that Mac, such as a key, the pointer, a setting of macOS or the
/// clipboard, asks this first and does nothing in a test. tests/test_real_mac.py knows every such place.
enum RealMac {
    #if TESTING
    static let isLeftAlone = true
    #else
    static let isLeftAlone = false
    #endif

    @MainActor static func open(_ url: URL) { if !isLeftAlone { NSWorkspace.shared.open(url) } }
}
