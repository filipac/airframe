import AppKit
import Common

/// The surviving tile keeps the group's tab preference on this workspace.
/// The former member is optional and only needed to restore the original order.
struct DetachedTab {
    weak var window: Window?
    weak var workspace: Workspace?
    let index: Int
}

@MainActor
extension Window {
    /// Only intentional group edits leave a preference. Closing, minimizing and
    /// normalizing a window all use the ordinary tree binding operations.
    func leaveTabGroup() {
        detachedTab = nil
        if let group = parent as? TilingContainer, group.isTabbed,
           let members = WindowTabs.members(of: group), members.count == 2,
           let oldIndex = members.firstIndex(of: self) {
            members[1 - oldIndex].detachedTab = DetachedTab(window: self, workspace: nodeWorkspace, index: oldIndex)
            group.isTabbed = false
        }
    }

    func moveToGroup(_ destination: TilingContainer, index: Int, weight: CGFloat = WEIGHT_AUTO) {
        if parent !== destination { leaveTabGroup() }
        bind(to: destination, adaptiveWeight: weight, index: index)
    }

    /// A new member appends to the receiving tile. The original two windows
    /// can rejoin in either direction without changing their order.
    func tabInsertionIndex(into target: TreeNode) -> Int? {
        guard let workspace = nodeWorkspace, target.nodeWorkspace === workspace else { return nil }
        let group = target as? TilingContainer
        if let group, group.isTabbed, let members = WindowTabs.members(of: group) { return members.count }
        guard group == nil || group?.lifeStatus == .alive,
              let other = (target as? Window) ?? (group?.inhabitedChildren.singleOrNil() as? Window) else { return nil }
        if let tab = other.detachedTab, tab.workspace === workspace {
            return tab.window === self ? tab.index : 1
        }
        if let tab = detachedTab, tab.window === other, tab.workspace === workspace { return 1 - tab.index }
        return nil
    }
}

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

    static func contentFrame(in frame: Rect) -> Rect? {
        guard frame.height >= height + gap + 64, frame.width >= 96 else { return nil }
        return frame.slice(.v, offset: height + gap, extent: frame.height - height - gap)
    }

    init?(_ node: TreeNode, frame: Rect) {
        guard let group = node as? TilingContainer, group.isTabbed,
              let content = Self.contentFrame(in: frame),
              let windows = Self.members(of: group), let selected = group.mostRecentLiveTilingWindow,
              windows.contains(selected) else { return nil }
        self.group = group
        scrolling = group.nodeWorkspace?.scrollingEnabled == true
        self.windows = windows
        self.selected = selected
        bar = frame.slice(.v, offset: 0, extent: Self.height)
        self.content = content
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
    /// An explicit choice or a completed join supersedes the old preference.
    @MainActor func setTabPresentation(_ enabled: Bool) {
        isTabbed = enabled
        for case let window as Window in children { window.detachedTab = nil }
    }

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
