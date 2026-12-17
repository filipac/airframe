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
              let index = viewport.columnIndex(of: window), window === globalFocus.windowOrNil else {
            return .fail(io.err("Focus a tiled column and leave zoom or full screen first."))
        }
        let column = viewport.columns[index]
        switch args.action.val {
            case .center:
                workspace.scrollingCentered.toggle()
                if viewport.fullWidthIndex == index { workspace.scrollingFullWidthColumn = nil }
            case .fullWidth:
                // Keep both the manual and automatic widths intact underneath.
                workspace.scrollingFullWidthColumn = viewport.fullWidthIndex == index ? nil : column
            case .cycleWidth:
                let width = viewport.preferredWidths[index]
                let steps = [1.0 / 3, 0.5, 2.0 / 3]
                if viewport.fullWidthIndex == index { workspace.scrollingFullWidthColumn = nil }
                column.scrollingFraction = steps.first { $0 > width + 0.0001 } ?? steps[0]
            case .resetWidth:
                if viewport.fullWidthIndex == index { workspace.scrollingFullWidthColumn = nil }
                column.scrollingFraction = nil
        }
        return .succ
    }
}
