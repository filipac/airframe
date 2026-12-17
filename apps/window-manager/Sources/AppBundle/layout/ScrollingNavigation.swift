import AirframeProtocol
import AppKit
import Common

extension ScrollingViewport {
    var indicator: ScrollingIndicatorState? {
        guard let focusedWindow, !focusedWindow.isFullscreen,
              let focused = columnIndex(of: focusedWindow), geometry.range.contains(focused) else { return nil }
        let state = ScrollingIndicatorState(first: firstIndex, visible: visibleCount, total: columns.count, focused: focused)
        return state.overflows ? state : nil
    }

    /// The arrow and wheel actions reveal the adjacent hidden column. The
    /// individual marks can also focus a column that's already on screen.
    func destination(_ action: ScrollingIndicatorAction) -> Window? {
        guard let indicator, indicator.allows(action) else { return nil }
        let index = switch action {
            case .step(let delta): delta > 0 ? indicator.range.upperBound : indicator.first - 1
            case .select(let position): position
        }
        return columns[index].mostRecentLiveTilingWindow
    }
}

extension Workspace {
    /// AX focus reads can suspend between the gesture and the command.
    /// Ignore stale marks after reordering, a desk switch or a new projection.
    @MainActor func navigateScrolling(
        _ action: ScrollingIndicatorAction, from state: ScrollingIndicatorState, target: OpaqueWindowId,
    ) -> Bool {
        guard DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, DeskTree.active.workspaces[name] === self, isVisible,
              zoomedGroupScope == nil, centerFocusedWindow == nil, toLiveFocus().windowOrNil?.isFullscreen != true,
              let view = scrollingViewport, view.indicator == state,
              let window = view.destination(action), window.windowId == target, window.nodeWorkspace === self,
              DeskActions.canRestore(window) else { return false }
        return window.focusWindow()
    }
}

@MainActor
enum ScrollingIndicators {
    private static var visible: [Int: ScrollingIndicator] = [:]

    static func reset() {
        ScrollingWheelInput.reset()
        ScrollingTabPanels.reset()
        for panel in visible.values { panel.hide() }
        visible.removeAll()
    }

    /// Only the last completed layout owns the overlays. Each display has an
    /// independent bar and retains its own input state across ordinary refreshes.
    static func update(_ projections: [Workspace: WorkspaceProjection]) {
        guard !isUnitTest, !serverArgs.isReadOnly, LocalClient.fixtureID == nil else { return }
        guard !DeskActions.suspended, TrayMenuModel.shared.isEnabled else { reset(); return }
        ScrollingWheelInput.update(projections)
        ScrollingTabPanels.update(projections)
        var keep = Set<Int>()
        for (workspace, projection) in projections {
            guard let view = projection.scrolling, let state = view.indicator,
                  workspace.toLiveFocus().windowOrNil?.isFullscreen != true else { continue }
            let display = workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId - 1
            let screens = NSScreen.screens
            guard screens.indices.contains(display) else { continue }
            keep.insert(display)
            let panel = visible[display] ?? ScrollingIndicator()
            visible[display] = panel
            panel.update(state, in: screens[display].visibleFrame, viewport: view, workspace: workspace) { [weak workspace] action in
                guard let workspace, let current = workspace.scrollingViewport, current.indicator == state,
                      let target = current.destination(action)?.windowId else { return }
                Task.startUnstructured { @MainActor in
                    guard let token = RunSessionGuard.isServerEnabled else { return }
                    try await runLightSession(.menuBarButton, token) {
                        guard DeskTree.active.workspaces[workspace.name] === workspace, workspace.isVisible,
                              workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId == display + 1 else { return }
                        _ = workspace.navigateScrolling(action, from: state, target: target)
                    }
                }
            }
        }
        for display in visible.keys where !keep.contains(display) {
            visible.removeValue(forKey: display)?.hide()
        }
    }
}
