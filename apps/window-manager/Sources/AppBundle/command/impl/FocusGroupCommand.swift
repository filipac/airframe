import Common

struct FocusGroupCommand: Command {
    let args: FocusGroupCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if let view = target.workspace.scrollingViewport, let pin = view.pin, let window = target.windowOrNil,
           target.workspace.zoomedGroupScope == nil, !window.isFloating {
            let order = pin.edge == .left ? [pin.branch] + view.columns : view.columns + [pin.branch]
            if let current = window.childBelow(view.root), let index = order.firstIndex(of: current) {
                let step = args.direction.val == .next ? 1 : -1
                let next = order[(index + step + order.count) % order.count]
                return .from(bool: next.mostRecentLiveTilingWindow?.focusWindow() == true)
            }
        }
        guard let scope = target.workspace.groupScope, scope.branches.count > 1 else { return .succ }
        let origin = target.windowOrNil.flatMap { scope.branchIndex(of: $0) } ?? scope.activeIndex
        let step = args.direction.val == .next ? 1 : -1
        let index = (origin + step + scope.branches.count) % scope.branches.count
        guard let window = scope.recentWindow(at: index) else { return .fail(io.err(noWindowIsFocused)) }
        return .from(bool: window.focusWindow())
    }
}
