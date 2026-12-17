import Common

/// A short-lived view of the first live split in a workspace. Recompute it after changing the tree.
@MainActor
struct GroupScope {
    let container: TilingContainer
    let branches: [TreeNode]
    let activeIndex: Int
    let focusedWindow: Window?
    var activeBranch: TreeNode { branches[activeIndex] }

    func recentWindow(at index: Int) -> Window? {
        if index == activeIndex, let focusedWindow { return focusedWindow }
        return branches.getOrNil(atIndex: index)?.mostRecentLiveTilingWindow
    }

    func branchIndex(of node: TreeNode) -> Int? {
        guard let branch = node.childBelow(container) else { return nil }
        return branches.firstIndex { $0 === branch }
    }

    func isSuppressed(_ window: Window) -> Bool {
        guard let branch = window.childBelow(container) else { return false }
        return branch !== activeBranch
    }
}

extension TreeNode {
    /// Walk up from a leaf without constructing a path for every window on every layout pass.
    func childBelow(_ ancestor: TreeNode) -> TreeNode? {
        var node = self
        while let parent = node.parent {
            if parent === ancestor { return node }
            node = parent
        }
        return nil
    }

    /// A native tab may have become invisible before the next container normalization.
    var mostRecentLiveTilingWindow: Window? { mostRecentLiveTilingWindow(excluding: nil) }

    fileprivate func mostRecentLiveTilingWindow(excluding closed: Window?) -> Window? {
        if let window = self as? Window { return window !== closed && window.lifeStatus.isInhabited ? window : nil }
        for child in _mruChildren {
            if let window = child.mostRecentLiveTilingWindow(excluding: closed) { return window }
        }
        return nil
    }
}

extension Workspace {
    @MainActor var groupScope: GroupScope? { groupScope(focused: globalFocus.windowOrNil) }

    /// Reading another desk must not resolve or create a workspace in the active one.
    @MainActor func groupScope(focused: Window?) -> GroupScope? {
        guard var split = children.first(where: { $0 is TilingContainer }) as? TilingContainer else { return nil }
        while true {
            let branches = split.children.filter { $0.mostRecentLiveTilingWindow != nil }
            if branches.count == 1, let inner = branches.first as? TilingContainer {
                split = inner
                continue
            }
            guard !branches.isEmpty else { return nil }
            let selected = focused?.lifeStatus.isInhabited == true ? focused?.childBelow(split) : nil
            // A floating panel or a different workspace can have focus. Leave the last tiled group visible.
            let active = selected ?? split._mruChildren.first { $0.mostRecentLiveTilingWindow != nil }
            return GroupScope(
                container: split,
                branches: branches,
                activeIndex: branches.firstIndex { $0 === active } ?? 0,
                focusedWindow: selected == nil ? nil : focused,
            )
        }
    }

    @MainActor var zoomedGroupScope: GroupScope? {
        guard zoomedGroupContainer != nil else { return nil }
        return zoomedGroupScope(in: groupScope)
    }

    @MainActor func zoomedGroupScope(in scope: GroupScope?) -> GroupScope? {
        guard let zoomedGroupContainer, let scope,
              scope.container === zoomedGroupContainer, scope.branches.count > 1 else { return nil }
        return scope
    }

    @MainActor var isGroupZoomed: Bool { zoomedGroupScope != nil }

    /// Commands that change a divider outside the projection need the complete layout.
    @MainActor func endZoomIfEditingOutsideGroup(_ node: TreeNode) {
        guard let scope = zoomedGroupScope else { return }
        if node.childBelow(scope.container) !== scope.activeBranch {
            zoomedGroupContainer = nil
        }
    }
}

extension Window {
    @MainActor var isSuppressedByGroupZoom: Bool { nodeWorkspace?.zoomedGroupScope?.isSuppressed(self) == true }

    /// Resolve the successor before unregistering the focused window. Once it is gone its old
    /// branch may already have collapsed and the workspace MRU may point at a different group.
    @MainActor func nextFocusAfterRemovingFromGroup() -> Window? {
        guard parent is TilingContainer, let workspace = nodeWorkspace,
              let split = workspace.zoomedGroupContainer ?? (workspace.scrollingEnabled ? workspace.rootTilingContainer : nil),
              globalFocus.windowOrNil === self,
              let branch = childBelow(split),
              let origin = split.children.firstIndex(of: branch) else { return nil }
        if workspace.scrollingEnabled && workspace.zoomedGroupContainer == nil {
            // Stay in a stack first. At the end of the strip, step left
            // rather than jumping back to the first column.
            for candidate in split.children[origin...] {
                if let window = candidate.mostRecentLiveTilingWindow(excluding: self) { return window }
            }
            for candidate in split.children[..<origin].reversed() {
                if let window = candidate.mostRecentLiveTilingWindow(excluding: self) { return window }
            }
            return nil
        }
        for offset in 0 ..< split.children.count {
            let candidate = split.children[(origin + offset) % split.children.count]
            if let window = candidate.mostRecentLiveTilingWindow(excluding: self) { return window }
        }
        return nil
    }
}
