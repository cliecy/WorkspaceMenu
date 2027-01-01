import AppKit
import Common
import Foundation

struct BalanceSizesCommand: Command {
    let args: BalanceSizesCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true // WorkspaceMenu: the old sizes don't come back

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if target.workspace.windowMode == .onDemand, let handler = workspaceMenuActionHandler {
            let result = await handler("arrange", "apply", target.workspace.name)
            return result.ok ? .succ : .fail(io.err(result.message))
        }
        if target.workspace.scrolls { // WorkspaceMenu
            balanceStrip(target.workspace)
            return .succ
        }
        // WorkspaceMenu: a workspace that keeps a layout gets the layout's own proportions back at the next pass.
        if target.workspace.keptRecipe != nil {
            forgetConformedProportions(target.workspace.name)
            return .succ
        }
        balance(target.workspace.rootTilingContainer)
        return .succ
    }
}

@MainActor private func balance(_ parent: TilingContainer) {
    let inhabitedChildren = parent.inhabitedChildren
    let equalWeight: CGFloat? = switch parent.layout {
        case .tiles: CGFloat(inhabitedChildren.sumOfDouble { $0.getWeight(parent.orientation) }).div(inhabitedChildren.count)
        case .accordion: nil
    }
    for child in inhabitedChildren {
        switch parent.layout {
            case .tiles: child.setWeight(parent.orientation, equalWeight ?? 1)
            case .accordion: break // Do nothing
        }
        if let child = child as? TilingContainer {
            balance(child)
        }
    }
}
