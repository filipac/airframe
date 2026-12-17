import AppKit
import Common

/// A weak anchor keeps a display's first column in place across insertions and
/// removals. A disappearing window must never stay alive through its workspace.
@MainActor
final class ScrollingAnchor {
    weak var first: TreeNode?
    weak var focused: Window?
    let index: Int

    init(first: TreeNode, index: Int, focused: Window?) {
        self.first = first
        self.index = index
        self.focused = focused
    }
}

/// Whole columns only. Each fraction includes its share of a divider, so two
/// half-width columns fit exactly even for odd point sizes and nonzero gaps.
struct ScrollingGeometry {
    let bounds: Rect
    let gap: CGFloat
    let widths: [CGFloat]
    let range: Range<Int>

    init(bounds: Rect, gap: CGFloat, fractions: [Double], first: Int, focus: Int) {
        self.bounds = bounds
        let gap = max(0, min(gap, bounds.width / 8))
        self.gap = gap
        let widths = fractions.map {
            max(1, (bounds.width + gap) * CGFloat(Self.clamp($0)) - gap)
        }
        self.widths = widths
        guard widths.indices.contains(focus) else {
            range = 0..<0
            return
        }

        // Keep the viewport still if the target already fits. Otherwise pan
        // only as far as necessary, then fill any room with adjacent columns.
        var start = max(0, min(first, focus))
        var end = focus + 1
        var used = widths[start..<end].reduce(0, +) + gap * CGFloat(focus - start)
        let limit = bounds.width + 0.0001
        while start < focus, used > limit {
            used -= widths[start] + gap
            start += 1
        }
        while end < widths.count, used + gap + widths[end] <= limit {
            used += widths[end] + gap
            end += 1
        }
        // A resize can free room for the previous column even while the next
        // one is still too wide. Keep the order and never squeeze a neighbor.
        while start > 0, used + gap + widths[start - 1] <= limit {
            start -= 1
            used += widths[start] + gap
        }
        range = start..<end
    }

    static func clamp(_ fraction: Double) -> Double {
        fraction.isFinite ? min(1, max(0.2, fraction)) : 0.5
    }

    func frame(at index: Int) -> Rect? {
        guard range.contains(index) else { return nil }
        let offset = widths[range.lowerBound..<index].reduce(0, +) + gap * CGFloat(index - range.lowerBound)
        return bounds.slice(.h, offset: offset, extent: min(widths[index], max(0, bounds.width - offset)))
    }
}

@MainActor private let scrollingFractionKey = TreeNodeUserDataKey<Double>(key: "scrollingColumnWidth")

extension TreeNode {
    /// Remember a column's preferred size independently of its ordinary tile
    /// weight. A leaf carries the preference through flattening or wrapping.
    @MainActor var scrollingFraction: Double {
        get {
            getUserData(key: scrollingFractionKey)
                ?? anyLeafWindowRecursive?.getUserData(key: scrollingFractionKey)
                ?? (1.0 / Double(nodeWorkspace?.scrollingCapacity ?? 2))
        }
        set {
            let width = ScrollingGeometry.clamp(newValue)
            putUserData(key: scrollingFractionKey, data: width)
            if self is TilingContainer {
                for leaf in allLeafWindowsRecursive {
                    leaf.putUserData(key: scrollingFractionKey, data: width)
                }
            }
        }
    }
}

/// Calculating a viewport never creates a container, reads global focus, or
/// updates MRU. Desk previews can therefore use it on an inactive tree.
@MainActor
struct ScrollingViewport {
    let root: TilingContainer
    let columns: [TreeNode]
    let preferredWidths: [Double]
    let geometry: ScrollingGeometry
    let focusedWindow: Window?
    let movingForward: Bool
    var firstIndex: Int { geometry.range.lowerBound }
    var visibleCount: Int { geometry.range.count }
    var equalCapacity: Int? {
        guard let width = preferredWidths.first else { return nil }
        let count = Int((1 / width).rounded())
        guard (1...5).contains(count),
              preferredWidths.allSatisfy({ abs($0 - 1 / Double(count)) < 0.00001 }) else { return nil }
        return count
    }
    var isSplit: Bool { columns.first !== root }

    init?(_ workspace: Workspace, focused: Window?) {
        guard workspace.scrollingEnabled,
              let root = workspace.children.first(where: { $0 is TilingContainer }) as? TilingContainer,
              let recent = root.mostRecentLiveTilingWindow else { return nil }
        let columns = root.layout == .tiles && root.orientation == .h
            ? root.children.filter { $0.mostRecentLiveTilingWindow != nil }
            : [root]
        guard !columns.isEmpty else { return nil }
        self.root = root
        self.columns = columns
        let anchor = workspace.scrollingAnchors[workspace.scrollingDisplayKey]
        let selected = [focused, anchor?.focused].compactMap { $0 }.first {
            $0.lifeStatus.isInhabited && $0.childBelow(root) != nil
        } ?? recent
        focusedWindow = selected
        let active = selected.childBelow(root).flatMap { columns.firstIndex(of: $0) } ?? 0
        let first = anchor?.first.flatMap { columns.firstIndex(of: $0) } ?? anchor?.index ?? 0
        let monitor = workspace.workspaceMonitorInfo
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
        preferredWidths = columns.map(\.scrollingFraction)
        geometry = ScrollingGeometry(bounds: workspace.tilingBounds(monitor.visibleRectPaddedByOuterGaps),
                                     gap: CGFloat(gaps.inner.horizontal), fractions: preferredWidths,
                                     first: first, focus: active)
        movingForward = geometry.range.lowerBound >= (anchor?.index ?? 0)
    }

    func columnIndex(of window: Window) -> Int? {
        guard let branch = window.childBelow(root) else { return nil }
        return isSplit ? columns.firstIndex(of: branch) : 0
    }

    func isSuppressed(_ window: Window) -> Bool {
        guard isSplit, let branch = window.childBelow(root) else { return false }
        return !columns[geometry.range].contains(branch)
    }

    func setWidth(_ points: CGFloat, at index: Int) {
        let scale = geometry.bounds.width + geometry.gap
        guard scale > 0, columns.indices.contains(index) else { return }
        columns[index].scrollingFraction = (points + geometry.gap) / scale
    }
}

extension Workspace {
    // A selected count deliberately replaces any hand-resized widths. Leave
    // normal tile weights alone and let future columns inherit the same target.
    @MainActor func clearScrollingWidths() {
        func clear(_ node: TreeNode) {
            node.cleanUserData(key: scrollingFractionKey)
            if let parent = node as? TilingContainer { parent.children.forEach(clear) }
        }
        for child in children where child is TilingContainer { clear(child) }
    }

    @MainActor var scrollingViewport: ScrollingViewport? { ScrollingViewport(self, focused: nil) }

    @MainActor func prepareScrollingViewport() -> ScrollingViewport? {
        guard scrollingEnabled, let view = ScrollingViewport(self, focused: globalFocus.windowOrNil) else { return nil }
        let key = scrollingDisplayKey
        let first = view.columns[view.firstIndex]
        if scrollingAnchors[key]?.first !== first || scrollingAnchors[key]?.index != view.firstIndex ||
            scrollingAnchors[key]?.focused !== view.focusedWindow {
            scrollingAnchors[key] = ScrollingAnchor(first: first, index: view.firstIndex, focused: view.focusedWindow)
        }
        return view
    }

    @MainActor func restoreScrolling(firstIndex: Int, preferredWidths: [Double]) {
        guard let view = scrollingViewport, view.columns.indices.contains(firstIndex),
              preferredWidths.count == view.columns.count else { return }
        for (column, width) in zip(view.columns, preferredWidths) { column.scrollingFraction = width }
        let first = view.columns[firstIndex]
        scrollingAnchors[scrollingDisplayKey] = ScrollingAnchor(first: first, index: firstIndex,
                                                               focused: first.mostRecentLiveTilingWindow)
    }

    /// Ordering changes should be visible in place. Following the old first
    /// column during a swap could hide the very neighbor the user exchanged.
    @MainActor func keepScrollPositionAfterSwap() {
        guard scrollingEnabled, let anchor = scrollingAnchors[scrollingDisplayKey] else { return }
        anchor.first = rootTilingContainer.inhabitedChildren.getOrNil(atIndex: anchor.index)
    }

    /// A vertical split or accordion is a single column. Preserve it as a subtree
    /// the first time a neighboring window arrives rather than splitting the stack.
    @MainActor func tilingContainerForNewColumn() -> TilingContainer {
        let root = rootTilingContainer
        guard scrollingEnabled, root.orientation != .h || root.layout != .tiles else { return root }
        let binding = root.unbindFromParent()
        let columns = TilingContainer.newHTiles(parent: self, adaptiveWeight: binding.adaptiveWeight, index: binding.index)
        if !root.children.isEmpty {
            root.bind(to: columns, adaptiveWeight: WEIGHT_AUTO, index: 0)
        }
        return columns
    }

    @MainActor func newScrollingColumnBinding() -> BindingData {
        let root = tilingContainerForNewColumn()
        let selected = globalFocus.windowOrNil?.childBelow(root) ?? root.mostRecentLiveTilingWindow?.childBelow(root)
        let index = selected?.ownIndex(in: .all).map { $0 + 1 } ?? INDEX_BIND_LAST
        return BindingData(parent: root, adaptiveWeight: WEIGHT_AUTO, index: index)
    }
}
