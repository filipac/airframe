public struct ColumnCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .column,
        help: column_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [newMandatoryPosArgParser(\.action, parseColumnAction, placeholder: Action.unionLiteral)],
    )

    public enum Action: String, CaseIterable, Sendable {
        case pinLeft = "pin-left"
        case pinRight = "pin-right"
        case unpin
        case center
        case fullWidth = "full-width"
        case cycleWidth = "cycle-width"
        case resetWidth = "reset-width"
    }
    public var action: Lateinit<Action> = .uninitialized
}

func parseColumnCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ColumnCmdArgs> {
    parseSpecificCmdArgs(ColumnCmdArgs(rawArgs: args), args)
}

private func parseColumnAction(i: PosArgParserInput) -> ParsedCliArgs<ColumnCmdArgs.Action> {
    .init(parseEnum(i.arg, ColumnCmdArgs.Action.self), advanceBy: 1)
}
