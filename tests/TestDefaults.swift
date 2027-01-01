import Foundation

/// The name for a test's own preferences. It is a path, so the file lies in a temporary folder and never in
/// ~/Library/Preferences, where removing the preferences would leave an empty file behind for good.
///
/// scripts/test.sh makes the folder and removes it however the tests end. A program started without that script makes
/// its own and removes it when it exits.
func testSuite(_ name: String) -> String {
    testSuiteFolder.appendingPathComponent("\(name).\(UUID().uuidString)").path
}

private let testSuiteFolder: URL = {
    if let given = ProcessInfo.processInfo.environment["WORKSPACEMENU_TEST_PREFERENCES"], given.hasPrefix("/") {
        return URL(fileURLWithPath: given, isDirectory: true)
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceMenu preferences \(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: testSuiteFolder) }
    return folder
}()
