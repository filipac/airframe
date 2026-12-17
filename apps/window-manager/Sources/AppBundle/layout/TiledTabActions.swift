import AirframeProtocol
import Common

/// A tabbed group is one tile for horizontal navigation. Toggling tabs only
/// changes presentation. Only an explicit join or pop edits the tree.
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
        return .init(window: window.windowId.rawId, tabbed: toggle && group.isTabbed, canToggle: toggle,
                     canJoinLeft: left, canJoinRight: right)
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
