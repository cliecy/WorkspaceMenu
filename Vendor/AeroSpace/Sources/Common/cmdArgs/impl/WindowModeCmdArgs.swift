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
    /// Keep layout, for the unified window mode. The older actions above map onto it there: automatic turns it
    /// on, on-demand and native turn it off, toggle and cycle toggle it.
    /// The `-all`, `-none` and `-all-toggle` forms change every workspace; `restore-previous` puts every workspace
    /// back as it was before the last of those.
    public static let unifiedActions = ["keep-layout", "keep-layout-on", "keep-layout-off", "keep-layout-all",
                                        "keep-layout-none", "keep-layout-all-toggle", "restore-previous"]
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
