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
    let scrolling: Bool

    init?(_ window: Window) {
        guard let workspace = window.nodeWorkspace, workspace.isVisible,
              DeskTree.active.workspaces[workspace.name] === workspace,
              workspace.zoomedGroupScope == nil, workspace.centerFocusedWindow == nil,
              let parent = window.parent as? TilingContainer, window.lifeStatus.isInhabited,
              !window.isHiddenInCorner, !window.isFullscreen, DeskActions.canMoveLayout,
              workspace.scrollingViewport?.isPinned(window) != true,
              let scope = workspace.groupScope, scope.container.lifeStatus == .alive,
              scope.branches.count > 1, let index = scope.branchIndex(of: window),
              workspace.rootTilingContainer.mostRecentLiveTilingWindow?.isFullscreen != true else { return nil }
        source = window
        self.workspace = workspace
        self.parent = parent
        split = scope.container
        branch = scope.branches[index]
        scrolling = workspace.scrollingEnabled
    }

    var isCurrent: Bool {
        guard let now = GroupDragOrigin(source) else { return false }
        return now.workspace === workspace && now.parent === parent && now.split === split && now.branch === branch &&
            now.scrolling == scrolling
    }
}

struct GroupDropPreview: Equatable {
    let group: CGRect
    let slot: CGRect
    let layout: Layout
    let axis: Orientation
    let index: Int
    let count: Int
    var createsGroup = false
    var joinsTabs = false

    var caption: String {
        if joinsTabs { return "Join tabs" }
        if createsGroup { return axis == .h ? "New column" : "New row" }
        return layout == .accordion ? "Accordion" : axis == .h ? "Horizontal tiles" : "Vertical tiles"
    }
}

/// Resolve the *group*, not a swap partner. A preview never detaches a node,
/// writes a weight or changes MRU order. Rebuild it on mouse-up before binding.
@MainActor
struct GroupDrop {
    let origin: GroupDragOrigin
    let preview: GroupDropPreview
    private let location: Point
    private let press: Point?
    private let action: Action

    private enum Action: Equatable {
        case join(TreeNode, TilingContainer?, Int)
        case insert(into: TilingContainer, between: TreeNode?, and: TreeNode?)
        case separate([TreeNode])
    }

    init?(_ origin: GroupDragOrigin, at point: Point, from press: Point? = nil) {
        guard origin.isCurrent, let scope = origin.workspace.groupScope else { return nil }
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: origin.workspace.workspaceMonitorInfo)
        self.origin = origin
        location = point
        self.press = press
        if let plan = Self.newGroup(origin, scope: scope, at: point, from: press, gaps: gaps) {
            (preview, action) = plan
            return
        }
        guard scope.container.layout == .tiles,
              let target = scope.branches.first(where: {
                  $0 !== origin.branch && $0.lastAppliedLayoutPhysicalRect?.contains(point) == true &&
                      $0.mostRecentLiveTilingWindow?.isHiddenInCorner == false
              }),
              let bounds = target.lastAppliedLayoutPhysicalRect,
              let targetWindow = target.mostRecentLiveTilingWindow, !targetWindow.isHiddenInCorner,
              !targetWindow.isFullscreen, origin.workspace.scrollingViewport?.isPinned(targetWindow) != true else { return nil }

        // A single editor is a group too. Wrap it in a perpendicular split
        // without changing its share of the outer split or its neighbor order.
        let container = (target as? TilingContainer).flatMap { $0.lifeStatus == .alive ? $0 : nil }
        let axis = container?.orientation ?? origin.split.orientation.opposite
        let layout = container?.layout ?? .tiles
        let children = container?.inhabitedChildren ?? [target]
        guard !children.isEmpty else { return nil }
        let slot: Int
        let tabIndex = origin.source.tabInsertionIndex(into: target)
        let joinsTabs = tabIndex != nil
        if let tabIndex {
            slot = tabIndex
        } else if let container, layout == .accordion {
            guard let active = container.mostRecentInhabitedChild, let index = children.firstIndex(of: active) else { return nil }
            slot = index + (point.getProjection(axis) < bounds.center.getProjection(axis) ? 0 : 1)
        } else {
            // Use each child's midpoint, so adjacent halves name the same slot.
            slot = children.firstIndex { child in
                guard let frame = child.lastAppliedLayoutPhysicalRect else { return false }
                return point.getProjection(axis) < frame.center.getProjection(axis)
            } ?? children.count
        }

        guard let projected = Self.projectedBounds(origin, scope: scope, target: target, bounds: bounds, gaps: gaps) else { return nil }
        let count = children.count + 1
        let frame: Rect
        if joinsTabs, let content = WindowTabs.contentFrame(in: projected) {
            frame = content
        } else {
            switch layout {
            case .tiles:
                guard let tile = Self.insertionTile(in: projected, axis: axis, children: children, at: slot, gaps: gaps) else { return nil }
                frame = tile
            case .accordion:
                frame = projected.accordion(axis, index: slot, count: count, active: slot, padding: CGFloat(config.accordionPadding))
            }
        }
        guard frame.width > 0, frame.height > 0 else { return nil }
        // Hidden native tabs take up a real child index but no visual slot.
        let index = slot == children.count ? INDEX_BIND_LAST : (container == nil ? 0 : children[slot].ownIndex(in: .all) ?? INDEX_BIND_LAST)
        action = .join(target, container, index)
        preview = GroupDropPreview(
            group: CGRect(origin: bounds.topLeftCorner.asCGPoint, size: bounds.size),
            slot: CGRect(origin: frame.topLeftCorner.asCGPoint, size: frame.size),
            layout: layout, axis: axis, index: slot, count: count, joinsTabs: joinsTabs
        )
    }

    /// WEIGHT_AUTO gives a new tile the mean weight. Keep the proportions
    /// between the existing tiles when making room for the new one.
    private static func insertionTile(in bounds: Rect, axis: Orientation, children: [TreeNode], at slot: Int,
                                      gaps: ResolvedGaps) -> Rect? {
        let weights = children.map { $0.getWeight(axis) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        let count = weights.count + 1
        let extent = bounds.getDimension(axis) / CGFloat(count)
        let offset = weights.prefix(slot).reduce(0, +) / total * (bounds.getDimension(axis) - extent)
        return bounds.tile(axis, index: slot, count: count, offset: offset, extent: extent, gap: CGFloat(gaps.inner.get(axis)))
    }

    private static func newGroup(_ origin: GroupDragOrigin, scope: GroupScope, at point: Point, from press: Point?,
                                 gaps: ResolvedGaps) -> (GroupDropPreview, Action)? {
        let split = scope.container
        guard let bounds = split.lastAppliedLayoutPhysicalRect,
              origin.workspace.workspaceMonitorInfo.visibleRect.contains(point) else { return nil }
        let groups = scope.branches
        let frame: Rect
        let index: Int
        let count: Int
        let axis: Orientation
        let action: Action

        if let view = origin.workspace.scrollingViewport {
            // The first visible divider can be several columns into the strip.
            // Use the same geometry for preview and commit, including any pan.
            guard let column = view.columnIndex(of: origin.source),
                  view.geometry.range.contains(column),
                  view.columns[column].allInhabitedLeafWindowsRecursive.count > 1 else { return nil }
            let visible = Array(view.columns[view.geometry.range])
            guard let local = insertionSlot(at: point, axis: .h, bounds: view.geometry.bounds, groups: visible,
                                            source: view.columns[column], press: press) else { return nil }
            let slot = view.firstIndex + local
            var branches = view.columns
            branches.insert(origin.source, at: slot)
            let geometry = view.projectedGeometry(branches, focus: slot)
            guard let tile = geometry.frame(at: slot) else { return nil }
            frame = tile
            axis = .h
            index = slot
            count = branches.count
            if view.isSplit {
                action = .insert(into: view.root, between: slot > 0 ? view.columns[slot - 1] : nil,
                                 and: slot < view.columns.count ? view.columns[slot] : nil)
            } else {
                guard view.root === split else { return nil }
                action = .separate(groups)
            }
        } else if split.layout == .tiles, origin.branch is TilingContainer,
           origin.branch.allInhabitedLeafWindowsRecursive.count > 1 {
            axis = split.orientation
            guard let slot = insertionSlot(at: point, axis: axis, bounds: bounds, groups: groups,
                                           source: origin.branch, press: press),
                  let tile = insertionTile(in: bounds, axis: axis, children: groups, at: slot, gaps: gaps) else { return nil }
            frame = tile
            index = slot
            count = groups.count + 1
            action = .insert(into: split, between: slot > 0 ? groups[slot - 1] : nil, and: slot < groups.count ? groups[slot] : nil)
        } else {
            // A join can leave one full-width stack. Its outer split was
            // normalized away, so recreate a horizontal one on a side drop.
            guard (split.isTabGroup || split.layout == .accordion || split.orientation == .v), groups.allSatisfy({ $0 is Window }),
                  let slot = insertionSlot(at: point, axis: .h, bounds: bounds, groups: [split], source: split, press: press) else { return nil }
            let full = origin.workspace.tilingBounds(origin.workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)
            let extent = full.width / 2
            frame = full.tile(.h, index: slot, count: 2, offset: slot == 0 ? 0 : extent,
                              extent: extent, gap: CGFloat(gaps.inner.horizontal))
            axis = .h
            index = slot
            count = 2
            action = .separate(groups)
        }
        guard frame.width > 0, frame.height > 0 else { return nil }
        let slot = CGRect(origin: frame.topLeftCorner.asCGPoint, size: frame.size)
        return (GroupDropPreview(group: slot, slot: slot, layout: .tiles, axis: axis,
                                 index: index, count: count, createsGroup: true), action)
    }

    private static func insertionSlot(at point: Point, axis: Orientation, bounds: Rect, groups: [TreeNode],
                                      source: TreeNode, press: Point?) -> Int? {
        let cross = point.getProjection(axis.opposite)
        let start = bounds.topLeftCorner.getProjection(axis.opposite)
        guard cross >= start, cross < start + bounds.getDimension(axis.opposite) else { return nil }
        let position = point.getProjection(axis)
        let span = bounds.getDimension(axis)
        // The empty drop target over the source itself gives large monitors a
        // short way out. Crossing into a neighbor restores ordinary join targeting.
        if let press, let sourceIndex = groups.firstIndex(of: source),
           let area = source.lastAppliedLayoutPhysicalRect, area.contains(point), area.contains(press) {
            let travel = position - press.getProjection(axis)
            let drift = cross - press.getProjection(axis.opposite)
            let threshold = min(96, max(36, area.getDimension(axis) * 0.18))
            if abs(travel) >= threshold, abs(travel) >= abs(drift) {
                return sourceIndex + (travel > 0 ? 1 : 0)
            }
            // A title-bar nudge or a vertical drag near an edge is not a split.
            if abs(travel) < 16 { return nil }
        }
        let edge = min(180, max(36, span * 0.06), span / CGFloat(groups.count) / 5)
        let leading = bounds.topLeftCorner.getProjection(axis)
        if position <= leading + edge { return 0 }
        if position >= leading + span - edge { return groups.count }
        for i in 1..<groups.count {
            guard let left = groups[i - 1].lastAppliedLayoutPhysicalRect,
                  let right = groups[i].lastAppliedLayoutPhysicalRect else { continue }
            let inset = min(64, edge, left.getDimension(axis) / 5, right.getDimension(axis) / 5)
            if position >= left.bottomRightCorner.getProjection(axis) - inset,
               position <= right.topLeftCorner.getProjection(axis) + inset { return i }
        }
        return nil
    }

    private static func projectedBounds(_ origin: GroupDragOrigin, scope: GroupScope, target: TreeNode,
                                        bounds: Rect, gaps: ResolvedGaps) -> Rect? {
        // Moving the last leaf out of a group gives its space back to the
        // remaining branches. The outline stays on the current drop target.
        if origin.branch.allInhabitedLeafWindowsRecursive.count > 1 { return bounds }
        let pinned = origin.workspace.scrollingViewport?.pin?.branch
        let branches = scope.branches.filter { $0 !== origin.branch && $0 !== pinned }
        guard let splitFrame = origin.split.lastAppliedLayoutPhysicalRect,
              let index = branches.firstIndex(of: target) else { return nil }
        if let view = origin.workspace.scrollingViewport, view.isSplit, view.root === origin.split {
            let geometry = view.projectedGeometry(branches, focus: index)
            return geometry.frame(at: index)
        }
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
        // Scale each tile in the same order as layoutTiles so a half-point
        // edge always rounds to the same pixel in the preview and on drop.
        let available = splitFrame.getDimension(axis)
        let offset = weights.prefix(index).reduce(0) { $0 + $1 * available / total }
        return splitFrame.tile(axis, index: index, count: branches.count,
                               offset: offset, extent: weights[index] * available / total,
                               gap: CGFloat(gaps.inner.get(axis)))
    }

    @discardableResult
    func commit() -> Bool {
        guard let current = GroupDrop(origin, at: location, from: press), current.action == action, current.preview == preview else { return false }
        resetClosedWindowsCache()
        switch action {
            case .join(let destination, let receiver, let insertionIndex):
                let group: TilingContainer
                let width = origin.scrolling ? destination.scrollingFraction : nil
                if let receiver {
                    group = receiver
                } else {
                    let binding = destination.unbindFromParent()
                    group = TilingContainer(parent: binding.parent, adaptiveWeight: binding.adaptiveWeight,
                                            preview.axis, .tiles, index: binding.index)
                    destination.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: 0)
                }
                origin.source.moveToGroup(group, index: insertionIndex)
                if preview.joinsTabs { group.setTabPresentation(true) }
                if origin.scrolling { group.scrollingFraction = width }
            case .insert(let parent, _, let next):
                let index = next?.ownIndex(in: .all) ?? INDEX_BIND_LAST
                origin.source.moveToGroup(parent, index: index)
            case .separate:
                let old = origin.split.unbindFromParent()
                let columns = TilingContainer.newHTiles(parent: old.parent, adaptiveWeight: old.adaptiveWeight, index: old.index)
                origin.split.bind(to: columns, adaptiveWeight: 1, index: 0)
                origin.source.moveToGroup(columns, index: preview.index, weight: 1)
        }
        origin.workspace.scaleWeightsOnNextLayout = true
        origin.workspace.normalizeContainers()
        origin.source.markAsMostRecentChild()
        _ = origin.source.focusWindow()
        return true
    }
}
