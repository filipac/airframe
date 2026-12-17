public struct FocusGroupCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .focusGroup,
        help: focus_group_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [newMandatoryPosArgParser(\.direction, parseGroupDirection, placeholder: NextPrev.unionLiteral)],
    )

    public var direction: Lateinit<NextPrev> = .uninitialized
}

func parseFocusGroupCmdArgs(_ args: StrArrSlice) -> ParsedCmd<FocusGroupCmdArgs> {
    parseSpecificCmdArgs(FocusGroupCmdArgs(rawArgs: args), args)
}

private func parseGroupDirection(i: PosArgParserInput) -> ParsedCliArgs<NextPrev> {
    guard let direction = NextPrev(rawValue: i.arg) else {
        return .fail("Can't parse '\(i.arg)'. Possible values: next|prev", advanceBy: 1)
    }
    return .succ(direction, advanceBy: 1)
}
