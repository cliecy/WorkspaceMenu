import AppKit
import Common

enum GlobalObserver {
    /// WorkspaceMenu: an app started, ended, came to the front, or shows its windows again. Only that app is asked.
    private static func onNotif(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // Third line of defence against lock screen window. See: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        if app?.bundleIdentifier == lockScreenAppBundleId { return }
        let pid = app?.processIdentifier, event = RefreshSessionEvent.globalObserver(notification.name.rawValue)
        let isInFront = notification.name == NSWorkspace.didActivateApplicationNotification
        MainActor.assumeIsolated {
            if isInFront {
                if let pid, TrayMenuModel.shared.isEnabled { FocusOwner.shared.cameToFront(pid: pid) }
                RefreshOwner.shared.request(.look, event)
            }
            RefreshOwner.shared.request(pid.map { isInFront ? .again($0) : .app($0) } ?? .everything, event)
        }
    }

    /// WorkspaceMenu: at once, and once more when the Space has settled.
    private static func onSpaceChange(_ notification: Notification) {
        let event = RefreshSessionEvent.globalObserver(notification.name.rawValue)
        MainActor.assumeIsolated {
            SwitchDriver.shared.spaceChanged()
            RefreshOwner.shared.request(.everything, event)
            RefreshOwner.shared.request(.everything, event, .afterQuiet(.milliseconds(400)))
        }
    }

    /// WorkspaceMenu: macOS reports one change of the displays in several steps, and waking up in several more. The refresh
    /// comes after the last of them, and before the menu bar reads its lists again (0.45 s, `MenuController.spaceChanged`).
    fileprivate static func onDisplayChange(_ notification: Notification) {
        let event = RefreshSessionEvent.globalObserver(notification.name.rawValue)
        let hasWoken = notification.name != NSApplication.didChangeScreenParametersNotification
        MainActor.assumeIsolated {
            RefreshOwner.shared.request(.displays, event, .afterQuiet(.milliseconds(300))) // First, or the switch gets its refresh at once
            if hasWoken { SwitchDriver.shared.woke() } else { SwitchDriver.shared.takeDisplays() }
        }
    }

    /// WorkspaceMenu: tests have their own
    @MainActor static var apps: () -> [any AbstractApp] = realApps
    @MainActor static let realApps: () -> [any AbstractApp] = { Array(MacApp.allAppsMap.values) }

    private static func onHideApp(_ notification: Notification) {
        let notifName = notification.name.rawValue
        let hiddenPid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
        Task.startUnstructured { @MainActor in
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            // WorkspaceMenu: an app that hides itself when `close` presses its close button stays hidden
            // (workspaceMenu/CloseHides.swift). Unhiding it would undo the close.
            let answersClose = hiddenPid.map { CloseHides.shared.hidAfterClose(pid: $0) } ?? false
            if TrayMenuModel.shared.isEnabled, let hiddenPid { FocusOwner.shared.hid(hiddenPid) } // WorkspaceMenu
            try await runLightSession(.globalObserver(notifName), token) {
                if config.automaticallyUnhideMacosHiddenApps {
                    let unhidable = apps().filter {
                        !CloseHides.shared.keepsHidden(pid: $0.pid, isHidden: $0.isHidden)
                    }
                    if !answersClose,
                       // WorkspaceMenu: not if the user has gone on since
                       let w = FocusOwner.shared.lostToHiding,
                       // "Hide others" (cmd-alt-h) -> don't force focus
                       // "Hide app" (cmd-h) -> force focus
                       unhidable.count(where: { $0.isHidden }) == 1
                    {
                        // Force focus. The session asks macOS for it
                        _ = w.focusWindow()
                    }
                    for app in unhidable {
                        app.unhide()
                    }
                }
            }
        }
    }

    @MainActor
    static func observe(
        app: NotificationCenter = .default,
        workspace nc: NotificationCenter = NSWorkspace.shared.notificationCenter,
    ) {
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main, using: onHideApp)
        nc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: onSpaceChange)
        // WorkspaceMenu
        app.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: onDisplayChange)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main, using: onDisplayChange)
        }
    }

    @MainActor
    static func initObserver() {
        observe()
        // WorkspaceMenu: this one comes from another process, and would wait until this app is in front
        unsafe CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), nil, { _, _, name, _, _ in
            GlobalObserver.onDisplayChange(Notification(name: .init(name.map { $0.rawValue as String } ?? "")))
        }, "com.apple.screenIsUnlocked" as CFString, nil, .deliverImmediately)
        unsafe CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), nil, { _, _, _, _, _ in
            MainActor.assumeIsolated { SwitchDriver.shared.locked() }
        }, "com.apple.screenIsLocked" as CFString, nil, .deliverImmediately)

        // WorkspaceMenu: a click wins over an app that comes to the front late, and so does Cmd-Tab
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
                let window = MacWindow.allWindows.first { $0.macApp.nativeWindowId(of: $0.windowId).map(Int.init) == number }
                if event.type == .leftMouseDown {
                    pressedDesktop = isDesktop(number)
                    SwitchDriver.shared.pressed()
                    leftButtonWentDown(on: window)
                }
                if !TrayMenuModel.shared.isEnabled { return }
                FocusOwner.shared.clicked(window, isMenu: window == nil && UInt32(exactly: number).map(SwitchDriver.shared.isMenu) == true, number: UInt32(exactly: number))
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { modifiersChanged(to: event.modifierFlags, at: event.timestamp) }
        }
        // On an empty workspace our own app has the keyboard, and the monitor above hears nothing
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { modifiersChanged(to: event.modifierFlags, at: event.timestamp) }
            return event
        }

        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
            MainActor.assumeIsolated {
                SwitchDriver.shared.released()
                leftButtonWentUp()
            }
            guard let token: RunSessionGuard = .isServerEnabled else {
                Task.startUnstructured { @MainActor in try await resetManipulatedWithMouseIfPossible() } // The pause began while a window was in the hand
                return
            }
            let startedOnDesktop = pressedDesktop
            // todo reduce number of refreshSession in the callback
            //  resetManipulatedWithMouseIfPossible might call its own refreshSession
            //  The end of the callback calls refreshSession
            Task.startUnstructured { @MainActor in
                try await resetManipulatedWithMouseIfPossible()
                let mouseLocation = mouseLocation
                let clickedMonitor = mouseLocation.monitorApproximation
                switch true {
                    // Detect clicks on desktop of different monitors
                    // WorkspaceMenu: a click in that monitor's menu bar (a status item, a menu) is not a desktop click
                    case isDesktopClick(mouseLocation, monitor: clickedMonitor.rect, visible: clickedMonitor.visibleRect,
                                        menuBarHeight: currentMenuBarHeight()) &&
                        startedOnDesktop && // Not the end of a drag that began elsewhere, nor a click in a popover
                        clickedMonitor.visibleWorkspace != globalFocus.workspace:
                        _ = try await runLightSession(.globalObserverLeftMouseUp, token) {
                            clickedMonitor.visibleWorkspace.focusWorkspace()
                        }
                    // Detect close button clicks for unfocused windows. Yes, kAXUIElementDestroyedNotification is that unreliable
                    //  And trigger new window detection that could be delayed due to mouseDown event
                    default:
                        RefreshOwner.shared.request(.everything, .globalObserverLeftMouseUp)
                }
            }
        }
    }
}

/// Where the left button went down last.
@MainActor private var pressedDesktop = false
@MainActor private var modifiers: NSEvent.ModifierFlags = []
@MainActor private func modifiersChanged(to flags: NSEvent.ModifierFlags, at time: TimeInterval) {
    let pressed = flags.subtracting(modifiers).intersection([.command, .control, .option])
    let isCommandChanged = flags.contains(.command) != modifiers.contains(.command)
    modifiers = flags
    if isCommandChanged, TrayMenuModel.shared.isEnabled {
        FocusOwner.shared.commandChanged(isDown: flags.contains(.command), ago: .seconds(max(0, ProcessInfo.processInfo.systemUptime - time)))
    }
    if pressed.isEmpty || !TrayMenuModel.shared.isEnabled { return }
    FocusOwner.shared.pressed(isCommand: pressed.contains(.command))
}

/// No window at all, or one behind all normal windows: the wallpaper and the icons on it.
private func isDesktop(_ windowNumber: Int) -> Bool {
    guard windowNumber > 0 else { return true }
    let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(windowNumber)) as? [[String: Any]]
    return windows?.first?[kCGWindowLayer as String].flatMap { $0 as? Int }.map { $0 < 0 } ?? true
}

// WorkspaceMenu: NSScreen.visibleFrame doesn't always leave out the menu bar (on some secondary displays it equals
// the whole frame), so a click on a status item there counted as a click on that display's desktop and moved focus,
// which ran on-focus-changed / on-focused-monitor-changed. Top-left coordinates.
func isDesktopClick(_ point: Point, monitor: Rect, visible: Rect, menuBarHeight: CGFloat) -> Bool {
    visible.contains(point) && point.y >= monitor.minY + menuBarHeight
}

/// The tallest menu bar of any display: the status bar thickness, a notch's safe area, or what visibleFrame leaves
/// out at the top, whichever is largest, so a display whose visibleFrame doesn't leave it out is still covered.
func menuBarHeight(thickness: CGFloat, topInsets: [CGFloat]) -> CGFloat {
    max(thickness, topInsets.max() ?? 0)
}

@MainActor func currentMenuBarHeight() -> CGFloat {
    menuBarHeight(thickness: NSStatusBar.system.thickness, topInsets: NSScreen.screens.flatMap {
        [$0.safeAreaInsets.top, $0.frame.maxY - $0.visibleFrame.maxY]
    })
}
