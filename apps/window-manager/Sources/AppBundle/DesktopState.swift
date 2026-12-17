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
            .init(id: index + 1, name: monitor.name, screenIndex: monitor.monitorAppKitNsScreenScreensId, isMain: monitor.isMain)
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
        next.focusedMonitor = globalFocus.workspace.workspaceMonitorInfo.monitorId_oneBased
        next.focusedWindow = globalFocus.windowOrNil?.windowId.rawId
        next.mode = activeMode
        var live: Set<OpaqueWindowId> = []
        for workspace in Workspace.all {
            guard let display = workspace.workspaceMonitorInfo.monitorId_oneBased else { continue }
            let zoom = workspace.zoomedGroupScope
            let centered = workspace.centerFocusedWindow
            let scope = zoom ?? workspace.groupScope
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
                name: workspace.name, monitor: display, focused: workspace == globalFocus.workspace,
                visible: workspace.isVisible,
                layout: (scope?.container ?? root).map { toLayoutString(tc: $0) } ?? "h_tiles",
                groups: groups, activeGroup: scope?.activeIndex, zoomed: zoom != nil,
                centerFocusedWindow: centered?.windowId.rawId
            ))
            for window in workspace.allInhabitedLeafWindowsRecursive {
                let id = window.windowId
                let native = (window as? MacWindow)?.macApp.nativeWindowId(of: id)
                live.insert(id)
                if titles[id]?.native != native { titles[id] = nil }
                if titles[id] == nil { fetchTitle(window) }
                next.windows.append(.init(
                    id: id.rawId, nativeId: native, pid: window.app.pid,
                    app: window.app.name ?? "?", bundleId: window.app.rawAppBundleId ?? "",
                    title: titles[id]?.title ?? "", workspace: workspace.name,
                    layout: (try? toLayoutResult(w: window).get().toString()) ?? "unknown",
                    fullscreen: window.isFullscreen, suppressedByZoom: centered.map { $0 !== window } ?? (zoom?.isSuppressed(window) == true)
                ))
            }
        }
        titles = titles.filter { live.contains($0.key) }
        commit(next)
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
