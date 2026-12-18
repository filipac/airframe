import Common

struct DebugLayoutCommand: Command {
    let args: DebugLayoutCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let overlay = LayoutDebugOverlay.shared
        overlay.isEnabled = switch args.toggle {
            case .on: true
            case .off: false
            case .toggle: !overlay.isEnabled
        }
        return .succ
    }
}
