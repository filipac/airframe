import AppKit
import Common

/// A tab bar projects one existing stack. Its split weights and accordion
/// settings stay in the normal tree so toggling back is lossless.
@MainActor
struct ScrollingTabs {
    static let height: CGFloat = 30
    static let gap: CGFloat = 4
    let group: TilingContainer
    let windows: [Window]
    let selected: Window
    let bar: Rect
    let content: Rect

    static func members(of node: TreeNode) -> [Window]? {
        guard let group = node as? TilingContainer, group.orientation == .v || group.layout == .accordion else { return nil }
        let live = group.inhabitedChildren
        let leaves = live.compactMap { $0 as? Window }
        return leaves.count > 1 && leaves.count == live.count ? leaves : nil
    }

    init?(_ node: TreeNode, frame: Rect) {
        guard let group = node as? TilingContainer, group.scrollingTabs,
              frame.height >= Self.height + Self.gap + 64, frame.width >= 96,
              let windows = Self.members(of: group), let selected = group.mostRecentLiveTilingWindow,
              windows.contains(selected) else { return nil }
        self.group = group
        self.windows = windows
        self.selected = selected
        bar = frame.slice(.v, offset: 0, extent: Self.height)
        content = frame.slice(.v, offset: Self.height + Self.gap, extent: frame.height - Self.height - Self.gap)
    }

    /// The press can outlive a layout or a Space change. Re-resolve the exact
    /// group and member rather than selecting whichever app inherited a slot.
    func select(_ window: Window, in workspace: Workspace, display: Int) -> Bool {
        guard DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, !GroupDrag.shared.hasPendingPress,
              DeskTree.active.workspaces[workspace.name] === workspace, workspace.isVisible,
              workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId == display,
              workspace.zoomedGroupScope == nil, workspace.centerFocusedWindow == nil,
              workspace.toLiveFocus().windowOrNil?.isFullscreen != true,
              let now = workspace.scrollingViewport?.tabs.first(where: { $0.group === group }),
              now.windows == windows, now.windows.contains(window), window.nodeWorkspace === workspace,
              DeskActions.canRestore(window) else { return false }
        return window.focusWindow()
    }
}
