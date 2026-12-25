@testable import AppBundle
import AppKit
import Testing

/// `--bring-windows-back` runs without `initAppBundle`, which first says that this is no unit test. The first window of a
/// real app then ended the rescue, and with it every hidden window stayed in its corner.
struct RealElementTest {
    @Test func anElementOfMacOSIsTakenAsOne() {
        let element = AXUIElementCreateApplication(getpid()) // Asks nobody anything
        let read = Ax.closeButtonAttr.getter(element)
        #expect(read.map { CFGetTypeID($0 as AnyObject) } == AXUIElementGetTypeID())
    }
}
