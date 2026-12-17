public struct DeskCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .desk,
        help: desk_help_generated,
        flags: ["--json": trueBoolFlag(\.json), "--window-id": windowIdSubArgParser()],
        posArgs: [
            newMandatoryPosArgParser(\.action, parseDeskAction, placeholder: Action.unionLiteral),
            ArgParser(\.name, consumeStrCliArg),
        ],
    )
    public enum Action: String, CaseIterable, Sendable {
        case list, next, prev, select, bind, send
    }
    public var action: Lateinit<Action> = .uninitialized
    public var name = ""
    public var json = false
}

func parseDeskCmdArgs(_ args: StrArrSlice) -> ParsedCmd<DeskCmdArgs> {
    parseSpecificCmdArgs(DeskCmdArgs(rawArgs: args), args)
        .filter("Provide a desk name for select, bind or send only") { raw in
            [.select, .bind, .send].contains(raw.action.val) == !raw.name.isEmpty
        }
        .filter("--window-id is only available for desk send") { $0.windowId == nil || $0.action.val == .send }
        .filter("--json is only available for desk list") { !$0.json || $0.action.val == .list }
}

private func parseDeskAction(i: PosArgParserInput) -> ParsedCliArgs<DeskCmdArgs.Action> {
    .init(parseEnum(i.arg, DeskCmdArgs.Action.self), advanceBy: 1)
}
