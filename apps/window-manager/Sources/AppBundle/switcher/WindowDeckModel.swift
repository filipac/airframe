import AirframeProtocol
import AppKit

struct WindowDeckEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let applicationName: String
    let bundleID: String
    let pid: Int32
    let workspace: String?
    let group: String?
    let displayName: String?
    let isApp: Bool
    let isFocused: Bool
    let isParked: Bool
    var windowID: UInt64?
    var desk: String?
    var windowless = false

    /// Titles, focus and native tabs can change. A recycled ID or a move to another
    /// workspace invalidates a pending selection, even if the row stayed in place.
    func representsSameTarget(as other: WindowDeckEntry) -> Bool {
        id == other.id && pid == other.pid && bundleID == other.bundleID &&
            windowID == other.windowID && workspace == other.workspace && desk == other.desk
    }
}

@MainActor
final class WindowDeckModel: ObservableObject {
    let isRail: Bool
    let displayName: String
    let trigger: WindowDeckConfig.Trigger
    let quit: WindowDeckQuit?
    @Published var scope = WindowDeckConfig.Scope.workspace
    @Published var contextLabel = ""
    var onScope: (WindowDeckConfig.Scope) -> Void = { _ in }
    @Published var badges = WindowDeckBadges()
    @Published var entries: [WindowDeckEntry]
    @Published var selection: String?
    @Published var hover: WindowDeckThumbnail?
    var onLeave: (String) -> Void = { _ in }
    var onSelect: (String) -> Void = { _ in }
    var onActivate: (String) -> Void = { _ in }

    init(isRail: Bool, displayName: String, trigger: WindowDeckConfig.Trigger = .option,
         quit: WindowDeckQuit? = nil, entries: [WindowDeckEntry], selection: String? = nil) {
        self.isRail = isRail
        self.trigger = trigger
        self.quit = quit
        self.displayName = displayName
        self.entries = entries
        self.selection = selection
    }

    var releaseKeys: String {
        switch trigger {
            case .option: "⌥"
            case .optionCommand: "⌥ or ⌘"
            case .controlOption: "⌃ or ⌥"
        }
    }
    var releaseHint: String { "Select, then release \(releaseKeys)" }
    var accessibleHint: String {
        let keys = switch trigger {
            case .option: "Option"
            case .optionCommand: "either Option or Command"
            case .controlOption: "either Control or Option"
        }
        return "Select a window, then release \(keys) to switch. Hold Space to peek. Release without selecting to cancel."
    }

    func select(id: String) { onSelect(id) }
    func activate(id: String) { onActivate(id) }
}

struct WindowDeckApplication: Equatable, Sendable {
    let pid: Int32
    let bundleID: String
    let name: String
    var windowless = false
}

/// Build from the already-committed snapshot. No AX enumeration, screen captures or
/// process launches are necessary. Order survives title-only and native tab updates.
struct WindowDeckInventory {
    private(set) var snapshot: DesktopSnapshot?
    private(set) var recent: [UInt64] = []

    @discardableResult
    mutating func update(_ next: DesktopSnapshot) -> Bool {
        if snapshot?.status.instance != next.status.instance {
            recent.removeAll()
        } else if let snapshot, next.revision < snapshot.revision {
            return false
        }
        // A title fetch or focus change shouldn't allocate a new window index.
        if let snapshot, !recent.isEmpty, !snapshot.windows.elementsEqual(next.windows, by: { $0.id == $1.id }) {
            let live = Set(next.windows.lazy.map(\.id))
            recent.removeAll { !live.contains($0) }
        }
        snapshot = next
        if let id = next.focusedWindow, recent.first != id, next.windows.contains(where: { $0.id == id }) {
            recent.removeAll { $0 == id }
            recent.insert(id, at: 0)
        }
        return true
    }

    var activeWorkspace: String? {
        guard let snapshot else { return nil }
        return snapshot.workspaces.first(where: \.focused)?.name ??
            snapshot.windows.first { $0.id == snapshot.focusedWindow }?.workspace
    }

    func context(_ scope: WindowDeckConfig.Scope) -> String {
        let detail: String?
        switch scope {
            case .workspace: detail = activeWorkspace.map { "Workspace \($0)" }
            case .desk: detail = "All workspaces"
            case .all: return "All Windows"
        }
        return [snapshot?.desks?.active, detail].compactMap { $0 }.joined(separator: "  ·  ")
    }

    @MainActor static func inactiveEntries() -> [WindowDeckEntry] {
        DeskActions.inactiveDeskWindows.compactMap { desk, window in
            guard let workspace = window.nodeWorkspace else { return nil }
            let id = window.windowId.rawId
            var title = ""
            if let mac = window as? MacWindow, let cached = mac.lastKnownTitle,
               cached.native == mac.macApp.nativeWindowId(of: window.windowId) {
                title = cached.title
            }
            return WindowDeckEntry(
                id: "window-\(id)", title: title, applicationName: window.app.name ?? "?",
                bundleID: window.app.rawAppBundleId ?? "", pid: window.app.pid, workspace: workspace.name,
                group: nil, displayName: nil, isApp: false, isFocused: false, isParked: false,
                windowID: id, desk: desk,
            )
        }
    }

    func entries(
        runningApps: [WindowDeckApplication] = [],
        settings: WindowDeckConfig = .init(),
        otherDesks: [WindowDeckEntry] = [],
    ) -> [WindowDeckEntry] {
        guard let snapshot, snapshot.status.role == .managing, snapshot.desks?.suspended != true else { return [] }
        let focused = activeWorkspace
        var groups: [UInt64: String] = [:]
        var displays: [String: String] = [:]
        // A snapshot already covers every monitor on the active desk. Only
        // All Windows may append cached entries from other desks below.
        for space in snapshot.workspaces where settings.scope != .workspace || space.name == focused {
            displays[space.name] = snapshot.monitors.first { $0.id == space.monitor }?.name
            guard space.groups.count > 1 else { continue }
            for (index, group) in space.groups.enumerated() {
                for id in group.windows { groups[id] = "Group \(index + 1)" }
            }
        }
        var byID: [UInt64: WindowDeckEntry] = [:]
        for window in snapshot.windows where settings.scope != .workspace || window.workspace == focused {
            byID[window.id] = WindowDeckEntry(
                id: "window-\(window.id)", title: window.title, applicationName: window.app,
                bundleID: window.bundleId, pid: window.pid, workspace: window.workspace, group: groups[window.id],
                displayName: displays[window.workspace], isApp: false, isFocused: snapshot.focusedWindow == window.id,
                isParked: window.suppressedByZoom, windowID: window.id, desk: snapshot.desks?.active,
            )
        }
        var result = recent.compactMap { byID.removeValue(forKey: $0) }
        for window in snapshot.windows {
            if let entry = byID.removeValue(forKey: window.id) { result.append(entry) }
        }
        if settings.scope == .all, let desks = snapshot.desks {
            var known = Set(snapshot.windows.map(\.id))
            for entry in otherDesks {
                guard let desk = entry.desk, desk != desks.active, desks.names.contains(desk),
                      let id = entry.windowID, known.insert(id).inserted else { continue }
                result.append(entry)
            }
        }
        guard settings.includeRunningApps, !runningApps.isEmpty else { return result }
        // Filter using all known windows before appending app-only choices.
        // Another workspace's running app must not sneak into the local list.
        var pids = Set(snapshot.windows.lazy.map(\.pid))
        var bundles = Set(snapshot.windows.lazy.map(\.bundleId).filter { !$0.isEmpty })
        pids.formUnion(otherDesks.map(\.pid))
        bundles.formUnion(otherDesks.map(\.bundleID).filter { !$0.isEmpty })
        let sorted = runningApps.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.pid < rhs.pid : order == .orderedAscending
        }
        for app in sorted {
            guard settings.scope == .all || app.windowless, !settings.hidesWindowlessApp(name: app.name, bundleID: app.bundleID),
                  pids.insert(app.pid).inserted, app.bundleID.isEmpty || bundles.insert(app.bundleID).inserted else { continue }
            result.append(WindowDeckEntry(
                id: "app-\(app.pid)", title: "", applicationName: app.name, bundleID: app.bundleID, pid: app.pid,
                workspace: nil, group: nil, displayName: nil, isApp: true, isFocused: false, isParked: false,
                windowless: app.windowless,
            ))
        }
        return result
    }
}

/// An activation is pinned to one logical window or running process, one desk and one
/// server instance. A native tab ID can legitimately change while the chooser is visible.
struct WindowDeckTarget: Equatable, Sendable {
    let entry: WindowDeckEntry
    let instance: UUID
    let desk: String?

    init(entry: WindowDeckEntry, snapshot: DesktopSnapshot) {
        self.entry = entry
        instance = snapshot.status.instance
        desk = snapshot.desks?.active
    }

    var otherDesk: String? {
        guard !entry.isApp, entry.desk != desk else { return nil }
        return entry.desk
    }

    func canSwitch(in snapshot: DesktopSnapshot, known: [WindowDeckEntry]) -> Bool {
        guard let otherDesk, snapshot.status.role == .managing, snapshot.status.instance == instance,
              let state = snapshot.desks, !state.suspended, state.active == desk, state.names.contains(otherDesk) else { return false }
        return known.contains { entry.representsSameTarget(as: $0) }
    }

    func isValid(in snapshot: DesktopSnapshot) -> Bool {
        guard snapshot.status.role == .managing, snapshot.status.instance == instance,
              snapshot.desks?.active == (otherDesk ?? desk), snapshot.desks?.suspended != true else { return false }
        if entry.isApp {
            return !snapshot.windows.contains {
                $0.pid == entry.pid || (!entry.bundleID.isEmpty && $0.bundleId == entry.bundleID)
            }
        }
        return snapshot.windows.contains {
            $0.id == entry.windowID && $0.pid == entry.pid && $0.bundleId == entry.bundleID && $0.workspace == entry.workspace
        }
    }
}
