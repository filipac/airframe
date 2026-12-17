import Common

struct GroupZoomCommand: Command {
    let args: GroupZoomCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        if args.toggle == .off || (args.toggle == .toggle && workspace.isGroupZoomed) {
            workspace.centerFocusTarget = nil
            workspace.zoomedGroupContainer = nil
            return .succ
        }
        guard let scope = workspace.groupScope, scope.branches.count > 1 else { return .succ }
        guard let window = target.windowOrNil, window.lifeStatus.isInhabited, scope.branchIndex(of: window) != nil else {
            return .fail(io.err("Group Zoom requires a tiled window"))
        }
        guard window.focusWindow() else { return .fail }
        for tiled in workspace.rootTilingContainer.allLeafWindowsRecursive where tiled.isFullscreen {
            tiled.isFullscreen = false
        }
        window.markAsMostRecentChild()
        workspace.centerFocusTarget = nil
        workspace.zoomedGroupContainer = scope.container
        return .succ
    }
}
