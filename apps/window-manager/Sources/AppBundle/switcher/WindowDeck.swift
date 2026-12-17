import AirframeProtocol
import AppKit
import Carbon
import Common

/// A nonactivating, hold-to-reveal window chooser. Only modifier changes are monitored
/// while idle. Key text is never read, stored, transformed or replayed.
@MainActor
final class WindowDeck: NSObject {
    static let shared = WindowDeck()
    private override init() {}

    private let peek = WindowDeckPeek()
    private let hover = WindowDeckHover()
    private var settings = WindowDeckConfig()
    private var trigger = WindowDeckTrigger()
    private var inventory = WindowDeckInventory()
    private var latest: DesktopSnapshot?
    private var selection = WindowDeckSelection()
    private var entries: [WindowDeckEntry] = []
    private var running: [Int32: NSRunningApplication] = [:]
    private var windowless: [pid_t: Date] = [:]
    private var scope = WindowDeckConfig.Scope.workspace
    private var panels: [WindowDeckPanel] = []
    private var quit: WindowDeckQuit?
    private weak var keyboardPanel: WindowDeckPanel?
    private var pointer = WindowDeckPointer()
    private var delay: Task<Void, Never>?
    private var badgeRefresh: Task<Void, Never>?
    private var firstModifierAt: TimeInterval = 0
    private var modifierMonitors: [Any] = []
    private var contactMonitors: [Any] = []
    private var presentationID = 0

    var isVisible: Bool { trigger.isVisible && !panels.isEmpty }

    /// Called after startup and config changes. No monitor, timers or windows when disabled.
    func configure() {
        dismiss()
        modifierMonitors.forEach(NSEvent.removeMonitor)
        modifierMonitors.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        settings = config.switcher
        trigger = WindowDeckTrigger(settings: settings)
        if serverArgs.onlyPID != nil { settings.includeRunningApps = false }
        guard settings.enabled, !isUnitTest, !serverArgs.isReadOnly, TrayMenuModel.shared.isEnabled, AXIsProcessTrusted() else {
            inventory = WindowDeckInventory()
            return
        }
        if let latest { inventory.update(latest) }
        guard let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.flagsChanged(event)
        }) else { return }
        guard let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.flagsChanged(event)
            return event
        }) else {
            NSEvent.removeMonitor(global)
            return
        }
        modifierMonitors = [global, local]
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(applicationsChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(environmentChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil,
        )
    }

    func update(_ snapshot: DesktopSnapshot) {
        guard snapshot.status.instance == DesktopState.shared.instance else { return }
        if let latest, latest.revision > snapshot.revision { return }
        latest = snapshot
        guard settings.enabled, !modifierMonitors.isEmpty else { return }
        let previous = inventory.snapshot
        inventory.update(snapshot)
        guard snapshot.status.role == .managing, snapshot.desks?.suspended != true,
              previous?.desks?.active == snapshot.desks?.active, previous?.monitors == snapshot.monitors else {
            dismiss()
            return
        }
        if isVisible {
            refreshEntries()
            if let previous, !previous.windows.elementsEqual(snapshot.windows, by: { $0.pid == $1.pid }) {
                quit?.refresh()
            }
        }
    }

    @objc private func applicationsChanged(_: Notification) {
        guard isVisible else { return }
        if settings.includeRunningApps {
            readApplications()
            refreshEntries()
        }
        quit?.refresh()
    }

    @objc private func environmentChanged(_: Notification) { dismiss() }

    func dismiss() {
        if trigger.isVisible || trigger.isWaiting || trigger.phase == .partial {
            perform(trigger.interrupt())
        } else if NSEvent.modifierFlags.intersection(trigger.observedModifiers).isEmpty {
            trigger = WindowDeckTrigger(settings: settings)
        }
    }

    // MARK: Modifier hold

    private var available: Bool {
        guard settings.enabled, !modifierMonitors.isEmpty, let snapshot = inventory.snapshot,
              snapshot.status.role == .managing, snapshot.desks?.suspended != true,
              !DeskActions.suspended, DeskActions.state?.active == snapshot.desks?.active,
              TrayMenuModel.shared.isEnabled, DesktopState.shared.status.role == .managing else { return false }
        return !IsSecureEventInputEnabled()
    }

    private func flagsChanged(_ event: NSEvent) {
        if trigger.phase == .idle {
            guard !event.modifierFlags.intersection(trigger.observedModifiers).isEmpty, available else { return }
            // Check for a shortcut between the first and second modifier without starting
            // a key monitor on every standalone Command press.
            firstModifierAt = event.timestamp
        }
        let action = trigger.flagsChanged(event.modifierFlags, keyCode: event.keyCode, mouseButtons: NSEvent.pressedMouseButtons)
        perform(action, pressedAt: event.timestamp)
    }

    private func perform(_ effect: WindowDeckTrigger.Effect, pressedAt: TimeInterval = 0) {
        switch effect {
            case .none: return
            case .arm(let token):
                // A longer chord can supersede an Option-only hold before it opens.
                removeContactMonitors()
                watchForInterruptions()
                let deadline = pressedAt + Double(settings.holdMS) / 1000
                let first = firstModifierAt
                delay = Task.startUnstructured { @MainActor [weak self] in
                    let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                    self?.holdElapsed(token: token, pressedAt: first)
                }
            case .cancelDelay: removeContactMonitors()
            case .show:
                removeContactMonitors()
                present()
            case .toggleScope: selectScope(scope == .all ? .workspace : .all)
            case .setScope(let next): selectScope(next)
            case .move(let key):
                hover.cancel()
                pointer.anchor = NSEvent.mouseLocation
                if selection.move(key, in: entries, columns: keyboardPanel?.columns ?? 1) { selectionChanged() }
            case .dismiss, .choose:
                finish(activate: effect == .choose)
        }
    }

    private func holdElapsed(token: UInt64, pressedAt: TimeInterval) {
        // A fast chord may already be queued by the time the flags event reaches AppKit.
        // Query elapsed times once at the deadline, without sampling or recording key codes.
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - pressedAt)
        let interrupted = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            .contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < elapsed }
        let alone = !interrupted && available && AXIsProcessTrusted() && NSEvent.pressedMouseButtons == 0
            && trigger.mode.matches(NSEvent.modifierFlags)
        perform(trigger.timeout(token, stillAlone: alone))
    }

    private func watchForInterruptions() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.cancelDelay() }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.cancelDelay()
            return event
        }
        contactMonitors = [global, local].compactMap { $0 }
    }

    private func cancelDelay() {
        if trigger.isWaiting { perform(trigger.interrupt()) }
    }

    private func removeContactMonitors() {
        delay?.cancel()
        delay = nil
        contactMonitors.forEach(NSEvent.removeMonitor)
        contactMonitors.removeAll()
    }

    // MARK: Navigation

    func handleHotkey(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) -> Bool {
        if keyCode == kVK_Space, isVisible, peek.press() { return true }
        let action = trigger.keyDown(keyCode: keyCode, modifiers: modifiers, allowSelection: quit?.blocksSwitching != true)
        perform(action.effect)
        return action.handled
    }

    private func selectScope(_ next: WindowDeckConfig.Scope) {
        guard isVisible, quit?.blocksSwitching != true else { return }
        hover.cancel()
        trigger.navigated(false)
        pointer.anchor = NSEvent.mouseLocation
        guard next != scope else { return }
        scope = next
        refreshEntries()
    }

    private func selectionChanged() {
        defer { peek.refresh() }
        trigger.navigated(true)
        for panel in panels where panel.model.selection != selection.id {
            panel.model.selection = selection.id
        }
    }

    private func watchVisiblePanel() {
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // An event delivered to another application is never a deck selection.
        let global = NSEvent.addGlobalMonitorForEvents(matching: mouse.union(.keyDown)) { [weak self] _ in self?.dismiss() }
        let local = NSEvent.addLocalMonitorForEvents(matching: mouse.union([.keyDown, .keyUp, .scrollWheel])) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.type == .scrollWheel {
                self.hover.cancel()
                self.pointer.anchor = NSEvent.mouseLocation
                return event
            }
            if event.type == .keyUp {
                return event.keyCode == kVK_Space && self.peek.release() ? nil : event
            }
            if event.type == .keyDown {
                if event.keyCode == kVK_Space && self.peek.press(repeated: event.isARepeat) { return nil }
                if event.isARepeat, event.keyCode == 0 { return nil }
                let handled = self.handleHotkey(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags)
                return handled ? nil : event
            }
            if !self.panels.contains(where: { $0 === event.window }) { self.dismiss() }
            return event
        }
        contactMonitors = [global, local].compactMap { $0 }
    }

    // MARK: Presentation

    private func readApplications() {
        running.removeAll(keepingCapacity: true)
        guard settings.includeRunningApps else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular
            && app.processIdentifier != myPid && !app.isTerminated && app.isFinishedLaunching {
            if app.bundleIdentifier == KnownBundleId.ghostty.rawValue, AgentTerminal.shared.owns(pid: app.processIdentifier) { continue }
            running[app.processIdentifier] = app
        }
    }

    private func refreshEntries() {
        defer {
            hover.validate()
            peek.refresh()
        }
        // Keep the review and its confirmation button still while other apps launch or quit.
        guard quit?.blocksSwitching != true else { return }
        let apps = running.values.compactMap { app -> WindowDeckApplication? in
            guard !app.isTerminated, let name = app.localizedName else { return nil }
            let verified = windowless[app.processIdentifier].map { $0 == app.launchDate } == true
            return WindowDeckApplication(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", name: name,
                                         windowless: verified)
        }
        var current = settings
        current.scope = scope
        let others = scope == .all ? WindowDeckInventory.inactiveEntries() : []
        let next = inventory.entries(runningApps: apps, settings: current, otherDesks: others)
        let context = inventory.context(scope)
        for panel in panels {
            if panel.model.scope != scope { panel.model.scope = scope }
            if panel.model.contextLabel != context { panel.model.contextLabel = context }
        }
        if selection.reconcile(next) { trigger.navigated(false) }
        guard entries != next else { return }
        if !entries.elementsEqual(next, by: { $0.id == $1.id }) { hover.cancel() }
        entries = next
        // New rows appearing beneath a stationary pointer must never count as user navigation.
        pointer.anchor = NSEvent.mouseLocation
        for panel in panels { panel.update(entries: entries, selection: selection.id) }
    }

    private func present() {
        guard let snapshot = inventory.snapshot else { dismiss(); return }
        let screens = NSScreen.screens
        let display = snapshot.monitors.first { $0.id == snapshot.focusedMonitor }
        let location = NSEvent.mouseLocation
        let index = WindowDeckPointer.screenIndex(at: location, in: screens.map(\.frame),
                                                  fallback: (display?.screenIndex ?? 0) - 1)
        guard let primary = index.map({ screens[$0] }) ?? NSScreen.main else { dismiss(); return }
        presentationID += 1
        let token = presentationID
        scope = trigger.initialScope
        windowless.removeAll(keepingCapacity: true)
        if serverArgs.onlyPID == nil {
            quit = WindowDeckQuit(
                scan: { [weak self] in
                    let verified = await WindowlessApps.candidates()
                    if !Task.isCancelled, let self, self.presentationID == token, self.isVisible {
                        self.windowless = Dictionary(verified.map { ($0.pid, $0.launchedAt) }, uniquingKeysWith: { first, _ in first })
                        self.refreshEntries()
                    }
                    return verified
                },
                send: { await WindowlessApps.quit($0) },
                interact: { [weak self] in
                    guard let self, self.isVisible, self.presentationID == token else { return false }
                    self.hover.cancel()
                    self.trigger.navigated(false)
                    self.pointer.anchor = NSEvent.mouseLocation
                    return self.available && self.trigger.mode.matches(NSEvent.modifierFlags)
                },
                onCancel: { [weak self] in self?.refreshEntries() },
            )
        }
        readApplications()
        refreshEntries()
        pointer.anchor = location
        for screen in settings.allDisplays ? screens : [primary] {
            let panel = WindowDeckPanel(
                screen: screen, isRail: settings.placement == .right, trigger: trigger.mode,
                quit: quit, entries: entries, selection: selection.id,
            )
            panel.model.scope = scope
            panel.model.contextLabel = inventory.context(scope)
            panel.model.onScope = { [weak self] next in
                guard let self, self.presentationID == token else { return }
                self.selectScope(next)
            }
            panel.model.onSelect = { [weak self, weak panel] id in
                guard let self, let panel, self.presentationID == token, self.isVisible,
                      self.quit?.blocksSwitching != true else { return }
                guard self.pointer.moved(to: NSEvent.mouseLocation, in: panel.frame) else { return }
                self.keyboardPanel = panel
                if self.selection.select(id, in: self.entries) { self.selectionChanged() }
                guard !self.peek.isHeld, self.settings.hoverPreviewMS > 0 else { return }
                self.hover.enter(id, on: panel.model, delayMS: self.settings.hoverPreviewMS) { [weak self, weak panel] in
                    guard let self, let panel, self.presentationID == token, self.available, self.isVisible,
                          !self.peek.isHeld, self.keyboardPanel === panel, panel.isVisible,
                          self.trigger.mode.matches(NSEvent.modifierFlags.subtracting(.shift)) else { return false }
                    return panel.frame.contains(NSEvent.mouseLocation)
                }
            }
            panel.model.onLeave = { [weak self, weak panel] id in
                guard let panel else { return }
                self?.hover.leave(id, on: panel.model)
            }
            panel.model.onActivate = { [weak self] id in
                guard let self, self.presentationID == token, self.isVisible, self.quit?.blocksSwitching != true,
                      self.entries.contains(where: { $0.id == id }) else { return }
                _ = self.selection.select(id, in: self.entries)
                self.perform(self.trigger.confirm())
            }
            panels.append(panel)
            if screen === primary { keyboardPanel = panel }
        }
        if keyboardPanel == nil { keyboardPanel = panels.first }
        watchVisiblePanel()
        for panel in panels where panel !== keyboardPanel { panel.orderFrontRegardless() }
        keyboardPanel?.makeKeyAndOrderFront(nil)
        peek.install { [weak self] in
            guard let self, self.available, self.isVisible, self.quit?.blocksSwitching != true,
                  self.trigger.mode.matches(NSEvent.modifierFlags.subtracting(.shift)) else { return nil }
            self.hover.cancel()
            return self.keyboardPanel
        }
        quit?.refresh()
        if settings.showBadges, serverArgs.onlyPID == nil {
            // Share one refresh loop across displays. The inventory already
            // knows the relevant processes, including windowless candidates.
            badgeRefresh = Task.startUnstructured { @MainActor [weak self] in
                while let self, !Task.isCancelled, self.presentationID == token, self.isVisible {
                    var pids = Set(self.running.keys)
                    pids.formUnion(self.entries.lazy.map(\.pid))
                    if case .reviewing(let apps) = self.quit?.state { pids.formUnion(apps.lazy.map(\.pid)) }
                    let badges = await WindowDeckBadges.read(for: pids)
                    guard !Task.isCancelled, self.presentationID == token, self.isVisible else { return }
                    for panel in self.panels where panel.model.badges != badges { panel.model.badges = badges }
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
        }
    }

    private func finish(activate: Bool) {
        let shouldActivate = activate && quit?.blocksSwitching != true && !peek.isHeld
        hover.cancel()
        peek.uninstall()
        badgeRefresh?.cancel()
        badgeRefresh = nil
        quit?.close()
        quit = nil
        let selected = entries.first { $0.id == selection.id }
        let application = selected.flatMap { running[$0.pid] }
        presentationID += 1
        removeContactMonitors()
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels.removeAll()
        running.removeAll()
        windowless.removeAll()
        entries.removeAll()
        selection = WindowDeckSelection()
        guard shouldActivate, let selected, let current = inventory.snapshot, available else { return }
        let target = WindowDeckTarget(entry: selected, snapshot: current)
        if target.entry.isApp {
            guard target.isValid(in: current), let application, !application.isTerminated,
                  application.processIdentifier == selected.pid, (application.bundleIdentifier ?? "") == selected.bundleID else { return }
            reopen(application)
        } else {
            focus(target)
        }
    }

    static func reopenConfiguration() -> NSWorkspace.OpenConfiguration {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        options.createsNewApplicationInstance = false
        options.allowsRunningApplicationSubstitution = false
        options.addsToRecentItems = false
        return options
    }

    private func reopen(_ application: NSRunningApplication) {
        // Activating a process with no windows only changes its menu bar.
        // Opening the same bundle delivers the Dock-style reopen request.
        guard let url = application.bundleURL else {
            application.activate()
            return
        }
        let opening = presentationID
        NSWorkspace.shared.openApplication(at: url, configuration: Self.reopenConfiguration()) { [weak self] opened, error in
            guard error != nil || opened == nil else { return }
            Task { @MainActor in
                guard let self, self.presentationID == opening, self.available, !application.isTerminated else { return }
                application.activate()
            }
        }
    }

    private func focus(_ target: WindowDeckTarget) {
        let opening = presentationID
        Task.startUnstructured {
            guard self.available, opening == self.presentationID else { return }
            if let destination = target.otherDesk {
                guard let before = self.inventory.snapshot,
                      target.canSwitch(in: before, known: WindowDeckInventory.inactiveEntries()) else { return }
                if let issue = await DeskActions.select(destination) {
                    MessageModel.shared.message = Message(type: .management, description: "Couldn’t switch desks",
                                                          body: issue, containsWarnings: false)
                    return
                }
                // A native slide selects the desk before its AX inventory is
                // complete. Let that pass finish before focusing the exact ID.
                for _ in 0..<50 where DeskActions.restoringNativeSpace || DeskActions.suspended {
                    guard opening == self.presentationID else { return }
                    try await Task.sleep(for: .milliseconds(40))
                }
            }
            guard let token = RunSessionGuard.isServerEnabled, !DeskActions.restoringNativeSpace,
                  self.available, opening == self.presentationID else { return }
            try await runLightSession(.menuBarButton, token) {
                guard self.available, let current = self.inventory.snapshot, opening == self.presentationID,
                      let command = target.focusCommand(in: current, instance: DesktopState.shared.instance) else { return }
                // The terminal floats outside the tree, so the selected window
                // can already be the logical focus. A light session only raises
                // native focus when the logical window changes.
                let underlay = globalFocus.windowOrNil
                let result = await command.run(.defaultEnv, .emptyStdin)
                if result.exitCode.rawValue == EXIT_CODE_ZERO, let underlay, underlay === globalFocus.windowOrNil,
                   underlay.windowId.rawId == target.entry.windowID,
                   let front = NSWorkspace.shared.frontmostApplication, AgentTerminal.shared.owns(pid: front.processIdentifier) {
                    underlay.nativeFocus()
                }
            }
        }
    }
}

extension WindowDeckTarget {
    /// Resolve against both the committed snapshot and the live tree inside the refresh
    /// session. The manager command also handles workspace switches and parked groups.
    @MainActor
    func focusCommand(in snapshot: DesktopSnapshot, instance: UUID) -> (any Command)? {
        guard self.instance == instance, isValid(in: snapshot), !entry.isApp, let windowID = entry.windowID,
              let window = Window.get(byId: OpaqueWindowId(windowID)), window.lifeStatus.isInhabited,
              window.app.pid == entry.pid, (window.app.rawAppBundleId ?? "") == entry.bundleID,
              window.nodeWorkspace?.name == entry.workspace,
              case .cmd(let command) = parseCommand(["focus", "--window-id", String(windowID)]) else { return nil }
        return command
    }
}
