import AirframeProtocol
import Foundation

/// A palette owns its original manager for its whole lifetime, including the final key press.
public struct WorkspaceSession: Sendable {
    public let workspaces: [WorkspaceInfo]
    private let select: @Sendable (String) throws -> Void

    public func activate(_ name: String) throws {
        guard workspaces.contains(where: { $0.name == name }) else { throw LocalClient.Failure.malformed }
        try select(name)
    }

    /// Synchronous local IPC and CLI work. Call this and activate off the main thread.
    public static func load() throws -> Self {
        try load(environment: ProcessInfo.processInfo.environment, executable: Bundle.main.executableURL) { args, pid, instance in
            try LocalClient.airframe.request(args, expectingPID: pid, instance: instance)
        }
    }

    typealias Request = @Sendable ([String], Int32?, UUID?) throws -> (pid: Int32, reply: ManagerReply)

    static func load(environment: [String: String], executable: URL?, request: @escaping Request) throws -> Self {
        guard let path = AeroSpaceCLI.resolvePath(environment: environment) else {
            throw LocalClient.Failure.rejected(environment["AIRFRAME_CLI"] == nil
                ? "No AeroSpace executable found" : "AIRFRAME_CLI must point to an executable file")
        }

        // Use the socket only for our own bundled CLI. Custom overrides (including
        // wrappers) must run the exact executable specified, with no silent fallback.
        let directory = executable?.resolvingSymlinksInPath().deletingLastPathComponent()
        if environment["AIRFRAME_CLI"] != nil, let directory, directory.path.hasSuffix(".app/Contents/MacOS"),
           URL(fileURLWithPath: path).resolvingSymlinksInPath().path == directory.appendingPathComponent("airframe").path {
            let (pid, reply) = try request(["snapshot", "--json"], nil, nil)
            let snapshot = try reply.decode(DesktopSnapshot.self)
            guard snapshot.status.schema == 1, snapshot.status.role == .managing else {
                throw LocalClient.Failure.rejected("Airframe is not managing workspaces")
            }
            let windows = Dictionary(grouping: snapshot.windows, by: \.workspace)
            let rows = snapshot.workspaces.map { space in
                let zoomedGroup = space.activeGroup.flatMap { index in
                    space.zoomed && space.groups.indices.contains(index) ? "\(index + 1)/\(space.groups.count)" : nil
                }
                return WorkspaceInfo(name: space.name, isFocused: space.focused, isVisible: space.visible,
                                     windows: windows[space.name, default: []].map { WindowInfo(appName: $0.app, title: $0.title) },
                                     zoomedGroup: zoomedGroup)
            }
            guard !rows.isEmpty else { throw LocalClient.Failure.malformed }
            let instance = snapshot.status.instance
            return Self(workspaces: rows) { name in
                let (_, result) = try request(["workspace", name], pid, instance)
                if result.exitCode != 0 { throw LocalClient.Failure.rejected(result.stderr) }
            }
        }

        let cli = AeroSpaceCLI(binaryPath: path)
        let rows = fetchWorkspaces(cli: cli)
        guard !rows.isEmpty else { throw LocalClient.Failure.rejected("No workspaces returned by \(path)") }
        return Self(workspaces: rows) { name in
            guard switchToWorkspace(name, cli: cli) else {
                throw LocalClient.Failure.rejected("Could not switch to workspace \(name)")
            }
        }
    }
}
