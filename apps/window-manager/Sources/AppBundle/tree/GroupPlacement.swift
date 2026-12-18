import Common

/// A one-shot edit, resolved against the live tree immediately before applying.
/// Screen drags and Inspector drops use the same binding and normalization rules.
enum GroupPlacement: Equatable {
    case join(TreeNode, TilingContainer?, Int, axis: Orientation, tabs: Bool)
    case insert(into: TilingContainer, between: TreeNode?, and: TreeNode?)
    case separate(TilingContainer, [TreeNode], index: Int)

    @MainActor func apply(to source: Window, in workspace: Workspace) {
        resetClosedWindowsCache()
        switch self {
            case .join(let destination, let receiver, let insertionIndex, let axis, let tabs):
                let group: TilingContainer
                let scrolling = workspace.scrollingEnabled
                let width = scrolling ? destination.scrollingFraction : nil
                if let receiver {
                    group = receiver
                } else {
                    let binding = destination.unbindFromParent()
                    group = TilingContainer(parent: binding.parent, adaptiveWeight: binding.adaptiveWeight,
                                            axis, .tiles, index: binding.index)
                    destination.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: 0)
                }
                source.moveToGroup(group, index: insertionIndex)
                if tabs { group.setTabPresentation(true) }
                if scrolling { group.scrollingFraction = width }
            case .insert(let parent, _, let next):
                // bind removes the source before inserting it. Reordering within
                // a split must preserve the window's weight and tab membership.
                var index = next?.ownIndex(in: .all) ?? INDEX_BIND_LAST
                let reordering = source.parent === parent
                if reordering, let current = source.ownIndex(in: .all), current < index { index -= 1 }
                source.moveToGroup(parent, index: index, weight: reordering ? source.getWeight(parent.orientation) : WEIGHT_AUTO)
            case .separate(let split, _, let index):
                let old = split.unbindFromParent()
                let columns = TilingContainer.newHTiles(parent: old.parent, adaptiveWeight: old.adaptiveWeight, index: old.index)
                split.bind(to: columns, adaptiveWeight: 1, index: 0)
                source.moveToGroup(columns, index: index, weight: 1)
        }
        workspace.scaleWeightsOnNextLayout = true
        workspace.normalizeContainers()
        source.markAsMostRecentChild()
        _ = source.focusWindow()
    }
}
