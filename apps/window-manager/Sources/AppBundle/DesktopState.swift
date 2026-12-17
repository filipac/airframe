import AirframeProtocol
import AppKit
import Common

/// Capture only committed model values. No AX reads or refresh sessions on the query path.
@MainActor
final class DesktopState {
    static let shared = DesktopState()
    let instance = UUID()
    var ready = false
    private var titles: [OpaqueWindowId: (native: UInt32?, title: String)] = [:]
    private var fetching: Set<OpaqueWindowId> = []
    private var snapshot: DesktopSnapshot?
    private var serialized: String?

    var status: ManagerStatus {
        let role: ManagerStatus.Role
        if serverArgs.isReadOnly { role = .observing }
        else if !ready { role = .starting }
        else { role = TrayMenuModel.shared.isEnabled ? .managing : .disabled }
        return ManagerStatus(instance: instance, role: role)
    }

    var revision: UInt64 { snapshot?.revision ?? 0 }

    // AX focus can change while a mutating request is waiting for its refresh.
    // Reconcile it before accepting a client’s read-then-write token.
    func matchesRevision(_ expected: UInt64) -> Bool {
        refresh()
        return expected == revision
    }

    var event: ServerEvent {
        .stateChanged(revision: revision, instance: instance,
                      windowId: snapshot?.focusedWindow.map(OpaqueWindowId.init))
    }

    func json(statusOnly: Bool) throws -> String {
        if statusOnly { return String(decoding: try JSONEncoder().encode(status), as: UTF8.self) }
        if let serialized { return serialized }
        let result = String(decoding: try JSONEncoder().encode(snapshot ?? DesktopSnapshot(status: status)), as: UTF8.self)
        serialized = result
        return result
    }

    private func inventory() -> DesktopSnapshot {
        var next = DesktopSnapshot(status: status)
        next.modes = config.modes.keys.sorted()
        next.configPath = configUrl.path
        next.monitors = globalSortedMonitorInfos.enumerated().map { index, monitor in
            .init(id: index + 1, name: monitor.name, screenIndex: monitor.monitorAppKitNsScreenScreensId, isMain: monitor.isMain, uuid: monitor.screenUUID)
        }
        return next
    }

    /// The observer never instantiates a managed tree, executes config hooks or requests permissions.
    func observe() {
        ready = true
        commit(inventory())
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in Task { @MainActor in DesktopState.shared.observeDisplays() } }
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in Task { @MainActor in DesktopState.shared.observeDisplays() } }
    }

    private func observeDisplays() { commit(inventory()) }

    func refresh() {
        guard ready, !serverArgs.isReadOnly else { return }
        var next = inventory()
        next.desks = DeskActions.state
        let focus = globalFocus
        next.mode = activeMode
        var live: Set<OpaqueWindowId> = []
        addLayout(to: &next, workspaces: Workspace.all, selected: focus.workspace, focused: focus.windowOrNil) { window, native in
            let id = window.windowId
            live.insert(id)
            if self.titles[id]?.native != native { self.titles[id] = nil }
            if self.titles[id] == nil { self.fetchTitle(window) }
            return self.titles[id]?.title ?? ""
        }
        titles = titles.filter { live.contains($0.key) }
        commit(next)
    }

    /// The caller pins the running manager and explicitly names one destination.
    /// Capture every visited desk in a single main-actor turn. Never open a
    /// Space or fetch an AX title to make a restart backup.
    func trialLayout(instance client: UUID?) -> TrialLayout? {
        guard client == instance, ready, !serverArgs.isReadOnly, DeskActions.canMoveLayout,
              currentlyManipulatedWithMouseWindowId == nil else { return nil }
        let active = DeskActions.state?.active ?? ""
        let names = [active] + (DeskActions.state?.names ?? []).filter { $0 != active }
        var desks: [TrialLayout.Desk] = []
        for name in names {
            guard let tree = name == active ? DeskTree.active : DeskActions.trees[name] else { continue }
            let saved = tree === DeskTree.active ? DeskFocus.capture().current : tree.focus?.current
            let selected = saved.flatMap { tree.workspaces[$0.workspaceName] }
            let focused = selected?.allInhabitedLeafWindowsRecursive.first { $0.windowId == saved?.windowId }
            var state = inventory()
            state.revision = revision
            state.desks = name == active ? DeskActions.state : DeskActions.preview(name)?.0
            addLayout(to: &state, workspaces: tree.workspaces.values.sorted(), selected: selected, focused: focused) { _, _ in "" }
            desks.append(.init(snapshot: state, tree: tree))
        }
        // A second restart before visiting an inactive native desk must not
        // discard its pending tree or its custom split ratios.
        let captured = Set(desks.map(\.name))
        for name in names where !captured.contains(name) {
            if var saved = TrialRestart.pending[name] {
                saved.snapshot.status = status
                desks.append(saved)
            }
        }
        return TrialLayout(desks: desks, links: DeskActions.savedLinks)
    }

    /// No activation, title fetch, shared snapshot mutation or state-changed event.
    func deskPreview(_ target: String, instance client: UUID?) -> DesktopSnapshot? {
        guard client == instance, status.role == .managing,
              let (menu, tree) = DeskActions.preview(target) else { return nil }
        var preview = inventory()
        preview.desks = menu
        preview.revision = revision
        preview.mode = activeMode
        let saved = tree === DeskTree.active ? DeskFocus.capture().current : tree.focus?.current
        let selected = saved.flatMap { tree.workspaces[$0.workspaceName] }
        let focused = selected?.allInhabitedLeafWindowsRecursive.first { $0.windowId == saved?.windowId }
        addLayout(to: &preview, workspaces: tree.workspaces.values.sorted(), selected: selected, focused: focused) { window, native in
            guard let cached = (window as? MacWindow)?.lastKnownTitle, cached.native == native else { return "" }
            return cached.title
        }
        return preview
    }

    private func addLayout(to next: inout DesktopSnapshot, workspaces: [Workspace],
                           selected: Workspace?, focused: Window?,
                           title: (Window, UInt32?) -> String) {
        next.focusedMonitor = selected?.nodeMonitorInfo?.monitorId_oneBased
        next.focusedWindow = focused?.windowId.rawId
        for workspace in workspaces {
            guard let display = workspace.nodeMonitorInfo?.monitorId_oneBased else { continue }
            let scope = workspace.groupScope(focused: focused)
            let zoom = workspace.zoomedGroupScope(in: scope)
            let centered = workspace.centerFocusedWindow
            let viewport = workspace.scrollingViewport
            let groups: [DesktopSnapshot.Group] = scope.map { split in
                split.branches.enumerated().compactMap { index, node in
                    guard let recent = split.recentWindow(at: index) else { return nil }
                    return .init(windows: node.allInhabitedLeafWindowsRecursive.map { $0.windowId.rawId },
                                 recent: recent.windowId.rawId,
                                 layout: (node as? TilingContainer).map { toLayoutString(tc: $0) } ?? "window",
                                 weight: split.container.layout == .tiles ? node.getWeight(split.container.orientation) : 1)
                }
            } ?? []
            let root = workspace.children.compactMap { $0 as? TilingContainer }.first
            next.workspaces.append(.init(
                name: workspace.name, monitor: display, focused: workspace === selected,
                visible: workspace.isVisible,
                layout: (scope?.container ?? root).map { toLayoutString(tc: $0) } ?? "h_tiles",
                groups: groups, activeGroup: scope?.activeIndex, zoomed: zoom != nil,
                centerFocusedWindow: centered?.windowId.rawId,
                screenMode: workspace.scrollingEnabled ? "scrolling" : "tiling",
                scrollingFirst: viewport?.firstIndex, scrollingVisibleCount: viewport?.visibleCount,
                scrollingColumnCount: viewport?.columns.count, scrollingWidths: viewport?.preferredWidths,
                scrollingCapacity: workspace.scrollingEnabled ? workspace.scrollingCapacity : nil,
                scrollingCentered: viewport?.geometry.centered,
                scrollingFocusedColumn: viewport.flatMap { view in view.focusedWindow.flatMap { view.columnIndex(of: $0) } },
                scrollingFullWidthColumn: viewport?.fullWidthIndex,
                scrollingPreviewColumns: viewport?.geometry.edges.map(\.index),
                scrollingPinSide: viewport?.pin?.edge.rawValue,
                scrollingPinnedWindow: viewport?.pin?.branch.mostRecentLiveTilingWindow?.windowId.rawId,
                scrollingPinFocused: viewport?.pin.map { pin in
                    focused?.childBelow(workspace.rootTilingContainer) === pin.branch
                },
                columnControls: viewport.map { $0.controls(in: workspace, focused: focused) },
                tiledTabs: workspace === selected && zoom == nil && centered == nil && viewport == nil
                    ? focused.flatMap { TiledTabActions($0)?.controls } : nil
            ))
            for window in workspace.allInhabitedLeafWindowsRecursive {
                let id = window.windowId
                let native = (window as? MacWindow)?.macApp.nativeWindowId(of: id)
                next.windows.append(.init(
                    id: id.rawId, nativeId: native, pid: window.app.pid,
                    app: window.app.name ?? "?", bundleId: window.app.rawAppBundleId ?? "",
                    title: title(window, native), workspace: workspace.name,
                    layout: (try? toLayoutResult(w: window).get().toString()) ?? "unknown",
                    fullscreen: window.isFullscreen, suppressedByZoom: centered.map { $0 !== window } ??
                        zoom?.isSuppressed(window) ?? ((viewport?.isSuppressed(window) == true) ||
                            (window.parent as? TilingContainer)?.visibleTabs.map { $0.selected !== window } == true)
                ))
            }
        }
    }

    private func commit(_ values: DesktopSnapshot) {
        var next = values
        next.revision = snapshot?.revision ?? 0
        guard next != snapshot else { return }
        next.revision &+= 1
        snapshot = next
        serialized = nil
        if !serverArgs.isReadOnly && !isUnitTest { WindowDeck.shared.update(next) }
        broadcastEvent(event)
    }

    func fetchTitle(_ window: Window) {
        guard let window = window as? MacWindow else { return }
        let id = window.windowId
        guard ready, fetching.insert(id).inserted else { return }
        let native = window.macApp.nativeWindowId(of: id)
        Task.startUnstructured { @MainActor in
            let value = try? await window.getTitle(.nonCancellable)
            self.fetching.remove(id)
            guard MacWindow.allWindowsMap[id] === window, window.isBound else { return }
            if window.macApp.nativeWindowId(of: id) != native {
                self.fetchTitle(window)
                return
            }
            guard self.titles[id]?.title != value || self.titles[id] == nil else { return }
            self.titles[id] = (native, value ?? "")
            window.lastKnownTitle = self.titles[id]
            self.refresh()
        }
    }
}

func titleChangedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    guard let pid = ax.pid, let native = ax.containingNativeWindowId() else { return }
    Task.startUnstructured { @MainActor in
        if let window = Window.get(byNativeId: native, pid: pid) {
            DesktopState.shared.fetchTitle(window)
        }
    }
}
