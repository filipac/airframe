import Common

struct CenterFocusCommand: Command {
    let args: CenterFocusCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        if args.toggle == .off || (args.toggle == .toggle && workspace.centerFocusedWindow != nil) {
            workspace.centerFocusTarget = nil
            return .succ
        }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        guard window.isConventionalWindow, window.lifeStatus.isInhabited, window.nodeWorkspace === workspace else {
            return .fail(io.err("Center Focus requires a tiled or floating window"))
        }
        if let mac = window as? MacWindow, !DeskActions.canPosition(mac) {
            return .fail(io.err("This window is on another macOS desktop"))
        }
        let tree = DeskTree.active
        let floatingFrame = window.isFloating ? try? await window.originalFloatingFrame(.nonCancellable) : nil
        guard tree === DeskTree.active, window.nodeWorkspace === workspace,
              window.isConventionalWindow, window.lifeStatus.isInhabited,
              !window.isFloating || floatingFrame != nil else {
            return .fail(io.err("Could not preserve the original window position"))
        }
        if window.isFloating, let mac = window as? MacWindow, !DeskActions.canPosition(mac) {
            return .fail(io.err("This window is on another macOS desktop"))
        }
        guard window.focusWindow() else { return .fail }
        if window.isFloating { window.preCenterFocusFrame = floatingFrame }
        for sibling in workspace.allLeafWindowsRecursive where sibling.isFullscreen {
            sibling.isFullscreen = false
        }
        window.markAsMostRecentChild()
        workspace.centerFocusTarget = window
        return .succ
    }
}
