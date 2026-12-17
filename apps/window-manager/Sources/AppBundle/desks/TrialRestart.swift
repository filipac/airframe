import AirframeProtocol
import AppKit
import Common

@MainActor
enum TrialRestart {
    private(set) static var pending: [String: TrialLayout.Desk] = [:]
    private(set) static var links: [String: String]?
    private(set) static var previousDesk: String?
    private static var frames: [UInt32: TrialLayout.Frame] = [:]

    static func prepare(_ layout: TrialLayout?) {
        previousDesk = layout?.desks.first?.name
        links = layout?.links
        pending = Dictionary(uniqueKeysWithValues: (layout?.desks ?? []).map { ($0.name, $0) })
        frames = Dictionary((layout?.frames ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Native Spaces expose their real inventory on the first visit. A virtual
    /// desk shares its AX inventory with the active desk, so separate its
    /// windows before laying out or parking any of them.
    @discardableResult
    static func afterInventory() -> Bool {
        guard !pending.isEmpty, !DeskActions.suspended else { return false }
        let current = DeskActions.state?.active ?? ""
        let eligible = DeskActions.state?.names ?? [""]
        pending = pending.filter { eligible.contains($0.key) }
        let active = DeskTree.active
        let live = active.windows.values.compactMap { window -> (UInt32, MacWindow)? in
            guard let native = window.macApp.nativeWindowId(of: window.windowId),
                  window.isConventionalWindow, window.lifeStatus.isInhabited else { return nil }
            return (native, window)
        }
        let inventory = Dictionary(live, uniquingKeysWith: { first, _ in first })
        if !DeskActions.trackMembership {
            for name in eligible where name != current {
                guard let desk = pending.removeValue(forKey: name) else { continue }
                let tree = DeskActions.tree(name)
                let matches = desk.matches(inventory)
                for case let window as MacWindow in matches.values where active.windows[window.windowId] === window {
                    tree.receive(window, from: active)
                }
                tree.withTree {
                    gcMonitors()
                    Workspace.forceAssignWorkspaces()
                    desk.restore(matches, frames: frames, active: false)
                }
            }
        }
        defer {
            previousDesk = nil
            links = nil
            if pending.isEmpty { frames.removeAll() }
        }
        guard let desk = pending.removeValue(forKey: current) else { return false }
        desk.restore(desk.matches(inventory), frames: frames, active: true)
        return true
    }
}

extension TrialLayout.Desk {
    @MainActor func matches(_ live: [UInt32: MacWindow]) -> [UInt64: Window] {
        var found: [UInt64: Window] = [:]
        for saved in snapshot.windows {
            guard let id = saved.nativeId, let window = live[id],
                  saved.pid == window.app.pid, saved.bundleId == (window.app.rawAppBundleId ?? ""),
                  DeskTree.active.windows[window.windowId] === window else { continue }
            found[saved.id] = window
        }
        return found
    }

    @MainActor private func monitor(for id: Int, among displays: [MonitorInfo]) -> MonitorInfo? {
        guard let previous = snapshot.monitors.first(where: { $0.id == id }) else { return nil }
        if let uuid = previous.uuid, let display = displays.first(where: { $0.screenUUID == uuid }) { return display }
        let sameName = displays.filter { $0.name == previous.name }
        return sameName.singleOrNil() ?? sameName.first { $0.monitorAppKitNsScreenScreensId == previous.screenIndex }
    }

    /// Rebuild the model before the first layout pass. A missing window prunes
    /// just its leaf. New or unrelated windows stay in their assigned workspace.
    @MainActor func restore(_ matched: [UInt64: Window], frames: [UInt32: TrialLayout.Frame], active: Bool) {
        let matched = matched.filter { $0.value.isConventionalWindow && $0.value.lifeStatus.isInhabited }
        let displays = globalSortedMonitorInfos
        let connected = Set(snapshot.monitors.compactMap { monitor(for: $0.id, among: displays) == nil ? nil : $0.id })
        if let overrides, (configured ?? .init()).sameLayout(as: config.desks.screenModes[name]) {
            DeskActions.modeOverrides[name] = overrides
        }
        var measured: [UInt64: CGRect] = [:]
        for saved in snapshot.windows {
            guard let native = saved.nativeId, let sample = frames[native], sample.pid == saved.pid else { continue }
            measured[saved.id] = sample.bounds.rect
        }
        let sizes = measured.mapValues(\.size)
        let items = Dictionary(grouping: snapshot.windows, by: \.workspace)
        var spaces: [String: Workspace] = [:]
        for space in snapshot.workspaces {
            let workspace = Workspace.get(byName: space.name)
            spaces[space.name] = workspace
            if workspace.forceAssignedMonitorInfo == nil, let display = monitor(for: space.monitor, among: displays) {
                _ = display.bindWorkspace(workspace)
            }
        }
        // Detach the matched leaves together. Restoring one workspace at a time
        // would otherwise adopt another workspace's leaves as newly opened apps.
        for saved in snapshot.windows where spaces[saved.workspace] != nil {
            if let window = matched[saved.id], window.parent != nil { _ = window.unbindFromParent() }
        }
        var visible: Set<Point> = []
        for space in snapshot.workspaces {
            guard let workspace = spaces[space.name] else { continue }
            let root = roots?[space.name] ?? TrialLayout.Node.legacy(space, sizes: sizes)
            if let split = root.pruningMissing(matched) {
                let old = workspace.rootTilingContainer
                let placement = old.unbindFromParent()
                let restored = split.rebuild(in: workspace, index: placement.index, matches: matched)
                if !old.allLeafWindowsRecursive.isEmpty {
                    for child in old.children where !child.allLeafWindowsRecursive.isEmpty {
                        child.bind(to: restored, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                    }
                }
                workspace.scaleWeightsOnNextLayout = true
            }
            for saved in items[space.name] ?? [] {
                guard let window = matched[saved.id] else { continue }
                // Do not turn a popup, minimized or native-fullscreen window into a tile.
                if window.parent == nil {
                    if saved.layout == "floating" {
                        window.bindAsFloatingWindow(to: workspace)
                        if let rect = floating?[String(saved.id)] ?? measured[saved.id], !rect.isEmpty,
                           !rect.isInfinite, !rect.isNull {
                            let area = workspace.workspaceMonitorInfo.visibleRect
                            let origin = area.contains(CGPoint(x: rect.midX, y: rect.midY).asMyPoint) ? rect.origin.asMyPoint : nil
                            window.pendingFloatingFrame = area.fitting(rect.size, at: origin)
                            window.lastFloatingSize = window.pendingFloatingFrame?.size
                        }
                    } else {
                        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                    }
                }
                window.isFullscreen = saved.fullscreen
                window.noOuterGapsInFullscreen = fullscreenWithoutGaps?.contains(saved.id) == true
            }
            if let id = root.recent, let window = matched[id], window.nodeWorkspace === workspace { window.markAsMostRecentChild() }
            if let id = space.centerFocusedWindow, let window = matched[id], window.nodeWorkspace === workspace {
                workspace.centerFocusTarget = window
                window.markAsMostRecentChild()
            }
            if space.zoomed { workspace.zoomedGroupContainer = workspace.groupScope(focused: nil)?.container }
            if let view = viewport?[space.name], (configured ?? .init()).sameLayout(as: config.desks.screenModes[name]) {
                if view.configuredPinFocus == workspace.configuredPinFocus { workspace.pinFocusOverride = view.pinFocusOverride }
                if let id = view.pinWindow, let window = matched[id], window.nodeWorkspace === workspace,
                   let branch = window.childBelow(workspace.rootTilingContainer),
                   let edge = view.pinSide.flatMap(ScrollingPin.Edge.init(rawValue:)) {
                    branch.scrollingFraction = view.pinOriginalWidth
                    workspace.scrollingPin = ScrollingPin(branch: branch, edge: edge, fraction: view.pinWidth)
                }
                workspace.restoreScrolling(firstIndex: view.first, preferredWidths: view.widths, manual: view.manual,
                                           centered: view.centered == true, fullWidth: view.fullWidth)
                if var options = view.options {
                    options.followNewDefaults(from: view.defaults ?? .init(), to: config.desks.scrolling)
                    workspace.scrollingOverrides = options
                } else if view.centered != true {
                    workspace.scrollingOverrides.center = nil
                }
                if let id = view.movingWindow, let window = matched[id], window.nodeWorkspace === workspace {
                    workspace.scrollingAnchors[workspace.scrollingDisplayKey]?.focused = window
                }
            }
            let monitor = workspace.workspaceMonitorInfo
            // A disconnected screen must not steal another display’s visible workspace.
            if space.visible, connected.contains(space.monitor), visible.insert(monitor.rect.topLeftCorner).inserted {
                _ = monitor.setVisibleWorkspace(workspace)
            }
        }
        let selected = snapshot.workspaces.first(where: \.focused).flatMap { spaces[$0.name] }
        let focused = snapshot.focusedWindow.flatMap { matched[$0] }
        guard let workspace = selected ?? focused?.nodeWorkspace ?? spaces.values.first(where: \.isVisible) else { return }
        let window = focused.flatMap { $0.nodeWorkspace === workspace ? $0 : nil }
        window?.markAsMostRecentChild()
        if active {
            if window?.focusWindow() != true { _ = workspace.focusWorkspace() }
            resetClosedWindowsCache()
        } else {
            DeskTree.active.focus = DeskFocus(current: FrozenFocus(windowId: window?.windowId, workspaceName: workspace.name,
                                                                   monitorId_oneBased: workspace.workspaceMonitorInfo.monitorId_oneBased ?? 0),
                                              previous: nil, previousWorkspace: nil, date: .distantPast)
        }
    }
}

private extension TrialLayout.Node {
    func pruningMissing(_ matches: [UInt64: Window]) -> Self? {
        if let window { return matches[window] != nil ? self : nil }
        var result = self
        result.children = children.compactMap { $0.pruningMissing(matches) }
        return result.children.isEmpty ? nil : result
    }

    @MainActor func rebuild(in parent: NonLeafTreeNodeObject, index: Int, matches: [UInt64: Window]) -> TilingContainer {
        let orientation: Orientation = layout?.hasPrefix("v_") == true ? .v : .h
        let kind: Layout = layout?.hasSuffix("_accordion") == true ? .accordion : .tiles
        let group = TilingContainer(parent: parent, adaptiveWeight: CGFloat(weight), orientation, kind, index: index)
        group.isTabbed = tabs == true && children.count >= 2
        for child in children {
            if let id = child.window {
                guard let window = matches[id] else { continue }
                window.bind(to: group, adaptiveWeight: CGFloat(child.weight), index: INDEX_BIND_LAST)
                // Build 16 saved just the original partner and its position.
                let tab = child.detachedTab
                window.detachedTab = child.tabs == true || tab != nil
                    ? DetachedTab(window: tab.flatMap { matches[$0.window] }, workspace: group.nodeWorkspace, index: tab?.index ?? 1)
                    : nil
            } else {
                _ = child.rebuild(in: group, index: INDEX_BIND_LAST, matches: matches)
            }
        }
        if let recent, let leaf = matches[recent], leaf.childBelow(group) != nil { leaf.markAsMostRecentChild() }
        return group
    }
}
