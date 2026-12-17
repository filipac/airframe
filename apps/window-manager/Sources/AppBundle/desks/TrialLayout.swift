import AirframeProtocol
import AppKit
import Common

/// A one-shot transfer between two signed trials. Logical IDs only link records
/// inside this file. Only a matching macOS window, owner PID and bundle may be
/// rebound. No shell command, open document title or application launch is saved.
struct TrialLayout: Codable, Sendable {
    var version = 1
    var desks: [Desk]
    var links: [String: String]?
    var frames: [Frame]?

    struct Frame: Codable, Sendable {
        let id: UInt32
        let pid: Int32
        let bounds: Bounds
        struct Bounds: Codable, Sendable {
            let X: CGFloat
            let Y: CGFloat
            let Width: CGFloat
            let Height: CGFloat
            var rect: CGRect { CGRect(x: X, y: Y, width: Width, height: Height) }
        }
    }

    struct Desk: Codable, Sendable {
        var snapshot: DesktopSnapshot
        var roots: [String: Node]?
        var floating: [String: CGRect]?
        var fullscreenWithoutGaps: [UInt64]?
        var viewport: [String: Viewport]?
        var overrides: ScreenModeOverrides?
        var configured: DeskScreenModes?

        var name: String { snapshot.desks?.active ?? "" }
    }

    struct Viewport: Codable, Sendable {
        let first: Int
        let widths: [Double]
        let manual: [Int]?
        let centered: Bool?
        let fullWidth: Int?
        var pinWindow: UInt64?
        var pinSide: String?
        var pinWidth: Double?
        var pinOriginalWidth: Double?
        var movingWindow: UInt64?
        var pinFocusOverride: Bool?
        var configuredPinFocus: Bool?
        var options: ScrollingOptions?
        var defaults: ScrollingOptions?
    }

    struct Node: Codable, Sendable {
        var window: UInt64?
        var layout: String?
        var weight: Double = 1
        var recent: UInt64?
        var children: [Node] = []
        var tabs: Bool?
        var detachedTab: TabLink?

        struct TabLink: Codable, Sendable {
            let window: UInt64
            let index: Int
        }

        @MainActor static func capture(_ node: TreeNode) -> Node? {
            let weight = (node.parent as? TilingContainer).map { Double(node.getWeight($0.orientation)) } ?? 1
            if let leaf = node as? Window {
                guard leaf.lifeStatus.isInhabited else { return nil }
                var saved = Node(window: leaf.windowId.rawId, weight: max(1, weight))
                if let tab = leaf.detachedTab, let workspace = tab.workspace, workspace === leaf.nodeWorkspace {
                    // A leaf can prefer tabs even when its old partner is gone.
                    saved.tabs = true
                    if let partner = tab.window, workspace === partner.nodeWorkspace,
                       partner.lifeStatus.isInhabited, partner.parent is TilingContainer {
                        saved.detachedTab = TabLink(window: partner.windowId.rawId, index: tab.index)
                    }
                }
                return saved
            }
            guard let branch = node as? TilingContainer else { return nil }
            let children = branch.children.compactMap { capture($0) }
            guard !children.isEmpty else { return nil }
            return Node(layout: toLayoutString(tc: branch), weight: max(1, weight),
                        recent: branch.mostRecentLiveTilingWindow?.windowId.rawId, children: children,
                        tabs: branch.isTabbed ? true : nil)
        }

        func isValid(_ allowed: Set<UInt64>, used: inout Set<UInt64>, depth: Int = 0) -> Bool {
            guard depth <= 64, weight.isFinite, weight > 0, weight < 1_000_000_000 else { return false }
            if let window {
                if let tab = detachedTab {
                    guard tab.window != window, allowed.contains(tab.window), (0...1).contains(tab.index) else { return false }
                }
                return depth > 0 && children.isEmpty && allowed.contains(window) && used.insert(window).inserted
            }
            guard let layout, ["h_tiles", "v_tiles", "h_accordion", "v_accordion"].contains(layout) else { return false }
            return children.allSatisfy { $0.isValid(allowed, used: &used, depth: depth + 1) }
        }

        /// Older trials expose the outer split and its groups. Where a nested
        /// tile was visible, use its measured extent for the inner ratio.
        static func legacy(_ space: DesktopSnapshot.Space, sizes: [UInt64: CGSize]) -> Node {
            let groups = space.groups.compactMap { group -> Node? in
                guard let first = group.windows.first else { return nil }
                let weight = max(1, group.weight)
                if group.windows.count == 1 { return Node(window: first, weight: weight) }
                let horizontal = group.layout.hasPrefix("h_")
                let measured = group.layout.hasSuffix("_tiles") && group.windows.allSatisfy { sizes[$0] != nil }
                let leaves = group.windows.map { id in
                    let size = sizes[id]
                    let length = horizontal ? size?.width : size?.height
                    return Node(window: id, weight: measured ? max(1, Double(length ?? 1)) : 1)
                }
                return Node(layout: group.layout, weight: weight, recent: group.recent, children: leaves)
            }
            let recent = space.activeGroup.flatMap { space.groups.indices.contains($0) ? space.groups[$0].recent : nil }
            return Node(layout: space.layout, recent: recent, children: groups)
        }
    }

    static func read(_ path: String) throws -> TrialLayout {
        let url = URL(fileURLWithPath: path)
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 16_777_216 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let layout = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard layout.valid else { throw CocoaError(.fileReadCorruptFile) }
        return layout
    }

    var valid: Bool {
        guard version == 1, (1...12).contains(desks.count), Set(desks.map(\.name)).count == desks.count else { return false }
        for desk in desks {
            if let columns = desk.overrides?.columns, !columns.values.allSatisfy({ (1...5).contains($0) }) { return false }
            let state = desk.snapshot
            let native = state.windows.compactMap(\.nativeId)
            guard !native.contains(0), Set(native).count == native.count,
                  Set(state.windows.map(\.workspace)).isSubset(of: Set(state.workspaces.map(\.name))),
                  state.status.instance == desks.first?.snapshot.status.instance,
                  state.desks?.suspended != true,
                  Set(state.windows.map(\.id)).count == state.windows.count,
                  Set(state.workspaces.map(\.name)).count == state.workspaces.count else { return false }
            let windows = Dictionary(grouping: state.windows, by: \.workspace)
            for space in state.workspaces {
                guard !space.name.isEmpty else { return false }
                let allowed = Set((windows[space.name] ?? []).map(\.id))
                let root = desk.roots?[space.name] ?? Node.legacy(space, sizes: [:])
                var used = Set<UInt64>()
                guard root.isValid(allowed, used: &used) else { return false }
            }
        }
        return true
    }
}

extension TrialLayout.Desk {
    @MainActor init(snapshot: DesktopSnapshot, tree: DeskTree) {
        self.init(snapshot: snapshot)
        overrides = DeskActions.modeOverrides[name]
        configured = config.desks.screenModes[name]
        var roots: [String: TrialLayout.Node] = [:]
        var viewport: [String: TrialLayout.Viewport] = [:]
        var floating: [String: CGRect] = [:]
        var fullscreenWithoutGaps: [UInt64] = []
        for workspace in tree.workspaces.values {
            if let root = workspace.children.first(where: { $0 is TilingContainer }) {
                roots[workspace.name] = TrialLayout.Node.capture(root)
            }
            if let view = workspace.scrollingViewport {
                let manual = view.columns.indices.filter { view.columns[$0].scrollingFraction != nil }
                viewport[workspace.name] = .init(first: view.firstIndex, widths: view.preferredWidths, manual: manual,
                                                 centered: view.geometry.centered, fullWidth: view.fullWidthIndex,
                                                 pinWindow: view.pin?.branch.mostRecentLiveTilingWindow?.windowId.rawId,
                                                 pinSide: view.pin?.edge.rawValue, pinWidth: workspace.scrollingPin?.fraction,
                                                 pinOriginalWidth: view.pin?.branch.scrollingFraction,
                                                 movingWindow: view.focusedWindow?.windowId.rawId,
                                                 pinFocusOverride: workspace.pinFocusOverride,
                                                 configuredPinFocus: workspace.configuredPinFocus,
                                                 options: workspace.scrollingOverrides, defaults: config.desks.scrolling)
            }
            for window in workspace.allInhabitedLeafWindowsRecursive {
                if window.noOuterGapsInFullscreen { fullscreenWithoutGaps.append(window.windowId.rawId) }
                if window.isFloating, let rect = window.pendingFloatingFrame ?? window.preCenterFocusFrame ??
                    window.preFullscreenFrame ?? window.preParkFrame ?? window.lastFloatingFrame {
                    floating[String(window.windowId.rawId)] = CGRect(origin: rect.topLeftCorner.asCGPoint, size: rect.size)
                }
            }
        }
        self.roots = roots
        self.viewport = viewport
        self.floating = floating
        self.fullscreenWithoutGaps = fullscreenWithoutGaps
    }
}
