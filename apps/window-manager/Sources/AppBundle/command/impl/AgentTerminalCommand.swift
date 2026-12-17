import Common

struct AgentTerminalCommand: Command {
    let args: AgentTerminalCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard !isUnitTest, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
              TrayMenuModel.shared.isEnabled, !DeskActions.suspended else {
            return .fail(io.err("Agent Terminal requires an active Airframe desktop."))
        }
        guard let issue = await AgentTerminal.shared.toggle(args.action) else { return .succ }
        if case .hotkeyBinding = refreshSessionEvent {
            ConfigReloadHUD.shared.show(title: "Agent Terminal", details: [issue], isError: true)
        }
        return .fail(io.err(issue))
    }
}
