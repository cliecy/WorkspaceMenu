import AppKit
import Common

struct FocusMonitorCommand: Command {
    let args: FocusMonitorCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        return switch args.target.val.resolve(Surroundings(target.windowOrNil, in: target.workspace), wrapAround: args.wrapAround) {
            case .success(let targetMonitor): .from(bool: targetMonitor.visibleWorkspace.focusWorkspace())
            case .failure(let msg): .fail(io.err(msg))
        }
    }
}

extension MonitorTarget {
    @MainActor func resolve(_ surroundings: Surroundings, wrapAround: Bool) -> Result<MonitorInfo, String> {
        let currentMonitor = surroundings.display
        switch self {
            case .direction(let direction):
                let seen = surroundings.look(direction)
                guard let wrapped = seen.wrappedDisplay else {
                    return .failure("Should never happen. Can't find the current monitor")
                }
                guard let targetMonitor = seen.display ?? (wrapAround ? wrapped : nil) else {
                    return .failure("No monitors in direction \(direction)")
                }
                return .success(targetMonitor)
            case .relative(let nextPrev):
                let monitors = globalSortedMonitorInfos
                guard let curIndex = monitors.firstIndex(where: { $0.rect.topLeftCorner == currentMonitor.rect.topLeftCorner }) else {
                    return .failure("Can't find current monitor")
                }
                let targetIndex = nextPrev == .next ? curIndex + 1 : curIndex - 1
                let targetMonitor = wrapAround ? monitors.get(wrappingIndex: targetIndex) : monitors.getOrNil(atIndex: targetIndex)
                guard let targetMonitor else {
                    return .failure("Can't find target monitor")
                }
                return .success(targetMonitor)
            case .patterns(let patterns):
                let monitors = globalSortedMonitorInfos
                guard let targetMonitor = patterns.lazy.compactMap({ $0.resolveMonitorInfo(sortedMonitors: monitors) }).first else {
                    return .failure("None of the monitors match the pattern(s)")
                }
                return .success(targetMonitor)
        }
    }
}

extension MonitorInfo {
    func relation(to monitor: MonitorInfo) -> Orientation {
        guard let otherYRange = monitor.rect.minY.until(excl: monitor.rect.maxY) else { return .h }
        guard let myYRange = rect.minY.until(excl: rect.maxY) else { return .h }
        return myYRange.overlaps(otherYRange) ? .h : .v
    }
}
