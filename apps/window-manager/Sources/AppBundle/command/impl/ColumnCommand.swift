import Common

struct ColumnCommand: Command {
    let args: ColumnCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        guard workspace.scrollingEnabled else {
            return .fail(io.err("Choose Scrolling for this workspace first."))
        }
        guard DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, workspace.isVisible,
              let window = target.windowOrNil, !window.isFloating, !window.isFullscreen,
              !workspace.isGroupZoomed, workspace.centerFocusedWindow == nil,
              let viewport = ScrollingViewport(workspace, focused: window),
              window === globalFocus.windowOrNil else {
            return .fail(io.err("Focus a tiled column and leave zoom or full screen first."))
        }
        let action = args.action.val
        let isPinned = viewport.isPinned(window)
        let index = viewport.columnIndex(of: window)
        guard isPinned || index != nil else { return .fail(io.err("Choose a visible column.")) }
        let column = index.map { viewport.columns[$0] } ?? viewport.pin?.branch
        guard let column else { return .fail }
        switch action {
            case .pinLeft, .pinRight:
                let edge: ScrollingPin.Edge = action == .pinLeft ? .left : .right
                if isPinned, viewport.pin?.edge == edge {
                    workspace.scrollingPin = nil
                    return .succ
                }
                guard viewport.isSplit, viewport.capacity > 1, viewport.columns.count > 1 || viewport.pin != nil else {
                    return .fail(io.err("Pinning needs at least two columns and a maximum of two or more."))
                }
                let previous = workspace.scrollingPin
                workspace.scrollingPin = ScrollingPin(branch: column, edge: edge, fraction: isPinned ? previous?.fraction : nil)
                guard workspace.scrollingViewport?.pin != nil else {
                    workspace.scrollingPin = previous
                    return .fail(io.err("This display is too narrow for a pinned column."))
                }
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
            case .unpin:
                workspace.scrollingPin = nil
            case .center:
                workspace.scrollingCentered.toggle()
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
            case .fullWidth:
                guard !isPinned else { return .fail(io.err("Unpin this column to expand it.")) }
                // Keep both the manual and automatic widths intact underneath.
                workspace.scrollingFullWidthColumn = workspace.scrollingFullWidthColumn === column ? nil : column
            case .cycleWidth, .resetWidth:
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
                let steps = [1.0 / 3, 0.5, 2.0 / 3]
                func next(_ width: Double) -> Double? {
                    action == .resetWidth ? nil : steps.first { $0 > width + 0.0001 } ?? steps[0]
                }
                if let index {
                    column.scrollingFraction = next(viewport.preferredWidths[index])
                } else if let pin = viewport.pin {
                    workspace.scrollingPin?.fraction = next(pin.fraction)
                    if action == .resetWidth { column.scrollingFraction = nil }
                }
        }
        return .succ
    }
}
