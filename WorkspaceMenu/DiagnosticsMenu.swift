import AppKit
import IOKit

// Keeps the latest diagnostics and refreshes them off the main thread whenever an input
// device appears or disappears, so the menu opens instantly with current results.
@MainActor
final class DiagnosticsMonitor {
    private(set) var input = InputDiagnostics()
    private(set) var arrangement: [ArrangementWarning] = []
    private let queue = DispatchQueue(label: "WorkspaceMenu.diagnostics", qos: .utility)
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var scheduled: DispatchWorkItem?
    private var running = false
    private var pending = false

    func start() {
        watchDevices()
        checkDisplays()
        refresh()
    }

    // Called on launch and whenever the display arrangement changes.
    func checkDisplays() {
        arrangement = Arrangement.check(NSScreen.screens.map { Display(name: $0.localizedName, frame: $0.frame) })
    }

    func stop() {
        scheduled?.cancel()
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    // Karabiner needs a moment to observe a newly connected device.
    func refresh(after delay: TimeInterval = 0) {
        scheduled?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.collect() }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func collect() {
        scheduled = nil
        if running {
            pending = true
            return
        }
        running = true
        let cli = AeroSpace.karabiner()
        queue.async { [weak self] in
            let result = InputDiagnostics.collect(cli: cli)
            DispatchQueue.main.async {
                guard let self else { return }
                self.input = result
                self.running = false
                if self.pending {
                    self.pending = false
                    self.collect()
                }
            }
        }
    }

    // Service matching needs no Input Monitoring permission, unlike IOHIDManager.
    private func watchDevices() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { context, iterator in
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            guard let context else { return }
            let monitor = Unmanaged<DiagnosticsMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh(after: 1.5) }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(
                port, type, IOServiceMatching("IOHIDDevice"), callback, context, &iterator) == KERN_SUCCESS
            else { continue }
            // Arm the notification by draining the devices that already exist.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            iterators.append(iterator)
        }
    }

    // MARK: - Menu

    struct Row {
        let title: String
        let symbol: String
        let action: MenuAction?
    }

    func rows(mouseMode: MouseMode) -> [Row] {
        var rows: [Row] = []
        switch mouseMode {
        case .workspaceMenu: rows.append(Row(title: mouseMode.title, symbol: "computermouse", action: nil))
        case .fallback: rows.append(Row(title: mouseMode.title, symbol: "arrow.uturn.backward.circle", action: nil))
        }
        guard input.karabinerInstalled else { return rows }
        if let error = input.configError {
            rows.append(Row(title: error, symbol: "exclamationmark.triangle", action: nil))
        }
        for report in input.reports {
            let kind = report.role == "mouse" ? "computermouse" : "keyboard"
            if report.issues.isEmpty {
                rows.append(Row(title: report.device.label, symbol: kind, action: nil))
                continue
            }
            for issue in report.issues {
                rows.append(Row(title: InputDiagnostics.message(report, issue),
                                symbol: "exclamationmark.triangle", action: nil))
                if issue == .ungrabbed {
                    rows.append(Row(
                        title: tr("    Fix: enable \(report.device.name) in karabiner.json…",
                                  "    修复：在 karabiner.json 中启用 \(report.device.name)…"),
                        symbol: "wrench.and.screwdriver", action: .grab(report.device)))
                }
            }
        }
        return rows
    }

    var issueCount: Int { input.issueCount }

    // Asks first, then backs up karabiner.json and adds the devices entry.
    func grab(_ device: InputDevice) -> String? {
        let alert = NSAlert()
        alert.messageText = tr("Let Karabiner grab \(device.name)?", "让 Karabiner 接管 \(device.name)？")
        alert.informativeText = tr(
            "WorkspaceMenu will back up karabiner.json and add a devices entry for \(device.label). Karabiner reloads the file automatically.",
            "WorkspaceMenu 会先备份 karabiner.json，再为 \(device.label) 添加 devices 条目。Karabiner 会自动重新载入。")
        alert.addButton(withTitle: tr("Cancel", "取消"))
        alert.addButton(withTitle: tr("Enable", "启用"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return nil }
        do {
            let backup = try KarabinerFix.apply(device, to: InputDiagnostics.configFile)
            refresh(after: 1)
            return tr("Enabled. Backup: \(backup.lastPathComponent)", "已启用。备份：\(backup.lastPathComponent)")
        } catch {
            return tr("Could not update karabiner.json: \(error.localizedDescription)",
                      "无法更新 karabiner.json：\(error.localizedDescription)")
        }
    }
}
