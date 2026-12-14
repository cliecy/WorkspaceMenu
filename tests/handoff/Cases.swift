@main
private enum BridgeTests {
    @MainActor static func main() async {
        let id = "local.cliecy.WorkspaceMenu"
        let model = TrayMenuModel.shared
        let workspace = MockWorkspace.shared
        let notifications = TestNotificationCenter.shared
        let first = MockApplication(id)
        let second = MockApplication(id)
        let unrelated = MockApplication("test.unrelated")
        func flush() async {
            for _ in 0..<8 { await Task.yield() }
        }
        WorkspaceMenuBridge.shared.start()
        WorkspaceMenuBridge.shared.start()
        precondition(!model.workspaceMenuReady && notifications.queries == 0)
        notifications.send("1")
        await flush()
        precondition(!model.workspaceMenuReady)
        workspace.runningApplications = [unrelated, first]
        await flush()
        precondition(!model.workspaceMenuReady && notifications.queries == 1)
        notifications.send("1")
        await flush()
        precondition(model.workspaceMenuReady)
        notifications.send(nil)
        notifications.send("invalid")
        await flush()
        precondition(model.workspaceMenuReady)
        notifications.send("0")
        await flush()
        precondition(!model.workspaceMenuReady)
        notifications.send("1")
        await flush()
        precondition(model.workspaceMenuReady)
        workspace.runningApplications = [first, second]
        await flush()
        precondition(!model.workspaceMenuReady)
        notifications.send("1")
        await flush()
        precondition(!model.workspaceMenuReady)
        workspace.runningApplications = [second]
        await flush()
        precondition(!model.workspaceMenuReady && notifications.queries == 2)
        notifications.send("1")
        await flush()
        precondition(model.workspaceMenuReady)
        second.isTerminated = true
        workspace.runningApplications = []
        await flush()
        precondition(!model.workspaceMenuReady)
        workspace.runningApplications = [first]
        await flush()
        precondition(!model.workspaceMenuReady && notifications.queries == 3)
        notifications.send("1")
        await flush()
        precondition(model.workspaceMenuReady)
        workspace.runningApplications = [MockApplication(id)]
        await flush()
        precondition(!model.workspaceMenuReady && notifications.queries == 4)
        print("15 isolated WorkspaceMenu handoff checks passed")
    }
}
