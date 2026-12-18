import AppKit
import Common

@MainActor
private var activeRefreshTask: Task<(), any Error>? = nil

@MainActor
func invalidateLayout() {
    layoutGeneration &+= 1
    activeRefreshTask?.cancel()
    activeRefreshTask = nil
}

@MainActor
func scheduleCancellableCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) {
    activeRefreshTask?.cancel()
    activeRefreshTask = Task.startUnstructured { @MainActor in
        try checkCancellation()
        await runHeavyCompleteRefreshSession(
            event,
            assumeCancellable: true,
            optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces,
        )
    }
}

@MainActor
func runHeavyCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    assumeCancellable: Bool,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) async {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if !TrayMenuModel.shared.isEnabled || DeskActions.deferDuringNativeSlide() { return }
    let tree = DeskTree.active
    let res = await Result {
        try await $refreshSessionEvent.withValue(event) {
            let nativeFocused = try await getNativeFocusedWindow(.cancellable)
            if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
            guard tree === DeskTree.active, !DeskActions.suspended else { return }
            updateFocusCache(nativeFocused)

            if shouldLayoutWorkspaces && optimisticallyPreLayoutWorkspaces && !DeskActions.restoringNativeSpace {
                try await layoutWorkspaces()
            }

            await refreshModel_nonCancellable()
            try await refresh()
            guard tree === DeskTree.active, !DeskActions.suspended else { return }
            gcMonitors()

            updateTrayText()
            SecureInputPanel.shared.refresh()
            try await normalizeLayoutReason()
            if !isStartup { TrialRestart.afterInventory() }
            if shouldLayoutWorkspaces { try await layoutWorkspaces(afterInventory: true) }
            DesktopState.shared.refresh()
        }
    }
    switch res {
        case .success(()): break
        case .failure(let err as CancellationError): check(assumeCancellable || tree !== DeskTree.active || DeskActions.suspended, "Non cancellable refresh session was canceled: \(err) (\(type(of: err)))")
        case .failure(let err): die("Illegal error: \(err)")
    }
}

@MainActor
func runLightSession<T>(
    _ event: RefreshSessionEvent,
    _: RunSessionGuard,
    body: @MainActor () async throws -> T,
) async throws -> T {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    activeRefreshTask?.cancel() // Give priority to runSession
    activeRefreshTask = nil
    return try await $refreshSessionEvent.withValue(event) {
        let nativeFocused = try await getNativeFocusedWindow(.cancellable)
        if let nativeFocused { try await debugWindowsIfRecording(nativeFocused, .cancellable) }
        updateFocusCache(nativeFocused)
        let focusBefore = globalFocus.windowOrNil

        await refreshModel_nonCancellable()
        let result = try await body()
        await refreshModel_nonCancellable()

        let focusAfter = globalFocus.windowOrNil

        updateTrayText()
        SecureInputPanel.shared.refresh()
        // Native navigation already selected the frontmost window. Wait for the
        // new AX inventory before touching geometry or trying to raise a leaf.
        if !DeskActions.restoringNativeSpace {
            if !event.isFocusFollowsMouse {
                try await layoutWorkspaces()
            } else if focusBefore != focusAfter {
                AirframeEffects.shared.didLayout()
            }
            if !DeskActions.suspended && focusBefore != focusAfter {
                focusAfter?.nativeFocus() // syncFocusToMacOs
            }
        }
        DesktopState.shared.refresh()
        if !event.isFocusFollowsMouse { scheduleCancellableCompleteRefreshSession(event) }
        return result
    }
}

enum RunSessionGuard: Sendable {
    case forceRun

    @MainActor
    static var isServerEnabled: Self? { TrayMenuModel.shared.isEnabled ? forceRun : nil }
    @MainActor
    static func isServerEnabled(orIsEnableCommand command: (any Command)?) -> Self? {
        command is EnableCommand ? .forceRun : .isServerEnabled
    }
    @MainActor
    static func checkServerIsEnabledOrDie(fileId: MyFileId = #myFileId) -> Self {
        .isServerEnabled ?? dieT("server is disabled", fileId: fileId)
    }
}

@MainActor
func refreshModel_nonCancellable() async {
    if refreshSessionEvent?.isFocusFollowsMouse == true {
        await checkOnFocusChangedCallbacks_nonCancellable()
    } else {
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        await checkOnFocusChangedCallbacks_nonCancellable()
        normalizeContainers()
    }
}

@MainActor
private func refresh() async throws {
    // Garbage collect terminated apps and windows before working with all windows
    let tree = DeskTree.active
    let mapping = try await MacApp
        .refreshAllAndGetAliveWindowIds(frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    guard tree === DeskTree.active, !DeskActions.suspended else { return }
    let aliveWindowIds = mapping.values.flatMap(\.keys).toSet()
    DeskActions.pruneInactive(aliveWindowIDs: aliveWindowIds)

    for window in MacWindow.allWindows {
        if !aliveWindowIds.contains(window.windowId) {
            window.lifeStatus = .dead
            window.garbageCollect(skipClosedWindowsCache: false)
        }
    }
    for (app, windows) in mapping {
        for (windowId, lifeStatus) in windows {
            guard tree === DeskTree.active, !DeskActions.suspended else { return }
            guard DeskActions.accepts(windowId, in: app) else {
                MacWindow.allWindowsMap[windowId]?.lifeStatus = .invisible
                continue
            }
            try await MacWindow.getOrRegister(windowId: windowId, macApp: app).lifeStatus = lifeStatus
        }
    }

    guard try tree.completeWindowInventory() else { return }
    // Garbage collect workspaces after apps, because workspaces contain apps.
    Workspace.garbageCollectUnusedWorkspaces()
}

func refreshObs(_: AXObserver, _: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    Task.startUnstructured { @MainActor in
        if !TrayMenuModel.shared.isEnabled || DeskActions.suspended { return }
        scheduleCancellableCompleteRefreshSession(.ax(notif))
    }
}

enum OptimalHideCorner: Equatable {
    case bottomLeftCorner, bottomRightCorner
    case exterior(Point)

    /// Parking sends a window down and out of a bottom corner. Probe the
    /// entire quadrant, including diagonal and staggered displays. If both
    /// corners are enclosed, use the outermost lower-right edge of the desktop.
    static func forScrolling(on display: MonitorInfo, among monitors: [MonitorInfo]) -> Self {
        let edge = display.visibleRect
        let neighbors = monitors.filter {
            $0.rect.topLeftCorner != display.rect.topLeftCorner && $0.rect.maxY > edge.maxY - 1
        }
        if !neighbors.contains(where: { $0.rect.maxX > edge.maxX - 1 }) { return .bottomRightCorner }
        if !neighbors.contains(where: { $0.rect.minX < edge.minX + 1 }) { return .bottomLeftCorner }
        return .exterior(outerEdge(of: monitors, fallback: display))
    }

    static func outerEdge(of monitors: [MonitorInfo], fallback display: MonitorInfo) -> Point {
        let outermost = monitors.max {
            ($0.rect.maxY, $0.rect.maxX) < ($1.rect.maxY, $1.rect.maxX)
        } ?? display
        return outermost.rect.bottomRightCorner
    }
}

// AX reads suspend the main actor. A later layout (including disable) supersedes pending moves.
@MainActor private(set) var layoutGeneration: UInt = 0

@MainActor
func layoutWorkspaces(enabled: Bool = TrayMenuModel.shared.isEnabled, afterInventory: Bool = false) async throws {
    guard !enabled || !DeskActions.suspended else { return }
    layoutGeneration &+= 1
    let generation = layoutGeneration
    if !enabled {
        DeskActions.revealInactive()
        if !isUnitTest {
            AirframeEffects.shared.reset()
            ScrollingIndicators.reset()
            LayoutDebugOverlay.shared.isEnabled = false
        }
        for workspace in Workspace.all {
            workspace.zoomedGroupContainer = nil
            workspace.centerFocusTarget = nil
            workspace.allLeafWindowsRecursive.forEach { $0.unhideFromCorner() }
            // Disabling Airframe must bring back *all* columns, including ones
            // that never had an onscreen frame during this session.
            try await workspace.layoutWorkspace(projection: WorkspaceProjection(zoom: nil, centered: nil, scrolling: nil, enabled: false))
            guard generation == layoutGeneration else { return }
        }
        return
    }
    let monitors = globalUnsortedMonitorInfos
    var monitorToOptimalHideCorner: [Point: OptimalHideCorner] = [:]
    for monitor in monitors {
        let xOff = monitor.width * 0.1
        let yOff = monitor.height * 0.1
        // brc = bottomRightCorner
        let brc1 = monitor.rect.bottomRightCorner + Point(x: 2, y: -yOff)
        let brc2 = monitor.rect.bottomRightCorner + Point(x: -xOff, y: 2)
        let brc3 = monitor.rect.bottomRightCorner + Point(x: 2, y: 2)

        // blc = bottomLeftCorner
        let blc1 = monitor.rect.bottomLeftCorner + Point(x: -2, y: -yOff)
        let blc2 = monitor.rect.bottomLeftCorner + Point(x: xOff, y: 2)
        let blc3 = monitor.rect.bottomLeftCorner + Point(x: -2, y: 2)

        func contains(_ monitor: MonitorInfo, _ point: Point) -> Int { monitor.rect.contains(point) ? 1 : 0 }
        let important = 10

        let corner: OptimalHideCorner =
            monitors.sumOfInt { contains($0, blc1) + contains($0, blc2) + important * contains($0, blc3) } <
            monitors.sumOfInt { contains($0, brc1) + contains($0, brc2) + important * contains($0, brc3) }
            ? .bottomLeftCorner
            : .bottomRightCorner
        monitorToOptimalHideCorner[monitor.rect.topLeftCorner] = corner
    }

    // Reveal incoming groups on every display before moving any outgoing windows.
    var projections: [Workspace: WorkspaceProjection] = [:]
    for monitor in monitors {
        let workspace = monitor.visibleWorkspace
        let projection = try await workspace.prepareProjection()
        guard generation == layoutGeneration else { return }
        for window in workspace.allLeafWindowsRecursive where !projection.suppresses(window) {
            // The recursive layout reveals only the visible members. Avoid
            // repeatedly un-parking the hidden tabs on every AX notification.
            if projection.showsTabs && (window.parent as? TilingContainer)?.isTabbed == true { continue }
            window.unhideFromCorner()
        }
        try await workspace.layoutWorkspace(projection: projection)
        guard generation == layoutGeneration else { return }
        if projection.zoom != nil || projection.centered != nil || projection.scrolling != nil || !projection.tabs.isEmpty {
            projections[workspace] = projection
        }
    }
    for workspace in Workspace.all {
        let hidden = !workspace.isVisible
        let projection = projections[workspace]
        guard hidden || projection != nil else { continue }
        let monitor = workspace.workspaceMonitorInfo
        let corner = workspace.scrollingEnabled || projection?.tabs.isEmpty == false
            ? OptimalHideCorner.forScrolling(on: monitor, among: monitors)
            : monitorToOptimalHideCorner[monitor.rect.topLeftCorner] ?? .bottomRightCorner
        for window in workspace.allLeafWindowsRecursive where hidden || projection?.suppresses(window) == true {
            try checkCancellation()
            try await window.hideInCorner(corner)
            guard generation == layoutGeneration else { return }
        }
    }
    try await DeskActions.parkInactive(monitorToOptimalHideCorner, generation: generation)
    guard generation == layoutGeneration else { return }
    if !isUnitTest { AirframeEffects.shared.didLayout() }
    if afterInventory { DeskActions.didFinishNativeLayout() }
    ScrollingIndicators.update(projections)
    if !isUnitTest { LayoutDebugOverlay.shared.update() }
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}
