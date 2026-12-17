import Common

struct FocusGroupCommand: Command {
    let args: FocusGroupCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let scope = target.workspace.groupScope, scope.branches.count > 1 else { return .succ }
        let origin = target.windowOrNil.flatMap { scope.branchIndex(of: $0) } ?? scope.activeIndex
        let step = args.direction.val == .next ? 1 : -1
        let index = (origin + step + scope.branches.count) % scope.branches.count
        guard let window = scope.recentWindow(at: index) else { return .fail(io.err(noWindowIsFocused)) }
        return .from(bool: window.focusWindow())
    }
}
