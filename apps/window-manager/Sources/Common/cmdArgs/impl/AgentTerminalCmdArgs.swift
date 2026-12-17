import Foundation

public struct AgentTerminalCmdArgs: CmdArgs {
    public enum Signal: String, Codable, Sendable {
        case needsInput = "needs-input"
        case done, failed, clear
    }

    public enum Tab: Equatable, Sendable {
        case index(Int)
        case session(UUID)

        static func parse(_ value: String) -> ResOrStr<Self> {
            if let number = Int(value), (1...9).contains(number) { return .success(.index(number - 1)) }
            if let id = UUID(uuidString: value) { return .success(.session(id)) }
            return .failure("Expected a tab number from 1 to 9 or a terminal session ID")
        }
    }

    public enum Action: Equatable, Sendable {
        case toggle, newTab, next, prev, select(Int), reloadConfig, rename, nextWaiting, status(Signal)
    }

    public var commonState: CmdArgsCommonState
    public var action: Action = .toggle
    public var tab: Tab?
    public var reportsStatus: Bool {
        if case .status = action { return true }
        return false
    }

    /// The caller can be a background hook. Never infer its tab from focus.
    public func reportingArguments(session: String?) -> [String] {
        guard reportsStatus, tab == nil, let session, let id = UUID(uuidString: session) else { return [] }
        return ["--tab", id.uuidString]
    }

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .agentTerminal,
        help: agent_terminal_help_generated,
        flags: ["--tab": singleValueSubArgParser(\.tab, "<tab>", Tab.parse)],
        posArgs: [ArgParser(\.action, parseTerminalAction)],
    )
}

func parseAgentTerminalCmdArgs(_ args: StrArrSlice) -> ParsedCmd<AgentTerminalCmdArgs> {
    parseSpecificCmdArgs(AgentTerminalCmdArgs(rawArgs: args), args)
        .filter("--tab is only available for agent-terminal status") { $0.tab == nil || $0.reportsStatus }
}

private func parseTerminalAction(i: PosArgParserInput) -> ParsedCliArgs<AgentTerminalCmdArgs.Action> {
    switch i.arg {
        case "next-waiting": return .succ(.nextWaiting, advanceBy: 1)
        case "status":
            guard let raw = i.getOrNil(relativeIndex: 1), let signal = AgentTerminalCmdArgs.Signal(rawValue: raw) else {
                return .fail("Expected status needs-input, done, failed or clear", advanceBy: 1)
            }
            return .succ(.status(signal), advanceBy: 2)
        case "rename": return .succ(.rename, advanceBy: 1)
        case "reload-config": return .succ(.reloadConfig, advanceBy: 1)
        case "new-tab": return .succ(.newTab, advanceBy: 1)
        case "next": return .succ(.next, advanceBy: 1)
        case "prev": return .succ(.prev, advanceBy: 1)
        default:
            if let number = Int(i.arg), (1...9).contains(number) {
                return .succ(.select(number - 1), advanceBy: 1)
            }
            return .fail("Expected new-tab, next, prev, next-waiting, status, rename, reload-config or a tab number from 1 to 9", advanceBy: 1)
    }
}
