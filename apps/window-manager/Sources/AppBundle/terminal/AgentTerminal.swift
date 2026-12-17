import AppKit
import Common

/// A Quick Terminal lives in its own Ghostty process. Hiding or restarting
/// Airframe must leave the shell, scrollback and foreground command intact.
@MainActor
final class AgentTerminal: NSObject {
    static let shared = AgentTerminal()
    private static let sessionKey = "airframe.agentTerminal.session"
    private static let sizeKey = "airframe.agentTerminal.size"
    private var geometry = AgentTerminalGeometry()
    private var process: NSRunningApplication?
    private var owner: AgentTerminalIdentity?
    private var panel: AgentTerminalPanel?
    private var previousApp: NSRunningApplication?
    private var launchingFrom: Set<pid_t>?
    private var observer: AXObserver?
    private var pendingResize: Task<Void, Never>?
    private var displayed: CGRect?
    private var bounds: CGRect?
    private var transitioning = false
    private var configured = false

    private override init() {}

    func owns(pid: pid_t) -> Bool {
        if let launchingFrom, !launchingFrom.contains(pid),
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == AgentTerminalIdentity.bundleID {
            // The workspace launch notification may arrive ahead of its completion.
            return true
        }
        guard let owner, owner.pid == pid, let process else { return false }
        return AgentTerminalIdentity(process) == owner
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
            if let stored = defaults.data(forKey: Self.sizeKey), let size = try? JSONDecoder().decode(CGSize.self, from: stored) {
                geometry = AgentTerminalGeometry(preferred: size)
            }
            if let stored = defaults.data(forKey: Self.sessionKey),
               let id = try? JSONDecoder().decode(AgentTerminalIdentity.self, from: stored),
               let application = NSRunningApplication(processIdentifier: id.pid), AgentTerminalIdentity(application) == id {
                attach(application, owner: id)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        scheduleRecenter(saveSize: false)
    }

    func shutdown() {
        configured = false
        NotificationCenter.default.removeObserver(self)
        pendingResize?.cancel()
        stopObserving()
        // The helper deliberately remains alive. The next manager validates
        // both its launch date and its PID before adopting it.
    }

    private func attach(_ application: NSRunningApplication, owner: AgentTerminalIdentity) {
        process = application
        self.owner = owner
        displayed = nil
        bounds = nil
        panel = AgentTerminalPanel(pid: owner.pid)
        if let data = try? JSONEncoder().encode(owner) { UserDefaults.standard.set(data, forKey: Self.sessionKey) }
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
        for key in [kAXResizedNotification, kAXMovedNotification] {
            AXObserverAddNotification(observer, app, key as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
    }

    private func launch(initial: CGSize, screen: CGSize) async -> String? {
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
            attach(application, owner: id)
            return nil
        } catch {
            return "Couldn’t open Ghostty. \(error.localizedDescription)"
        }
    }

    func toggle() async -> String? {
        guard permitted, !DeskActions.suspended else { return "Enable Airframe with Accessibility on an ordinary desktop first." }
        guard !transitioning else { return "The agent terminal is still switching." }
        configure()
        pendingResize?.cancel()
        transitioning = true
        defer { transitioning = false }
        let monitor = globalFocus.workspace.workspaceMonitorInfo.visibleRect
        let screen = CGRect(origin: monitor.topLeftCorner.asCGPoint, size: monitor.size)
        let full = geometry.target(on: screen, settings: config.agentTerminal)
        let duration = AirframeEffects.shared.motionAllowed ? config.agentTerminal.durationMS : 0
        if process?.isTerminated != false {
            let initial = AgentTerminalGeometry.zoom(full, progress: duration > 0 ? 0 : 1)
            if let issue = await launch(initial: initial.size, screen: screen.size) { return issue }
        }
        guard let process, let owner, let panel, owns(pid: owner.pid), configured else {
            return "Couldn’t verify the agent terminal’s Ghostty process."
        }

        // Ghostty installs its app-level key handler during launch. Do not send
        // a key until the process is ready to answer Accessibility requests.
        guard let before = await waitForPanel(panel, visible: nil), permitted, configured else {
            return "Ghostty is still starting. Try the agent terminal shortcut again."
        }
        let opening = before == .hidden
        if case .visible(let frame) = before {
            rememberResize(frame)
            if duration > 0 { await panel.animate(frame, from: frame, opening: false, durationMS: duration) }
        } else {
            previousApp = NSWorkspace.shared.frontmostApplication
        }
        guard configured, permitted, await AgentTerminalPanel.requestToggle(process, owner: owner, panel: panel) else {
            if case .visible(let frame) = before { await panel.apply(frame, from: nil) }
            if opening, process.isActive { previousApp?.activate() }
            return "Couldn’t reach the Ghostty panel. Check Accessibility and close any secure input fields."
        }

        guard let after = await waitForPanel(panel, visible: opening) else {
            if case .visible(let frame) = before { await panel.apply(frame, from: nil) }
            if opening, process.isActive { previousApp?.activate() }
            return "Ghostty didn’t confirm the Quick Terminal toggle. Check that Ghostty 1.4 or newer is installed."
        }
        switch after {
            case .visible(let frame):
                bounds = screen
                await panel.animate(full, from: frame, opening: true, durationMS: duration)
                displayed = full
            case .hidden:
                displayed = nil
                if process.isActive, let previousApp, !previousApp.isTerminated { previousApp.activate() }
                previousApp = nil
        }
        return nil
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

    private func rememberResize(_ frame: CGRect) {
        guard let displayed, geometry.recordResize(to: frame.size, from: displayed.size),
              let size = geometry.preferred, let data = try? JSONEncoder().encode(size) else { return }
        UserDefaults.standard.set(data, forKey: Self.sizeKey)
    }

    @objc private func screenChanged() {
        bounds = nil
        scheduleRecenter(saveSize: false)
    }

    private func scheduleRecenter(saveSize: Bool) {
        guard configured, !transitioning, let panel, process?.isTerminated == false else { return }
        pendingResize?.cancel()
        pendingResize = Task { @MainActor in
            // Ghostty recenters during live resize. Wait for mouse-up before
            // recording the final size or correcting a manually dragged origin.
            repeat {
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            } while isLeftMouseButtonDown
            guard !Task.isCancelled, case .visible(let frame) = await panel.state(),
                  !Task.isCancelled, !transitioning, permitted, self.panel === panel else { return }
            if saveSize, bounds != nil { rememberResize(frame) }
            let screen = bounds ?? globalUnsortedMonitorInfos.map {
                CGRect(origin: $0.visibleRect.topLeftCorner.asCGPoint, size: $0.visibleRect.size)
            }.max { lhs, rhs in
                let a = lhs.intersection(frame), b = rhs.intersection(frame)
                return a.width * a.height < b.width * b.height
            }
            guard let screen else { return }
            let target = geometry.target(on: screen, settings: config.agentTerminal)
            bounds = screen
            displayed = target
            if target != frame { await panel.apply(target, from: frame) }
        }
    }
}
