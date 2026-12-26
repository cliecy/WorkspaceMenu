import AppKit
import Common
import PrivateApi

/// WorkspaceMenu: the only place that brings our own app to the front when the user may have done nothing in it: for an empty workspace.
///
/// `activate()` and `AXFrontmost` ask in the name of the last key or click that our own app got. If the user has pressed a key in
/// another app since, such as ⌘M, macOS takes the request for an old one and drops it, however often it comes: "Rejecting expired
/// request" in the system log. It takes one that says that the user has caused it.
public enum OwnFront {
    /// The window that is to have the keys is our key window already. Nobody says whether macOS does it: look who is in front.
    /// `isRepeated`: it was asked for a moment ago, and our app hasn't come. Then the other ways are tried too.
    @MainActor public static func come(isRepeated: Bool = false) {
        if isUnitTest || serverArgs.isReadOnly { return }
        if bringOwnAppToFrontAsUser(), !isRepeated { return }
        NSRunningApplication.current.activate()
        // Off the main thread, because our own app answers there
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(myPid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }
}
