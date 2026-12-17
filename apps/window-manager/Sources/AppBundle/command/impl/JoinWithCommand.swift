import AppKit
import Common

struct JoinWithCommand: Command {
    let args: JoinWithCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        guard let (parent, _, neighborIndex) = currentWindow.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) else {
            return .fail(io.err("No windows in the specified direction"))
        }
        target.workspace.endZoomIfEditingOutsideGroup(parent)
        let joinWithTarget = parent.children[neighborIndex]
        if currentWindow.returningTabIndex(with: joinWithTarget) != nil {
            return .from(bool: target.workspace.joinWindow(currentWindow, with: joinWithTarget, in: parent, asTabs: true))
        }
        let prevBinding = joinWithTarget.unbindFromParent()
        let newParent = TilingContainer(
            parent: parent,
            adaptiveWeight: prevBinding.adaptiveWeight,
            parent.orientation.opposite,
            .tiles,
            index: prevBinding.index,
        )

        joinWithTarget.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: 0)
        currentWindow.moveToGroup(newParent, index: direction.isPositive ? 0 : INDEX_BIND_LAST)
        return .succ
    }
}
