public struct MoveWorkspaceCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public var destination: Lateinit<WorkspaceName> = .uninitialized

    public static let parser: CmdParser<Self> = .init(
        kind: .moveWorkspace,
        help: move_workspace_help_generated,
        flags: ["--workspace": workspaceSubArgParser()],
        posArgs: [
            doubleDashArg(mandatory: false),
            newMandatoryPosArgParser(\.destination, { input in
                .init(WorkspaceName.parse(input.arg), advanceBy: 1)
            }, placeholder: "<workspace-name>"),
        ],
    )
}
