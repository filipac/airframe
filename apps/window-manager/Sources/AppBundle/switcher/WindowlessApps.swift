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
        func owners(checking pids: Set<pid_t>) async -> Set<pid_t>?
        func withoutAXWindows(_ pids: [pid_t]) async -> Set<pid_t>
        func requestQuit(_ app: Candidate) -> Bool
    }

    static func candidates() async -> [Candidate] {
        guard available else { return [] }
        return await candidates(in: SystemInventory(), settings: config.switcher)
    }

    static func quit(_ candidates: [Candidate]) async -> Int {
        guard available else { return 0 }
        return await quit(candidates, in: SystemInventory(), settings: config.switcher)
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

    static func candidates(in inventory: some Inventory, settings: WindowDeckConfig = .init()) async -> [Candidate] {
        let known = inventory.managed
        let possible = inventory.running.filter {
            canQuit($0) && !known.contains($0.pid) && !settings.hidesWindowlessApp(name: $0.name, bundleID: $0.bundleID)
        }
        guard !possible.isEmpty, !Task.isCancelled, let owners = await inventory.owners(checking: Set(possible.map(\.pid))) else { return [] }
        let unchecked = possible.filter { !owners.contains($0.pid) }
        guard !unchecked.isEmpty, !Task.isCancelled else { return [] }
        let verified = await inventory.withoutAXWindows(unchecked.map(\.pid))
        guard !Task.isCancelled else { return [] }
        let managed = inventory.managed
        let current = Set(inventory.running)
        return unchecked.filter { verified.contains($0.pid) && !managed.contains($0.pid) && current.contains($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func quit(_ selected: [Candidate], in inventory: some Inventory, settings: WindowDeckConfig = .init()) async -> Int {
        var seen = Set<pid_t>()
        var count = 0
        for app in selected {
            if Task.isCancelled { break }
            guard seen.insert(app.pid).inserted, canQuit(app), !settings.hidesWindowlessApp(name: app.name, bundleID: app.bundleID),
                  inventory.running.contains(app),
                  !inventory.managed.contains(app.pid),
                  await inventory.withoutAXWindows([app.pid]).contains(app.pid),
                  let owners = await inventory.owners(checking: [app.pid]), !owners.contains(app.pid),
                  !Task.isCancelled, !inventory.managed.contains(app.pid),
                  inventory.running.contains(app), inventory.requestQuit(app) else { continue }
            count += 1
        }
        return count
    }

    /// WindowServer retains backing surfaces after apps close their last
    /// window. AX alone can miss windows on other desktops. Only discount a
    /// retained surface when we can also account for its native desktop.
    struct Surface: Sendable {
        let pid: pid_t
        let id: UInt32?
        let level: Int
        let onScreen: Bool
        let bounds: CGRect?
        var explicitlyUntitled = false
    }

    nonisolated static func surfaces(_ windows: [[String: Any]]?, checking pids: Set<pid_t>) -> [Surface]? {
        guard let windows, !windows.isEmpty else { return nil }
        var result: [Surface] = []
        for item in windows {
            guard let owner = item[kCGWindowOwnerPID as String] as? NSNumber, let pid = Int32(exactly: owner),
                  let level = item[kCGWindowLayer as String] as? Int else { return nil }
            guard pids.contains(pid), (0...Int(CGWindowLevelForKey(.modalPanelWindow))).contains(level) else { continue }
            let bounds = (item[kCGWindowBounds as String] as? [String: Any]).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
            // Offscreen windows omit kCGWindowIsOnscreen entirely.
            let shown = item[kCGWindowIsOnscreen as String]
            result.append(Surface(pid: pid, id: (item[kCGWindowNumber as String] as? NSNumber).flatMap(UInt32.init(exactly:)), level: level,
                                  onScreen: shown == nil ? false : (shown as? Bool ?? true), bounds: bounds,
                                  explicitlyUntitled: (item[kCGWindowName as String] as? String) == ""))
        }
        return result
    }

    static func windowOwners(
        _ surfaces: [Surface],
        visibleDesktops: Set<UInt64>,
        screenWidths: Set<CGFloat>,
        primaryHeight: CGFloat?,
        membership: (UInt32) -> Set<UInt64>?,
    ) -> Set<pid_t> {
        var result = Set<pid_t>()
        for item in surfaces where !result.contains(item.pid) {
            if item.level == 0, !item.onScreen, !visibleDesktops.isEmpty,
               let bounds = item.bounds, !bounds.isEmpty, let id = item.id, let spaces = membership(id) {
                // A retained last window on a visible desktop still has a full
                // frame. The subsequent AX check must independently report zero.
                if spaces.count == 1, spaces.isSubset(of: visibleDesktops) { continue }
                if spaces.isEmpty {
                    // AppKit maintains an unassigned, menu-sized surface per display.
                    if bounds.height <= 64, screenWidths.contains(bounds.width) { continue }
                    // Chromium can retain a square helper at AppKit's (0, 0).
                    // Require an explicit empty name. A missing name is ambiguous.
                    if item.explicitlyUntitled, let primaryHeight, bounds.minX == 0, bounds.maxY == primaryHeight,
                       bounds.width == bounds.height { continue }
                }
            }
            result.insert(item.pid)
        }
        return result
    }

    private struct SystemInventory: Inventory {
        private func identify(_ app: NSRunningApplication) -> Candidate? {
            guard app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated, !app.isHidden,
                  let name = app.localizedName, let id = app.bundleIdentifier,
                  let launched = app.launchDate else { return nil }
            if id == KnownBundleId.ghostty.rawValue, AgentTerminal.shared.owns(pid: app.processIdentifier) { return nil }
            return Candidate(pid: app.processIdentifier, name: name, bundleID: id, launchedAt: launched)
        }

        var running: [Candidate] { NSWorkspace.shared.runningApplications.compactMap { identify($0) } }
        var managed: Set<pid_t> { Set(DeskActions.allWindows.map { $0.macApp.pid }) }

        func requestQuit(_ app: Candidate) -> Bool {
            guard available, !config.switcher.hidesWindowlessApp(name: app.name, bundleID: app.bundleID),
                  let process = NSRunningApplication(processIdentifier: app.pid),
                  identify(process) == app else { return false }
            return process.terminate()
        }

        @concurrent private func readSurfaces(_ pids: Set<pid_t>) async -> [Surface]? {
            let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            return surfaces(windows as? [[String: Any]], checking: pids)
        }

        func owners(checking pids: Set<pid_t>) async -> Set<pid_t>? {
            guard let items = await readSurfaces(pids), available else { return nil }
            let visible = NativeSpaces.inventory()?.displays.compactMap { display in
                display.spaces.first { $0.id == display.current && $0.type == 0 }?.id
            } ?? []
            let screens = NSScreen.screens
            return windowOwners(items, visibleDesktops: Set(visible),
                                screenWidths: Set(screens.map(\.frame.width)), primaryHeight: screens.first?.frame.height,
                                membership: NativeSpaces.surfaceSpaces(for:))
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
