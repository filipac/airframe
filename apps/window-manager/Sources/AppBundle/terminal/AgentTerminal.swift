import AppKit
import Common

/// A Quick Terminal lives in its own Ghostty process. Hiding or restarting
/// Airframe must leave the shell, scrollback and foreground command intact.
@MainActor
final class AgentTerminal: NSObject {
    static let shared = AgentTerminal()
    private static let sessionKey = "airframe.agentTerminal.session"
    private static let namesKey = "airframe.agentTerminal.tabNames"
    private static let tabsKey = "airframe.agentTerminal.tabs"
    private static let attentionKey = "airframe.agentTerminal.attention"
    private static let routingKey = "airframe.agentTerminal.routing"
    private let strip = AgentTerminalTabStrip()
    private let border = AgentTerminalBorder()
    private var liveResize: Task<Void, Never>?
    private let shortcuts = AgentTerminalShortcuts()
    private var tabs = AgentTerminalTabs()
    private var closePrompt: AgentTerminalIdentity?
    private var terminating: AgentTerminalIdentity?
    private var closeTimeout: Task<Void, Never>?
    private var exitSources: [pid_t: DispatchSourceProcess] = [:]
    private var pendingExits: [AgentTerminalIdentity] = []
    private var configWatchers: [ConfigFileWatcher] = []
    private static let legacySizeKey = "airframe.agentTerminal.size"
    private static let sizesKey = "airframe.agentTerminal.sizesByDisplay"
    private var sizes = AgentTerminalSizes()
    private var process: NSRunningApplication?
    private var owner: AgentTerminalIdentity?
    private var panel: AgentTerminalPanel?
    private var externalFocus: (app: NSRunningApplication, context: AgentTerminalFocus)?
    private var launchingFrom: Set<pid_t>?
    private var observer: AXObserver?
    private var pendingResize: Task<Void, Never>?
    private var displayed: CGRect?
    private var display: AgentTerminalDisplay?
    private var transitioning = false
    private var configured = false

    private override init() {}

    func owns(pid: pid_t) -> Bool {
        if let launchingFrom, !launchingFrom.contains(pid),
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == AgentTerminalIdentity.bundleID {
            // The workspace launch notification may arrive ahead of its completion.
            return true
        }
        guard let id = tabs.order.first(where: { $0.pid == pid }) else { return false }
        // Launch Services can return the new application before the PID
        // lookup catches up. The original process handle has a launch date.
        if id == owner, let process { return AgentTerminalIdentity(process) == id }
        return Self.application(for: id) != nil
    }

    private static func application(for id: AgentTerminalIdentity) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: id.pid), AgentTerminalIdentity(app) == id else { return nil }
        return app
    }

    private var permitted: Bool {
        !isUnitTest && !serverArgs.isReadOnly && serverArgs.onlyPID == nil &&
            TrayMenuModel.shared.isEnabled && AXIsProcessTrusted()
    }

    func configure() {
        guard permitted else { return }
        if !configured {
            configured = true
            let defaults = UserDefaults.standard
            let legacy = defaults.data(forKey: Self.legacySizeKey)
            sizes = AgentTerminalSizes(stored: defaults.data(forKey: Self.sizesKey), legacy: legacy,
                                       main: AgentTerminalDisplay(mainMonitorInfo))
            if legacy != nil, saveSizes() { defaults.removeObject(forKey: Self.legacySizeKey) }
            let saved = defaults.data(forKey: Self.sessionKey).flatMap {
                try? JSONDecoder().decode(AgentTerminalIdentity.self, from: $0)
            }
            let order = defaults.data(forKey: Self.tabsKey).flatMap {
                try? JSONDecoder().decode([AgentTerminalIdentity].self, from: $0)
            } ?? [saved].compactMap { $0 }
            let names = defaults.data(forKey: Self.namesKey).flatMap {
                try? JSONDecoder().decode([AgentTerminalIdentity: String].self, from: $0)
            } ?? [:]
            let routing = defaults.data(forKey: Self.routingKey).flatMap {
                try? JSONDecoder().decode(AgentTerminalRouting.self, from: $0)
            } ?? AgentTerminalRouting()
            let attention = defaults.data(forKey: Self.attentionKey).flatMap {
                try? JSONDecoder().decode(AgentTerminalAttention.self, from: $0)
            } ?? AgentTerminalAttention()
            tabs = AgentTerminalTabs(order: order, selected: saved, names: names, routing: routing, attention: attention)
            if attention != tabs.attention { saveAttention() }
            reconnect()
            syncExitObservers()
            strip.onClose = { [weak self] in self?.closeKey(.prompt) }
            strip.onRespond = { [weak self] in self?.closeKey($0 ? .confirm : .cancel) }
            strip.onRename = { [weak self] in self?.renameTab(at: $0) }
            strip.onCopyID = { [weak self] in self?.copySession(at: $0) }
            strip.onClear = { [weak self] in _ = self?.report(.clear, tab: .index($0)) }
            strip.onPin = { [weak self] in self?.pinTab(at: $0, to: $1) }
            strip.onNew = { [weak self] in self?.request(.newTab) }
            strip.onSelect = { [weak self] in self?.request(.select($0)) }
            let center = NSWorkspace.shared.notificationCenter
            center.addObserver(self, selector: #selector(applicationChanged(_:)),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
            center.addObserver(self, selector: #selector(applicationChanged(_:)),
                name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
            center.addObserver(self, selector: #selector(applicationChanged(_:)),
                name: NSWorkspace.didTerminateApplicationNotification, object: nil)
            center.addObserver(self, selector: #selector(screenChanged),
                name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        watchConfiguration()
        scheduleRecenter(saveSize: false)
    }

    func shutdown() {
        configured = false
        externalFocus = nil
        exitSources.values.forEach { $0.cancel() }
        exitSources.removeAll()
        configWatchers.forEach { $0.stop() }
        configWatchers.removeAll()
        pendingExits.removeAll()
        terminating = nil
        closeTimeout?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearPresentation()
        process = nil
        panel = nil
        owner = nil
        pendingResize?.cancel()
        stopObserving()
        // The helper deliberately remains alive. The next manager validates
        // both its launch date and its PID before adopting it.
    }

    private func reconnect(excluding ended: AgentTerminalIdentity? = nil) {
        let oldOrder = tabs.order
        tabs.prune(in: .current) { $0 != ended && Self.application(for: $0) != nil }
        if owner != tabs.selected {
            clearPresentation()
            if let id = tabs.selected, let app = Self.application(for: id) {
                attach(app, owner: id)
            } else {
                stopObserving()
                owner = nil
                process = nil
                panel = nil
            }
        }
        if oldOrder != tabs.order { saveTabs() }
    }

    private func saveTabs() {
        syncExitObservers()
        watchConfiguration()
        let defaults = UserDefaults.standard
        saveAttention()
        if let data = try? JSONEncoder().encode(tabs.routing) { defaults.set(data, forKey: Self.routingKey) }
        if let data = try? JSONEncoder().encode(tabs.names) { defaults.set(data, forKey: Self.namesKey) }
        if let data = try? JSONEncoder().encode(tabs.order) { defaults.set(data, forKey: Self.tabsKey) }
        if let selected = tabs.selected, let data = try? JSONEncoder().encode(selected) {
            defaults.set(data, forKey: Self.sessionKey)
        } else {
            defaults.removeObject(forKey: Self.sessionKey)
        }
    }

    /// Ghostty can be an accessory app. Its AX window disappears before
    /// NSWorkspace necessarily reports termination. Watch the process as well.
    private func syncExitObservers() {
        for (pid, source) in exitSources where !tabs.order.contains(where: { $0.pid == pid }) {
            source.cancel()
            exitSources.removeValue(forKey: pid)
        }
        for id in tabs.order where exitSources[id.pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: id.pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.sessionEnded(id) }
            }
            exitSources[id.pid] = source
            source.activate()
        }
    }

    @objc private func applicationChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if notification.name == NSWorkspace.didActivateApplicationNotification {
            if displayed != nil && !transitioning { rememberExternalFocus(app) }
            return
        }
        guard let id = tabs.order.first(where: { $0.pid == app.processIdentifier }) else { return }
        if notification.name == NSWorkspace.didTerminateApplicationNotification {
            sessionEnded(id)
        } else if owner == id {
            closePrompt = nil
            scheduleRecenter(saveSize: false)
        }
    }

    private func rememberExternalFocus(_ app: NSRunningApplication?) {
        guard let app, !app.isTerminated, app.processIdentifier != myPid,
              !owns(pid: app.processIdentifier) else { return }
        externalFocus = (app, .current)
    }

    private func returnFocus(after terminal: pid_t) {
        defer { externalFocus = nil }
        guard configured, permitted, !DeskActions.suspended, !DeskActions.restoringNativeSpace else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let external = externalFocus.flatMap { $0.app.isTerminated ? nil : $0 }
        let focus = globalFocus
        let destination = AgentTerminalFocus.current.destination(
            terminal: terminal, frontmost: front?.isTerminated == false ? front?.processIdentifier : nil,
            underlying: focus.windowOrNil?.app.pid, external: external?.app.processIdentifier, previous: external?.context,
        )
        switch destination {
            case .keep: break
            case .application: external?.app.activate()
            case .window:
                if focus.workspace.isVisible { focus.windowOrNil?.nativeFocus() }
        }
    }

    private func sessionEnded(_ id: AgentTerminalIdentity) {
        guard configured, tabs.order.contains(id) else { return }
        if transitioning {
            if !pendingExits.contains(id) { pendingExits.append(id) }
            return
        }
        let wasDisplayed = owner == id && (displayed != nil || terminating == id)
        let destination = display
        if terminating == id {
            terminating = nil
            closeTimeout?.cancel()
        }
        reconnect(excluding: id)
        guard wasDisplayed else { refreshStrip(); return }
        let context = AgentTerminalContext.current
        if let next = tabs.selected, tabs.routing.allows(next, in: context), let destination, permitted, !DeskActions.suspended {
            transitioning = true
            Task { @MainActor in
                defer { endTransition() }
                guard configured, permitted, owner == next else { return }
                if let issue = await show(next, on: destination, duration: 0, context: context) {
                    ConfigReloadHUD.shared.show(title: "Agent Terminal", details: [issue], isError: true)
                }
            }
        } else {
            returnFocus(after: id.pid)
        }
    }

    private func endTransition() {
        transitioning = false
        let ended = pendingExits
        pendingExits.removeAll()
        for id in ended { sessionEnded(id) }
        if displayed != nil && display == nil { scheduleRecenter(saveSize: false) }
    }

    var isConfirmingClose: Bool { closePrompt != nil && closePrompt == owner && displayed != nil }

    func closeKey(_ key: TerminalCloseKey) {
        guard configured, permitted, !transitioning, displayed != nil, let owner else { return }
        switch key {
            case .prompt:
                closePrompt = owner
            case .cancel:
                closePrompt = nil
            case .confirm:
                guard isConfirmingClose, let process, AgentTerminalIdentity(process) == owner else { return }
                closePrompt = nil
                terminating = owner
                // Ask this one dedicated instance to quit normally. Ghostty can
                // still present its own prompt for a running foreground job.
                closeTimeout?.cancel()
                if process.terminate() {
                    // Ghostty may cancel a normal quit, e.g. after presenting its
                    // own confirmation. Do not leave a stale pending request.
                    closeTimeout = Task { @MainActor in
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        guard self.terminating == owner else { return }
                        self.terminating = nil
                        if process.isTerminated { sessionEnded(owner) }
                        else { scheduleRecenter(saveSize: false) }
                    }
                } else {
                    terminating = nil
                    ConfigReloadHUD.shared.show(title: "Agent Terminal",
                        details: ["Ghostty declined the tab close request."], isError: true)
                }
        }
        refreshStrip()
    }

    private func renameTab(at index: Int) {
        guard configured, permitted, !transitioning, displayed != nil, tabs.order.indices.contains(index) else { return }
        let id = tabs.order[index]
        closePrompt = nil
        refreshStrip()
        strip.rename(current: tabs.names[id], placeholder: "Shell \(index + 1)") { [weak self] name in
            guard let self, self.configured, self.tabs.order.contains(id) else { return }
            if let name {
                self.tabs.rename(id, to: name)
                self.saveTabs()
            }
            self.refreshStrip()
        }
    }

    private func pinTab(at index: Int, to pin: AgentTerminalPin?) {
        guard configured, permitted, !transitioning, displayed != nil, tabs.order.indices.contains(index),
              !DeskActions.suspended else { return }
        let context = AgentTerminalContext.current
        guard pin?.matches(context) != false else {
            ConfigReloadHUD.shared.show(title: "Agent Terminal", details: ["Workspace changed. Open the tab menu again."], isError: true)
            return
        }
        let id = tabs.order[index]
        tabs.routing.pin(id, to: pin)
        if pin != nil || id == tabs.selected { tabs.routing.remember(id, in: context) }
        saveTabs()
        refreshStrip()
    }

    var waitingCount: Int {
        guard configured, !DeskActions.suspended else { return 0 }
        return tabs.waiting(in: .current).count
    }

    private func saveAttention() {
        if let data = try? JSONEncoder().encode(tabs.attention) {
            UserDefaults.standard.set(data, forKey: Self.attentionKey)
        }
        updateWaitingCount()
    }

    func updateWaitingCount() {
        let count = waitingCount
        let model = TrayMenuModel.shared
        if model.waitingAgents != count { model.waitingAgents = count }
    }

    private func copySession(at index: Int) {
        guard tabs.order.indices.contains(index) else { return }
        tabs.attention.session(tabs.order[index])?.uuidString.copyToClipboard()
    }

    func report(_ signal: AgentSignal, tab: AgentTerminalCmdArgs.Tab?) -> String? {
        guard let tab else { return "Run inside a new Agent Terminal tab or add --tab with its number or copied session ID." }
        guard configured, let id = tabs.attention.resolve(tab, in: tabs.order), Self.application(for: id) != nil else {
            return "That Agent Terminal tab is no longer available."
        }
        let previous = tabs.attention[id]
        tabs.attention.report(signal, for: id)
        if tabs.attention[id] != previous {
            saveAttention()
            if !transitioning && displayed != nil { refreshStrip() }
        }
        return nil
    }

    private func refreshStrip() {
        guard configured, permitted, let display, let displayed, let selected = tabs.index else {
            strip.hide()
            border.hide()
            return
        }
        border.show(around: displayed, in: display.bounds)
        var pins: [Int: AgentTerminalPin] = [:]
        var signals: [Int: AgentSignal] = [:]
        for (index, id) in tabs.order.enumerated() {
            pins[index] = tabs.routing.pins[id]
            signals[index] = tabs.attention[id]
        }
        let edge = CGFloat(config.agentTerminal.borderWidth)
        let visible = strip.show(above: displayed.insetBy(dx: -edge, dy: -edge), in: display.bounds, titles: tabs.titles,
                                 selected: selected, pins: pins, signals: signals, confirming: isConfirmingClose)
        if !visible, isConfirmingClose {
            closePrompt = nil
            ConfigReloadHUD.shared.show(title: "Agent Terminal",
                details: ["Make the terminal smaller to see the close confirmation."], isError: true)
        }
        refreshShortcuts()
    }

    func refreshShortcuts() {
        if configured, permitted, displayed != nil, let owner, owns(pid: owner.pid) {
            shortcuts.start(for: owner.pid)
        }
    }

    private func clearPresentation() {
        liveResize?.cancel()
        liveResize = nil
        border.hide()
        closePrompt = nil
        strip.hide()
        shortcuts.stop()
        display = nil
        displayed = nil
    }

    func request(_ action: AgentTerminalAction) {
        guard !transitioning else { return }
        Task { @MainActor in
            if let issue = await toggle(action) {
                ConfigReloadHUD.shared.show(title: "Agent Terminal", details: [issue], isError: true)
            }
        }
    }

    private func attach(_ application: NSRunningApplication, owner: AgentTerminalIdentity) {
        process = application
        self.owner = owner
        displayed = nil
        display = nil
        panel = AgentTerminalPanel(pid: owner.pid)
        tabs.select(owner)
        saveTabs()
        observe(pid: owner.pid)
    }

    private func stopObserving() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
    }

    private func observe(pid: pid_t) {
        stopObserving()
        guard let observer = unsafe AXObserver.new(pid, { _, _, _, _ in
            Task { @MainActor in AgentTerminal.shared.scheduleRecenter(saveSize: true) }
        }) else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        for key in [kAXResizedNotification, kAXMovedNotification, kAXUIElementDestroyedNotification,
                    kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
            AXObserverAddNotification(observer, app, key as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
    }

    static func configurationFiles(home: URL, xdgConfigHome: String?) -> [URL] {
        let configDirectory = xdgConfigHome.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? home.appendingPathComponent(".config")
        return [configDirectory.appendingPathComponent("ghostty"),
                home.appendingPathComponent("Library/Application Support/com.mitchellh.ghostty")].flatMap { url in
            ["config", "config.ghostty"].map { url.appendingPathComponent($0) }
        }
    }

    private func watchConfiguration() {
        guard configured, config.autoReloadConfig, !tabs.order.isEmpty else {
            configWatchers.forEach { $0.stop() }
            configWatchers.removeAll()
            return
        }
        guard configWatchers.isEmpty else { return }
        let paths = Self.configurationFiles(home: FileManager.default.homeDirectoryForCurrentUser,
                                            xdgConfigHome: ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"])
        configWatchers = paths.map { path in
            ConfigFileWatcher(url: path) { [weak self] _ in
                guard let self, self.configured, config.autoReloadConfig else { return }
                let problem = await self.reloadConfiguration()
                if config.showReloadHUD {
                    let count = self.tabs.order.count
                    let message = count == 1 ? "Sent reload to one terminal tab" : "Sent reload to \(count) terminal tabs"
                    ConfigReloadHUD.shared.show(title: problem == nil ? "Ghostty settings" : "Ghostty reload",
                                                details: [problem ?? message], isError: problem != nil)
                }
            }
        }
    }

    private func reloadConfiguration() async -> String? {
        guard configured, permitted else { return "Enable Airframe before reloading Ghostty." }
        let owners = tabs.order
        guard !owners.isEmpty else { return "Open an agent terminal first." }
        var missed = 0
        for id in owners {
            guard configured, permitted, tabs.order.contains(id), Self.application(for: id) != nil else { continue }
            let target = AgentTerminalPanel(pid: id.pid)
            if !(await target.reloadConfiguration()) { missed += 1 }
        }
        scheduleRecenter(saveSize: false)
        return missed == 0 ? nil : "Some tabs were unavailable. Use ⌘⇧, inside the terminal."
    }

    private func launch(initial: CGSize, screen: CGSize, context: AgentTerminalContext) async -> String? {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: AgentTerminalIdentity.bundleID),
              Bundle(url: url)?.bundleIdentifier == AgentTerminalIdentity.bundleID else {
            return "Install Ghostty to use the agent terminal."
        }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        options.allowsRunningApplicationSubstitution = false
        options.addsToRecentItems = false
        let session = UUID()
        var environment = ["AIRFRAME_AGENT_TAB": session.uuidString]
        if let bin = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("airframe") {
            environment["AIRFRAME_CLI"] = bin.path
        }
        options.environment = environment
        options.arguments = AgentTerminalIdentity.arguments(initial: initial, screen: screen)
        let existing = Set(NSRunningApplication.runningApplications(withBundleIdentifier: AgentTerminalIdentity.bundleID)
            .map(\.processIdentifier))
        launchingFrom = existing
        defer { launchingFrom = nil }
        do {
            let application = try await workspace.openApplication(at: url, configuration: options)
            guard !existing.contains(application.processIdentifier), let id = AgentTerminalIdentity(application),
                  application.bundleURL?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else {
                return "Ghostty did not start a dedicated instance. Existing windows were left alone."
            }
            // No initial window is launched. Only after recording ownership do
            // we open the private Quick Terminal, so the tiler cannot claim it.
            tabs.attention.register(id, session: session)
            if let pin = tabs.pinForNewTab(in: context) { tabs.routing.pin(id, to: pin) }
            attach(application, owner: id)
            return nil
        } catch {
            return "Couldn’t open Ghostty. \(error.localizedDescription)"
        }
    }

    func toggle(_ action: AgentTerminalAction = .toggle) async -> String? {
        guard permitted, !DeskActions.suspended else { return "Enable Airframe with Accessibility on an ordinary desktop first." }
        guard !transitioning else { return "The agent terminal is still switching." }
        if case .status = action { return "A status update needs a terminal session." }
        if action == .rename {
            guard let index = tabs.index, displayed != nil else { return "Show the terminal before renaming a tab." }
            renameTab(at: index)
            return nil
        }
        configure()
        pendingResize?.cancel()
        liveResize?.cancel()
        liveResize = nil
        transitioning = true
        defer { endTransition() }
        closePrompt = nil
        reconnect()
        if action == .reloadConfig { return await reloadConfiguration() }
        let context = AgentTerminalContext.current
        let next = tabs.target(action, in: context)
        if action == .nextWaiting, next == nil { return "No agents are waiting for input here." }
        if case .select = action, next == nil { return "That terminal tab is no longer available." }
        if action == .newTab, tabs.order.count >= AgentTerminalTabs.limit { return "All nine terminal tabs are in use." }
        if (action == .next || action == .prev), next == nil, !tabs.order.isEmpty {
            return "No tabs are pinned or shared here. Pick a numbered tab to switch explicitly."
        }
        let old = owner
        let current = AgentTerminalDisplay(globalFocus.workspace.workspaceMonitorInfo)
        var destination = current
        var switching = false
        let duration = AirframeEffects.shared.motionAllowed ? config.agentTerminal.durationMS : 0
        if let panel {
            guard let before = await waitForPanel(panel, visible: nil) else {
                return "Ghostty is still starting. Try the agent terminal shortcut again."
            }
            if case .visible(let frame) = before {
                if action != .toggle, next == owner {
                    process?.activate()
                    if let owner { rememberSelection(owner, in: context) }
                    refreshStrip()
                    return nil
                }
                rememberResize(frame)
                switching = action != .toggle
                destination = display ?? current
                rememberExternalFocus(NSWorkspace.shared.frontmostApplication)
                if let issue = await hide(frame, duration: switching ? 0 : duration) { return issue }
                if !switching {
                    if let old { returnFocus(after: old.pid) }
                    return nil
                }
            }
        }
        if next == nil, tabs.order.count >= AgentTerminalTabs.limit {
            return "All nine tabs are pinned elsewhere. Share a tab or choose one by number."
        }
        if !switching {
            externalFocus = nil
            rememberExternalFocus(NSWorkspace.shared.frontmostApplication)
        }
        let problem = await show(next, on: destination, duration: switching ? 0 : duration, context: context)
        if let problem {
            // A failed tab launch must not strand the original shell offscreen.
            if switching, let old, Self.application(for: old) != nil, tabs.routing.allows(old, in: context) {
                _ = await show(old, on: destination, duration: 0, context: context)
            } else if let owner { returnFocus(after: owner.pid) }
            return problem
        }
        return nil
    }

    private func hide(_ frame: CGRect, duration: Int) async -> String? {
        guard let panel, let process, let owner else { return "The terminal has closed." }
        strip.hide()
        shortcuts.stop()
        if duration > 0 { await animate(panel, frame, from: frame, opening: false, duration: duration) }
        border.hide()
        guard configured, permitted, await AgentTerminalPanel.requestToggle(process, owner: owner, panel: panel, opening: false),
              await waitForPanel(panel, visible: false) != nil else {
            await panel.apply(frame, from: nil)
            refreshStrip()
            return "Ghostty didn’t hide the terminal. Check Accessibility and close any secure input fields."
        }
        clearPresentation()
        return nil
    }

    private func rememberSelection(_ id: AgentTerminalIdentity, in context: AgentTerminalContext) {
        guard tabs.routing.allows(id, in: context), tabs.routing.selections[context] != id else { return }
        tabs.routing.remember(id, in: context)
        saveTabs()
    }

    private func show(_ target: AgentTerminalIdentity?, on destination: AgentTerminalDisplay,
                      duration: Int, context: AgentTerminalContext) async -> String? {
        let full = sizes.target(on: destination, settings: config.agentTerminal)
        if let target {
            guard let app = Self.application(for: target) else { return "That terminal tab has closed." }
            if owner != target { attach(app, owner: target) }
        } else {
            let initial = AgentTerminalGeometry.zoom(full, progress: duration > 0 ? 0 : 1)
            if let issue = await launch(initial: initial.size, screen: destination.bounds.size, context: context) { return issue }
        }
        guard let process, let owner, let panel, configured, permitted,
              let state = await waitForPanel(panel, visible: nil), AgentTerminalIdentity(process) == owner else {
            return "Couldn’t verify the agent terminal’s Ghostty process."
        }
        if state == .hidden {
            guard !DeskActions.suspended, context == .current else { return "Workspace changed. Try the terminal shortcut again." }
            guard await AgentTerminalPanel.requestToggle(process, owner: owner, panel: panel, opening: true) else {
                return "Couldn’t reach the Ghostty panel. Check Accessibility and close any secure input fields."
            }
        }
        guard case .visible(let frame) = await waitForPanel(panel, visible: true) else {
            return "Ghostty didn’t confirm the Quick Terminal toggle. Check that Ghostty 1.4 or newer is installed."
        }
        display = destination
        if !process.isActive { process.activate() }
        await animate(panel, full, from: frame, opening: true, duration: duration)
        displayed = full
        rememberSelection(owner, in: context)
        refreshStrip()
        return nil
    }

    private func animate(_ panel: AgentTerminalPanel, _ frame: CGRect, from start: CGRect,
                         opening: Bool, duration: Int) async {
        await panel.animate(frame, from: start, opening: opening, durationMS: duration) { [weak self] current in
            guard let self, self.configured, self.panel === panel, let display = self.display else { return }
            self.border.show(around: current, in: display.bounds)
        }
    }

    private func waitForPanel(_ panel: AgentTerminalPanel, visible: Bool?) async -> AgentTerminalPanel.State? {
        for delay in [0, 15, 20, 35, 55, 85, 130, 210, 320, 420] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            }
            guard configured, !Task.isCancelled, process?.isTerminated == false else { return nil }
            guard process?.isFinishedLaunching == true, let state = await panel.state() else { continue }
            if visible == nil || visible == (state != .hidden) { return state }
        }
        return nil
    }

    @discardableResult private func saveSizes() -> Bool {
        guard let data = try? JSONEncoder().encode(sizes.preferred) else { return false }
        UserDefaults.standard.set(data, forKey: Self.sizesKey)
        return true
    }

    private func rememberResize(_ frame: CGRect) {
        guard let displayed, let display,
              sizes.recordResize(to: frame.size, from: displayed.size, on: display) else { return }
        saveSizes()
    }

    @objc private func screenChanged() {
        border.hide()
        display = nil
        scheduleRecenter(saveSize: false)
    }

    /// Coalesce bursts of AX notifications. Follow a manual resize while
    /// the mouse is held, but save and recenter only once it is released.
    private func followResize(_ panel: AgentTerminalPanel) {
        guard liveResize == nil, displayed != nil, let display, isLeftMouseButtonDown,
              config.agentTerminal.borderWidth > 0 || config.agentTerminal.shadowOpacity > 0 else { return }
        liveResize = Task { @MainActor in
            defer { if !Task.isCancelled { self.liveResize = nil } }
            while !Task.isCancelled, isLeftMouseButtonDown {
                guard let frame = await panel.liveFrame(), !Task.isCancelled, !transitioning,
                      self.panel === panel, self.display == display, configured else { return }
                border.show(around: frame, in: display.bounds)
                try? await Task.sleep(for: .milliseconds(24))
            }
        }
    }

    private func scheduleRecenter(saveSize: Bool) {
        guard configured, !transitioning, let panel, process?.isTerminated == false else { return }
        if saveSize { followResize(panel) }
        pendingResize?.cancel()
        pendingResize = Task { @MainActor in
            // Ghostty recenters during live resize. Wait for mouse-up before
            // recording the final size or correcting a manually dragged origin.
            repeat {
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            } while isLeftMouseButtonDown
            guard !Task.isCancelled, let state = await panel.state(),
                  !Task.isCancelled, !transitioning, permitted, self.panel === panel else { return }
            guard case .visible(let frame) = state else {
                // A close and the AX disappearance may arrive in either order.
                if let owner, process?.isTerminated == true { sessionEnded(owner); return }
                guard terminating == nil else { return }
                clearPresentation()
                return
            }
            if saveSize { rememberResize(frame) }
            let screen = display ?? globalUnsortedMonitorInfos.map { AgentTerminalDisplay($0) }.max { lhs, rhs in
                let a = lhs.bounds.intersection(frame), b = rhs.bounds.intersection(frame)
                return a.width * a.height < b.width * b.height
            }
            guard let screen else { return }
            let target = sizes.target(on: screen, settings: config.agentTerminal)
            display = screen
            displayed = target
            if target != frame { await panel.apply(target, from: frame) }
            if !Task.isCancelled, self.panel === panel { refreshStrip() }
        }
    }
}
