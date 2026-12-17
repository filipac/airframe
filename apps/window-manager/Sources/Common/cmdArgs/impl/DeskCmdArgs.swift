public struct DeskCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .desk,
        help: desk_help_generated,
        flags: ["--json": trueBoolFlag(\.json), "--window-id": windowIdSubArgParser(), "--monitor": ArgParser(\.monitor, parseDeskMonitor),
                "--workspace": workspaceSubArgParser(), "--columns": ArgParser(\.columns, parseColumnCount)],
        posArgs: [
            newMandatoryPosArgParser(\.action, parseDeskAction, placeholder: Action.unionLiteral),
            ArgParser(\.name, consumeStrCliArg),
        ],
    )
    public enum Action: String, CaseIterable, Sendable {
        case list, next, prev, select, bind, send, mode
    }
    public var action: Lateinit<Action> = .uninitialized
    public var name = ""
    public var monitor: MonitorId?
    public var columns: Int?
    public var json = false
}

func parseDeskCmdArgs(_ args: StrArrSlice) -> ParsedCmd<DeskCmdArgs> {
    parseSpecificCmdArgs(DeskCmdArgs(rawArgs: args), args)
        .filter("Provide a desk name for select, bind or send, or a screen mode for mode") { raw in
            [.select, .bind, .send, .mode].contains(raw.action.val) == !raw.name.isEmpty
        }
        .filter("Use desk mode tiling, scrolling or config") { $0.action.val != .mode || ["tiling", "scrolling", "config"].contains($0.name) }
        .filter("--monitor is only available for desk mode") { $0.monitor == nil || $0.action.val == .mode }
        .filter("--workspace is only available for desk mode") { $0.workspaceName == nil || $0.action.val == .mode }
        .filter("Choose --workspace or --monitor") { $0.workspaceName == nil || $0.monitor == nil }
        .filter("--columns requires desk mode scrolling --workspace <workspace>") {
            $0.columns == nil || ($0.action.val == .mode && $0.name == "scrolling" && $0.workspaceName != nil)
        }
        .filter("--window-id is only available for desk send") { $0.windowId == nil || $0.action.val == .send }
        .filter("--json is only available for desk list") { !$0.json || $0.action.val == .list }
}

private func parseColumnCount(_ input: SubArgParserInput) -> ParsedCliArgs<Int?> {
    guard let arg = input.argOrNil, let count = Int(arg), (1...5).contains(count) else {
        return .fail("Expected a visible column count from 1 to 5", advanceBy: 1)
    }
    return .succ(count, advanceBy: 1)
}

private func parseDeskMonitor(_ input: SubArgParserInput) -> ParsedCliArgs<MonitorId?> {
    if input.argOrNil == "focused" { return .succ(.focused, advanceBy: 1) }
    if input.argOrNil == "mouse" { return .succ(.mouse, advanceBy: 1) }
    guard let arg = input.argOrNil, let index = Int(arg), index > 0 else {
        return .fail("Expected a positive monitor ID, focused or mouse", advanceBy: 1)
    }
    return .succ(.index(index - 1), advanceBy: 1)
}

private func parseDeskAction(i: PosArgParserInput) -> ParsedCliArgs<DeskCmdArgs.Action> {
    .init(parseEnum(i.arg, DeskCmdArgs.Action.self), advanceBy: 1)
}
