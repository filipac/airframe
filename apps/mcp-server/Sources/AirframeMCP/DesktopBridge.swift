import AirframeProtocol
import Foundation
import MCP

extension DesktopSnapshot {
    var token: String { "\(status.instance.uuidString):\(revision)" }

    /// Build a projection instead of encoding the manager DTO. In particular PID,
    /// native IDs, config paths and (by default) private titles never leave the Mac.
    func projection(includeTitles: Bool, workspace: String? = nil) throws -> Value {
        if let workspace, !workspaces.contains(where: { $0.name == workspace }) {
            throw ToolError("Unknown workspace. Omit the filter to list all workspaces.")
        }
        let visibleWorkspaces: [Value] = workspaces.filter { workspace == nil || workspace == $0.name }.map { space in
            var fields: [String: Value] = [
                "name": .string(space.name), "monitor_id": .int(space.monitor), "focused": .bool(space.focused),
                "visible": .bool(space.visible), "zoomed": .bool(space.zoomed), "layout": .string(space.layout),
                "groups": .array(space.groups.enumerated().map { index, group in
                    .object(["number": .int(index + 1), "layout": .string(group.layout),
                             "window_ids": .array(group.windows.map { .string(String($0)) }),
                             "recent_window_id": .string(String(group.recent))])
                }),
            ]
            if let active = space.activeGroup { fields["active_group"] = .int(active + 1) }
            if let centered = space.centerFocusedWindow { fields["center_focused_window_id"] = .string(String(centered)) }
            return .object(fields)
        }
        let centeredSpaces = Set(workspaces.filter { $0.centerFocusedWindow != nil }.map(\.name))
        let visibleWindows: [Value] = windows.filter { workspace == nil || workspace == $0.workspace }.map { window in
            let centering = centeredSpaces.contains(window.workspace)
            var fields: [String: Value] = [
                "window_id": .string(String(window.id)), "app": .string(window.app),
                "workspace": .string(window.workspace), "layout": .string(window.layout),
                "focused": .bool(window.id == focusedWindow), "fullscreen": .bool(window.fullscreen),
                "hidden_by_zoom": .bool(window.suppressedByZoom && !centering),
                "hidden_by_center_focus": .bool(window.suppressedByZoom && centering),
            ]
            if includeTitles { fields["title"] = .string(String(window.title.prefix(512))) }
            return .object(fields)
        }
        var result: [String: Value] = [
            "state": .string(token), "titles_included": .bool(includeTitles),
            "monitors": .array(monitors.map { monitor in
                .object(["monitor_id": .int(monitor.id), "name": .string(monitor.name),
                         "main": .bool(monitor.isMain), "focused": .bool(monitor.id == focusedMonitor)])
            }),
            "workspaces": .array(visibleWorkspaces), "windows": .array(visibleWindows),
        ]
        if let desks {
            result["desks"] = .object([
                "active": .string(desks.active), "names": .array(desks.names.map(Value.string)),
                "linked": .bool(desks.linked), "suspended": .bool(desks.suspended),
            ])
        }
        return .object(result)
    }
}

protocol ManagerBackend: Sendable {
    func selection() -> ManagerSelection
    func snapshot(_ session: ManagerSession) throws -> DesktopSnapshot
    func apply(_ args: [String], session: ManagerSession, revision: UInt64) throws -> Bool
}

struct LocalBackend: ManagerBackend {
    func selection() -> ManagerSelection { .detect() }
    func snapshot(_ session: ManagerSession) throws -> DesktopSnapshot {
        try session.send(["snapshot", "--json"]).decode(DesktopSnapshot.self)
    }
    func apply(_ args: [String], session: ManagerSession, revision: UInt64) throws -> Bool {
        try session.send(args, expectedRevision: revision).exitCode == 0
    }
}

/// A single actor serializes control operations across all local HTTP sessions.
/// Each operation rechecks the owner, the process ID, the launch UUID and state revision.
actor DesktopBridge {
    let backend: any ManagerBackend
    let options: Options

    init(options: Options, backend: any ManagerBackend = LocalBackend()) {
        self.backend = backend
        self.options = options
    }

    private func read(_ session: ManagerSession) throws -> DesktopSnapshot {
        let snapshot: DesktopSnapshot
        do {
            snapshot = try backend.snapshot(session)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ToolError("Could not read the desktop. Check airframe_status and try again.")
        }
        guard snapshot.status.role == .managing, snapshot.status.schema == 1, session.instance == snapshot.status.instance else {
            throw ToolError("Airframe restarted or paused. Read the desktop again.")
        }
        return snapshot
    }

    func run(_ action: Action, _ args: [String: Value]) throws -> Value {
        try Task.checkCancellation()
        guard action.readOnly || options.allowControl else { throw ToolError("This Airframe connection is read-only.") }
        try action.validate(args)
        let selection = backend.selection()
        if action == .status {
            return .object(["manager": .string(selection.label), "available": .bool(selection.session?.instance != nil),
                            "control_allowed": .bool(options.allowControl), "titles_included": .bool(options.includeTitles)])
        }
        guard case .connected(let session) = selection, session.instance != nil else {
            throw ToolError("Airframe must be the only active manager. \(selection.label). No action sent.")
        }
        let current = try read(session)
        if action == .desktop {
            return try current.projection(includeTitles: options.includeTitles, workspace: args["workspace"]?.stringValue)
        }
        let command = try action.command(args, in: current)
        try Task.checkCancellation()
        guard backend.selection() == .connected(session) else {
            throw ToolError("The active manager changed. No action sent.")
        }
        try Task.checkCancellation()
        let applied: Bool
        do {
            applied = try backend.apply(command, session: session, revision: current.revision)
        } catch {
            throw ToolError("The action could not be confirmed. Inspect the desktop before retrying.")
        }
        guard applied else {
            throw ToolError("Airframe declined the action. Refresh the desktop and verify the target and layout.")
        }
        guard let next = try? read(session) else {
            return .object(["accepted": true, "refresh_required": true])
        }
        var result: [String: Value] = ["accepted": true, "state": .string(next.token)]
        if let workspace = next.workspaces.first(where: { $0.focused }) {
            result["workspace"] = .string(workspace.name)
            result["zoomed"] = .bool(workspace.zoomed)
            if let centered = workspace.centerFocusedWindow { result["center_focused_window_id"] = .string(String(centered)) }
            if let index = workspace.activeGroup { result["active_group"] = .int(index + 1) }
        }
        if let id = next.focusedWindow { result["focused_window_id"] = .string(String(id)) }
        if let desk = next.desks { result["desk"] = .string(desk.active) }
        return .object(result)
    }
}
