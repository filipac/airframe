public struct ColumnCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .column,
        help: column_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [
            newMandatoryPosArgParser(\.action, parseColumnAction, placeholder: Action.unionLiteral),
            ArgParser(\.position, consumeStrCliArg),
        ],
    )

    public enum Action: String, CaseIterable, Sendable {
        case pinLeft = "pin-left"
        case pinRight = "pin-right"
        case unpin
        case focusPinned = "focus-pinned"
        case tabs, focus, move, balance
        case stackLeft = "stack-left"
        case stackRight = "stack-right"
        case tabLeft = "tab-left"
        case tabRight = "tab-right"
        case popLeft = "pop-left"
        case popRight = "pop-right"
        case center
        case centerOnce = "center-once"
        case centerOverflow = "center-overflow"
        case fixedWidths = "fixed-widths"
        case wrapOptionScroll = "wrap-option-scroll"
        case focusBorder = "focus-border"
        case dimInactive = "dim-inactive"
        case icons
        case resetOptions = "reset-options"
        case fullWidth = "full-width"
        case cycleWidth = "cycle-width"
        case resetWidth = "reset-width"
    }
    public var position = ""
    public var action: Lateinit<Action> = .uninitialized
}

func parseColumnCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ColumnCmdArgs> {
    parseSpecificCmdArgs(ColumnCmdArgs(rawArgs: args), args)
        .filter("Use column focus-pinned include, skip or config") {
            $0.action.val != .focusPinned || ["include", "skip", "config"].contains($0.position)
        }
        .filter("Use a position with column focus or column move") {
            $0.action.val == .focusPinned || [.focus, .move].contains($0.action.val) == !$0.position.isEmpty
        }
        .filter("The position must be left, right, first, last or a positive column number") {
            $0.action.val == .focusPinned || $0.position.isEmpty ||
                ["first", "last", "left", "right"].contains($0.position) || (Int($0.position) ?? 0) > 0
        }
}

private func parseColumnAction(i: PosArgParserInput) -> ParsedCliArgs<ColumnCmdArgs.Action> {
    .init(parseEnum(i.arg, ColumnCmdArgs.Action.self), advanceBy: 1)
}
