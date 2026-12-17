import AirframeProtocol
import CoreGraphics
import Foundation
import os

struct AWindow: Identifiable, Equatable {
    /// Logical window ID, meaningful only for the lifetime of this manager session.
    let id: Int
    /// Native ID is exclusively for previews and browser integration. It can change on a tab swap.
    let nativeId: Int?
    let app: String
    let bundleId: String
    let title: String
    let workspace: String
    let layout: String
    let fullscreen: Bool
    var suppressedByZoom = false
    var session: ManagerSession

    var isFloating: Bool { layout == "floating" }
    var dragToken: String { "\(session.key)/\(id)" }
}

struct AWorkspace: Identifiable, Equatable {
    let name: String
    let monitorId: Int
    let focused: Bool
    let visible: Bool
    let rootLayout: String
    let session: ManagerSession
    var groups: [DesktopSnapshot.Group] = []
    var activeGroup: Int?
    var zoomed = false
    var screenMode: DeskScreenMode?
    var viewport: ScrollingViewport?
    var scrollingCapacity: Int?
    var scrollingCentered = false
    var scrollingFullWidthFocused = false
    var scrollingPinSide: String?
    var scrollingPinFocused = false
    var scrollingIndex: Int?
    var columnControls: DesktopSnapshot.ColumnControls?
    var tiledTabs: DesktopSnapshot.TiledTabs?
    var id: String { name }
}

struct AMonitor: Identifiable, Equatable {
    let id: Int
    let name: String
    /// 1-based index into NSScreen.screens
    let screenIndex: Int
    let isMain: Bool
    var uuid: String?
}

extension ManagerSession {
    // Older AeroSpace servers have no instance UUID. Never trust their IDs across companion
    // launches, even if a different server has since been assigned the same PID.
    private static let companionRun = UUID()
    var key: String { "\(name)-\(pid)-\(instance ?? Self.companionRun)" }
}

struct Snapshot: Equatable {
    var selection: ManagerSelection = .offline
    var session: ManagerSession? { selection.session }
    var revision: UInt64?
    var configPath = ""
    var capabilities: Set<String> = []
    var desks: DesktopSnapshot.Desks?
    var monitors: [AMonitor] = []
    var workspaces: [AWorkspace] = []
    var windows: [AWindow] = []
    var focusedWindowId: Int?
    var focusedMonitorId: Int?
    var mode: String = "main"
    var modes: [String] = []
    var hiddenTabs = 0

    var focusedWindow: AWindow? { windows.first { $0.id == focusedWindowId } }
    var focusedWorkspace: AWorkspace? { workspaces.first { $0.focused } }
    var supportsGroups: Bool {
        session?.instance != nil && capabilities.isSuperset(of: ["group-zoom", "focus-group"])
    }
    func windows(in workspace: String) -> [AWindow] { windows.filter { $0.workspace == workspace } }

    /// Match only the native ID or an unambiguous title within the correct browser.
    func browserWindow(for tab: BrowserTab, activeTitle: String?) -> AWindow? {
        let candidates = windows.filter { $0.bundleId == tab.bundleId }
        // Ardia's scripting identifier is local to the browser. It isn't a WindowServer ID.
        if tab.kind != .ardia, let native = Int(tab.windowId), native > 0,
           let exact = candidates.first(where: { $0.nativeId == native }) { return exact }
        guard let title = activeTitle, !title.isEmpty else { return nil }
        let matches = candidates.filter { $0.title.hasPrefix(title) }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Airframe may still hold the previous tab title just after browser activation. Prefer
    /// the pre-identified window while its native identity is intact, then try the new title.
    func activatedBrowserWindow(for tab: BrowserTab, previous: AWindow?) -> AWindow? {
        if let native = browserWindow(for: tab, activeTitle: nil) { return native }
        if let previous, session == previous.session, let native = previous.nativeId,
           let current = windows.first(where: {
               $0.id == previous.id && $0.nativeId == native && $0.bundleId == tab.bundleId
           }) { return current }
        return browserWindow(for: tab, activeTitle: tab.title)
    }
}

struct BatchResult: Equatable {
    var completed = 0
    var error: String?
}

/// One transport for the daemon, scene CLI and diagnostics. All RPC work runs off the UI thread.
/// Each request verifies the socket peer and (for Airframe) server instance, even mid-batch.
final class ManagerClient: Sendable {
    static let live = ManagerClient(sendRevision: { try $0.send($1, expectedRevision: $2) })
    private let detect: @Sendable () -> ManagerSelection
    private let send: @Sendable (ManagerSession, [String]) throws -> ManagerReply
    private let sendRevision: @Sendable (ManagerSession, [String], UInt64) throws -> ManagerReply
    private let onScreen: @Sendable () -> Set<Int>?
    private let legacySession = OSAllocatedUnfairLock<ManagerSession?>(initialState: nil)

    init(detect: @escaping @Sendable () -> ManagerSelection = { ManagerSelection.detect() },
         send: @escaping @Sendable (ManagerSession, [String]) throws -> ManagerReply = { try $0.send($1) },
         sendRevision: (@Sendable (ManagerSession, [String], UInt64) throws -> ManagerReply)? = nil,
         onScreen: @escaping @Sendable () -> Set<Int>? = { ManagerClient.onScreenWindowIds() }) {
        self.detect = detect
        self.send = send
        self.sendRevision = sendRevision ?? { session, args, _ in try send(session, args) }
        self.onScreen = onScreen
    }

    /// Read requests can be repeated after a handoff. An uncertain write is never replayed.
    func fetch(hideBackgroundTabs: Bool = true, verified: (@Sendable (ManagerSession) -> Void)? = nil) -> Snapshot {
        var selection = detect()
        if let session = selection.session { verified?(session) }
        for attempt in 0...1 {
            guard let session = selection.session else { return Snapshot(selection: selection) }
            do {
                switch session {
                case .airframe:
                    let state = try send(session, ["snapshot", "--json"]).decode(DesktopSnapshot.self)
                    return try Self.airframe(state, session: session)
                case .aerospace:
                    return try aeroSpace(session, hideBackgroundTabs: hideBackgroundTabs)
                }
            } catch {
                guard attempt == 0 else { break }
                let next = detect()
                guard next != selection else { break }
                selection = next
            }
        }
        return Snapshot(selection: .unavailable)
    }

    /// One explicitly selected desk, queried independently of the write queue.
    /// The session pins both PID and instance. Never rediscover or follow a new
    /// manager to retrieve an inactive desk.
    func deskPreview(_ target: String, from source: Snapshot) -> Snapshot? {
        guard let picker = DeskPickerState(source), picker.canSelect(target),
              source.capabilities.isSuperset(of: ["desk-preview", "expected-revision"]),
              let revision = picker.revision else { return nil }
        let args = ["snapshot", "--desk", target, "--json"]
        do {
            var reply = try sendRevision(picker.session, args, revision)
            // The parallel select may have advanced the revision. Only a read
            // can be repeated, and only against the same pinned instance.
            if reply.exitCode != 0, reply.stderr.hasPrefix("Desktop changed.") {
                reply = try send(picker.session, args)
            }
            let state = try reply.decode(DesktopSnapshot.self)
            guard state.revision >= revision, state.desks?.active == target else { return nil }
            let preview = try Self.airframe(state, session: picker.session)
            guard DeskPreview.compatible(source, preview) else { return nil }
            return preview
        } catch {
            // A preview miss cannot cancel or retry a user's selection.
            return nil
        }
    }

    func execute(_ commands: [[String]], on session: ManagerSession, expectedRevision: UInt64? = nil) -> BatchResult {
        var result = BatchResult()
        for command in commands {
            let current = detect()
            guard current.session == session else {
                result.error = current.session == nil ? current.label : "Manager changed. Choose the action again."
                break
            }
            do {
                let reply: ManagerReply
                if let expectedRevision, result.completed == 0 {
                    reply = try sendRevision(session, command, expectedRevision)
                } else {
                    reply = try send(session, command)
                }
                if reply.exitCode != 0 {
                    let message = reply.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.error = message.isEmpty ? "Exit \(reply.exitCode)" : message
                    break
                }
                result.completed += 1
            } catch {
                result.error = "\(session.name) disconnected. Check the layout before retrying."
                break
            }
        }
        return result
    }

    func homeRules(for snapshot: Snapshot) -> [HomeRule] {
        guard let session = snapshot.session else { return [] }
        var path = snapshot.configPath
        if path.isEmpty, let reply = try? send(session, ["config", "--config-path"]), reply.exitCode == 0 {
            path = reply.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return HomeRule.load(path: path)
    }

    private enum Failure: Error { case invalidSnapshot }

    private static func airframe(_ state: DesktopSnapshot, session: ManagerSession) throws -> Snapshot {
        guard state.status.schema == 1, state.status.role == .managing,
              state.status.instance == session.instance else { throw Failure.invalidSnapshot }
        var snap = Snapshot(selection: .connected(session), revision: state.revision,
                            configPath: state.configPath, capabilities: Set(state.status.capabilities))
        snap.desks = state.desks
        snap.monitors = state.monitors.map {
            AMonitor(id: $0.id, name: $0.name, screenIndex: $0.screenIndex, isMain: $0.isMain, uuid: $0.uuid)
        }.sorted { $0.id < $1.id }
        let hasScreenModes = snap.capabilities.contains("desk-screen-mode")
        snap.workspaces = state.workspaces.map {
            let mode = hasScreenModes ? $0.screenMode.flatMap(DeskScreenMode.init(rawValue:)) : nil
            return AWorkspace(name: $0.name, monitorId: $0.monitor, focused: $0.focused, visible: $0.visible,
                              rootLayout: $0.layout, session: session, groups: $0.groups, activeGroup: $0.activeGroup,
                              zoomed: $0.zoomed, screenMode: mode == .config ? nil : mode,
                              viewport: hasScreenModes ? ScrollingViewport($0) : nil,
                              scrollingCapacity: mode == .scrolling ? $0.scrollingCapacity : nil,
                              scrollingCentered: mode == .scrolling && $0.scrollingCentered == true,
                              scrollingFullWidthFocused: mode == .scrolling && $0.scrollingFocusedColumn != nil &&
                                 $0.scrollingFullWidthColumn == $0.scrollingFocusedColumn && $0.scrollingPinFocused != true,
                              scrollingPinSide: mode == .scrolling ? $0.scrollingPinSide : nil,
                              scrollingPinFocused: mode == .scrolling && $0.scrollingPinFocused == true,
                              scrollingIndex: mode == .scrolling ? $0.scrollingFocusedColumn : nil,
                              columnControls: mode == .scrolling ? $0.columnControls : nil,
                              tiledTabs: mode == .tiling ? $0.tiledTabs : nil)
        }
        // A parked sibling must remain selectable. Never filter Airframe by CGWindow on-screen state.
        snap.windows = try state.windows.map { window in
            guard let id = Int(exactly: window.id) else { throw Failure.invalidSnapshot }
            return AWindow(id: id, nativeId: window.nativeId.map(Int.init), app: window.app,
                           bundleId: window.bundleId, title: window.title, workspace: window.workspace,
                           layout: window.layout, fullscreen: window.fullscreen,
                           suppressedByZoom: window.suppressedByZoom, session: session)
        }
        snap.focusedMonitorId = state.focusedMonitor
        snap.focusedWindowId = state.focusedWindow.flatMap(Int.init(exactly:))
        snap.mode = state.mode ?? "main"
        snap.modes = state.modes
        return try validated(snap)
    }

    private static func validated(_ state: Snapshot) throws -> Snapshot {
        guard Set(state.windows.map(\.id)).count == state.windows.count,
              Set(state.workspaces.map(\.id)).count == state.workspaces.count,
              Set(state.monitors.map(\.id)).count == state.monitors.count else { throw Failure.invalidSnapshot }
        return state
    }

    // MARK: AeroSpace compatibility

    private static func onScreenWindowIds() -> Set<Int>? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        return Set(list.compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    private static let windowFormat =
        "%{window-id} %{app-name} %{app-bundle-id} %{window-title} %{workspace} %{window-layout} %{window-is-fullscreen}"

    private func aeroSpace(_ session: ManagerSession, hideBackgroundTabs: Bool) throws -> Snapshot {
        let legacy = legacySession.withLock { $0 == session }
        let queries: [[String]] = [
            ["list-monitors", "--json", "--format",
             "%{monitor-id} %{monitor-name} %{monitor-appkit-nsscreen-screens-id} %{monitor-is-main}"],
            ["list-monitors", "--focused", "--json"],
            ["list-workspaces", "--all", "--json", "--format",
             "%{workspace} %{monitor-id} %{workspace-is-focused} %{workspace-is-visible} %{workspace-root-container-layout}"],
            ["list-windows", "--all", "--json", "--format",
             legacy ? Self.windowFormat : Self.windowFormat + " %{window-id-native}"],
            ["list-windows", "--focused", "--json"],
            ["list-modes", "--current"],
            ["list-modes"],
        ]
        let buffer = OSAllocatedUnfairLock(initialState: [ManagerReply?](repeating: nil, count: queries.count))
        DispatchQueue.concurrentPerform(iterations: queries.count) { i in
            let reply = try? send(session, queries[i])
            buffer.withLock { $0[i] = reply }
        }
        var replies = buffer.withLock { $0 }

        // Old servers reject the new format variable. Missing peer replies are transport errors,
        // never evidence that a logical ID doubles as a native one.
        var usesLegacyIds = legacy
        if !legacy, let reply = replies[3], reply.exitCode != 0 {
            replies[3] = try send(session, ["list-windows", "--all", "--json", "--format", Self.windowFormat])
            usesLegacyIds = true
        }
        func rows(_ index: Int, allowEmptyFocus: Bool = false) throws -> [[String: Any]] {
            guard let reply = replies[index] else { throw Failure.invalidSnapshot }
            if allowEmptyFocus, reply.exitCode != 0 { return [] }
            guard reply.exitCode == 0,
                  let rows = try JSONSerialization.jsonObject(with: Data(reply.stdout.utf8)) as? [[String: Any]]
            else { throw Failure.invalidSnapshot }
            return rows
        }

        var snap = Snapshot(selection: .connected(session))
        snap.monitors = try rows(0).map { row in
            guard let id = row["monitor-id"] as? Int else { throw Failure.invalidSnapshot }
            return AMonitor(id: id, name: row["monitor-name"] as? String ?? "Monitor \(id)",
                            screenIndex: row["monitor-appkit-nsscreen-screens-id"] as? Int ?? 0,
                            isMain: row["monitor-is-main"] as? Bool ?? false)
        }.sorted { $0.id < $1.id }
        snap.focusedMonitorId = try rows(1, allowEmptyFocus: true).first?["monitor-id"] as? Int
        snap.workspaces = try rows(2).map { row in
            guard let name = row["workspace"] as? String else { throw Failure.invalidSnapshot }
            return AWorkspace(name: name, monitorId: row["monitor-id"] as? Int ?? 0,
                              focused: row["workspace-is-focused"] as? Bool ?? false,
                              visible: row["workspace-is-visible"] as? Bool ?? false,
                              rootLayout: row["workspace-root-container-layout"] as? String ?? "", session: session)
        }
        snap.windows = try rows(3).map { row in
            guard let id = row["window-id"] as? Int else { throw Failure.invalidSnapshot }
            return AWindow(id: id, nativeId: usesLegacyIds ? id : row["window-id-native"] as? Int,
                           app: row["app-name"] as? String ?? "?", bundleId: row["app-bundle-id"] as? String ?? "",
                           title: row["window-title"] as? String ?? "", workspace: row["workspace"] as? String ?? "",
                           layout: row["window-layout"] as? String ?? "",
                           fullscreen: row["window-is-fullscreen"] as? Bool ?? false, session: session)
        }.sorted { ($0.app.lowercased(), $0.id) < ($1.app.lowercased(), $1.id) }
        if hideBackgroundTabs, let onScreen = onScreen(), !onScreen.isEmpty {
            let before = snap.windows.count
            snap.windows.removeAll {
                guard let native = $0.nativeId else { return false }
                return !onScreen.contains(native) && !$0.layout.hasPrefix("macos_native")
            }
            snap.hiddenTabs = before - snap.windows.count
        }
        snap.focusedWindowId = try rows(4, allowEmptyFocus: true).first?["window-id"] as? Int
        guard let mode = replies[5], mode.exitCode == 0,
              let modes = replies[6], modes.exitCode == 0 else { throw Failure.invalidSnapshot }
        snap.mode = mode.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        snap.modes = modes.stdout.split(separator: "\n").map(String.init)
        if usesLegacyIds { legacySession.withLock { $0 = session } }
        return try Self.validated(snap)
    }
}
