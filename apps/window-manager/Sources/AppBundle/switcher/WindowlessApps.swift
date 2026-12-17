import AppKit
import Common

/// A Deck selection is a review of specific process launches, never a request to
/// quit whatever happens to be running by the time the action is confirmed.
@MainActor
enum WindowlessApps {
    struct Candidate: Sendable, Hashable {
        let pid: pid_t
        let name: String
        let bundleID: String
        let launchedAt: Date
    }

    /// Keep the system calls out of the selection logic. Tests use an in-memory
    /// inventory and never send quit events to real processes.
    @MainActor
    protocol Inventory {
        var running: [Candidate] { get }
        var managed: Set<pid_t> { get }
        func owners() async -> Set<pid_t>?
        func withoutAXWindows(_ pids: [pid_t]) async -> Set<pid_t>
        func requestQuit(_ app: Candidate) -> Bool
    }

    static func candidates() async -> [Candidate] {
        guard available else { return [] }
        return await candidates(in: SystemInventory())
    }

    static func quit(_ candidates: [Candidate]) async -> Int {
        guard available else { return 0 }
        return await quit(candidates, in: SystemInventory())
    }

    private static var available: Bool {
        !isUnitTest && !serverArgs.isReadOnly && serverArgs.onlyPID == nil &&
            TrayMenuModel.shared.isEnabled && !DeskActions.suspended && AXIsProcessTrusted()
    }

    nonisolated static func canQuit(_ app: Candidate) -> Bool {
        guard app.pid > 1, app.pid != myPid, !app.name.isEmpty, !app.bundleID.isEmpty else { return false }
        let id = app.bundleID.lowercased()
        switch id {
            case "com.apple.finder", "com.apple.loginwindow", "com.apple.dock", "com.apple.systemuiserver",
                 "com.apple.controlcenter", "com.apple.windowmanager", "com.apple.notificationcenterui",
                 "com.apple.windowserver", "com.apple.coreservicesuiagent", "dev.pacurar.airframe":
                return false
            default:
                return !id.hasPrefix("dev.pacurar.airframe.")
        }
    }

    static func candidates(in inventory: some Inventory) async -> [Candidate] {
        let known = inventory.managed
        let possible = inventory.running.filter { canQuit($0) && !known.contains($0.pid) }
        guard !possible.isEmpty, !Task.isCancelled, let owners = await inventory.owners() else { return [] }
        let unchecked = possible.filter { !owners.contains($0.pid) }
        guard !unchecked.isEmpty, !Task.isCancelled else { return [] }
        let verified = await inventory.withoutAXWindows(unchecked.map(\.pid))
        guard !Task.isCancelled else { return [] }
        let managed = inventory.managed
        let current = Set(inventory.running)
        return unchecked.filter { verified.contains($0.pid) && !managed.contains($0.pid) && current.contains($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func quit(_ selected: [Candidate], in inventory: some Inventory) async -> Int {
        var seen = Set<pid_t>()
        var count = 0
        for app in selected {
            if Task.isCancelled { break }
            guard seen.insert(app.pid).inserted, canQuit(app), inventory.running.contains(app),
                  !inventory.managed.contains(app.pid),
                  await inventory.withoutAXWindows([app.pid]).contains(app.pid),
                  let owners = await inventory.owners(), !owners.contains(app.pid),
                  !Task.isCancelled, !inventory.managed.contains(app.pid),
                  inventory.running.contains(app), inventory.requestQuit(app) else { continue }
            count += 1
        }
        return count
    }

    /// AX can omit windows from inactive Spaces. Use the complete WindowServer
    /// list as a second check, including off-screen, transparent and hidden
    /// client windows. A missing or malformed inventory is never evidence of zero.
    nonisolated static func windowOwners(_ windows: [[String: Any]]?) -> Set<pid_t>? {
        guard let windows, !windows.isEmpty else { return nil }
        var result = Set<pid_t>()
        for item in windows {
            guard let pid = item[kCGWindowOwnerPID as String] as? NSNumber,
                  let level = item[kCGWindowLayer as String] as? NSNumber else { return nil }
            // Ignore menu bar items, menus and transient system UI.
            if (0...Int(CGWindowLevelForKey(.modalPanelWindow))).contains(level.intValue) {
                result.insert(pid.int32Value)
            }
        }
        return result
    }

    private struct SystemInventory: Inventory {
        private func identify(_ app: NSRunningApplication) -> Candidate? {
            guard app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated,
                  let name = app.localizedName, let id = app.bundleIdentifier,
                  let launched = app.launchDate else { return nil }
            return Candidate(pid: app.processIdentifier, name: name, bundleID: id, launchedAt: launched)
        }

        var running: [Candidate] { NSWorkspace.shared.runningApplications.compactMap { identify($0) } }
        var managed: Set<pid_t> { Set(DeskActions.allWindows.map { $0.macApp.pid }) }

        func requestQuit(_ app: Candidate) -> Bool {
            guard available, let process = NSRunningApplication(processIdentifier: app.pid),
                  identify(process) == app else { return false }
            return process.terminate()
        }

        @concurrent func owners() async -> Set<pid_t>? {
            windowOwners(CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])
        }

        @concurrent func withoutAXWindows(_ pids: [pid_t]) async -> Set<pid_t> {
            // Bounded parallel checks prevent a hung application from blocking
            // the switcher or monopolizing the cooperative executor.
            await withTaskGroup(of: pid_t?.self) { group in
                var verified = Set<pid_t>()
                var next = pids.makeIterator()
                for _ in 0..<min(4, pids.count) {
                    if let pid = next.next() { group.addTask { checkWindows(pid) } }
                }
                while let result = await group.next() {
                    if let result { verified.insert(result) }
                    if !Task.isCancelled, let pid = next.next() { group.addTask { checkWindows(pid) } }
                }
                return verified
            }
        }

        private nonisolated func checkWindows(_ pid: pid_t) -> pid_t? {
            guard !Task.isCancelled else { return nil }
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            guard AXUIElementSetMessagingTimeout(app, 0.18) == .success,
                  unsafe AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? NSArray, windows.count == 0 else { return nil }
            return pid
        }
    }
}
