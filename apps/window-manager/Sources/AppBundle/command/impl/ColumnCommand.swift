import Common

struct ColumnCommand: Command {
    let args: ColumnCmdArgs
    var shouldResetClosedWindowsCache: Bool {
        [.move, .stackLeft, .stackRight, .tabLeft, .tabRight, .popLeft, .popRight].contains(args.action.val)
    }

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        guard DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, workspace.isVisible,
              let window = target.windowOrNil, !window.isFloating, !window.isFullscreen,
              !workspace.isGroupZoomed, workspace.centerFocusedWindow == nil,
              window === globalFocus.windowOrNil else {
            return .fail(io.err("Focus a tile and leave zoom or full screen first."))
        }
        let action = args.action.val
        if !workspace.scrollingEnabled {
            if action == .move, ["left", "right"].contains(args.position) {
                guard let group = TiledTabActions(window), group.moveGroup(args.position == "left" ? .left : .right) else {
                    return .fail(io.err("Focus a tab group with a neighboring tile in that direction."))
                }
                return .succ
            }
            guard [.tabs, .tabLeft, .tabRight, .popLeft, .popRight].contains(action) else {
                return .fail(io.err("Choose Scrolling for this workspace first."))
            }
            guard let group = TiledTabActions(window), group.perform(action) else {
                return .fail(io.err("Choose a group of windows or an adjacent tile. Pop out is available inside tabs."))
            }
            return .succ
        }
        guard let viewport = ScrollingViewport(workspace, focused: window) else { return .fail }
        let isPinned = viewport.isPinned(window)
        let index = viewport.columnIndex(of: window)
        guard isPinned || index != nil else { return .fail(io.err("Choose a visible column.")) }
        let column = index.map { viewport.columns[$0] } ?? viewport.pin?.branch
        guard let column else { return .fail }
        switch action {
            case .focusPinned:
                workspace.pinFocusOverride = args.position == "config" ? nil : args.position == "include"
            case .tabs:
                guard let group = column as? TilingContainer, WindowTabs.members(of: group) != nil else {
                    return .fail(io.err("Stack two windows first or choose Tab with left or right."))
                }
                group.setTabPresentation(!group.isTabbed)
            case .stackLeft, .stackRight, .tabLeft, .tabRight:
                let right = action == .stackRight || action == .tabRight
                guard let index, viewport.stack(window, at: index + (right ? 1 : -1),
                                                asTabs: action == .tabLeft || action == .tabRight) else {
                    return .fail(io.err("Choose an adjacent unpinned column with a simple stack."))
                }
            case .popLeft, .popRight:
                guard viewport.pop(window, right: action == .popRight) else {
                    return .fail(io.err("Choose a window in an unpinned stack."))
                }
            case .balance:
                guard viewport.balanceStack(column) else { return .fail(io.err("Choose a vertical tile stack first.")) }
            case .focus, .move:
                guard let destination = viewport.position(args.position, from: index) else {
                    return .fail(io.err("No moving column at this position."))
                }
                if action == .focus {
                    guard let next = viewport.columns[destination].mostRecentLiveTilingWindow, DeskActions.canRestore(next)
                    else { return .fail(io.err("This column is unavailable.")) }
                    return .from(bool: next.focusWindow())
                }
                guard let index, viewport.moveColumn(from: index, to: destination) else {
                    return .fail(io.err("Choose an unpinned column to move."))
                }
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
            case .icons:
                workspace.scrollingOverrides.icons = !workspace.showColumnIcons
            case .focusBorder:
                workspace.scrollingOverrides.focusBorder = !workspace.showFocusBorder
            case .dimInactive:
                let amount = config.desks.scrolling.dim ?? 0
                workspace.scrollingOverrides.dim = workspace.dimPercent > 0 ? 0 : (amount > 0 ? amount : 22)
            case .wrapOptionScroll:
                workspace.scrollingOverrides.wrapOptionScroll = !workspace.wrapOptionScroll
            case .fixedWidths:
                workspace.scrollingOverrides.fixedWidths = !workspace.fixedColumnWidths
            case .resetOptions:
                workspace.resetScrollingOptions()
            case .centerOnce:
                guard !isPinned else { return .fail(io.err("Choose a moving column to center.")) }
                workspace.scrollingCenterOnce = column
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
            case .centerOverflow:
                workspace.scrollingCenterOnce = nil
                workspace.scrollingOverrides.center = workspace.columnCenter == .overflow ? .never : .overflow
            case .center:
                workspace.scrollingCenterOnce = nil
                workspace.scrollingCentered.toggle()
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
            case .fullWidth:
                guard !isPinned else { return .fail(io.err("Unpin this column to expand it.")) }
                // Keep both the manual and automatic widths intact underneath.
                workspace.scrollingFullWidthColumn = workspace.scrollingFullWidthColumn === column ? nil : column
            case .cycleWidth, .resetWidth:
                if workspace.scrollingFullWidthColumn === column { workspace.scrollingFullWidthColumn = nil }
                let steps = config.desks.widthPresets.map(ScrollingOptions.fraction).filter { !isPinned || $0 <= 2.0 / 3 }
                func next(_ width: Double) -> Double? {
                    action == .resetWidth ? nil : steps.first { $0 > width + 0.0001 } ?? steps.first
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
