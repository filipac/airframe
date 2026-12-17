import Common

/// Transfer the existing tree in one main-actor operation. Replaying a series of
/// move-node-to-workspace commands would destroy splits, ratios and focus order.
struct MoveWorkspaceCommand: Command {
    let args: MoveWorkspaceCmdArgs
    let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard DeskActions.canMoveLayout else {
            return .fail(io.err("Wait for the desktop transition to finish on a linked desktop."))
        }
        let sourceName = args.workspaceName?.raw ?? (env.windowId == nil ? env.workspaceName : nil)
        if let sourceName, DeskTree.active.workspaces[sourceName] == nil {
            return .fail(io.err("Unknown source workspace '\(sourceName)'"))
        }
        guard let source = args.resolveTargetOrReportError(env, io)?.workspace else { return .fail }
        let name = args.destination.val.raw
        guard name != source.name else { return .fail(io.err("Choose a different destination workspace")) }
        guard !source.isEffectivelyEmpty else { return .fail(io.err("Workspace '\(source.name)' is empty")) }

        let existing = DeskTree.active.workspaces[name]
        guard existing?.isEffectivelyEmpty != false else {
            return .fail(io.err("Workspace '\(name)' is occupied. Choose an empty workspace."))
        }

        let focus = globalFocus
        let destination = existing ?? Workspace.get(byName: name)
        // Keep configured monitor assignments. A new, unassigned workspace starts on the source display.
        if existing == nil, destination.forceAssignedMonitorInfo == nil,
           !source.workspaceMonitorInfo.bindWorkspace(destination) {
            return .fail(io.err("Cannot place '\(name)' on the source display"))
        }
        let sameDisplay = source.workspaceMonitorInfo.rect.topLeftCorner == destination.workspaceMonitorInfo.rect.topLeftCorner
        let reveal = source === focus.workspace || (source.isVisible && sameDisplay)
        if reveal, !destination.workspaceMonitorInfo.setVisibleWorkspace(destination) {
            return .fail(io.err("Cannot show '\(name)' on its assigned display"))
        }

        // Even a blank destination can have lazily-created, empty container objects.
        for child in destination.children { child.unbindFromParent() }
        let recent = Array(source._mruChildren)
        for child in source.children {
            child.bind(to: destination, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        for child in recent.reversed() { destination._mruChildren.pushOrRaise(child) }
        destination.zoomedGroupContainer = source.zoomedGroupContainer
        destination.scrollingAnchors = source.scrollingAnchors
        source.scrollingAnchors = [:]
        // Full width describes a particular column. The centering preference
        // and maximum count belong to the destination workspace.
        destination.scrollingFullWidthColumn = source.scrollingFullWidthColumn
        source.scrollingFullWidthColumn = nil
        destination.scrollingPin = source.scrollingPin
        source.scrollingPin = nil
        destination.centerFocusTarget = source.centerFocusTarget
        destination.scaleWeightsOnNextLayout = !sameDisplay || source.scaleWeightsOnNextLayout
        source.zoomedGroupContainer = nil
        source.centerFocusTarget = nil
        source.scaleWeightsOnNextLayout = false

        // Addressing a background workspace must not steal focus from another display.
        if focus.workspace === source, let window = focus.windowOrNil, window.nodeWorkspace === destination {
            _ = window.focusWindow()
        } else if focus.workspace === source || focus.workspace === destination {
            _ = destination.focusWorkspace()
        }
        return .succ
    }
}
