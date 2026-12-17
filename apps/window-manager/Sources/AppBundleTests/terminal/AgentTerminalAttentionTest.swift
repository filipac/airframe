@testable import AppBundle
import Common
import Foundation
import Testing

struct AgentTerminalAttentionTest {
    private func tab(_ pid: Int32, launched: TimeInterval = 1800) throws -> AgentTerminalIdentity {
        try #require(AgentTerminalIdentity(pid: pid, launched: Date(timeIntervalSinceReferenceDate: launched),
                                           bundleID: AgentTerminalIdentity.bundleID))
    }

    @Test func reportingNeverFollowsSelectionOrReusedTabPositions() throws {
        let first = try tab(101), second = try tab(102), third = try tab(103)
        var tabs = AgentTerminalTabs(order: [first, second, third], selected: third)
        let session = try #require(tabs.attention.session(second))
        tabs.attention.report(.needsInput, for: second)
        #expect(tabs.selected == third)
        #expect(tabs.attention[first] == nil && tabs.attention[third] == nil)
        tabs.prune { $0 != first }
        let target = try #require(tabs.attention.resolve(.session(session), in: tabs.order))
        #expect(target == second)
        #expect(tabs.attention.resolve(.index(0), in: tabs.order) == second)
        #expect(tabs.attention.resolve(.index(2), in: tabs.order) == nil)
        #expect(tabs.attention.resolve(.index(-1), in: tabs.order) == nil)
        let reused = try tab(102, launched: 2100)
        tabs.prune { $0 != second }
        tabs.select(reused)
        #expect(tabs.attention.resolve(.session(session), in: tabs.order) == nil)
        #expect(tabs.attention[reused] == nil)
        #expect(tabs.attention[second] == nil)
        #expect(tabs.attention.session(reused) != session)
    }

    @Test func nextWaitingWrapsAndRespectsDeskAndWorkspacePins() throws {
        let first = try tab(101), second = try tab(102), third = try tab(103), fourth = try tab(104)
        var tabs = AgentTerminalTabs(order: [first, second, third, fourth], selected: first)
        let home = AgentTerminalContext(desk: "Home", workspace: "Z")
        let work = AgentTerminalContext(desk: "Work", workspace: "Z")
        let other = AgentTerminalContext(desk: "Work", workspace: "C")
        tabs.routing.pin(first, to: .workspace(home))
        tabs.routing.pin(second, to: .desk("Work"))
        tabs.routing.pin(third, to: .workspace(work))
        for id in tabs.order { tabs.attention.report(.needsInput, for: id) }
        #expect(tabs.waiting(in: home) == [first, fourth])
        #expect(tabs.waiting(in: work) == [second, third, fourth])
        #expect(tabs.waiting(in: other) == [second, fourth])
        #expect(tabs.target(.nextWaiting, in: home) == fourth)
        #expect(tabs.target(.nextWaiting, in: work) == second)
        tabs.select(fourth)
        #expect(tabs.target(.nextWaiting, in: home) == first)
        tabs.attention.report(.done, for: first)
        tabs.attention.report(.failed, for: fourth)
        #expect(tabs.target(.nextWaiting, in: home) == nil)
        #expect(tabs.target(.nextWaiting, in: work) == second)
        #expect(tabs.attention[fourth] == .failed && tabs.attention[first] == .done)
        tabs.attention.report(.clear, for: fourth)
        #expect(tabs.attention[fourth] == nil)
    }

    @Test func sessionAndIndicatorFollowTheSameLiveShellAcrossRestarts() throws {
        let old = try tab(101), active = try tab(102)
        let key = UUID()
        var reports = AgentTerminalAttention()
        reports.register(active, session: key)
        var tabs = AgentTerminalTabs(order: [old, active], attention: reports)
        tabs.attention.report(.done, for: active)
        let saved = try JSONEncoder().encode(tabs.attention)
        let restored = try JSONDecoder().decode(AgentTerminalAttention.self, from: saved)
        let after = AgentTerminalTabs(order: [active], attention: restored)
        #expect(after.attention.session(active) == key)
        #expect(after.attention[active] == .done)
        #expect(after.attention.session(old) == nil)
    }

    @Test @MainActor func cliRequiresExplicitSignalsAndValidTargets() throws {
        let session = UUID()
        for state in ["needs-input", "done", "failed", "clear"] {
            let cmd = try #require(parseCommand("agent-terminal status \(state)").cmdOrNil?.flatten().first as? AgentTerminalCommand)
            #expect(cmd.args.reportsStatus)
            #expect(cmd.args.reportingArguments(session: session.uuidString) == ["--tab", session.uuidString])
            #expect(cmd.args.reportingArguments(session: nil).isEmpty)
            #expect(cmd.args.reportingArguments(session: "mistyped").isEmpty)
            let manual = try #require(parseCommand("agent-terminal status \(state) --tab 2").cmdOrNil?.flatten().first as? AgentTerminalCommand)
            #expect(manual.args.tab == .index(1))
            #expect(manual.args.reportingArguments(session: session.uuidString).isEmpty)
            let automatic = try #require(parseCommand("agent-terminal status \(state) --tab \(session.uuidString)").cmdOrNil?.flatten().first
                                            as? AgentTerminalCommand)
            #expect(automatic.args.tab == .session(session))
        }
        let next = try #require(parseCommand("agent-terminal next-waiting").cmdOrNil?.flatten().first as? AgentTerminalCommand)
        #expect(next.args.action == .nextWaiting)
        #expect(next.args.reportingArguments(session: session.uuidString).isEmpty)
        for args in ["status", "status pending", "status done extra", "status clear --tab", "status failed --tab 0",
                     "status done --tab 10", "status done --tab xyz", "next-waiting --tab 1", "rename --tab 1", "--tab 2"] {
            #expect(parseCommand("agent-terminal \(args)").errorOrNil != nil, "\(args)")
        }
    }
}
