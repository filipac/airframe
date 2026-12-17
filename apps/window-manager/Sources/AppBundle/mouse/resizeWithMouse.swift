import AppKit
import Common

@MainActor
private var resizeWithMouseTask: Task<(), any Error>? = nil

func resizedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let nativeWindowId = ax.containingNativeWindowId()
    let pid = ax.pid
    Task.startUnstructured { @MainActor in
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        guard let nativeWindowId,
              let pid,
              let window = Window.get(byNativeId: nativeWindowId, pid: pid) else {
            scheduleCancellableCompleteRefreshSession(.ax(notif))
            return
        }
        if let mac = window as? MacWindow, mac.macApp.geometryChanged(mac.windowId, dragging: isLeftMouseButtonDown) { return }
        guard try await isManipulatedWithMouse(window) else {
            scheduleCancellableCompleteRefreshSession(.ax(notif))
            return
        }
        resizeWithMouseTask?.cancel()
        resizeWithMouseTask = Task.startUnstructured {
            try checkCancellation()
            try await runLightSession(.ax(notif), token) {
                try await resizeWithMouse(window)
            }
        }
    }
}

@MainActor
func resetManipulatedWithMouseIfPossible() async throws {
    if currentlyManipulatedWithMouseWindowId != nil {
        currentlyManipulatedWithMouseWindowId = nil
        for workspace in Workspace.all {
            workspace.resetResizeWeightBeforeResizeRecursive()
        }
        scheduleCancellableCompleteRefreshSession(.resetManipulatedWithMouse, optimisticallyPreLayoutWorkspaces: true)
    }
}

private let adaptiveWeightBeforeResizeWithMouseKey = TreeNodeUserDataKey<CGFloat>(key: "adaptiveWeightBeforeResizeWithMouseKey")
private let scrollingWidthBeforeResizeKey = TreeNodeUserDataKey<CGFloat>(key: "scrollingWidthBeforeResize")

@MainActor
func resizeWithMouse(_ window: Window) async throws {
    resetClosedWindowsCache()
    switch window.windowParentCases {
        case nil: return
        case .floatingWindowsContainer, .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
             .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
            return // Nothing to do for floating, or unconventional windows
        case .tilingContainer:
            guard let rect = try await window.getAxRect(.cancellable) else { return }
            guard let lastAppliedLayoutRect = window.lastAppliedLayoutPhysicalRect else { return }
            let tile: TreeNode = (window.parent as? TilingContainer)?.visibleTabs?.group ?? window
            let (lParent, lOwnIndex, _) = tile.closestParent(hasInhabitedChildrenInDirection: .left, withLayout: .tiles) ?? (nil, nil, nil)
            let (dParent, dOwnIndex, _) = tile.closestParent(hasInhabitedChildrenInDirection: .down, withLayout: .tiles) ?? (nil, nil, nil)
            let (uParent, uOwnIndex, _) = tile.closestParent(hasInhabitedChildrenInDirection: .up, withLayout: .tiles) ?? (nil, nil, nil)
            let (rParent, rOwnIndex, _) = tile.closestParent(hasInhabitedChildrenInDirection: .right, withLayout: .tiles) ?? (nil, nil, nil)
            let table: [(CGFloat, TilingContainer?, Int?, Int?)] = [
                (lastAppliedLayoutRect.minX - rect.minX, lParent, 0,                        lOwnIndex),               // Horizontal, to the left of the window
                (rect.maxY - lastAppliedLayoutRect.maxY, dParent, dOwnIndex.map { $0 + 1 }, dParent?.children.count), // Vertical, to the down of the window
                (lastAppliedLayoutRect.minY - rect.minY, uParent, 0,                        uOwnIndex),               // Vertical, to the up of the window
                (rect.maxX - lastAppliedLayoutRect.maxX, rParent, rOwnIndex.map { $0 + 1 }, rParent?.children.count), // Horizontal, to the right of the window
            ]
            let zoom = window.nodeWorkspace?.zoomedGroupScope
            let viewport = zoom == nil ? window.nodeWorkspace?.scrollingViewport : nil
            let projected = zoom != nil || viewport != nil
            if let viewport, let width = viewport.width(of: window),
               abs(rect.width - lastAppliedLayoutRect.width) >= 1 {
                // One point can decide whether a neighboring column fits.
                let left = abs(rect.minX - lastAppliedLayoutRect.minX) >= 1
                let divider = left ? lParent : rParent
                if divider == nil || divider === viewport.root && viewport.isSplit {
                    let initial = window.getUserData(key: scrollingWidthBeforeResizeKey)
                        ?? width.also { window.putUserData(key: scrollingWidthBeforeResizeKey, data: $0) }
                    viewport.setWidth(initial + rect.width - lastAppliedLayoutRect.width, of: window)
                }
            }
            for (diff, parent, startIndex, untilIndex) in table {
                if let parent, let startIndex, let untilIndex, untilIndex - startIndex > 0 && abs(diff) > 5 { // 5 pixels should be enough to fight with accumulated floating precision error
                    // The edge of the display is not a divider between the projected and parked groups.
                    if let zoom, parent.childBelow(zoom.container) !== zoom.activeBranch { continue }
                    if let viewport, viewport.isSplit, parent === viewport.root { continue }
                    let orientation = parent.orientation
                    let scale = projected ? parent.weightPerProjectedPoint : 1

                    tile.parentsWithSelf.lazy
                        .prefix(while: { $0 != parent })
                        .filter {
                            let parent = $0.parent as? TilingContainer
                            return parent?.orientation == orientation && parent?.layout == .tiles
                        }
                        .forEach { node in
                            let parent = node.parent as? TilingContainer
                            let nodeScale = projected ? (parent?.weightPerProjectedPoint ?? 1) : 1
                            node.setWeight(orientation, node.getWeightBeforeResize(orientation, projected: projected) + diff * nodeScale)
                        }
                    let inhabitedSiblings = (parent.children.slice(startIndex ..< untilIndex) ?? [])
                        .filter { $0.tilingTreeNodeCasesOrDie().isInhabited }
                    guard let siblingDiff = (diff * scale).div(inhabitedSiblings.count) else { return }
                    for sibling in inhabitedSiblings {
                        sibling.setWeight(orientation, sibling.getWeightBeforeResize(orientation, projected: projected) - siblingDiff)
                    }
                }
            }
            currentlyManipulatedWithMouseWindowId = window.windowId
    }
}

extension TreeNode {
    @MainActor
    fileprivate func getWeightBeforeResize(_ orientation: Orientation, projected: Bool) -> CGFloat {
        let currentWeight = getWeight(orientation) // Check assertions
        let baseline = projected ? currentWeight : (lastAppliedLayoutVirtualRect?.getDimension(orientation) ?? currentWeight)
        return getUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
            ?? baseline.also { putUserData(key: adaptiveWeightBeforeResizeWithMouseKey, data: $0) }
    }

    fileprivate func resetResizeWeightBeforeResizeRecursive() {
        cleanUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
        cleanUserData(key: scrollingWidthBeforeResizeKey)
        for child in children {
            child.resetResizeWeightBeforeResizeRecursive()
        }
    }
}
