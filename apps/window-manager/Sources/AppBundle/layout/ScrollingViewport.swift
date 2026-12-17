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

/// Only whole columns get native frames. A cropped preview of the next column
/// can occupy the space between a whole column and the edge of this display.
/// Each fraction includes its share of a divider, even on odd-sized screens.
struct ScrollingGeometry {
    let bounds: Rect
    let gap: CGFloat
    let widths: [CGFloat]
    let range: Range<Int>

    let centered: Bool
    private let inset: CGFloat

    struct Edge {
        let index: Int
        let isLeft: Bool
        let frame: Rect
        let fullWidth: CGFloat
    }

    init(bounds: Rect, gap: CGFloat, fractions: [Double], first: Int, focus: Int,
         maximum: Int = 5, centered: Bool = false) {
        self.centered = centered
        self.bounds = bounds
        let gap = max(0, min(gap, bounds.width / 8))
        self.gap = gap
        let widths = fractions.map {
            max(1, (bounds.width + gap) * CGFloat(Self.clamp($0)) - gap)
        }
        self.widths = widths
        guard widths.indices.contains(focus) else {
            range = 0..<0
            inset = 0
            return
        }
        let maximum = min(5, max(1, maximum))
        if centered {
            // Reserve the focused column first, then fit complete neighbors.
            // Never slide it away from center to fill space at either end.
            var start = focus
            var end = focus + 1
            var left = max(0, (bounds.width - widths[focus]) / 2)
            var right = left
            while end - start < maximum {
                let fitsLeft = start > 0 && left + 0.0001 >= gap + widths[start - 1]
                let fitsRight = end < widths.count && right + 0.0001 >= gap + widths[end]
                if fitsLeft && (!fitsRight || left > right) {
                    start -= 1
                    left -= gap + widths[start]
                } else if fitsRight {
                    right -= gap + widths[end]
                    end += 1
                } else { break }
            }
            range = start..<end
            inset = max(0, left)
            return
        }

        // Keep the viewport still if the target already fits. Otherwise pan
        // only as far as necessary, then fill any room with adjacent columns.
        var start = max(0, min(first, focus))
        var end = focus + 1
        var used = widths[start..<end].reduce(0, +) + gap * CGFloat(focus - start)
        let limit = bounds.width + 0.0001
        while start < focus, used > limit || end - start > maximum {
            used -= widths[start] + gap
            start += 1
        }
        while end - start < maximum, end < widths.count, used + gap + widths[end] <= limit {
            used += widths[end] + gap
            end += 1
        }
        // A resize can free room for the previous column even while the next
        // one is still too wide. Keep the order and never squeeze a neighbor.
        while end - start < maximum, start > 0, used + gap + widths[start - 1] <= limit {
            start -= 1
            used += widths[start] + gap
        }
        range = start..<end
        // At the end of the strip, all hidden neighbors are to the left.
        // Align the last window with the right edge so a partial previous
        // column occupies the spare room on its actual side. Leave exact fits,
        // capped views and a strip with no hidden windows where they are.
        let room = bounds.width - used - gap
        inset = end == widths.count && start > 0 && Self.canPreview(room, of: widths[start - 1])
            ? room + gap : 0
    }

    private static func canPreview(_ room: CGFloat, of width: CGFloat) -> Bool {
        room >= 44 && room + 0.0001 < width
    }

    /// Edges are informational. They never enter the list of whole columns
    /// and never extend a real window into a neighboring monitor.
    var edges: [Edge] {
        guard let start = range.first, let end = range.last,
              let left = frame(at: start), let right = frame(at: end) else { return [] }
        var result: [Edge] = []
        func append(_ index: Int, left: Bool, room: CGFloat) {
            guard widths.indices.contains(index), Self.canPreview(room, of: widths[index]) else { return }
            let frame = bounds.slice(.h, offset: left ? 0 : bounds.width - room, extent: room)
            result.append(Edge(index: index, isLeft: left, frame: frame, fullWidth: widths[index]))
        }
        append(start - 1, left: true, room: left.minX - gap - bounds.minX)
        append(end + 1, left: false, room: bounds.maxX - right.maxX - gap)
        return result
    }

    static func clamp(_ fraction: Double) -> Double {
        fraction.isFinite ? min(1, max(0.2, fraction)) : 0.5
    }

    func frame(at index: Int) -> Rect? {
        guard range.contains(index) else { return nil }
        let offset = inset + widths[range.lowerBound..<index].reduce(0, +) + gap * CGFloat(index - range.lowerBound)
        return bounds.slice(.h, offset: offset, extent: min(widths[index], max(0, bounds.width - offset)))
    }
}

@MainActor private let scrollingFractionKey = TreeNodeUserDataKey<Double>(key: "scrollingColumnWidth")

extension TreeNode {
    /// Remember a column's preferred size independently of its ordinary tile
    /// weight. A leaf carries the preference through flattening or wrapping.
    @MainActor var scrollingFraction: Double? {
        get {
            getUserData(key: scrollingFractionKey)
                ?? anyLeafWindowRecursive?.getUserData(key: scrollingFractionKey)
        }
        set {
            let width = newValue.map(ScrollingGeometry.clamp)
            func update(_ node: TreeNode) {
                if let width {
                    node.putUserData(key: scrollingFractionKey, data: width)
                } else {
                    node.cleanUserData(key: scrollingFractionKey)
                }
                if let group = node as? TilingContainer { group.children.forEach(update) }
            }
            update(self)
        }
    }
}

/// Calculating a viewport never creates a container, reads global focus, or
/// updates MRU. Desk previews can therefore use it on an inactive tree.
@MainActor
struct ScrollingViewport {
    let root: TilingContainer
    let columns: [TreeNode]
    let capacity: Int
    let fixedWidths: Bool
    let pin: ScrollingPinnedFrame?
    let available: Rect
    var movingCapacity: Int { capacity - (pin == nil ? 0 : 1) }
    let fullWidthIndex: Int?
    let preferredWidths: [Double]
    let geometry: ScrollingGeometry
    let tabs: [WindowTabs]
    let focusedWindow: Window?
    let movingForward: Bool
    var firstIndex: Int { geometry.range.lowerBound }
    var visibleCount: Int { geometry.range.count }
    /// Recompute automatic widths from the number of live columns on every
    /// change. A stack is a single column. Never write these widths to a node.
    static func resolvedWidths(_ custom: [Double?], capacity: Int, fixed: Bool = false) -> [Double] {
        let share = 1.0 / Double(max(1, fixed ? capacity : min(custom.count, capacity)))
        return custom.map { $0 ?? share }
    }

    var isSplit: Bool { columns.first !== root }

    init?(_ workspace: Workspace, focused: Window?) {
        guard workspace.scrollingEnabled,
              let root = workspace.children.first(where: { $0 is TilingContainer }) as? TilingContainer,
              let recent = root.mostRecentLiveTilingWindow else { return nil }
        let allColumns = root.layout == .tiles && root.orientation == .h && !root.isTabGroup
            ? root.children.filter { $0.mostRecentLiveTilingWindow != nil }
            : [root]
        guard !allColumns.isEmpty else { return nil }
        self.root = root
        let monitor = workspace.workspaceMonitorInfo
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
        let bounds = workspace.tilingBounds(monitor.visibleRectPaddedByOuterGaps)
        available = bounds
        let gap = max(0, min(CGFloat(gaps.inner.horizontal), bounds.width / 8))
        let capacity = workspace.scrollingCapacity
        self.capacity = capacity
        fixedWidths = workspace.fixedColumnWidths
        let pin = ScrollingPinnedFrame(workspace, root: root, columns: allColumns, capacity: capacity, bounds: bounds, gap: gap)
        self.pin = pin
        let columns = pin.map { fixed in allColumns.filter { $0 !== fixed.branch } } ?? allColumns
        self.columns = columns
        let slots = capacity - (pin == nil ? 0 : 1)
        let anchor = workspace.scrollingAnchors[workspace.scrollingDisplayKey]
        let selected = [focused, anchor?.focused, recent].compactMap { $0 }.first {
            $0.lifeStatus.isInhabited && $0.childBelow(root) != nil && $0.childBelow(root) !== pin?.branch
        } ?? columns.first?.mostRecentLiveTilingWindow
        focusedWindow = selected
        let active = selected?.childBelow(root).flatMap { columns.firstIndex(of: $0) } ?? 0
        let first = anchor?.first.flatMap { columns.firstIndex(of: $0) } ?? anchor?.index ?? 0
        fullWidthIndex = workspace.scrollingFullWidthColumn.flatMap { columns.firstIndex(of: $0) }
        preferredWidths = Self.resolvedWidths(columns.map(\.scrollingFraction), capacity: slots, fixed: fixedWidths)
        var widths = preferredWidths
        if let fullWidthIndex { widths[fullWidthIndex] = 1 }
        let centered = workspace.scrollingCenterOnce === columns[active] ||
            ScrollingOptions.shouldCenter(workspace.columnCenter, widths: widths, active: active)
        let geometry = ScrollingGeometry(bounds: pin?.remaining ?? bounds, gap: gap, fractions: widths,
                                         first: first, focus: active, maximum: slots, centered: centered)
        self.geometry = geometry
        var tabs: [WindowTabs] = []
        if let pin, let bar = WindowTabs(pin.branch, frame: pin.frame) { tabs.append(bar) }
        for i in geometry.range where columns[i] is TilingContainer {
            if let frame = geometry.frame(at: i), let bar = WindowTabs(columns[i], frame: frame) {
                tabs.append(bar)
            }
        }
        self.tabs = tabs
        movingForward = geometry.range.lowerBound >= (anchor?.index ?? 0)
    }

    func projectedGeometry(_ branches: [TreeNode], focus: Int) -> ScrollingGeometry {
        var widths = Self.resolvedWidths(branches.map(\.scrollingFraction), capacity: movingCapacity, fixed: fixedWidths)
        if let fullWidthIndex, let index = branches.firstIndex(of: columns[fullWidthIndex]) { widths[index] = 1 }
        return ScrollingGeometry(bounds: geometry.bounds, gap: geometry.gap, fractions: widths,
                                 first: firstIndex, focus: focus, maximum: movingCapacity, centered: geometry.centered)
    }

    func columnIndex(of window: Window) -> Int? {
        guard let branch = window.childBelow(root) else { return nil }
        return isSplit ? columns.firstIndex(of: branch) : 0
    }

    func isSuppressed(_ window: Window) -> Bool {
        if let bar = tabs.first(where: { $0.group === window.parent }) { return bar.selected !== window }
        guard isSplit, let branch = window.childBelow(root) else { return false }
        return branch !== pin?.branch && !columns[geometry.range].contains(branch)
    }

    func setWidth(_ points: CGFloat, at index: Int) {
        let scale = geometry.bounds.width + geometry.gap
        guard scale > 0, columns.indices.contains(index) else { return }
        if index == fullWidthIndex { root.nodeWorkspace?.scrollingFullWidthColumn = nil }
        columns[index].scrollingFraction = (points + geometry.gap) / scale
    }
}

extension Workspace {
    // A selected count deliberately replaces any hand-resized widths. Leave
    // normal tile weights alone and let future columns inherit the same target.
    @MainActor func clearScrollingWidths() {
        scrollingFullWidthColumn = nil
        scrollingPin?.fraction = nil
        for child in children where child is TilingContainer { child.scrollingFraction = nil }
    }

    @MainActor var scrollingViewport: ScrollingViewport? { ScrollingViewport(self, focused: nil) }

    @MainActor func prepareScrollingViewport() -> ScrollingViewport? {
        guard scrollingEnabled, let view = ScrollingViewport(self, focused: globalFocus.windowOrNil) else { return nil }
        if let once = scrollingCenterOnce, let focus = view.focusedWindow,
           let i = view.columnIndex(of: focus), view.columns[i] !== once { scrollingCenterOnce = nil }
        let key = scrollingDisplayKey
        let first = view.columns[view.firstIndex]
        if scrollingAnchors[key]?.first !== first || scrollingAnchors[key]?.index != view.firstIndex ||
            scrollingAnchors[key]?.focused !== view.focusedWindow {
            scrollingAnchors[key] = ScrollingAnchor(first: first, index: view.firstIndex, focused: view.focusedWindow)
        }
        return view
    }

    @MainActor func restoreScrolling(firstIndex: Int, preferredWidths: [Double], manual: [Int]? = nil,
                                     centered: Bool = false, fullWidth: Int? = nil) {
        guard let view = scrollingViewport, view.columns.indices.contains(firstIndex),
              preferredWidths.count == view.columns.count else { return }
        // Old snapshots only saved effective widths. Their automatic value was
        // always 1/capacity, even when fewer columns were open.
        let saved = manual.map { Set($0) }
        let legacyShare = 1.0 / Double(view.capacity)
        for (index, column) in view.columns.enumerated() {
            let width = preferredWidths[index]
            let isManual = saved?.contains(index) ?? (abs(width - legacyShare) > 0.00001)
            column.scrollingFraction = isManual ? width : nil
        }
        scrollingCentered = centered
        scrollingFullWidthColumn = fullWidth.flatMap { view.columns.indices.contains($0) ? view.columns[$0] : nil }
        let first = view.columns[firstIndex]
        scrollingAnchors[scrollingDisplayKey] = ScrollingAnchor(first: first, index: firstIndex,
                                                               focused: first.mostRecentLiveTilingWindow)
    }

    /// Ordering changes should be visible in place. Following the old first
    /// column during a swap could hide the very neighbor the user exchanged.
    @MainActor func keepScrollPositionAfterSwap() {
        guard scrollingEnabled, let anchor = scrollingAnchors[scrollingDisplayKey] else { return }
        anchor.first = scrollingViewport?.columns.getOrNil(atIndex: anchor.index)
    }

    /// A vertical split or accordion is a single column. Preserve it as a subtree
    /// the first time a neighboring window arrives rather than splitting the stack.
    @MainActor func tilingContainerForNewColumn() -> TilingContainer {
        let root = rootTilingContainer
        guard scrollingEnabled, root.orientation != .h || root.layout != .tiles || root.isTabGroup else { return root }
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
