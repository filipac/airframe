import Common
import Foundation

struct DeskCommand: Command {
    let args: DeskCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let state = DeskActions.state else { return .fail(io.err("Enable desks in the Airframe config first.")) }
        if args.action.val == .list {
            if args.json {
                guard let json = JSONEncoder.aeroSpaceDefault.encodeToString(state) else { return .fail }
                return .succ(io.out(json))
            }
            return .succ(io.out(state.names.map { ($0 == state.active ? "* " : "  ") + $0 }.joined(separator: "\n")))
        }
        let target: String
        switch args.action.val {
            case .next, .prev:
                guard let i = state.names.firstIndex(of: state.active), !state.names.isEmpty else { return .fail }
                let step = args.action.val == .next ? 1 : -1
                target = state.names[(i + state.names.count + step) % state.names.count]
            case .select, .bind, .send: target = args.name
            case .mode:
                let display = args.monitor?.resolve(io, sortedMonitors: globalSortedMonitorInfos).first
                if args.monitor != nil && display == nil { return .fail }
                guard DeskActions.setScreenMode(ScreenMode(rawValue: args.name), display: display,
                                                workspace: args.workspaceName?.raw, columns: args.columns) else {
                    return .fail(io.err("Wait for the desk switch to finish before changing screen mode."))
                }
                return .succ
            case .list: return .fail
        }
        if let message = await DeskActions.perform(args.action.val, name: target, windowId: args.windowId) { return .fail(io.err(message)) }
        return .succ
    }
}
