import AirframeProtocol
import Common

/// A tabbed group is one tile for horizontal navigation. Toggling tabs only
/// changes presentation. A horizontal move keeps every tab in the group.
@MainActor
struct TiledTabActions {
    let workspace: Workspace
    let window: Window
    let group: TilingContainer

    init?(_ window: Window) {
        guard let workspace = window.nodeWorkspace, !workspace.scrollingEnabled,
              workspace.isVisible, !workspace.isGroupZoomed, workspace.centerFocusedWindow == nil,
              !window.isFullscreen, window.lifeStatus.isInhabited,
              let group = window.parent as? TilingContainer, group.lifeStatus == .alive else { return nil }
        self.workspace = workspace
        self.window = window
        self.group = group
    }

    var controls: DesktopSnapshot.TiledTabs? {
        let toggle = WindowTabs.members(of: group) != nil
        let left = neighbor(right: false) != nil
        let right = neighbor(right: true) != nil
        guard toggle || left || right else { return nil }
        let tabbed = toggle && group.isTabbed
        return .init(window: window.windowId.rawId, tabbed: tabbed, canToggle: toggle,
                     canJoinLeft: left, canJoinRight: right,
                     canMoveLeft: tabbed && moveTarget(.left) != nil,
                     canMoveRight: tabbed && moveTarget(.right) != nil)
    }

    /// The nearest horizontal split may be outside a vertical stack. Never
    /// replace a complex target subtree or choose one of our own hidden tabs.
    private func neighbor(right: Bool) -> (TilingContainer, TreeNode)? {
        let origin: TreeNode = group.isTabGroup ? group : window
        guard let (parent, _, index) = origin.closestParent(
            hasInhabitedChildrenInDirection: right ? .right : .left, withLayout: .tiles
        ), parent.lifeStatus == .alive else { return nil }
        let target = parent.children[index]
        guard let recent = target.mostRecentLiveTilingWindow, !recent.isFullscreen, DeskActions.canRestore(recent) else { return nil }
        if let stack = target as? TilingContainer {
            guard stack.lifeStatus == .alive, stack.inhabitedChildren.allSatisfy({ $0 is Window }) else { return nil }
        } else if !(target is Window) { return nil }
        return (parent, target)
    }

    /// Moving does not merge the neighboring branch, so it may be a complex
    /// subtree. Resolve the split from the group, never from a hidden member.
    private func moveTarget(_ direction: CardinalDirection) -> (parent: TilingContainer, own: Int, neighbor: Int)? {
        guard direction.orientation == .h, group.isTabGroup,
              let (parent, own, next) = group.closestParent(
                  hasInhabitedChildrenInDirection: direction, withLayout: .tiles
              ), parent.lifeStatus == .alive,
              let recent = parent.children[next].mostRecentLiveTilingWindow,
              !recent.isFullscreen, DeskActions.canRestore(recent) else { return nil }
        return (parent, own, next)
    }

    /// Keep a stack's own widths, split ratios and selection on a reorder.
    /// If it lives inside a row, extract only that stack past its neighbor.
    func moveGroup(_ direction: CardinalDirection) -> Bool {
        guard DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, !GroupDrag.shared.hasPendingPress,
              window === globalFocus.windowOrNil, DeskActions.canRestore(window),
              let target = moveTarget(direction) else { return false }
        let parent = target.parent
        let branch = parent.children[target.own]
        if branch === group || branch.allInhabitedLeafWindowsRecursive == group.allInhabitedLeafWindowsRecursive {
            let other = parent.children[target.neighbor]
            let pair = direction.isPositive ? [branch, other] : [other, branch]
            guard parent.moveChild(in: pair, from: 0, to: 1) else { return false }
        } else {
            group.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: target.neighbor + (direction.isPositive ? 1 : 0))
            workspace.scaleWeightsOnNextLayout = true
            workspace.normalizeContainers()
        }
        window.markAsMostRecentChild()
        return true
    }

    func perform(_ action: ColumnCmdArgs.Action) -> Bool {
        guard !GroupDrag.shared.hasPendingPress, DeskActions.canRestore(window) else { return false }
        switch action {
            case .tabs:
                guard WindowTabs.members(of: group) != nil else { return false }
                group.isTabbed.toggle()
                window.markAsMostRecentChild()
                return true
            case .tabLeft, .tabRight:
                guard let (parent, target) = neighbor(right: action == .tabRight) else { return false }
                return workspace.joinWindow(window, with: target, in: parent, asTabs: true)
            case .popLeft, .popRight:
                guard group.isTabbed, let windows = WindowTabs.members(of: group) else { return false }
                let parent: TilingContainer
                if let split = group.parent as? TilingContainer, split.orientation == .h, split.layout == .tiles {
                    parent = split
                } else {
                    // A standalone stack or one inside a row needs a local
                    // horizontal split. Leave the other rows in place.
                    let binding = group.unbindFromParent()
                    parent = .newHTiles(parent: binding.parent, adaptiveWeight: binding.adaptiveWeight, index: binding.index)
                    group.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: 0)
                }
                guard let index = group.ownIndex(in: .all) else { return false }
                if windows.count == 2 { group.isTabbed = false }
                window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index + (action == .popRight ? 1 : 0))
                workspace.scaleWeightsOnNextLayout = true
                workspace.normalizeContainers()
                window.markAsMostRecentChild()
                return window.focusWindow()
            default: return false
        }
    }
}
