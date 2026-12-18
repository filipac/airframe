import AirframeProtocol
import AppKit
import Common

extension ScrollingViewport {
    func controls(in workspace: Workspace, focused: Window?) -> DesktopSnapshot.ColumnControls {
        let leaf = focused?.nodeWorkspace === workspace ? focused : root.mostRecentLiveTilingWindow
        let column = isSplit ? leaf?.childBelow(root) : root
        let group = column as? TilingContainer
        let members = column.flatMap { WindowTabs.members(of: $0) }?.count ?? 1
        let tabbed = members > 1 && group?.isTabbed == true
        return .init(focusPinned: workspace.focusPinned, followsConfig: workspace.pinFocusOverride == nil,
                     tabbed: tabbed, stackSize: members, canBalance: members > 1 && !tabbed &&
                        group?.orientation == .v && group?.layout == .tiles,
                     style: .init(center: workspace.columnCenter.rawValue, fixedWidths: workspace.fixedColumnWidths,
                                  icons: workspace.showColumnIcons, focusBorder: workspace.showFocusBorder, dim: workspace.dimPercent,
                                  wrapOptionScroll: config.desks.optionScroll ? workspace.wrapOptionScroll : nil))
    }

    func position(_ value: String, from current: Int?) -> Int? {
        let target: Int
        switch value {
            case "first": target = 0
            case "last": target = columns.count - 1
            case "left": target = (current ?? 0) - 1
            case "right": target = (current ?? columns.count) + 1
            default:
                guard let number = Int(value), number > 0 else { return nil }
                target = number - 1
        }
        return columns.indices.contains(target) ? target : nil
    }

    /// Move the entire branch, including its proportions, tab state and MRU.
    /// Slots count live moving columns, not floating, pinned or dormant windows.
    @discardableResult
    func moveColumn(from: Int, to: Int) -> Bool {
        guard isSplit, columns.indices.contains(from), columns.indices.contains(to),
              let workspace = root.nodeWorkspace, let active = columns[from].mostRecentLiveTilingWindow,
              root.moveChild(in: columns, from: from, to: to) else { return false }
        if from != to {
            workspace.keepScrollPositionAfterSwap()
        }
        active.markAsMostRecentChild()
        return active.focusWindow()
    }

    func stack(_ window: Window, at index: Int, asTabs: Bool) -> Bool {
        guard isSplit, let workspace = root.nodeWorkspace,
              let origin = columnIndex(of: window), abs(origin - index) == 1, columns.indices.contains(index),
              columns[index].parent === root else { return false }
        return workspace.joinWindow(window, with: columns[index], in: root, asTabs: asTabs)
    }
}

extension Workspace {
    /// Wrap a single window or reuse a simple stack. The destination keeps
    /// its slot, including its proportions and any scrolling width.
    @MainActor func joinWindow(_ window: Window, with target: TreeNode, in root: TilingContainer, asTabs: Bool) -> Bool {
        guard target.parent === root, root.nodeWorkspace === self, window.nodeWorkspace === self,
              window !== target, window.childBelow(root) !== target else { return false }
        let tabIndex = asTabs ? window.tabInsertionIndex(into: target) : nil
        let width = target.scrollingFraction
        let full = scrollingFullWidthColumn === target
        let group: TilingContainer
        if let existing = target as? TilingContainer {
            guard existing.lifeStatus == .alive, asTabs || existing.orientation == .v || existing.layout == .accordion,
                  existing.inhabitedChildren.allSatisfy({ $0 is Window }) else { return false }
            group = existing
        } else {
            guard target is Window else { return false }
            let old = target.unbindFromParent()
            group = TilingContainer.newVTiles(parent: root, adaptiveWeight: old.adaptiveWeight, index: old.index)
            target.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: 0)
        }
        let index = tabIndex == 0 ? 0 : INDEX_BIND_LAST
        window.moveToGroup(group, index: index)
        group.scrollingFraction = width
        group.setTabPresentation(asTabs)
        scaleWeightsOnNextLayout = true
        normalizeContainers()
        if full { scrollingFullWidthColumn = group.isBound ? group : rootTilingContainer }
        // A targeted join-with may edit a background tile. Keep the current
        // focus and, if it belongs to the group, show that tab.
        let focused = globalFocus.windowOrNil
        let joined = group.isBound ? group : rootTilingContainer
        if let focused, focused.parent === joined {
            focused.markAsMostRecentChild()
        } else {
            window.markAsMostRecentChild()
        }
        return true
    }
}

extension ScrollingViewport {
    func pop(_ window: Window, right: Bool) -> Bool {
        guard let workspace = root.nodeWorkspace, let index = columnIndex(of: window),
              let group = columns[index] as? TilingContainer,
              window.parent === group, WindowTabs.members(of: group) != nil else { return false }
        let width = group.scrollingFraction
        let parent = workspace.tilingContainerForNewColumn()
        guard let slot = group.ownIndex(in: .all), group.parent === parent else { return false }
        window.moveToGroup(parent, index: slot + (right ? 1 : 0))
        window.scrollingFraction = width
        workspace.scaleWeightsOnNextLayout = true
        workspace.normalizeContainers()
        window.markAsMostRecentChild()
        return window.focusWindow()
    }

    func balanceStack(_ column: TreeNode) -> Bool {
        guard let group = column as? TilingContainer, group.orientation == .v,
              group.layout == .tiles, !group.isTabbed, let leaves = WindowTabs.members(of: column) else { return false }
        let share = leaves.map { $0.getWeight(.v) }.reduce(0, +) / CGFloat(leaves.count)
        guard share.isFinite, share > 0 else { return false }
        for leaf in leaves { leaf.setWeight(.v, share) }
        return true
    }
}
