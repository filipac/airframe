import Common
import Foundation

typealias AgentSignal = AgentTerminalCmdArgs.Signal

/// One stable routing ID per live Ghostty process. A hook must name its
/// originating shell, so a late completion can never mark the selected tab.
struct AgentTerminalAttention: Codable, Equatable, Sendable {
    private struct Entry: Codable, Equatable, Sendable {
        let session: UUID
        var signal: AgentSignal?
    }

    private var entries: [AgentTerminalIdentity: Entry] = [:]

    subscript(_ id: AgentTerminalIdentity) -> AgentSignal? { entries[id]?.signal }
    func session(_ id: AgentTerminalIdentity) -> UUID? { entries[id]?.session }

    mutating func register(_ id: AgentTerminalIdentity, session: UUID) {
        entries[id] = Entry(session: session)
    }

    mutating func reconcile(_ order: [AgentTerminalIdentity]) {
        entries = entries.filter { order.contains($0.key) }
        for id in order where entries[id] == nil { register(id, session: UUID()) }
    }

    func resolve(_ target: AgentTerminalCmdArgs.Tab, in order: [AgentTerminalIdentity]) -> AgentTerminalIdentity? {
        switch target {
            case .index(let index): return order.indices.contains(index) ? order[index] : nil
            case .session(let id): return order.first { session($0) == id }
        }
    }

    mutating func report(_ signal: AgentSignal, for id: AgentTerminalIdentity) {
        entries[id]?.signal = signal == .clear ? nil : signal
    }
}

extension AgentTerminalTabs {
    func waiting(in context: AgentTerminalContext) -> [AgentTerminalIdentity] {
        order.filter { attention[$0] == .needsInput && routing.allows($0, in: context) }
    }

    func nextWaiting(in context: AgentTerminalContext) -> AgentTerminalIdentity? {
        let waiting = waiting(in: context)
        guard let index else { return waiting.first }
        return order.dropFirst(index + 1).first(where: waiting.contains) ?? waiting.first
    }
}
