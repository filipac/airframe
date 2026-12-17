import Foundation

public enum ManagerSession: Hashable, Sendable {
    case airframe(pid: Int32, instance: UUID)
    case aerospace(pid: Int32)
    public var client: LocalClient {
        switch self {
        case .airframe: return .airframe
        case .aerospace: return .aerospace
        }
    }
    public var name: String {
        switch self {
        case .airframe: return "Airframe"
        case .aerospace: return "AeroSpace"
        }
    }
    public var pid: Int32 {
        switch self {
        case .airframe(let pid, _), .aerospace(let pid): return pid
        }
    }
    public var instance: UUID? {
        if case .airframe(_, let instance) = self { return instance }
        return nil
    }
    public func send(_ args: [String], expectedRevision: UInt64? = nil) throws -> ManagerReply {
        try client.request(args, expectingPID: pid, instance: instance, expectedRevision: expectedRevision, timeoutMS: 3000).reply
    }
}

public enum ManagerProbe: Equatable, Sendable {
    case active(ManagerSession), observing, disabled, offline, unavailable
    public static func aerospace(client: LocalClient = .aerospace) -> Self {
        do {
            let (pid, result) = try client.request(["list-modes", "--current"], timeoutMS: 1000)
            if result.exitCode == 0, !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .active(.aerospace(pid: pid))
            }
            return result.stderr.contains("server is disabled") ? .disabled : .unavailable
        } catch LocalClient.Failure.offline { return .offline }
        catch { return .unavailable }
    }
    public static func airframe(client: LocalClient = .airframe) -> Self {
        do {
            let (pid, result) = try client.request(["status", "--json"], timeoutMS: 550)
            let info = try result.decode(ManagerStatus.self)
            guard info.schema == 1 else { return .unavailable }
            switch info.role {
            case .managing: return .active(.airframe(pid: pid, instance: info.instance))
            case .observing: return .observing
            case .disabled: return .disabled
            case .starting: return .unavailable
            }
        } catch LocalClient.Failure.offline { return .offline }
        catch { return .unavailable }
    }
}

public enum ManagerSelection: Equatable, Sendable {
    case connected(ManagerSession), offline, conflict, unavailable
    public var session: ManagerSession? {
        if case .connected(let manager) = self { return manager }
        return nil
    }
    public var label: String {
        switch self {
        case .connected(let manager): return manager.name
        case .offline: return "No active manager"
        case .conflict: return "Two active managers · pause one to continue"
        case .unavailable: return "Waiting for a manager response"
        }
    }
    public init(airframe: ManagerProbe, aerospace: ManagerProbe) {
        switch (airframe, aerospace) {
        case (.active, .active): self = .conflict
        case (.unavailable, _), (_, .unavailable): self = .unavailable
        case (.active(let manager), _), (_, .active(let manager)): self = .connected(manager)
        default: self = .offline
        }
    }
    public static func detect() -> Self {
        Self(airframe: .airframe(), aerospace: .aerospace())
    }
}
