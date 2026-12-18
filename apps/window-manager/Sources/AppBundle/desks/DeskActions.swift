import AirframeProtocol
import AppKit
import Common

typealias DeskMenuState = DesktopSnapshot.Desks

/// The manager keeps virtual workspaces independent of the native desktop number.
/// A native Space change selects a tree. A window moving between Spaces transfers
/// only that leaf, retaining its virtual workspace and monitor assignment.
@MainActor
enum DeskActions {
    private static let bindingsKey = "airframe.nativeDesktopLinks"
    private(set) static var trees: [String: DeskTree] = [:]
    static var modeOverrides: [String: ScreenModeOverrides] = [:]
    private static var configuredModes: [String: DeskScreenModes] = [:]
    private static var previousPinFocus = true
    private static var previousScrolling = ScrollingOptions()
    private static var memberships: [UInt32: Set<UInt64>] = [:]
    private(set) static var savedLinks: [String: String] = [:]
    private static var links: DeskLinks?
    private static var inventory: NativeSpaceInventory?
    private static var name = ""
    private static var switching = false
    private static var pendingChange: Task<Void, Never>?
    private static var transitionPending = false
    private static var navigating = false
    // Keep this set through cancelled/optimistic passes. Only a complete inventory
    // and layout can establish the baseline for the next user-driven animation.
    private(set) static var restoringNativeSpace = false

    static func didFinishNativeLayout() {
        guard !suspended, !Task.isCancelled else { return }
        restoringNativeSpace = false
    }

    private static var moved: Set<UInt32> = []
    private static var pendingMoves: Task<Void, Never>?
    private(set) static var persist = false
    private static var enabled: Bool { !trees.isEmpty }
    private static var following: Bool { enabled && config.desks.followNativeSpaces }
    static var trackMembership: Bool {
        following && inventory?.displays.contains(where: { $0.spaces.count > 1 }) == true
    }

    static var suspended: Bool {
        guard following else { return false }
        return transitionPending || links?.isOrdinary != true || links?.current == nil
    }
    // A native desk send can suspend while macOS confirms the window's new Space.
    // Keep its source tree intact until that operation completes.
    static var canMoveLayout: Bool { !switching && !suspended }
    static var state: DeskMenuState? {
        guard enabled else { return nil }
        return DeskMenuState(active: name, names: config.desks.names, display: links?.display.name,
                             desktopCount: links?.ordinary.count ?? 0, linked: links?.current == name,
                             suspended: suspended)
    }
    static var allWindows: [MacWindow] {
        enabled ? trees.values.flatMap { $0.windows.values } : MacWindow.allWindows
    }

    /// Resolved on demand for All Windows. The IPC snapshot intentionally
    /// stays scoped to the current desk so background tools don't see titles
    /// from a different desk.
    static var inactiveDeskWindows: [(desk: String, window: Window)] {
        guard enabled, !suspended else { return [] }
        var result: [(String, Window)] = []
        for desk in config.desks.names {
            guard let tree = trees[desk], tree !== DeskTree.active else { continue }
            for workspace in tree.workspaces.values.sorted(by: { $0.name < $1.name }) {
                for window in workspace.allInhabitedLeafWindowsRecursive {
                    if let mac = window as? MacWindow, mac.macApp.nsApp.isTerminated { continue }
                    result.append((desk, window))
                }
            }
        }
        return result
    }

    /// Project only a known desk. During a requested native slide both trees
    /// remain readable, even though layout writes are temporarily suspended.
    static func preview(_ target: String) -> (DeskMenuState, DeskTree)? {
        guard let state, !state.suspended || navigating, state.names.contains(target),
              let tree = trees[target] else { return nil }
        let menu = DeskMenuState(active: target, names: state.names, display: state.display,
                                 desktopCount: state.desktopCount, linked: links?.links.values.contains(target) == true,
                                 suspended: false)
        return (menu, tree)
    }

    static func tree(_ key: String) -> DeskTree {
        if let tree = trees[key] { return tree }
        let tree = DeskTree()
        trees[key] = tree
        return tree
    }

    static func validationError(for next: DesksConfig) -> String? {
        if switching && config.desks != next { return "Finish switching desks before editing their settings." }
        for (key, tree) in trees where tree !== DeskTree.active && (!next.enabled || !next.names.contains(key)) {
            if !tree.windowList.isEmpty || !tree.windows.isEmpty {
                return "Desk '\(key)' still has windows. Move them before removing it or disabling desks."
            }
        }
        if enabled, next.enabled, !next.names.contains(name) && (!DeskTree.active.windowList.isEmpty || !DeskTree.active.windows.isEmpty) {
            return "The active desk '\(name)' still has windows. Keep its name while it is in use."
        }
        return nil
    }

    static func configure(inventory supplied: NativeSpaceInventory? = nil, saved: [String: String]? = nil) {
        guard config.desks.enabled else {
            reset()
            return
        }
        guard !navigating else { return }
        pendingChange?.cancel()
        transitionPending = false
        if !following { restoringNativeSpace = false }
        persist = !isUnitTest && !serverArgs.trial && !serverArgs.isReadOnly && serverArgs.configLocation == nil
        if let saved { savedLinks = saved }
        else if !enabled, let links = TrialRestart.links { savedLinks = links }
        else if persist && !enabled { savedLinks = UserDefaults.standard.dictionary(forKey: bindingsKey) as? [String: String] ?? [:] }
        let fresh = !enabled
        let old = links
        inventory = config.desks.followNativeSpaces ? (supplied ?? NativeSpaces.inventory()) : nil
        links = inventory.flatMap { DeskLinks(config: config.desks, inventory: $0, stored: savedLinks) }
        rememberLinks()
        if fresh {
            let previous = TrialRestart.previousDesk.flatMap { config.desks.names.contains($0) ? $0 : nil }
            name = links?.current ?? previous ?? config.desks.names[0]
            trees[name] = DeskTree.active
        } else if !config.desks.names.contains(name) {
            activate(links?.current ?? config.desks.names[0])
        } else if old?.display.id != links?.display.id || old?.display.current != links?.display.current ||
                    old?.current != links?.current, let target = links?.current {
            activate(target)
        }
        trees = trees.filter { config.desks.names.contains($0.key) }
        for (desk, tree) in trees where configuredModes[desk] != config.desks.screenModes[desk] ||
            previousPinFocus != config.desks.focusPinned || previousScrolling != config.desks.scrolling {
            let layoutChanged = !(configuredModes[desk] ?? .init()).sameLayout(as: config.desks.screenModes[desk])
            for (name, workspace) in tree.workspaces {
                workspace.scrollingOverrides.followNewDefaults(from: previousScrolling, to: config.desks.scrolling)
                if previousScrolling.center != config.desks.scrolling.center { workspace.scrollingCenterOnce = nil }
                let priorPreference = configuredModes[desk]?.focusPinned?[name] ?? previousPinFocus
                if priorPreference != workspace.configuredPinFocus { workspace.pinFocusOverride = nil }
                guard layoutChanged else { continue }
                let prior = modeOverrides[desk]?.columns?[name] ?? configuredModes[desk]?.columns?[name]
                if prior != config.desks.screenModes[desk]?.columns?[name] { workspace.clearScrollingWidths() }
            }
        }
        modeOverrides = modeOverrides.filter {
            config.desks.names.contains($0.key) && (configuredModes[$0.key] ?? .init()).sameLayout(as: config.desks.screenModes[$0.key])
        }
        previousPinFocus = config.desks.focusPinned
        previousScrolling = config.desks.scrolling
        configuredModes = config.desks.screenModes
        if following && !isUnitTest { rememberMemberships() }
        if !following { memberships = [:] }
    }

    private static func rememberLinks() {
        guard let links else { return }
        // Remember automatic associations in memory even when Mission Control reorders desktops.
        for space in links.ordinary {
            if let desk = links.links[space.id] { savedLinks[DeskLinks.key(space, links.display)] = desk }
        }
    }

    static func reset() {
        pendingChange?.cancel()
        pendingChange = nil
        pendingMoves?.cancel()
        pendingMoves = nil
        moved = []
        persist = false
        transitionPending = false
        restoringNativeSpace = false
        navigating = false
        switching = false
        trees.removeAll()
        modeOverrides.removeAll()
        configuredModes.removeAll()
        memberships.removeAll()
        inventory = nil
        links = nil
        name = ""
        savedLinks.removeAll()
    }

    static func select(_ name: String) async -> String? { await request(.select, name) }
    static func bindCurrent(_ name: String) async -> String? { await request(.bind, name) }

    private static func request(_ action: DeskCmdArgs.Action, _ target: String) async -> String? {
        guard let token = RunSessionGuard.isServerEnabled else { return "Airframe is paused." }
        do {
            return try await runLightSession(.menuBarButton, token) { await perform(action, name: target) }
        } catch { return "Airframe could not switch desks. Try again after the display settles." }
    }

    private static func transferable(_ window: Window) -> Bool {
        switch window.windowParentCases {
            case .tilingContainer, .floatingWindowsContainer: true
            default: false
        }
    }

    static func perform(
        _ action: DeskCmdArgs.Action,
        name target: String,
        windowId: OpaqueWindowId? = nil,
        navigator: NativeSpaceSwitch = .live,
    ) async -> String? {
        guard enabled, config.desks.names.contains(target) else { return "Unknown desk '\(target)'." }
        guard !switching, !transitionPending else { return "A desktop transition is already in progress." }
        switching = true
        defer { switching = false }
        if action == .bind {
            guard let links, let updated = links.rebindingCurrent(to: target, stored: savedLinks), let inventory else {
                return "Select an ordinary desktop on the configured display before linking a desk."
            }
            // The desktop keeps its entire layout when swapping two desk labels.
            // Physically relocating every window here could leave a partial swap.
            if let current = links.current, current != target, links.links.values.contains(target) {
                let previous = trees[current]
                trees[current] = trees[target]
                trees[target] = previous
                if name == current { name = target }
                else if name == target { name = current }
            } else if links.current == nil, let donor = trees[target], !donor.windowList.isEmpty {
                return "This desk still has windows on another desktop. Free it before relinking."
            }
            savedLinks = updated
            if persist { UserDefaults.standard.set(updated, forKey: bindingsKey) }
            self.links = DeskLinks(config: config.desks, inventory: inventory, stored: updated)
            activate(target)
            return nil
        }
        guard !suspended else { return "Return to a linked ordinary desktop before switching desks." }
        if target == name { return action == .send ? "The window is already on this desk." : nil }
        if action == .send {
            // An explicit selection must never fall back to the focused window.
            let selected = if let windowId { Window.get(byId: windowId) } else { globalFocus.windowOrNil }
            guard let window = selected, window.lifeStatus.isInhabited,
                  transferable(window), window.nodeWorkspace != nil else {
                return windowId == nil ? "Focus a tiled or floating window first." : "The selected window is no longer available on this desk."
            }
            let source = DeskTree.active
            if let mac = window as? MacWindow {
                guard !mac.macApp.nsApp.isHidden, !mac.macApp.nsApp.isTerminated,
                      let state = try? await mac.macApp.getMacosWindowNativeState(mac.windowId, .cancellable),
                      state == .normal, source === DeskTree.active, !suspended,
                      windowId != nil || mac === globalFocus.windowOrNil, transferable(mac),
                      MacWindow.allWindowsMap[mac.windowId] === mac, canPosition(mac) else {
                    return "The selected window changed or is no longer available."
                }
                invalidateLayout()
                mac.macApp.cancelFrame(mac.windowId)
            }
            if let links, let destination = links.links.first(where: { $0.value == target })?.key,
               destination != links.display.current, let mac = window as? MacWindow {
                guard let native = mac.macApp.nativeWindowId(of: mac.windowId),
                      let owned = NativeSpaces.spaces(for: native), owned.count == 1, let space = owned.first else {
                    return "Cannot verify an ordinary, single-Space window. No transfer was attempted."
                }
                if space == links.display.current {
                    guard await NativeSpaces.moveWindow(native, from: space, to: destination) else {
                        nativeWindowMoved(native)
                        return "macOS did not confirm the transfer. Check Mission Control before trying again."
                    }
                    guard source === DeskTree.active, MacWindow.allWindowsMap[mac.windowId] === mac,
                          mac.macApp.nativeWindowId(of: mac.windowId) == native else {
                        return "The desktop changed during the transfer. Check the destination desk."
                    }
                    memberships[native] = [destination]
                } else if !links.nativeVisible.contains(space) {
                    return "The window is outside the visible desktop."
                }
            }
            window.leaveTabGroup()
            tree(target).receive(window, from: source)
            return nil
        }
        if let links, let destination = links.links.first(where: { $0.value == target })?.key,
           destination != links.display.current {
            // Moving focus to a window on the requested desk would fail on an
            // empty desktop. Switch natively and commit only the observed state.
            navigating = true
            freezeNativeLayout()
            let issue = await navigator.navigate(from: links, to: destination)
            navigating = false
            guard following else { return "Desk tracking was disabled during the switch." }
            guard let latest = navigator.inventory(), settleNativeLayout(latest) else {
                if isUnitTest {
                    transitionPending = false
                    self.links = nil
                } else {
                    nativeDisplayChanged()
                }
                return issue ?? "Waiting for macOS to finish switching desktops."
            }
            guard self.links?.display.current == destination, name == target else {
                return issue ?? "macOS selected a different desktop. Check the current desk and try again."
            }
            return nil
        }
        activate(target)
        return nil
    }

    private static func activate(_ target: String) {
        guard target != name else { return }
        invalidateLayout()
        if !isUnitTest {
            GroupDrag.shared.cancel()
            WindowDeck.shared.dismiss()
            AirframeEffects.shared.reset()
            ScrollingIndicators.reset()
            LayoutDebugOverlay.shared.dismiss()
            for app in MacApp.allAppsMap.values { app.cancelPendingGeometry() }
        }
        name = target
        tree(target).activate()
    }

    /// Incoming AX registrations must not pull inactive windows into the foreground desk.
    static func accepts(_ id: OpaqueWindowId, in app: MacApp) -> Bool {
        if app.appId == .ghostty && AgentTerminal.shared.owns(pid: app.pid) { return false }
        guard enabled else { return true }
        if trees.values.contains(where: { $0 !== DeskTree.active && $0.windows[id] != nil }) { return false }
        if suspended { return false }
        guard following else { return true }
        guard let native = app.nativeWindowId(of: id) else { return !trackMembership }
        if memberships[native] == nil { memberships[native] = NativeSpaces.spaces(for: native) }
        return !trackMembership || onScreen(native)
    }

    static func maySwapTab(_ old: UInt32, _ new: UInt32, in app: MacApp) -> Bool {
        guard enabled else { return true }
        if let a = app.opaqueWindowId(of: old), let b = app.opaqueWindowId(of: new) {
            let from = trees.first { $0.value.windows[a] != nil }?.key
            let to = trees.first { $0.value.windows[b] != nil }?.key
            if let from, let to, from != to { return false }
        }
        if NativeSpaceMove.isPending(old) || NativeSpaceMove.isPending(new) { return false }
        guard trackMembership else { return true }
        guard !transitionPending, let a = NativeSpaces.spaces(for: old), let b = NativeSpaces.spaces(for: new) else { return false }
        return a == b
    }

    static func canPosition(_ window: MacWindow) -> Bool {
        if !following { return true }
        guard !suspended else { return false }
        if !trackMembership { return true }
        guard let native = window.macApp.nativeWindowId(of: window.windowId),
              !NativeSpaceMove.isPending(native) else { return false }
        return onScreen(native)
    }

    private static func onScreen(_ native: UInt32) -> Bool {
        guard let spaces = memberships[native], let links else { return false }
        return !spaces.isDisjoint(with: links.nativeVisible)
    }

    static func parkInactive(_ corners: [Point: OptimalHideCorner], generation: UInt) async throws {
        if !enabled || suspended { return }
        let candidates = trees.values.filter { $0 !== DeskTree.active }.flatMap(\.windowList)
        for window in candidates where window.lifeStatus.isInhabited && transferable(window) {
            guard generation == layoutGeneration else { return }
            if let mac = window as? MacWindow, !canPosition(mac) { continue }
            let corner = window.nodeMonitorInfo.flatMap { display -> OptimalHideCorner? in
                if window.nodeWorkspace?.scrollingEnabled == true {
                    return .forScrolling(on: display, among: globalUnsortedMonitorInfos)
                }
                return corners[display.rect.topLeftCorner]
            } ?? .bottomRightCorner
            try await window.hideInCorner(corner)
        }
    }

    static func canRestore(_ window: Window) -> Bool {
        guard !suspended, window.lifeStatus.isInhabited else { return false }
        guard let mac = window as? MacWindow else { return true }
        return !mac.macApp.nsApp.isTerminated && canPosition(mac)
    }

    static func revealInactive() {
        let restoration = WindowRestoration.current
        for tree in trees.values where tree !== DeskTree.active {
            for window in tree.windowList where window.isHiddenInCorner {
                guard let frame = restoration.frame(for: window) else { continue }
                window.unhideFromCorner()
                window.setAxFrame(frame.topLeftCorner, frame.size)
            }
        }
    }

    static func pruneInactive(aliveWindowIDs: Set<OpaqueWindowId>) {
        guard enabled else { return }
        // AX hides off-Space windows during a transition. A missing AX window alone
        // does not imply it has closed. A terminated owner is conclusive.
        for tree in trees.values where tree !== DeskTree.active {
            for (id, window) in Array(tree.windows) where !aliveWindowIDs.contains(id) && window.macApp.nsApp.isTerminated {
                if let native = window.macApp.nativeWindowId(of: id) { memberships[native] = nil }
                window.lifeStatus = .dead
                if window.isBound { _ = window.unbindFromParent() }
                tree.windows[id] = nil
                tree.closed = FrozenWorld(monitors: [], windowIds: [])
            }
        }
    }

    /// A Mission Control drag can change membership without changing the selected desktop.
    /// Batch external AX moves by native ID and avoid a full inventory scan during a drag.
    static func nativeWindowMoved(_ native: UInt32) {
        guard trackMembership, !transitionPending, !NativeSpaceMove.isPending(native), memberships[native] != nil else { return }
        moved.insert(native)
        if pendingMoves != nil { return }
        pendingMoves = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            pendingMoves = nil
            let ids = moved
            moved.removeAll(keepingCapacity: true)
            guard trackMembership, !suspended, !switching, TrayMenuModel.shared.isEnabled, let links else { return }
            var changed = false
            for native in ids {
                guard let after = NativeSpaces.spaces(for: native), !after.isEmpty, memberships[native] != after else { continue }
                let before = memberships.updateValue(after, forKey: native)
                changed = true
                guard let target = links.destination(before: before, after: after) else { continue }
                for source in Array(trees.values) {
                    if let window = source.windows.values.first(where: { $0.macApp.nativeWindowId(of: $0.windowId) == native }),
                       transferable(window) {
                        window.macApp.cancelFrame(window.windowId)
                        tree(target).receive(window, from: source)
                        break
                    }
                }
            }
            if changed { scheduleCancellableCompleteRefreshSession(.globalObserver("Airframe window changed Space")) }
        }
    }

    private static func freezeNativeLayout() {
        transitionPending = true
        moved = []
        invalidateLayout()
        if !isUnitTest {
            GroupDrag.shared.cancel()
            WindowDeck.shared.dismiss()
            AirframeEffects.shared.reset()
            ScrollingIndicators.reset()
            LayoutDebugOverlay.shared.dismiss()
            for app in MacApp.allAppsMap.values { app.cancelPendingGeometry() }
        }
        pendingChange?.cancel()
        pendingChange = nil
    }

    /// AX can report the incoming app before AppKit has finished sliding the
    /// Space. Catch that early refresh before it can resize the outgoing tree.
    static func deferDuringNativeSlide() -> Bool {
        if !isUnitTest, trackMembership, !transitionPending, let display = links?.display,
           NativeSpaces.isAnimating(display.id) {
            nativeDisplayChanged()
        }
        return suspended
    }

    private static func settleNativeLayout(_ next: NativeSpaceInventory) -> Bool {
        guard let routing = DeskLinks(config: config.desks, inventory: next, stored: savedLinks),
              isUnitTest || !NativeSpaces.isAnimating(routing.display.id) else { return false }
        let changed = routing.display.current != links?.display.current || routing.display.id != links?.display.id ||
            routing.links != links?.links
        transitionPending = false
        reconcile(next, changed: changed)
        return true
    }

    /// During a command the navigator owns the final inventory read. Native
    /// notifications alone can describe intermediate desktops mid-animation.
    static func nativeDisplayChanged() {
        guard following, !navigating else { return }
        freezeNativeLayout()
        pendingChange = Task { @MainActor in
            for delay in [80, 160, 320, 640] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, following else { return }
                if !switching, let next = NativeSpaces.inventory(), settleNativeLayout(next) {
                    updateTrayText()
                    DesktopState.shared.refresh()
                    if !suspended && TrayMenuModel.shared.isEnabled {
                        scheduleCancellableCompleteRefreshSession(.globalObserver("Airframe native Space"))
                    }
                    return
                }
            }
            transitionPending = false
            links = nil
            updateTrayText()
            DesktopState.shared.refresh()
        }
    }

    static func reconcile(_ next: NativeSpaceInventory, changed: Bool = true, membership: ((UInt32) -> Set<UInt64>?)? = nil) {
        guard following else { return }
        inventory = next
        links = DeskLinks(config: config.desks, inventory: next, stored: savedLinks)
        rememberLinks()
        guard let links, links.isOrdinary else { return }
        restoringNativeSpace = true
        rememberMemberships(lookup: membership)
        if changed, let target = links.current { activate(target) }
    }

    private static func rememberMemberships(lookup: ((UInt32) -> Set<UInt64>?)? = nil) {
        guard let links else { return }
        let before = memberships
        memberships = [:]
        let all = trees.values.map { ($0, Array($0.windows.values)) }
        for (source, windows) in all {
            for window in windows {
                guard let native = window.macApp.nativeWindowId(of: window.windowId) else { continue }
                let after = lookup.map { $0(native) } ?? NativeSpaces.spaces(for: native)
                memberships[native] = after
                guard let target = links.destination(before: before[native], after: after),
                      transferable(window) else { continue }
                tree(target).receive(window, from: source)
            }
        }
    }
}
