import Foundation

/// Keep the two names separate. Home · Z and Work · Z are different places,
/// even if both use the same physical display or share a workspace name.
struct AgentTerminalContext: Codable, Hashable, Sendable {
    let desk: String?
    let workspace: String

    @MainActor static var current: Self {
        Self(desk: DeskActions.state?.active, workspace: globalFocus.workspace.name)
    }

    var label: String { desk.map { "\($0) · \(workspace)" } ?? "Workspace \(workspace)" }
}

enum AgentTerminalPin: Codable, Equatable, Sendable {
    case desk(String)
    case workspace(AgentTerminalContext)

    var label: String {
        switch self {
            case .desk(let name): name
            case .workspace(let context): context.label
        }
    }

    func matches(_ context: AgentTerminalContext) -> Bool {
        switch self {
            case .desk(let name): name == context.desk
            case .workspace(let place): place == context
        }
    }
}

/// Existing tabs start shared. Pins and remembered selections are keyed by
/// the same PID and launch date as the dedicated Ghostty process.
struct AgentTerminalRouting: Codable, Equatable, Sendable {
    private(set) var pins: [AgentTerminalIdentity: AgentTerminalPin] = [:]
    private(set) var selections: [AgentTerminalContext: AgentTerminalIdentity] = [:]

    func allows(_ id: AgentTerminalIdentity, in context: AgentTerminalContext) -> Bool {
        pins[id]?.matches(context) ?? true
    }

    mutating func pin(_ id: AgentTerminalIdentity, to pin: AgentTerminalPin?) {
        pins[id] = pin
        selections = selections.filter { place, selected in
            if selected == id { return allows(id, in: place) }
            // A new pin supersedes an old shared fallback. A desk pin
            // leaves the other workspace-specific choices on that desk alone.
            guard let pin, pin.matches(place) else { return true }
            if case .workspace = pin { return false }
            return pins[selected] != nil
        }
    }

    mutating func remember(_ id: AgentTerminalIdentity, in context: AgentTerminalContext) {
        if allows(id, in: context) { selections[context] = id }
    }

    mutating func prune(to order: [AgentTerminalIdentity]) {
        pins = pins.filter { order.contains($0.key) }
        selections = selections.filter { order.contains($0.value) && allows($0.value, in: $0.key) }
    }
}

extension AgentTerminalTabs {
    /// Only resolve a route when opening. A workspace change while the shell
    /// is visible must never redirect a command into a different session.
    func opening(in context: AgentTerminalContext) -> AgentTerminalIdentity? {
        if let remembered = routing.selections[context], order.contains(remembered),
           routing.allows(remembered, in: context) { return remembered }
        if let exact = order.first(where: { routing.pins[$0] == .workspace(context) }) { return exact }
        if let desk = context.desk, let pinned = order.first(where: { routing.pins[$0] == .desk(desk) }) { return pinned }
        if let selected, routing.pins[selected] == nil { return selected }
        return order.first { routing.pins[$0] == nil }
    }

    /// Keep a deliberate click or ⌘1…9 stable. Blind cycling skips tabs
    /// belonging to a different job, as does automatic selection on close.
    func target(_ action: AgentTerminalAction, in context: AgentTerminalContext) -> AgentTerminalIdentity? {
        if action == .toggle { return opening(in: context) }
        if action == .nextWaiting { return nextWaiting(in: context) }
        guard action == .next || action == .prev, let index else { return target(action) }
        let step = action == .next ? 1 : -1
        for offset in 1...order.count {
            let id = order[(index + offset * step + order.count) % order.count]
            if routing.allows(id, in: context) { return id }
        }
        return nil
    }

    /// ⌘T in a pinned shell inherits its scope. An automatic fallback for
    /// another job gets its own desk pin instead of being shared back.
    func pinForNewTab(in context: AgentTerminalContext) -> AgentTerminalPin? {
        if let selected, let pin = routing.pins[selected], pin.matches(context) { return pin }
        guard !order.isEmpty, opening(in: context) == nil else { return nil }
        return context.desk.map(AgentTerminalPin.desk) ?? .workspace(context)
    }
}
