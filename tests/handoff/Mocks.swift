import Foundation

@MainActor
private final class MockWorkspace: NSObject {
    static let shared = MockWorkspace()
    @objc dynamic var runningApplications: [MockApplication] = []
}

@MainActor
private final class MockApplication: NSObject {
    let bundleID: String
    var isTerminated = false
    init(_ bundleID: String) { self.bundleID = bundleID }
    static func runningApplications(withBundleIdentifier id: String) -> [MockApplication] {
        MockWorkspace.shared.runningApplications.filter { $0.bundleID == id }
    }
}

@MainActor
private final class TrayMenuModel {
    static let shared = TrayMenuModel()
    var workspaceMenuReady = false
}

@MainActor
private final class TestNotificationCenter {
    static let shared = TestNotificationCenter()
    static func `default`() -> TestNotificationCenter { shared }
    let center = NotificationCenter()
    var queries = 0

    enum Policy { case deliverImmediately }
    func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name, object: Any?, suspensionBehavior: Policy) {
        center.addObserver(observer, selector: selector, name: name, object: object)
    }
    func postNotificationName(_ name: NSNotification.Name, object: String?, userInfo: [AnyHashable:Any]?, deliverImmediately: Bool) {
        precondition(name.rawValue == "local.cliecy.WorkspaceMenu.query" && object == nil && deliverImmediately)
        queries += 1
    }
    func send(_ value: String?) {
        center.post(name: .init("local.cliecy.WorkspaceMenu.ready"), object: value)
    }
}
