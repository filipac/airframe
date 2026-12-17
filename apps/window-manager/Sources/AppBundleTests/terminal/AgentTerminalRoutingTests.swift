@testable import AppBundle
import Foundation
import Testing

struct AgentTerminalRoutingTests {
    let home = AgentTerminalContext(desk: "Home", workspace: "Z")
    let work = AgentTerminalContext(desk: "Work", workspace: "Z")
    let editor = AgentTerminalContext(desk: "Work", workspace: "C")
    let unlinked = AgentTerminalContext(desk: nil, workspace: "Z")

    private func tab(_ pid: Int32, launch: Double = 700_000) throws -> AgentTerminalIdentity {
        try #require(AgentTerminalIdentity(pid: pid, launched: Date(timeIntervalSinceReferenceDate: launch),
                                           bundleID: AgentTerminalIdentity.bundleID))
    }

    @Test func sameWorkspaceNameRecallsDifferentShellWithoutChangingVisibleTab() throws {
        let personal = try tab(2), job = try tab(3), shared = try tab(4)
        var tabs = AgentTerminalTabs(order: [personal, job, shared], selected: personal)
        tabs.routing.pin(personal, to: .workspace(home))
        tabs.routing.pin(job, to: .workspace(work))
        #expect(tabs.target(.toggle, in: work) == job)
        #expect(tabs.target(.toggle, in: home) == personal)
        #expect(tabs.target(.toggle, in: editor) == shared)
        #expect(tabs.target(.toggle, in: unlinked) == shared)
        #expect(tabs.selected == personal)
        #expect(tabs.index == 0)
    }

    @Test func automaticChoiceRespectsPinSpecificityAndManualChoiceIsLocal() throws {
        let shared = try tab(3), desk = try tab(4), workspace = try tab(5)
        var tabs = AgentTerminalTabs(order: [shared, desk, workspace], selected: shared)
        tabs.routing.pin(desk, to: .desk("Work"))
        tabs.routing.pin(workspace, to: .workspace(work))
        #expect(tabs.opening(in: work) == workspace)
        #expect(tabs.opening(in: editor) == desk)
        #expect(tabs.opening(in: home) == shared)
        tabs.routing.remember(shared, in: work)
        #expect(tabs.opening(in: work) == shared)
        #expect(tabs.opening(in: editor) == desk)
        tabs.routing.remember(workspace, in: home)
        #expect(tabs.routing.selections[home] == nil)
        #expect(tabs.opening(in: home) == shared)
    }

    @Test func reassigningAPinForgetsIneligibleSelectionsAndUnpinningSharesIt() throws {
        let id = try tab(42)
        var tabs = AgentTerminalTabs(order: [id])
        tabs.routing.remember(id, in: home)
        tabs.routing.remember(id, in: work)
        tabs.routing.pin(id, to: .desk("Home"))
        #expect(tabs.routing.selections == [home: id])
        #expect(tabs.opening(in: work) == nil)
        #expect(tabs.pinForNewTab(in: work) == .desk("Work"))
        #expect(tabs.pinForNewTab(in: unlinked) == .workspace(unlinked))
        tabs.routing.pin(id, to: nil)
        #expect(tabs.opening(in: work) == id)
        #expect(tabs.pinForNewTab(in: work) == nil)
        #expect(AgentTerminalTabs().pinForNewTab(in: home) == nil)
    }

    @Test func aNewDeskPinOverridesAnOldFallbackAndNewShellsInheritScope() throws {
        let shared = try tab(7), desk = try tab(8), exact = try tab(9)
        var tabs = AgentTerminalTabs(order: [shared, desk, exact])
        tabs.routing.remember(shared, in: home)
        tabs.routing.remember(shared, in: work)
        tabs.routing.pin(exact, to: .workspace(editor))
        tabs.routing.remember(exact, in: editor)
        tabs.routing.pin(desk, to: .desk("Work"))
        #expect(tabs.opening(in: work) == desk)
        #expect(tabs.opening(in: editor) == exact)
        #expect(tabs.routing.selections[home] == shared)
        tabs.select(desk)
        #expect(tabs.pinForNewTab(in: work) == .desk("Work"))
        #expect(tabs.pinForNewTab(in: home) == nil)
        tabs.select(exact)
        #expect(tabs.pinForNewTab(in: editor) == .workspace(editor))
    }

    @Test func closeAndCycleSkipOtherJobsButNumberedTabsRemainStable() throws {
        let left = try tab(31), current = try tab(32), other = try tab(33), right = try tab(34)
        var tabs = AgentTerminalTabs(order: [left, current, other, right], selected: current)
        tabs.routing.pin(other, to: .desk("Home"))
        #expect(tabs.target(.next, in: work) == right)
        #expect(tabs.target(.prev, in: work) == left)
        #expect(tabs.target(.select(2), in: work) == other)
        tabs.prune(in: work) { $0 != current }
        #expect(tabs.selected == right)
        #expect(tabs.target(.next, in: work) == left)
        tabs.prune(in: work) { $0 != right }
        #expect(tabs.selected == left)
        tabs.prune(in: work) { $0 == other }
        #expect(tabs.opening(in: work) == nil)
        #expect(tabs.target(.next, in: work) == nil)
        #expect(!tabs.routing.allows(other, in: work))
    }

    @Test func restorationValidatesProcessIdentityAndPrunesStalePins() throws {
        let one = try tab(8), two = try tab(9), replacement = try tab(8, launch: 700_001)
        var tabs = AgentTerminalTabs(order: [one, two], selected: two)
        tabs.routing.pin(one, to: .desk("Home"))
        tabs.routing.pin(two, to: .workspace(work))
        tabs.routing.remember(one, in: home)
        tabs.routing.remember(two, in: work)
        let data = try JSONEncoder().encode(tabs.routing)
        let saved = try JSONDecoder().decode(AgentTerminalRouting.self, from: data)
        let restored = AgentTerminalTabs(order: [one, two], selected: two, routing: saved)
        #expect(restored.routing == tabs.routing)
        #expect(restored.opening(in: home) == one)
        let later = AgentTerminalTabs(order: [replacement, two], routing: saved)
        #expect(later.routing.pins == [two: .workspace(work)])
        #expect(later.routing.selections == [work: two])
        tabs.prune { _ in false }
        #expect(tabs.routing == AgentTerminalRouting())
    }

    @Test func workspacePinsAlsoWorkWithoutNamedDesks() throws {
        let pinned = try tab(23), shared = try tab(24)
        var tabs = AgentTerminalTabs(order: [shared, pinned])
        tabs.routing.pin(pinned, to: .workspace(unlinked))
        #expect(tabs.opening(in: unlinked) == pinned)
        #expect(tabs.opening(in: home) == shared)
        #expect(AgentTerminalPin.workspace(work).label == "Work · Z")
        #expect(AgentTerminalPin.workspace(unlinked).label == "Workspace Z")
        #expect(AgentTerminalPin.desk("Home").label == "Home")
    }
}
