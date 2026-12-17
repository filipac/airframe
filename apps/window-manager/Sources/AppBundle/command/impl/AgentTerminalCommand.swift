import Common

struct AgentTerminalCommand: Command {
    let args: AgentTerminalCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard !isUnitTest, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
              TrayMenuModel.shared.isEnabled, !DeskActions.suspended else {
            return .fail(io.err("Agent Terminal requires an active Airframe desktop."))
        }
        let issue: String?
        if case .status(let signal) = args.action {
            issue = AgentTerminal.shared.report(signal, tab: args.tab)
        } else {
            issue = await AgentTerminal.shared.toggle(args.action)
        }
        guard let issue else { return .succ }
        if case .hotkeyBinding = refreshSessionEvent {
            ConfigReloadHUD.shared.show(title: "Agent Terminal", details: [issue], isError: true)
        }
        return .fail(io.err(issue))
    }
}
