import AppKit
import Common

/// A tab bar projects one existing group in either layout. Its split weights and accordion
/// settings stay in the normal tree so toggling back is lossless.
@MainActor
struct WindowTabs {
    static let height: CGFloat = 30
    static let gap: CGFloat = 4
    let group: TilingContainer
    let windows: [Window]
    let selected: Window
    let bar: Rect
    let content: Rect
    let scrolling: Bool

    static func members(of node: TreeNode) -> [Window]? {
        guard let group = node as? TilingContainer, group.lifeStatus == .alive else { return nil }
        let live = group.inhabitedChildren
        let leaves = live.compactMap { $0 as? Window }
        return leaves.count > 1 && leaves.count == live.count ? leaves : nil
    }

    init?(_ node: TreeNode, frame: Rect) {
        guard let group = node as? TilingContainer, group.isTabbed,
              frame.height >= Self.height + Self.gap + 64, frame.width >= 96,
              let windows = Self.members(of: group), let selected = group.mostRecentLiveTilingWindow,
              windows.contains(selected) else { return nil }
        self.group = group
        scrolling = group.nodeWorkspace?.scrollingEnabled == true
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
              let now = group.visibleTabs, now.scrolling == scrolling, now.selected === selected,
              now.bar.topLeftCorner == bar.topLeftCorner, now.bar.width == bar.width,
              now.windows == windows, now.windows.contains(window), window.nodeWorkspace === workspace,
              DeskActions.canRestore(window) else { return false }
        return window.focusWindow()
    }
}

extension TilingContainer {
    /// Use the actual frame from the last layout. Parked columns and temporary
    /// projections can retain a previous frame but have no clickable strip.
    @MainActor var visibleTabs: WindowTabs? {
        guard isTabbed, let workspace = nodeWorkspace, workspace.isVisible,
              !workspace.isGroupZoomed, workspace.centerFocusedWindow == nil,
              let frame = lastAppliedLayoutPhysicalRect, let tabs = WindowTabs(self, frame: frame),
              !tabs.selected.isHiddenInCorner, !tabs.selected.isFullscreen else { return nil }
        return tabs
    }

    @MainActor var isTabGroup: Bool { isTabbed && WindowTabs.members(of: self) != nil }
}
