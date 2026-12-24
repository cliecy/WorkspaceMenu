import AppKit
import Common

enum GlobalObserver {
    @MainActor private static var settled: Task<Void, Never>?
    private static func onNotif(_ notification: Notification) {
        // Third line of defence against lock screen window. See: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        if (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == lockScreenAppBundleId {
            return
        }
        let notifName = notification.name.rawValue
        let activatedPid = notification.name == NSWorkspace.didActivateApplicationNotification
            ? (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            : nil
        Task.startUnstructured { @MainActor in
            if !TrayMenuModel.shared.isEnabled { return }
            if let activatedPid { FocusOwner.shared.cameToFront(pid: activatedPid) }
            if notifName == NSWorkspace.activeSpaceDidChangeNotification.rawValue {
                settled?.cancel()
                settled = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    guard TrayMenuModel.shared.isEnabled else { return }
                    scheduleCancellableCompleteRefreshSession(.globalObserver(notifName))
                }
            }
            if notifName == NSWorkspace.didActivateApplicationNotification.rawValue {
                scheduleCancellableCompleteRefreshSession(.globalObserver(notifName), optimisticallyPreLayoutWorkspaces: true)
            } else {
                scheduleCancellableCompleteRefreshSession(.globalObserver(notifName))
            }
        }
    }

    private static func onHideApp(_ notification: Notification) {
        let notifName = notification.name.rawValue
        let hiddenPid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
        Task.startUnstructured { @MainActor in
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            // WorkspaceMenu: an app that hides itself when `close` presses its close button stays hidden
            // (workspaceMenu/CloseHides.swift). Unhiding it would undo the close.
            let answersClose = hiddenPid.map { CloseHides.shared.hidAfterClose(pid: $0) } ?? false
            try await runLightSession(.globalObserver(notifName), token) {
                if config.automaticallyUnhideMacosHiddenApps {
                    let unhidable = MacApp.allAppsMap.values.filter {
                        !CloseHides.shared.keepsHidden(pid: $0.pid, isHidden: $0.nsApp.isHidden)
                    }
                    if !answersClose,
                       let w = prevFocus?.windowOrNil,
                       w.macAppUnsafe.nsApp.isHidden,
                       // "Hide others" (cmd-alt-h) -> don't force focus
                       // "Hide app" (cmd-h) -> force focus
                       unhidable.count(where: { $0.nsApp.isHidden }) == 1
                    {
                        // Force focus. The session asks macOS for it
                        _ = w.focusWindow()
                    }
                    for app in unhidable {
                        app.nsApp.unhide()
                    }
                }
            }
        }
    }

    @MainActor
    static func initObserver() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main, using: onHideApp)
        nc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: onNotif)
        DisplayChanges.shared.observe() // WorkspaceMenu

        // WorkspaceMenu: a click wins over an app that comes to the front late, and so does Cmd-Tab
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
                if event.type == .leftMouseDown { pressedDesktop = isDesktop(number) }
                if !TrayMenuModel.shared.isEnabled { return }
                FocusOwner.shared.clicked(MacWindow.allWindows.first { $0.macApp.nativeWindowId(of: $0.windowId).map(Int.init) == number })
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated {
                let pressed = event.modifierFlags.subtracting(modifiers).intersection([.command, .control, .option])
                modifiers = event.modifierFlags
                if pressed.isEmpty || !TrayMenuModel.shared.isEnabled { return }
                FocusOwner.shared.pressed(isCommand: pressed.contains(.command))
            }
        }

        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
            guard let token: RunSessionGuard = .isServerEnabled else { return }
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
                        scheduleCancellableCompleteRefreshSession(.globalObserverLeftMouseUp)
                }
            }
        }
    }
}

/// Where the left button went down last.
@MainActor private var pressedDesktop = false
@MainActor private var modifiers: NSEvent.ModifierFlags = []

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
