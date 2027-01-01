import Common

extension Workspace {
    @MainActor var rootTilingContainer: TilingContainer {
        let containers = children.filterIsInstance(of: TilingContainer.self)
        switch containers.count {
            case 0:
                let orientation: Orientation = switch config.defaultRootContainerOrientation {
                    case .horizontal: .h
                    case .vertical: .v
                    case .auto: workspaceMonitorInfo.autoRootOrientation
                }
                let root = TilingContainer(parent: self, adaptiveWeight: 1, orientation, config.defaultRootContainerLayout, index: INDEX_BIND_LAST)
                if config.defaultRootContainerOrientation == .auto { root.autoRootOrientation = orientation }
                return root
            case 1:
                return containers.singleOrNil().orDie()
            default:
                die("Workspace must contain zero or one tiling container as its child")
        }
    }

    /// `default-root-container-orientation = 'auto'` decides the root orientation when the root is created.
    /// When the workspace later lands on a monitor of the other shape (force-assignment change + config reload,
    /// monitor disconnect/reconnect, sleep and wake, `move-workspace-to-monitor`), align the root with the new shape.
    ///
    /// Only an orientation that 'auto' picked is changed. Once the root orientation differs from the one 'auto'
    /// picked (e.g. `layout horizontal vertical`, `split`, a preferred tiling layout), or an explicit orientation
    /// was requested, the orientation belongs to the user and stays on every monitor until the root is recreated.
    /// Nested containers are left alone (opposite-orientation normalization, if enabled, still applies to them).
    @MainActor func alignAutoRootOrientationWithMonitorShape() {
        guard let root = children.filterIsInstance(of: TilingContainer.self).singleOrNil(),
              let picked = root.autoRootOrientation else { return }
        guard config.defaultRootContainerOrientation == .auto, root.orientation == picked else {
            root.autoRootOrientation = nil
            return
        }
        guard let shape = nodeMonitorInfo?.autoRootOrientation, shape != picked else { return }
        root.changeOrientation(shape) // For the root container, it only changes the root itself
        root.autoRootOrientation = root.orientation
    }

    @MainActor
    var floatingWindows: [Window] {
        floatingWindowsContainer.children.filterIsInstance(of: Window.self)
    }

    @MainActor
    var floatingWindowsContainer: FloatingWindowsContainer {
        let containers = children.filterIsInstance(of: FloatingWindowsContainer.self)
        return switch containers.count {
            case 0: FloatingWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one FloatingWindowsContainer")
        }
    }

    @MainActor var macOsNativeFullscreenWindowsContainer: MacosFullscreenWindowsContainer {
        let containers = children.filterIsInstance(of: MacosFullscreenWindowsContainer.self)
        return switch containers.count {
            case 0: MacosFullscreenWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosFullscreenWindowsContainer")
        }
    }

    @MainActor var macOsNativeHiddenAppsWindowsContainer: MacosHiddenAppsWindowsContainer {
        let containers = children.filterIsInstance(of: MacosHiddenAppsWindowsContainer.self)
        return switch containers.count {
            case 0: MacosHiddenAppsWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosHiddenAppsWindowsContainer")
        }
    }

    @MainActor var isVisible: Bool { (parent as? WorkspacesContainer)?.visibleWorkspaceNameOrStale == self.name }

    @MainActor var workspaceMonitorInfo: MonitorInfo { // todo revisit this API (rename)
        return nodeMonitorInfo.orDie() // todo
    }

    @MainActor var forceAssignedMonitorInfo: MonitorInfo? { AppBundle::forceAssignedMonitorInfo(ofWorkspace: name) }
}

/// Also for a workspace that doesn't exist yet
@MainActor func forceAssignedMonitorInfo(ofWorkspace name: String) -> MonitorInfo? {
    guard let monitorDescriptions = config.workspaceToMonitorForceAssignment[name] else { return nil }
    let sortedMonitors = globalSortedMonitorInfos
    return monitorDescriptions.lazy
        .compactMap { $0.resolveMonitorInfo(sortedMonitors: sortedMonitors) }
        .first
}

extension MonitorInfo {
    /// The orientation `default-root-container-orientation = 'auto'` picks for this monitor
    var autoRootOrientation: Orientation { width >= height ? .h : .v }
}
