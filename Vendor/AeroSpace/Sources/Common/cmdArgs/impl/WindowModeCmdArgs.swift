// WorkspaceMenu extension. The embedded engine forwards these commands to the WorkspaceMenu host.
public struct WindowModeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .windowMode,
        help: window_mode_help_generated,
        flags: ["--workspace": workspaceSubArgParser()],
        posArgs: [newMandatoryPosArgParser(\.action, consumeStrCliArg, placeholder: "<action>")],
    )

    public var action: Lateinit<String> = .uninitialized
    public static let actions = ["automatic", "on-demand", "native", "cycle", "toggle", "toggle-floating"]
    /// Keep layout for the unified window mode, which is behind a hidden flag in the host: accepted, but left
    /// out of the help and the error message until the mode is turned on.
    public static let unifiedActions = ["keep-layout", "keep-layout-on", "keep-layout-off"]
}

public struct ArrangeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .arrange,
        help: arrange_help_generated,
        flags: ["--workspace": workspaceSubArgParser()],
        posArgs: [newMandatoryPosArgParser(\.action, consumeStrCliArg, placeholder: "<action>")],
    )

    public var action: Lateinit<String> = .uninitialized
}
