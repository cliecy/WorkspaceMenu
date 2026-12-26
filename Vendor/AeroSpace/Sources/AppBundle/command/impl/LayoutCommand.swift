import AppKit
import Common

struct LayoutCommand: Command {
    let args: LayoutCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        if args.forNextDetectedWindow {
            if let it = args.toggleBetween.val.singleOrNil() {
                global_layoutForNextDetectedWindow = it
                return .succ
            } else {
                return .fail(io.err(bugPrompt()))
            }
        }
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        // WorkspaceMenu: share familiar tiling bindings in Arrange-by-layout workspaces so users don't
        // need a second muscle memory for `layout floating tiling` (e.g. ⌥T) or layout/orientation toggles
        // (e.g. ⌥/, ⌥\, ⌥,). Single-target `layout tiling` / `layout floating` rules and `--root` keep
        // their strict semantics.
        if !args.root, target.workspace.windowMode == .onDemand {
            let requested = args.toggleBetween.val
            if requested.contains(.floating) && requested.contains(.tiling) {
                if let handler = workspaceMenuActionHandler {
                    let result = await handler("window-mode", "toggle-floating", target.workspace.name)
                    return result.ok ? .succ : .fail(io.err(result.message))
                }
                switch await workspaceMenuToggleFocusedFloating() {
                    case .excluded, .included: return .succ
                    case .noWindow: return .fail(io.err(noWindowIsFocused))
                    default: return .fail(io.err("This window can't be arranged"))
                }
            }
            if !requested.contains(.floating), !requested.contains(.tiling), let handler = workspaceMenuActionHandler {
                let hasTiles = requested.contains(.tiles) || requested.contains(.h_tiles) || requested.contains(.v_tiles)
                // `layout horizontal vertical` (⌥\) flips the direction here too, like it does in Auto-tile.
                let flips = !hasTiles && (requested.contains(.horizontal) || requested.contains(.vertical))
                let action = hasTiles ? "next" : flips ? "flip" : "prev"
                let result = await handler("arrange", action, target.workspace.name)
                return result.ok ? .succ : .fail(io.err(result.message))
            }
        }

        // WorkspaceMenu: in a workspace that keeps a layout, `layout tiles|accordion|horizontal|vertical` chooses a
        // layout (Columns, Rows, Maximize all, the other direction) instead of reshaping the tree.
        if target.workspace.keptRecipe != nil {
            let requested = args.toggleBetween.val
            if !requested.contains(.floating) && !requested.contains(.tiling) {
                let changed = applyLayoutDescriptions(requested, to: target.workspace)
                return changed || !args.failIfNoop ? .succ : .fail
            }
        }

        // WorkspaceMenu: a scrolling workspace has its own answer to these.
        if target.workspace.scrolls, !args.toggleBetween.val.contains(where: { $0 == .floating || $0 == .tiling }) {
            return await layoutInStrip(args.toggleBetween.val, target.workspace, failIfNoop: args.failIfNoop, io)
        }

        let node: ConventionalWindowParentCases
        switch args.root ? nil : target.windowOrNil {
            case let window?:
                switch window.windowParentCases {
                    case .floatingWindowsContainer(let it):
                        node = .floatingWindowsContainer(it)
                    case .tilingContainer:
                        guard let (parent, _) = window.nearestAliveTilingParent() else { return .fail(io.err(bugPrompt())) }
                        node = .tilingContainer(parent)
                    case .macosFullscreenWindowsContainer,
                         .macosHiddenAppsWindowsContainer,
                         .macosMinimizedWindowsContainer:
                        let msg = "Can't change layout for macOS minimized, fullscreen windows or windows or hidden apps. " +
                            "This behavior is subject to change"
                        return .fail(io.err(msg))
                    case nil, .macosPopupWindowsContainer:
                        return .fail(io.err(bugPrompt()))
                }
            case nil:
                node = .tilingContainer(target.workspace.rootTilingContainer)
        }

        let targetDescription = args.toggleBetween.val.first(where: { !node.matchesDescription($0) })
            ?? args.toggleBetween.val.first.orDie()
        // WorkspaceMenu: an explicit float request, even a no-op one, keeps the window floating in every mode.
        if targetDescription == .floating, let window = target.windowOrNil, !args.root { recordExplicitFloating(window.windowId) }
        // WorkspaceMenu: such as `layout tiling accordion` on a tiled window
        if target.workspace.scrolls, targetDescription != .floating, targetDescription != .tiling, node.tilingContainerOrNil != nil {
            return await layoutInStrip([targetDescription], target.workspace, failIfNoop: args.failIfNoop, io)
        }
        // WorkspaceMenu: an explicitly requested orientation, even a no-op one, is the user's and survives monitor changes
        if targetDescription.orientation != nil { node.tilingContainerOrNil?.autoRootOrientation = nil }
        if node.matchesDescription(targetDescription) {
            switch args.failIfNoop {
                case true: return .fail
                case false:
                    let msg = "Already in the requested \(targetDescription.rawValue) mode. " +
                        "Tip: use --fail-if-noop to exit with non-zero exit code"
                    return .succ(io.err(msg))
            }
        }
        switch targetDescription {
            case .h_accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: .h, node: node)
            case .v_accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: .v, node: node)
            case .h_tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: .h, node: node)
            case .v_tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: .v, node: node)
            case .accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: nil, node: node)
            case .tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: nil, node: node)
            case .horizontal:
                return changeTilingLayout(io, targetLayout: nil, targetOrientation: .h, node: node)
            case .vertical:
                return changeTilingLayout(io, targetLayout: nil, targetOrientation: .v, node: node)
            case .tiling:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                switch node {
                    case .tilingContainer:
                        return .succ // Nothing to do
                    case .floatingWindowsContainer:
                        window.lastFloatingSize = (try? await window.getAxSize(.nonCancellable)) ?? window.lastFloatingSize
                        // WorkspaceMenu: a newer command may have moved it meanwhile
                        guard window.isFloating, let workspace = window.nodeWorkspace else { return .succ }
                        if workspace.floatsByMode {
                            return .fail(io.err("Workspace '\(workspace.name)' uses \(workspace.windowMode.rawValue) window management. " +
                                "Switch it to automatic tiling to tile windows"))
                        }
                        recordExplicitTiling(window.windowId) // WorkspaceMenu
                        do {
                            _ = try await window.relayoutWindow(on: workspace, .nonCancellable, forceTile: true)
                        } catch {
                            return .fail(io.err(bugPrompt()))
                        }
                        return .succ
                }
            case .floating:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                let workspace = target.workspace
                leavesStrip(window, in: workspace, size: window.lastFloatingSize) // WorkspaceMenu
                window.bindAsFloatingWindow(to: workspace)
                if let size = window.lastFloatingSize { window.setAxFrame(nil, size) }
                return .succ
        }
    }
}

@MainActor var global_layoutForNextDetectedWindow: LayoutCmdArgs.LayoutDescription? = nil

@MainActor private func changeTilingLayout(
    _ io: CmdIo,
    targetLayout: Layout?,
    targetOrientation: Orientation?,
    node: ConventionalWindowParentCases,
) -> BinaryExitCode {
    switch node {
        case .floatingWindowsContainer:
            return .fail(io.err("The window is non-tiling"))
        case .tilingContainer(let parent):
            let targetOrientation = targetOrientation ?? parent.orientation
            let targetLayout = targetLayout ?? parent.layout
            parent.layout = targetLayout
            parent.changeOrientation(targetOrientation)
            return .succ
    }
}

extension ConventionalWindowParentCases {
    fileprivate func matchesDescription(_ layout: LayoutCmdArgs.LayoutDescription) -> Bool {
        return switch layout {
            case .accordion:   tilingContainerOrNil?.layout == .accordion
            case .tiles:       tilingContainerOrNil?.layout == .tiles
            case .horizontal:  tilingContainerOrNil?.orientation == .h
            case .vertical:    tilingContainerOrNil?.orientation == .v
            case .h_accordion: tilingContainerOrNil.map { $0.layout == .accordion && $0.orientation == .h } == true
            case .v_accordion: tilingContainerOrNil.map { $0.layout == .accordion && $0.orientation == .v } == true
            case .h_tiles:     tilingContainerOrNil.map { $0.layout == .tiles && $0.orientation == .h } == true
            case .v_tiles:     tilingContainerOrNil.map { $0.layout == .tiles && $0.orientation == .v } == true
            case .tiling:      tilingContainerOrNil != nil
            case .floating:    floatingWindowsContainerOrNil != nil
        }
    }
}

extension LayoutCmdArgs.LayoutDescription {
    /// WorkspaceMenu: the orientation this description requests, if any
    fileprivate var orientation: Orientation? {
        switch self {
            case .horizontal, .h_tiles, .h_accordion: .h
            case .vertical, .v_tiles, .v_accordion: .v
            case .accordion, .tiles, .tiling, .floating: nil
        }
    }
}
