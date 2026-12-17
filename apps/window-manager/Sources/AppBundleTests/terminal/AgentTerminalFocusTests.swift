@testable import AppBundle
import Common
import Testing

struct AgentTerminalFocusTests {
    private let browser = AgentTerminalFocus(desk: "Home", workspace: "Z", window: OpaqueWindowId(1))
    private let editor = AgentTerminalFocus(desk: "Home", workspace: "C", window: OpaqueWindowId(5))

    @Test func switchingToTheEditorThenHidingLeavesTheEditorInFront() {
        let target = editor.destination(terminal: 100, frontmost: 20, underlying: 20, external: 10, previous: browser)
        #expect(target == .keep)
        // The user can also click a third app during the zoom-out.
        #expect(editor.destination(terminal: 100, frontmost: 30, underlying: 20, external: 10, previous: browser) == .keep)
    }

    @Test func refocusingThePanelReturnsToTheNewWindowNotTheLauncher() {
        for front in [100, nil] as [Int32?] {
            #expect(editor.destination(terminal: 100, frontmost: front, underlying: 20, external: 10, previous: browser) == .window)
            let other = AgentTerminalFocus(desk: "Home", workspace: "Z", window: OpaqueWindowId(3))
            #expect(other.destination(terminal: 100, frontmost: front, underlying: 10, external: 10, previous: browser) == .window)
            #expect(other.destination(terminal: 100, frontmost: front, underlying: 22, external: 10, previous: browser) == .window)
        }
    }

    @Test func anEmptyWorkspaceOrAnotherDeskNeverPullsTheOldApplicationBack() {
        for context in [
            AgentTerminalFocus(desk: "Work", workspace: "Z", window: nil),
            AgentTerminalFocus(desk: "Home", workspace: "2", window: nil),
        ] {
            #expect(context.destination(terminal: 100, frontmost: 100, underlying: nil, external: 10, previous: browser) == .keep)
        }
        let otherDesk = AgentTerminalFocus(desk: "Work", workspace: "Z", window: OpaqueWindowId(1))
        #expect(otherDesk.destination(terminal: 100, frontmost: 100, underlying: 20, external: 10, previous: browser) == .window)
    }

    @Test func unmanagedAppsAreRestoredOnlyInTheirOwnContext() {
        #expect(browser.destination(terminal: 100, frontmost: 100, underlying: 10, external: 12, previous: browser) == .application)
        #expect(browser.destination(terminal: 100, frontmost: 100, underlying: 10, external: 10, previous: browser) == .window)
        #expect(browser.destination(terminal: 100, frontmost: 100, underlying: 10, external: nil, previous: nil) == .window)
        #expect(browser.destination(terminal: 100, frontmost: nil, underlying: nil, external: 100, previous: browser) == .keep)
    }
}
