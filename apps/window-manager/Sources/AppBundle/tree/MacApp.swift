import AirframeProtocol
import AppKit
import Common

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    let nsApp: NSRunningApplication
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    private var windowsCount = 0
    var lastFocusedNativeWindowOpaqueId: OpaqueWindowId? = nil
    private var thread: Thread?
    private var setFrameJobs: [OpaqueWindowId: RunLoopJob] = [:]
    private struct Animation {
        let native: UInt32
        let target: CGRect
        var presented: CGRect
        let task: Task<Void, Never>
    }
    private var animating: [OpaqueWindowId: Animation] = [:]
    private var requests: [OpaqueWindowId: FrameRequest] = [:]
    // Never pruned: while the screen is locked, AX reports windows as gone, and closedWindowsCache matches
    // the windows re-detected after unlock by their OpaqueWindowId
    // todo: start prunning after we get rid of closedWindowsCache
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    @MainActor private static var focusJob: RunLoopJob? = nil

    /*conforms*/ var name: String? { nsApp.localizedName }
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }
    /*conforms*/ var bundlePath: String? { nsApp.bundleURL?.path }

    // todo think if it's possible to integrate this global mutable state to https://github.com/nikitabobko/AeroSpace/issues/1215
    //      and make deinitialization automatic in deinit
    @MainActor static var allAppsMap: [pid_t: MacApp] = [:]
    @MainActor private static var wipPids: [pid_t: AwaitableOneTimeBroadcastLatch] = [:]

    private init(
        _ nsApp: NSRunningApplication,
        _ axApp: AXUIElement,
        _ axSubscriptions: [AxSubscription],
        _ thread: Thread,
    ) {
        self.nsApp = nsApp
        self.axApp = .init(axApp)
        self.pid = nsApp.processIdentifier
        self.rawAppBundleId = nsApp.bundleIdentifier
        self.appId = nsApp.bundleIdentifier.flatMap { KnownBundleId.init(rawValue: $0) }
        assert(!axSubscriptions.isEmpty)
        self.appAxSubscriptions = .init(axSubscriptions)
        self.thread = thread
    }

    @MainActor @discardableResult static func getOrRegister(_ nsApp: NSRunningApplication) async throws -> MacApp? {
        if let allowed = serverArgs.onlyPID, nsApp.processIdentifier != allowed { return nil }
        // Don't perceive any of the lock screen windows as real windows
        // Otherwise, false positive ax notifications might trigger that lead to gcWindows
        if nsApp.bundleIdentifier == lockScreenAppBundleId { return nil }
        let pid = nsApp.processIdentifier
        // AX requests crash if you send them to yourself
        if pid == myPid { return nil }
        if nsApp.bundleIdentifier == KnownBundleId.ghostty.rawValue, AgentTerminal.shared.owns(pid: pid) { return nil }

        if let existing = allAppsMap[pid] { return existing }
        try checkCancellation()
        if let wip = wipPids[pid] {
            try await wip.await(.cancellable)
            return allAppsMap[pid]
        }
        let wip = AwaitableOneTimeBroadcastLatch()
        wipPids[pid] = wip

        let thread = Thread {
            $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: nsApp.idForDebug)) {
                let axApp = AXUIElementCreateApplication(nsApp.processIdentifier)
                let handlers: HandlerToNotifKeyMapping = unsafe [
                    (refreshObs, [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]),
                ]
                let job = RunLoopJob(.cancellable)
                let subscriptions = (try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers)) ?? []
                let isGood = !subscriptions.isEmpty
                let app = isGood ? MacApp(nsApp, axApp, subscriptions, Thread.current) : nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(nsApp.idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
    }

    func nativeWindowId(of windowId: OpaqueWindowId) -> UInt32? { windowIdMapping.forward[windowId] }

    func opaqueWindowId(of nativeWindowId: UInt32) -> OpaqueWindowId? { windowIdMapping.backward[nativeWindowId] }

    @MainActor private func getOrRegisterOpaqueWindowId(_ nativeWindowId: UInt32) -> OpaqueWindowId {
        if let existing = windowIdMapping.backward[nativeWindowId] { return existing }
        let windowId = OpaqueWindowId.nextUniqId()
        windowIdMapping.put(windowId, nativeWindowId)
        return windowId
    }

    func closeAndUnregisterAxWindow(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        cancelFrame(windowId)
        guard let nativeWindowId = windowIdMapping.forward[windowId] else { return }
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard let closeButton = window.get(Ax.closeButtonAttr) else { return }
            if AXUIElementPerformAction(closeButton.cast, kAXPressAction as CFString) == .success {
                windows.threadGuarded.removeValue(forKey: nativeWindowId)
            }
        }
    }

    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await withWindow(windowId, cm) { window, job in
            window.get(Ax.sizeAttr)
        }
    }

    // todo merge together with detectNewWindows
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let nativeWindowId = try await thread?.runInLoop(cm) { [nsApp, axApp, windows] job in
            try axApp.threadGuarded.get(Ax.focusedWindowAttr)
                .flatMap { try windows.threadGuarded.getOrRegisterAxWindow(windowId: $0.windowId, $0.ax.cast, nsApp, job) }?
                .windowId
        }
        guard let nativeWindowId else { return nil }
        let id = getOrRegisterOpaqueWindowId(nativeWindowId)
        guard DeskActions.accepts(id, in: self) else { return nil }
        return try await MacWindow.getOrRegister(windowId: id, macApp: self)
    }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly || LocalClient.fixtureID != nil { return }
        MacApp.focusJob?.cancel()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        if (!NSScreen.screensHaveSeparateSpaces || globalUnsortedMonitorInfos.count == 1) &&
            (lastFocusedNativeWindowOpaqueId == windowId || windowsCount == 1)
        {
            if #available(macOS 14, *) {
                nsApp.activate()
            } else {
                // Deprecated since #macos14
                nsApp.activate(options: .activateIgnoringOtherApps)
            }
        } else {
            MacApp.focusJob = withWindowAsync(windowId, .cancellable) { [nsApp] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                window.set(Ax.isMainAttr, true)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                if #available(macOS 14, *) {
                    nsApp.activate()
                } else {
                    // Deprecated since #macos14
                    nsApp.activate(options: .activateIgnoringOtherApps)
                }
            }
        }
    }

    @MainActor
    func cancelPendingGeometry() {
        for id in Set(setFrameJobs.keys).union(animating.keys) { cancelFrame(id) }
        MacApp.focusJob?.cancel()
    }

    func cancelFrame(_ id: OpaqueWindowId) {
        animating.removeValue(forKey: id)?.task.cancel()
        setFrameJobs.removeValue(forKey: id)?.cancel()
        requests[id] = nil
    }

    /// The same target often returns through AX move/resize notifications. Coalesce
    /// duplicates, then confirm actual geometry on the app's AX queue after invalidation.
    func setAxFrame(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?, verifyCurrent: Bool = false) {
        guard !serverArgs.isReadOnly, let native = nativeWindowId(of: windowId) else { return }
        if let run = animating[windowId], run.native == native, run.target.origin == topLeft?.asCGPoint, run.target.size == size { return }
        let request = FrameRequest(native: native, topLeft: topLeft, size: size)
        let policy = request.policy(previous: requests[windowId], verifyCurrent: verifyCurrent)
        if policy == .skip { return }
        cancelFrame(windowId)
        requests[windowId] = request
        // Both the immediate layout and the final animation task inherit the
        // release event. Never use a temporary reposition on a Space restore.
        let afterDrop: Bool
        if case .groupDragEnded(let source) = refreshSessionEvent { afterDrop = source == windowId }
        else { afterDrop = false }
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { [axApp] window, job in
            if policy == .verify, let actual = try AppBundle::getAxRect(window: window, job: job),
               request.matches(actual) { return }
            try disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, topLeft, size, job, recoverDisplayEdge: policy == .write, afterDrop: afterDrop)
            }
        }
    }

    /// Limit AX traffic to one in-flight frame per window. If an app takes 45 ms
    /// to resize, skip past the missing samples instead of accumulating a backlog.
    @MainActor
    func transition(_ id: OpaqueWindowId, from old: Rect?, to new: Rect, using transition: FrameTransition,
                    on display: Rect) {
        let target = CGRect(origin: new.topLeftCorner.asCGPoint, size: new.size)
        guard !serverArgs.isReadOnly, let native = nativeWindowId(of: id) else { return }
        let running = animating[id].flatMap { $0.native == native ? $0 : nil }
        if running?.target == target { return }
        // When holding a resize shortcut, continue from the last displayed frame,
        // never the previous (possibly distant) destination.
        let previous = running?.presented ?? old.map { CGRect(origin: $0.topLeftCorner.asCGPoint, size: $0.size) }
        let bounds = CGRect(origin: display.topLeftCorner.asCGPoint, size: display.size)
        let releasedHere: Bool
        if case .groupDragEnded(let window) = refreshSessionEvent { releasedHere = window == id }
        else { releasedHere = false }
        guard let start = transition.origin(previous: previous, target: target, display: bounds, fromDrag: releasedHere) else {
            setAxFrame(id, new.topLeftCorner, new.size)
            return
        }
        cancelFrame(id)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let started = CACurrentMediaTime()
            let duration = Double(transition.settings.durationMS) / 1000
            var last: CGRect?
            while !Task.isCancelled, self.nativeWindowId(of: id) == native {
                let elapsed = CACurrentMediaTime() - started
                if elapsed >= duration || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { break }
                let frame = transition.frame(from: start, to: target, at: max(0.06, elapsed / duration))
                if frame != last {
                    let wrote: Bool? = try? await self.withWindow(id, .cancellable) { [axApp] window, job in
                        try disableAnimations(app: axApp.threadGuarded, job) {
                            try setFrame(window, frame.origin.asMyPoint, frame.size, job, final: false)
                        }
                        return true
                    }
                    guard wrote == true else { break }
                    guard !Task.isCancelled, self.animating[id]?.native == native else { return }
                    self.animating[id]?.presented = frame
                    last = frame
                }
                let remaining = 1.0 / 60 - (CACurrentMediaTime() - started - elapsed)
                if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            }
            guard !Task.isCancelled else { return }
            self.animating[id] = nil
            if self.nativeWindowId(of: id) == native { self.setAxFrame(id, new.topLeftCorner, new.size) }
        }
        animating[id] = Animation(native: native, target: target, presented: start, task: task)
    }

    /// AX can report an intermediate size while a floating window is still restoring.
    @MainActor func transitionTarget(_ id: OpaqueWindowId) -> Rect? {
        guard let frame = animating[id]?.target else { return nil }
        return Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
    }

    @MainActor func finishTransitions() {
        for (id, run) in animating {
            cancelFrame(id)
            setAxFrame(id, run.target.origin.asMyPoint, run.target.size)
        }
    }

    /// Return true only for notifications generated by an in-flight transition.
    @MainActor func geometryChanged(_ id: OpaqueWindowId, dragging: Bool) -> Bool {
        if dragging { cancelFrame(id) }
        if animating[id] != nil { return true }
        requests[id]?.invalidated = true
        return false
    }

    func setAxFrameForTermination(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        cancelFrame(windowId)
        let semaphore = DispatchSemaphore(value: 0)
        let job = withWindowAsync(windowId, .nonCancellable) { [axApp] window, job in
            try? disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, topLeft, size, job)
            }
            semaphore.signal()
        }
        switch job.isCancelled {
            case true: return
            case false: _ = semaphore.wait(timeout: .now() + .milliseconds(500))
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.get(Ax.windowsAttr)?.count
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, job in
            try AppBundle::getAxRect(window: window, job: job)
        }
    }

    func getAxRectForTermination(_ windowId: OpaqueWindowId) -> Rect? {
        let future = CompletableFuture<Rect?>()
        let job = withWindowAsync(windowId, .nonCancellable) { window, job in
            future.complete(try AppBundle::getAxRect(window: window, job: job))
        }
        return switch job.isCancelled {
            case true: nil
            case false: future.blockingGet(timeout: .now() + .milliseconds(350)) ?? nil
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } == true
    }

    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> AxUiElementWindowType {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .window
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } == true
    }

    func setNativeFullscreen(_ windowId: OpaqueWindowId, _ value: Bool) {
        cancelFrame(windowId)
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.isFullscreenAttr, value)
        }
    }

    func setNativeMinimized(_ windowId: OpaqueWindowId, _ value: Bool) {
        cancelFrame(windowId)
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.minimizedAttr, value)
        }
    }

    func dumpWindowAxInfo(windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> [String: Json] {
        try await withWindow(windowId, cm) { window, job in
            dumpAxRecursive(window, .window)
        } ?? [:]
    }

    func dumpAppAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await thread?.runInLoop(cm) { [axApp] job in
            dumpAxRecursive(axApp.threadGuarded, .app)
        } ?? [:]
    }

    func getAxTitle(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        try await withWindow(windowId, cm) { window, job in
            window.get(Ax.titleAttr)
        }
    }

    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.get(Ax.isFullscreenAttr)
        }
    }

    func isMacosNativeMinimized(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.get(Ax.minimizedAttr)
        }
    }

    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            if window.get(Ax.isFullscreenAttr) == true { return .nativeFullscreen }
            try job.checkCancellation()
            if window.get(Ax.minimizedAttr) == true { return .nativeMinimized }
            return .normal
        }
    }

    @MainActor func getWindowLevel(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        guard let nativeWindowId = windowIdMapping.forward[windowId] else { return nil }
        return try await AppBundle::getWindowLevel(forNativeId: nativeWindowId, cm)
    }

    @MainActor static func refreshAllAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
    ) async throws -> [MacApp: [OpaqueWindowId: WindowLifeStatus]] {
        for app in MacApp.allAppsMap.values { // gc dead apps
            try checkCancellation()
            if app.nsApp.isTerminated {
                await app.destroy()
            }
        }
        if let allowed = serverArgs.onlyPID {
            guard let process = NSRunningApplication(processIdentifier: allowed),
                  let app = try await getOrRegister(process) else { return [:] }
            return [app: try await app.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId)]
        }
        return try await withThrowingTaskGroup(
            of: (MainActorRef<MacApp>, [OpaqueWindowId: WindowLifeStatus]).self,
            returning: [MacApp: [OpaqueWindowId: WindowLifeStatus]].self,
        ) { group in
            @MainActor func refreshTheApp(_ app: MacApp) {
                group.addTask { @Sendable @MainActor in
                    return (MainActorRef.init(app), try await app.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId))
                }
            }
            // Register new apps
            for nsApp in NSWorkspace.shared.runningApplications {
                try checkCancellation()
                if nsApp.activationPolicy == .regular, let app = try await MacApp.getOrRegister(nsApp) {
                    refreshTheApp(app)
                }
            }
            for app in MacApp.allAppsMap.values {
                try checkCancellation()
                // "About this Mac" window, TouchID, and a lot of other utility windows
                // We don't monitor them actively as we do for regular apps, but if a window of one of those utility
                // apps got focused it will end up in allAppsMap
                if app.nsApp.activationPolicy != .regular {
                    refreshTheApp(app)
                }
            }
            var result: [MacApp: [OpaqueWindowId: WindowLifeStatus]] = [:]
            for try await (macAppRef, windowIds) in group {
                result[macAppRef.value] = windowIds
            }
            return result
        }
    }

    @MainActor private func refreshAndGetAliveWindowIds(frontmostAppBundleId: String?) async throws -> [OpaqueWindowId: WindowLifeStatus] {
        if nsApp.isTerminated {
            await destroy()
            return [:]
        }
        guard let thread else { return [:] }
        var aliveOrInvisible = try await thread
            .runInLoop(.cancellable) { [nsApp, windows, axApp, bgTabsScheduledForPrune] (job) -> [UInt32: WindowLifeStatus] in
                var aliveOrInvisible: [UInt32: AxWindow] = windows.threadGuarded.filter { !bgTabsScheduledForPrune.contains($0.key) }
                var aliveWindowIds: Set<UInt32> = []
                // Second line of defence against lock screen. See the first line of defence: closedWindowsCache
                // Second and third lines of defence are technically needed only to avoid potential flickering
                if frontmostAppBundleId != lockScreenAppBundleId {
                    aliveOrInvisible = try aliveOrInvisible.filter {
                        try job.checkCancellation()
                        return $0.value.ax.containingNativeWindowId() != nil
                    }
                }

                for (id, window) in axApp.threadGuarded.get(Ax.windowsAttr) ?? [] {
                    try job.checkCancellation()
                    try aliveOrInvisible.getOrRegisterAxWindow(windowId: id, window, nsApp, job)
                    aliveWindowIds.insert(id)
                }

                windows.threadGuarded = aliveOrInvisible
                return aliveOrInvisible.keys.associate(with: { it in aliveWindowIds.contains(it) ? .alive : .invisible })
            }
        bgTabsScheduledForPrune = []
        windowsCount = aliveOrInvisible.count

        nonidempotentNativeTabSwapHeuristic(&aliveOrInvisible)

        var aliveOrInvisibleMap: [OpaqueWindowId: WindowLifeStatus] = [:]
        for (id, lifeStatus) in aliveOrInvisible {
            aliveOrInvisibleMap[getOrRegisterOpaqueWindowId(id)] = lifeStatus
        }
        for windowId in Set(setFrameJobs.keys).union(animating.keys) {
            if aliveOrInvisibleMap[windowId] == nil {
                cancelFrame(windowId)
            }
        }
        return aliveOrInvisibleMap
    }

    private var bgTabsScheduledForPrune: Set<UInt32> = []
    private var lifeStatusesOfLastRefresh: [UInt32: WindowLifeStatus] = [:]
    @MainActor private func nonidempotentNativeTabSwapHeuristic(_ aliveOrInvisible: inout [UInt32: WindowLifeStatus]) {
        let noLongerAlive = lifeStatusesOfLastRefresh.filter { (id, lifeStatus) in lifeStatus == .alive && aliveOrInvisible[id] != .alive }
        let becameAlive = aliveOrInvisible.filter { (id, lifeStatus) in lifeStatus == .alive && lifeStatusesOfLastRefresh[id] != .alive }
        lifeStatusesOfLastRefresh = aliveOrInvisible
        if let backgroundTabId = noLongerAlive.singleOrNil()?.key,
           let frontmostTabId = becameAlive.singleOrNil()?.key,
           DeskActions.maySwapTab(backgroundTabId, frontmostTabId, in: self)
        {
            let tabGroupWindowId = getOrRegisterOpaqueWindowId(backgroundTabId)
            windowIdMapping.put(tabGroupWindowId, frontmostTabId)
            aliveOrInvisible[backgroundTabId] = nil
            bgTabsScheduledForPrune.insert(backgroundTabId)
        }
    }

    private func destroy() async {
        _ = await Task.startUnstructured { @MainActor [pid] in _ = MacApp.allAppsMap.removeValue(forKey: pid) }.result
        for (_, job) in setFrameJobs {
            job.cancel()
        }
        setFrameJobs = [:]
        for run in animating.values { run.task.cancel() }
        animating = [:]
        requests = [:]
        thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in CFRunLoopStop(CFRunLoopGetCurrent()) }
        thread = nil // Disallow all future job submissions
    }

    private func withWindow<T>(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> T?,
    ) async throws -> T? {
        guard let nativeWindowId = windowIdMapping.forward[windowId] else { return nil }
        return try await thread?.runInLoop(cm) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return nil }
            return try body(window.ax, job)
        }
    }

    private func withWindowAsync(_ windowId: OpaqueWindowId, _ cm: CancellationMode, _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> ()) -> RunLoopJob {
        guard let nativeWindowId = windowIdMapping.forward[windowId] else { return .cancelled }
        return thread?.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return }
            try? body(window.ax, job)
        } ?? .cancelled
    }
}

struct FrameRequest: Sendable {
    let native: UInt32
    let topLeft: Point?
    let size: CGSize?
    var invalidated = false
    let time = ContinuousClock.now

    var fresh: Bool { !invalidated && time.duration(to: .now) < .seconds(1) }

    enum Policy { case skip, verify, write }

    // Cancelling AX jobs on a Space switch also drops the last request. In that
    // case compare against the real frame before sending even the first write.
    func policy(previous: FrameRequest?, verifyCurrent: Bool) -> Policy {
        if verifyCurrent { return .verify }
        guard let previous, sameTarget(previous) else { return .write }
        return previous.fresh ? .skip : .verify
    }

    func sameTarget(_ other: FrameRequest) -> Bool {
        native == other.native && topLeft == other.topLeft && size == other.size
    }

    static func settlingSize(actual: CGSize, target: CGSize) -> CGSize? {
        let dh = actual.height - target.height
        guard abs(actual.width - target.width) < 1, (1...32).contains(dh), target.height > 32 else { return nil }
        return CGSize(width: target.width, height: target.height - 16)
    }

    /// AX can report success while constraining the bottom-right resize handle
    /// to the adjacent screen. A drag can cross either edge by hundreds of
    /// points, leaving BOTH dimensions wrong. Compute the smallest translation
    /// that puts the old handle safely inside the destination before retrying.
    static func settlingOrigin(
        at origin: Point, actual: CGSize, target: CGSize, afterDrop: Bool = false,
        displayAt: (CGPoint) -> CGRect?,
    ) -> Point? {
        let dx = actual.width - target.width
        let dy = actual.height - target.height
        if afterDrop {
            guard dx >= 1 || dy >= 1 else { return nil }
        } else {
            // AppKit sometimes accepts the new origin but keeps the old
            // size when adding a tab bar pushes the resize handle below
            // the display. Retry only small, single-axis overruns.
            guard ((1...32).contains(dx) && abs(dy) < 1) ||
                  ((1...64).contains(dy) && abs(dx) < 1) else { return nil }
        }
        let frame = CGRect(origin: origin.asCGPoint, size: target)
        guard let display = displayAt(CGPoint(x: frame.midX, y: frame.midY)),
              display.contains(frame) else { return nil }
        if !afterDrop {
            if dy >= 1 {
                guard origin.y + actual.height > display.maxY else { return nil }
                let shifted = Point(x: origin.x, y: origin.y - ceil(dy) - 2)
                return shifted.y >= display.minY ? shifted : nil
            }
            guard origin.x + actual.width > display.maxX else { return nil }
            let shifted = Point(x: origin.x - ceil(dx) - 2, y: origin.y)
            return shifted.x >= display.minX ? shifted : nil
        }
        func inside(_ start: CGFloat, _ length: CGFloat, _ minEdge: CGFloat, _ maxEdge: CGFloat) -> CGFloat {
            guard start + length >= maxEdge else { return start }
            return max(minEdge, floor(maxEdge - length) - 2)
        }
        let shifted = Point(x: inside(origin.x, actual.width, display.minX, display.maxX),
                            y: inside(origin.y, actual.height, display.minY, display.maxY))
        return shifted == origin ? nil : shifted
    }

    func matches(_ actual: Rect) -> Bool {
        // AppKit snaps frame edges to backing pixels, including fractional Retina points.
        if let topLeft, abs(topLeft.x - actual.minX) >= 1 || abs(topLeft.y - actual.minY) >= 1 { return false }
        if let size, abs(size.width - actual.width) >= 1 || abs(size.height - actual.height) >= 1 { return false }
        return true
    }
}

private final class AxWindow {
    let windowId: UInt32
    let ax: AXUIElement
    // periphery:ignore
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(windowId: UInt32, _ ax: AXUIElement, _ axSubscriptions: [AxSubscription]) {
        self.windowId = windowId
        self.ax = ax
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    static func new(windowId: UInt32, _ ax: AXUIElement, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> AxWindow? {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (titleChangedObs, [kAXTitleChangedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        let subscriptions = try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers)
        return !subscriptions.isEmpty ? AxWindow(windowId: windowId, ax, subscriptions) : nil
    }
}

extension [UInt32: AxWindow] {
    @discardableResult fileprivate mutating func getOrRegisterAxWindow(
        windowId id: UInt32,
        _ axWindow: AXUIElement,
        _ nsApp: NSRunningApplication,
        _ job: RunLoopJob,
    ) throws -> AxWindow? {
        if let existing = self[id] { return existing }
        // Delay new window detection if mouse is down
        // It helps with apps that allow dragging their tabs out to create new windows
        // https://github.com/nikitabobko/AeroSpace/issues/1001
        if isLeftMouseButtonDown { return nil }

        if let window = try AxWindow.new(windowId: id, axWindow, nsApp, job) {
            self[id] = window
            return window
        } else {
            return nil
        }
    }
}

private func getAxRect(window: AXUIElement, job: RunLoopJob) throws -> Rect? {
    guard let topLeftCorner = window.get(Ax.topLeftCornerAttr) else { return nil }
    try job.checkCancellation()
    guard let size = window.get(Ax.sizeAttr) else { return nil }
    return Rect(topLeftX: topLeftCorner.x, topLeftY: topLeftCorner.y, width: size.width, height: size.height)
}

private func displayBounds(at point: CGPoint) -> CGRect? {
    var id = CGDirectDisplayID()
    var count: UInt32 = 0
    guard unsafe CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count == 1 else { return nil }
    return CGDisplayBounds(id)
}

private func setFrame(
    _ window: AXUIElement, _ topLeft: Point?, _ size: CGSize?, _ job: RunLoopJob,
    final: Bool = true, recoverDisplayEdge: Bool = false, afterDrop: Bool = false,
) throws {
    // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
    //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
    if let size { window.set(Ax.sizeAttr, size) }
    try job.checkCancellation()
    guard let topLeft else { return }
    window.set(Ax.topLeftCornerAttr, topLeft)
    try job.checkCancellation()
    guard let size, window.set(Ax.sizeAttr, size), final else { return }
    // Only read back the final write. Never repeatedly fight an application's
    // minimum size or interrupt a subsequent move with a delayed retry.
    guard let actual = window.get(Ax.sizeAttr) else { return }
    if (recoverDisplayEdge || afterDrop),
       let inside = FrameRequest.settlingOrigin(at: topLeft, actual: actual, target: size,
                                                afterDrop: afterDrop, displayAt: displayBounds),
       window.get(Ax.topLeftCornerAttr) == topLeft {
        try job.checkCancellation()
        guard window.set(Ax.topLeftCornerAttr, inside) else { return }
        // Keep these synchronous on this window's AX queue. Once displaced,
        // always put the origin back, even if a newer request cancels this job.
        window.set(Ax.sizeAttr, size)
        window.set(Ax.topLeftCornerAttr, topLeft)
    } else if let inset = FrameRequest.settlingSize(actual: actual, target: size) {
        try job.checkCancellation()
        window.set(Ax.sizeAttr, inset)
        window.set(Ax.sizeAttr, size)
    }
}

// Some undocumented magic
// References: https://github.com/koekeishiya/yabai/commit/3fe4c77b001e1a4f613c26f01ea68c0f09327f3a
//             https://github.com/rxhanson/Rectangle/pull/285
private func disableAnimations<T>(app: AXUIElement, _ job: RunLoopJob, _ body: () throws -> T) throws -> T {
    let wasEnabled = app.get(Ax.enhancedUserInterfaceAttr) == true
    if wasEnabled {
        app.set(Ax.enhancedUserInterfaceAttr, false)
    }
    defer {
        if wasEnabled {
            app.set(Ax.enhancedUserInterfaceAttr, true)
        }
    }
    try job.checkCancellation()
    return try body()
}

final class MainActorRef<T>: Sendable {
    @MainActor var value: T
    @MainActor public init(_ value: T) { self.value = value }
}
