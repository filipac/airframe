import AppKit
import Common

/// A pin is a projection. Never move a branch in the tile tree to pin it.
/// Remember one member as a fallback if normalization unwraps a single leaf.
@MainActor
final class ScrollingPin {
    enum Edge: String, Codable { case left, right }
    weak var branch: TreeNode?
    weak var member: Window?
    let edge: Edge
    var fraction: Double?

    init(branch: TreeNode, edge: Edge, fraction: Double? = nil) {
        self.branch = branch
        self.member = branch.mostRecentLiveTilingWindow
        self.edge = edge
        self.fraction = fraction
    }

    func resolve(in columns: [TreeNode], root: TilingContainer) -> TreeNode? {
        if let branch, columns.contains(branch) { return branch }
        guard let member, member.lifeStatus.isInhabited, let top = member.childBelow(root),
              columns.contains(top) else { return nil }
        return top
    }
}

@MainActor
struct ScrollingPinnedFrame {
    let branch: TreeNode
    let edge: ScrollingPin.Edge
    let frame: Rect
    let remaining: Rect
    let fraction: Double

    init?(_ workspace: Workspace, root: TilingContainer, columns: [TreeNode], capacity: Int, bounds: Rect, gap: CGFloat) {
        guard let pin = workspace.scrollingPin, capacity > 1, columns.count > 1,
              let branch = pin.resolve(in: columns, root: root) else { return nil }
        let auto = 1.0 / Double(workspace.fixedColumnWidths ? capacity : min(columns.count, capacity))
        let scale = bounds.width + gap
        // Leave at least a third of the screen and 320 points for a moving
        // column. On a tiny display suspend the pin without losing its side.
        let minWidth = max(240, scale * 0.2 - gap)
        let maxWidth = min(scale * 2 / 3 - gap, bounds.width - gap - 320)
        guard maxWidth >= minWidth, scale > 0 else { return nil }
        let preference = pin.fraction ?? branch.scrollingFraction ?? auto
        let width = min(maxWidth, max(minWidth, ScrollingGeometry.clamp(preference) * scale - gap))
        let left = pin.edge == .left
        self.branch = branch
        self.edge = pin.edge
        fraction = (width + gap) / scale
        frame = bounds.slice(.h, offset: left ? 0 : bounds.width - width, extent: width)
        remaining = bounds.slice(.h, offset: left ? width + gap : 0, extent: bounds.width - gap - width)
    }
}

extension ScrollingViewport {
    func isPinned(_ window: Window) -> Bool {
        guard let pin else { return false }
        return window.childBelow(root) === pin.branch
    }

    func width(of window: Window) -> CGFloat? {
        isPinned(window) ? pin?.frame.width : columnIndex(of: window).map { geometry.widths[$0] }
    }

    func setWidth(_ points: CGFloat, of window: Window) {
        if isPinned(window) {
            let scale = available.width + geometry.gap
            guard scale > 0 else { return }
            root.nodeWorkspace?.scrollingPin?.fraction = min(2 / 3, ScrollingGeometry.clamp((points + geometry.gap) / scale))
        } else if let index = columnIndex(of: window) {
            setWidth(points, at: index)
        }
    }

    /// With wrap enabled, focus follows the complete physical order, including
    /// parked columns. Going back to the adjacent *visible* column after a wrap
    /// would trap a two-slot strip in a loop between the pin and its last page.
    /// Without wrap, return to the visible neighbor when leaving the pin.
    func horizontalDestination(from window: Window, right: Bool, wrap: Bool) -> Window? {
        guard let pin else { return nil }
        if root.nodeWorkspace?.focusPinned == false {
            // A direct click can still enter the pin. Either arrow returns to
            // the previous moving column without advancing it by an extra step.
            if isPinned(window) { return focusedWindow ?? columns.first?.mostRecentLiveTilingWindow }
            guard let index = columnIndex(of: window) else { return nil }
            let next = index + (right ? 1 : -1)
            guard wrap || columns.indices.contains(next) else { return nil }
            return columns[(next + columns.count) % columns.count].mostRecentLiveTilingWindow
        }
        let towardPin = right == (pin.edge == .right)
        if isPinned(window) {
            guard !towardPin || wrap else { return nil }
            let positions = wrap ? columns.indices : geometry.range
            let target = right ? positions.first : positions.last
            return target.flatMap { columns[$0].mostRecentLiveTilingWindow }
        }
        guard let index = columnIndex(of: window) else { return nil }
        let next = index + (right ? 1 : -1)
        if columns.indices.contains(next) { return columns[next].mostRecentLiveTilingWindow }
        return towardPin || wrap ? pin.branch.mostRecentLiveTilingWindow : nil
    }
}
