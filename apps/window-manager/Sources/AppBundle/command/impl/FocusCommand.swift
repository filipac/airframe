import AppKit
import Common

struct FocusCommand: Command {
    let args: FocusCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if let window = target.windowOrNil, await shouldFailBecauseFullscreen_nonCancellable(
            window: window,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        // todo bug: floating windows break mru
        let zoom = target.workspace.zoomedGroupScope
        // Temporary tile bindings for floating panels would change the split and its MRU order.
        let includeFloating = args.floatingAsTiling && zoom == nil && target.workspace.centerFocusedWindow == nil
        let floatingWindows = includeFloating ? await makeFloatingWindowsSeenAsTiling(workspace: target.workspace) : []
        defer {
            if includeFloating {
                restoreFloatingWindows(floatingWindows: floatingWindows, workspace: target.workspace)
            }
        }

        switch args.target {
            case .direction(let direction):
                let window = target.windowOrNil
                if zoom == nil, let window, !window.isFloating, let view = target.workspace.scrollingViewport {
                    let wrap = args.boundariesAction == .wrapAroundTheWorkspace
                    if direction.orientation == .h, view.pin != nil {
                        if let neighbor = view.horizontalDestination(from: window, right: direction.isPositive, wrap: wrap) {
                            return .from(bool: neighbor.focusWindow())
                        }
                        return hitWorkspaceBoundaries(target, io, args, direction)
                    }
                    // A tabbed accordion may be horizontal underneath. Expose
                    // the same H/L columns and J/K tabs for either orientation.
                    if let tabs = view.tabs.first(where: { $0.group === window.parent }) {
                        let step = direction.isPositive ? 1 : -1
                        if direction.orientation == .v, let i = tabs.windows.firstIndex(of: window) {
                            let n = tabs.windows.count
                            if wrap || tabs.windows.indices.contains(i + step) {
                                return .from(bool: tabs.windows[(i + step + n) % n].focusWindow())
                            }
                        } else if let i = view.columnIndex(of: window) {
                            let n = view.columns.count
                            if wrap || view.columns.indices.contains(i + step),
                               let next = view.columns[(i + step + n) % n].mostRecentLiveTilingWindow {
                                return .from(bool: next.focusWindow())
                            }
                        }
                        return hitWorkspaceBoundaries(target, io, args, direction)
                    }
                }
                // In a tiled workspace, enter and leave a tab group as a
                // single tile. Its underlying orientation is retained for
                // toggling back and does not determine the tab keys.
                var origin: TreeNode? = window
                if zoom == nil, let window, let tabs = (window.parent as? TilingContainer)?.visibleTabs {
                    if direction.orientation == .v, let index = tabs.windows.firstIndex(of: window) {
                        let next = index + (direction.isPositive ? 1 : -1)
                        if tabs.windows.indices.contains(next) || args.boundariesAction == .wrapAroundTheWorkspace {
                            let count = tabs.windows.count
                            return .from(bool: tabs.windows[(next + count) % count].focusWindow())
                        }
                    }
                    origin = tabs.group
                }
                if let (parent, _, neighborIndex) = origin?.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) {
                    let neighbor = parent.children[neighborIndex]
                    let columnStep = parent.isRootContainer && parent.orientation == .h &&
                        parent.layout == .tiles && target.workspace.scrollingEnabled
                    let windowToFocus = parent === zoom?.container || columnStep
                        ? neighbor.mostRecentLiveTilingWindow
                        : neighbor.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)
                    guard let windowToFocus else { return .fail(io.err(bugPrompt())) }
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return hitWorkspaceBoundaries(target, io, args, direction)
                }
            case .windowId(let windowId):
                if let windowToFocus = Window.get(byId: windowId) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with ID \(windowId)"))
                }
            case .dfsIndex(let dfsIndex):
                if let windowToFocus = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.getOrNil(atIndex: Int(dfsIndex)) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with DFS index \(dfsIndex)"))
                }
            case .dfsRelative(let nextPrev):
                let windows = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    switch args.boundariesAction {
                        case .stop: return .succ
                        case .fail: return .fail
                        case .wrapAroundTheWorkspace: targetIndex = (targetIndex + windows.count) % windows.count
                        case .wrapAroundAllMonitors: return .fail(io.err(bugPrompt("Must be discarded by args parser")))
                    }
                }
                return .from(bool: windows[targetIndex].focusWindow())
        }
    }
}

@MainActor private func hitWorkspaceBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            return switch args.boundariesAction {
                case .stop: .succ
                case .fail: .fail
                case .wrapAroundTheWorkspace: wrapAroundTheWorkspace(target, io, direction)
                case .wrapAroundAllMonitors: .fail(io.err("Must be discarded by args parser"))
            }
        case .allMonitorsOuterFrame:
            let currentMonitor = target.workspace.workspaceMonitorInfo
            guard let (monitors, index) = currentMonitor.findRelativeMonitor(inDirection: direction) else {
                return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
            }

            if let targetMonitor = monitors.getOrNil(atIndex: index) {
                return .from(bool: targetMonitor.visibleWorkspace.focusWorkspace())
            } else {
                guard let wrapped = monitors.get(wrappingIndex: index) else { return .fail(io.err(bugPrompt("\(index) \(monitors)"))) }
                return hitAllMonitorsOuterFrameBoundaries(target, io, args, direction, wrapped)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
    _ wrappedMonitor: MonitorInfo,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop:
            return .succ
        case .fail:
            return .fail
        case .wrapAroundTheWorkspace:
            return wrapAroundTheWorkspace(target, io, direction)
        case .wrapAroundAllMonitors:
            wrappedMonitor.visibleWorkspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)?.markAsMostRecentChild()
            return .from(bool: wrappedMonitor.visibleWorkspace.focusWorkspace())
    }
}

@MainActor private func wrapAroundTheWorkspace(_ target: LiveFocus, _ io: CmdIo, _ direction: CardinalDirection) -> BinaryExitCode {
    let columns = target.workspace.scrollingEnabled && target.workspace.rootTilingContainer.orientation == .h &&
        target.workspace.rootTilingContainer.layout == .tiles ? target.workspace.groupScope : nil
    if let zoom = target.workspace.zoomedGroupScope ?? columns {
        let destination: Window?
        if direction.orientation == zoom.container.orientation {
            destination = zoom.recentWindow(at: direction.isPositive ? 0 : zoom.branches.count - 1)
        } else {
            destination = zoom.activeBranch.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)
        }
        guard let destination else { return .fail(io.err(noWindowIsFocused)) }
        return .from(bool: destination.focusWindow())
    }
    guard let windowToFocus = target.workspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) else {
        return .fail(io.err(noWindowIsFocused))
    }
    return .from(bool: windowToFocus.focusWindow())
}

@MainActor private func makeFloatingWindowsSeenAsTiling(workspace: Workspace) async -> [FloatingWindowData] {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    var _floatingWindows: [FloatingWindowData] = []
    for window in workspace.floatingWindows {
        // todo bug: we shouldn't access ax api here. What if the window was moved but it wasn't committed to ax yet?
        guard let center = try? await window.getCenter(.nonCancellable) else { continue }

        let tilingParent: TilingContainer
        let index: Int
        if let target = center.coerce(in: workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)?
            .findWindowRecursively(in: workspace.rootTilingContainer, virtual: true, fullscreenCoversAll: false)
        {
            guard let targetCenter = try? await target.getCenter(.nonCancellable) else { continue }
            guard let _tilingParent = target.parent as? TilingContainer else { continue }
            tilingParent = _tilingParent
            index = switch tilingParent.layout {
                case .tiles:
                    center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                        ? target.ownIndex(in: .all).orDie() + 1
                        : target.ownIndex(in: .all).orDie()
                case .accordion:
                    center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                        ? tilingParent.children.count
                        : 0
            }
        } else {
            index = 0
            tilingParent = workspace.rootTilingContainer
        }

        let data = window.unbindFromParent()
        let floatingWindowData = FloatingWindowData(
            window: window,
            center: center,
            tilingParent: tilingParent,
            adaptiveWeight: data.adaptiveWeight,
            index: index,
        )
        _floatingWindows.append(floatingWindowData)
    }
    let floatingWindows: [FloatingWindowData] = _floatingWindows.sortedBy { $0.center.getProjection($0.tilingParent.orientation) }.reversed()

    for floating in floatingWindows { // Make floating windows be seen as tiling
        floating.window.bind(to: floating.tilingParent, adaptiveWeight: 1, index: floating.index)
    }
    return floatingWindows
}

@MainActor private func restoreFloatingWindows(floatingWindows: [FloatingWindowData], workspace: Workspace) {
    let mruBefore = workspace.mostRecentWindowRecursive
    defer {
        mruBefore?.markAsMostRecentChild()
    }
    for floating in floatingWindows {
        floating.window.bind(to: workspace.floatingWindowsContainer, adaptiveWeight: floating.adaptiveWeight, index: INDEX_BIND_LAST)
    }
}

private struct FloatingWindowData {
    let window: Window
    let center: Point

    let tilingParent: TilingContainer
    let adaptiveWeight: CGFloat
    let index: Int
}

extension TreeNode {
    @MainActor func findInhabitedLeafWindowRecursive(snappedTo direction: CardinalDirection) -> Window? {
        switch nodeCases {
            case .workspace(let workspace):
                return workspace.rootTilingContainer.findInhabitedLeafWindowRecursive(snappedTo: direction)
            case .window(let window):
                return window.lifeStatus.isInhabited ? window : nil
            case .tilingContainer(let container):
                if let tabs = container.visibleTabs { return tabs.selected }
                if direction.orientation == container.orientation {
                    return (direction.isPositive ? container.inhabitedChildren.last : container.inhabitedChildren.first)?
                        .findInhabitedLeafWindowRecursive(snappedTo: direction)
                } else {
                    return container.mostRecentInhabitedChild?.findInhabitedLeafWindowRecursive(snappedTo: direction)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer,
                 .monitor, .workspacesContainer,
                 .floatingWindowsContainer:
                die("Impossible")
        }
    }
}
