import AppKit
import Common

/// A drag belongs to the branch where the mouse went down. A change of desk,
/// workspace or projection cannot retarget it to another window with the same ID.
@MainActor
struct GroupDragOrigin {
    let source: Window
    let workspace: Workspace
    let split: TilingContainer
    let branch: TreeNode
    let parent: TilingContainer

    init?(_ window: Window) {
        guard let workspace = window.nodeWorkspace, workspace.isVisible,
              DeskTree.active.workspaces[workspace.name] === workspace,
              workspace.zoomedGroupScope == nil, workspace.centerFocusedWindow == nil,
              let parent = window.parent as? TilingContainer, window.lifeStatus.isInhabited,
              !window.isHiddenInCorner, !window.isFullscreen, DeskActions.canMoveLayout,
              let scope = workspace.groupScope, scope.container.layout == .tiles,
              scope.branches.count > 1, let index = scope.branchIndex(of: window),
              workspace.rootTilingContainer.mostRecentLiveTilingWindow?.isFullscreen != true else { return nil }
        source = window
        self.workspace = workspace
        self.parent = parent
        split = scope.container
        branch = scope.branches[index]
    }

    var isCurrent: Bool {
        guard let now = GroupDragOrigin(source) else { return false }
        return now.workspace === workspace && now.parent === parent && now.split === split && now.branch === branch
    }
}

struct GroupDropPreview: Equatable {
    let group: CGRect
    let slot: CGRect
    let layout: Layout
    let axis: Orientation
    let index: Int
    let count: Int
}

/// Resolve the *group*, not a swap partner. A preview never detaches a node,
/// writes a weight or changes MRU order. Rebuild it on mouse-up before binding.
@MainActor
struct GroupDrop {
    let origin: GroupDragOrigin
    let destination: TreeNode
    let preview: GroupDropPreview
    private let location: Point
    private let receiver: TilingContainer?
    private let insertionIndex: Int

    init?(_ origin: GroupDragOrigin, at point: Point) {
        guard origin.isCurrent, let scope = origin.workspace.groupScope,
              let target = scope.branches.first(where: { $0 !== origin.branch && $0.lastAppliedLayoutPhysicalRect?.contains(point) == true }),
              let bounds = target.lastAppliedLayoutPhysicalRect,
              let targetWindow = target.mostRecentLiveTilingWindow, !targetWindow.isHiddenInCorner,
              !targetWindow.isFullscreen else { return nil }

        // A single editor is a group too. Wrap it in a perpendicular split
        // without changing its share of the outer split or its neighbor order.
        let container = (target as? TilingContainer).flatMap { $0.lifeStatus == .alive ? $0 : nil }
        let axis = container?.orientation ?? origin.split.orientation.opposite
        let layout = container?.layout ?? .tiles
        let children = container?.inhabitedChildren ?? [target]
        guard !children.isEmpty else { return nil }
        let slot: Int
        if let container, layout == .accordion {
            guard let active = container.mostRecentInhabitedChild, let index = children.firstIndex(of: active) else { return nil }
            slot = index + (point.getProjection(axis) < bounds.center.getProjection(axis) ? 0 : 1)
        } else {
            // Use each child's midpoint, so adjacent halves name the same slot.
            slot = children.firstIndex { child in
                guard let frame = child.lastAppliedLayoutPhysicalRect else { return false }
                return point.getProjection(axis) < frame.center.getProjection(axis)
            } ?? children.count
        }

        let gaps = ResolvedGaps(gaps: config.gaps, monitor: origin.workspace.workspaceMonitorInfo)
        guard let projected = Self.projectedBounds(origin, scope: scope, target: target, bounds: bounds, gaps: gaps) else { return nil }
        let count = children.count + 1
        let frame: Rect
        switch layout {
            case .tiles:
                let weights = children.map { $0.getWeight(axis) }
                let total = weights.reduce(0, +)
                guard total > 0 else { return nil }
                // WEIGHT_AUTO is the mean of the existing children. Scale the
                // previous shares proportionally, even for an uneven split.
                let extent = projected.getDimension(axis) / CGFloat(count)
                let offset = weights.prefix(slot).reduce(0, +) / total * (projected.getDimension(axis) - extent)
                frame = projected.tile(axis, index: slot, count: count, offset: offset,
                                       extent: extent, gap: CGFloat(gaps.inner.get(axis)))
            case .accordion:
                frame = projected.accordion(axis, index: slot, count: count, active: slot, padding: CGFloat(config.accordionPadding))
        }
        guard frame.width > 0, frame.height > 0 else { return nil }
        self.origin = origin
        location = point
        destination = target
        receiver = container
        // Hidden native tabs take up a real child index but no visual slot.
        insertionIndex = slot == children.count ? INDEX_BIND_LAST : (container == nil ? 0 : children[slot].ownIndex(in: .all) ?? INDEX_BIND_LAST)
        preview = GroupDropPreview(
            group: CGRect(origin: bounds.topLeftCorner.asCGPoint, size: bounds.size),
            slot: CGRect(origin: frame.topLeftCorner.asCGPoint, size: frame.size),
            layout: layout, axis: axis, index: slot, count: count
        )
    }

    private static func projectedBounds(_ origin: GroupDragOrigin, scope: GroupScope, target: TreeNode,
                                        bounds: Rect, gaps: ResolvedGaps) -> Rect? {
        // Moving the last leaf out of a group gives its space back to the
        // remaining branches. The outline stays on the current drop target.
        if origin.branch.allInhabitedLeafWindowsRecursive.count > 1 { return bounds }
        let branches = scope.branches.filter { $0 !== origin.branch }
        guard let splitFrame = origin.split.lastAppliedLayoutPhysicalRect,
              let index = branches.firstIndex(of: target) else { return nil }
        if branches.count == 1, let group = target as? TilingContainer, group.layout == .accordion,
           group.children.allSatisfy({ $0 is Window }), let ratio = config.singleWindowAspectRatio,
           config.applyAspectToAccordion.matches(group.orientation) {
            let width = min(splitFrame.width, splitFrame.height * ratio.width / ratio.height)
            return splitFrame.slice(.h, offset: (splitFrame.width - width) / 2, extent: width)
        }
        let axis = origin.split.orientation
        let weights = branches.map { $0.getWeight(axis) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        let scale = splitFrame.getDimension(axis) / total
        return splitFrame.tile(axis, index: index, count: branches.count,
                               offset: weights.prefix(index).reduce(0, +) * scale, extent: weights[index] * scale,
                               gap: CGFloat(gaps.inner.get(axis)))
    }

    @discardableResult
    func commit() -> Bool {
        guard let current = GroupDrop(origin, at: location), current.destination === destination,
              current.preview == preview, current.insertionIndex == insertionIndex else { return false }
        resetClosedWindowsCache()
        let group: TilingContainer
        if let receiver {
            group = receiver
        } else {
            let binding = destination.unbindFromParent()
            group = TilingContainer(parent: binding.parent, adaptiveWeight: binding.adaptiveWeight,
                                    preview.axis, .tiles, index: binding.index)
            destination.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: 0)
        }
        origin.source.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: insertionIndex)
        origin.workspace.scaleWeightsOnNextLayout = true
        origin.workspace.normalizeContainers()
        origin.source.markAsMostRecentChild()
        _ = origin.source.focusWindow()
        return true
    }
}
