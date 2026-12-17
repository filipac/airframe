public struct AgentTerminalCmdArgs: CmdArgs {
    public enum Action: Equatable, Sendable {
        case toggle, newTab, next, prev, select(Int), reloadConfig, rename
    }

    public var commonState: CmdArgsCommonState
    public var action: Action = .toggle

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .agentTerminal,
        help: agent_terminal_help_generated,
        flags: [:],
        posArgs: [ArgParser(\.action, parseTerminalAction)],
    )
}

private func parseTerminalAction(i: PosArgParserInput) -> ParsedCliArgs<AgentTerminalCmdArgs.Action> {
    switch i.arg {
        case "rename": return .succ(.rename, advanceBy: 1)
        case "reload-config": return .succ(.reloadConfig, advanceBy: 1)
        case "new-tab": return .succ(.newTab, advanceBy: 1)
        case "next": return .succ(.next, advanceBy: 1)
        case "prev": return .succ(.prev, advanceBy: 1)
        default:
            if let number = Int(i.arg), (1...9).contains(number) {
                return .succ(.select(number - 1), advanceBy: 1)
            }
            return .fail("Expected new-tab, next, prev, rename, reload-config or a tab number from 1 to 9", advanceBy: 1)
    }
}
