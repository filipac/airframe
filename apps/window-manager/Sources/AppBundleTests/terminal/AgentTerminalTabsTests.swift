@testable import AppBundle
import AppKit
import Carbon
import Common
import Testing

struct AgentTerminalTabsTests {
    @Test func tabOrderSurvivesRelaunchAndRemoval() throws {
        let owners = try (1...11).map { offset in
            try #require(AgentTerminalIdentity(pid: pid_t(101 + offset),
                                               launched: Date(timeIntervalSinceReferenceDate: 750_000 + Double(offset)),
                                               bundleID: AgentTerminalIdentity.bundleID))
        }
        var tabs = AgentTerminalTabs(order: [owners[0], owners[0], owners[1]], selected: owners[1])
        #expect(tabs.order.count == 2)
        #expect(tabs.target(.next) == owners[0])
        #expect(tabs.target(.prev) == owners[0])
        #expect(tabs.target(.toggle) == owners[1])
        #expect(tabs.target(.newTab) == nil)
        #expect(tabs.target(.select(2)) == nil)
        tabs.select(owners[2])
        #expect(tabs.index == 2)
        tabs.prune { $0 != owners[1] }
        #expect(tabs.index == 1)
        tabs.prune { $0 != owners[2] }
        #expect(tabs.selected == owners[0])
        tabs.prune { _ in false }
        #expect(tabs.target(.prev) == nil)
        for id in owners { tabs.select(id) }
        #expect(tabs.order.count == 9)
        #expect(tabs.selected == owners[8])
        let data = try JSONEncoder().encode(tabs.order)
        let restored = AgentTerminalTabs(order: try JSONDecoder().decode([AgentTerminalIdentity].self, from: data),
                                         selected: tabs.selected)
        #expect(restored.order == tabs.order)
        #expect(restored.index == 8)
    }

    @Test func closeNeedsConfirmationAndOrdinaryReturnStillReachesTheShell() {
        #expect(TerminalCloseKey(keyCode: Int64(kVK_ANSI_W), flags: .maskCommand, confirming: false) == .prompt)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_ANSI_W), flags: .maskControl, confirming: true) == nil)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_Escape), flags: [], confirming: false) == nil)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_Return), flags: [], confirming: false) == nil)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_Escape), flags: [], confirming: true) == .cancel)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_Return), flags: [], confirming: true) == .confirm)
        #expect(TerminalCloseKey(keyCode: Int64(kVK_Return), flags: .maskShift, confirming: true) == nil)
    }

    @Test func closingTheMiddlePicksTheNextThenThePreviousThenNone() throws {
        let start = Date(timeIntervalSinceReferenceDate: 750_001)
        let one = try #require(AgentTerminalIdentity(pid: 8, launched: start, bundleID: AgentTerminalIdentity.bundleID))
        let two = try #require(AgentTerminalIdentity(pid: 9, launched: start, bundleID: AgentTerminalIdentity.bundleID))
        let three = try #require(AgentTerminalIdentity(pid: 10, launched: start, bundleID: AgentTerminalIdentity.bundleID))
        var state = AgentTerminalTabs(order: [one, two, three], selected: two)
        state.prune { $0 != two }
        #expect(state.selected == three)
        #expect(state.index == 1)
        state.prune { $0 != three }
        #expect(state.selected == one)
        state.prune { _ in false }
        #expect(state.index == nil)
        #expect(state.selected == nil)
    }

    @MainActor @Test func ghosttyConfigurationPathsRespectXDGAndNativeMacPaths() {
        let home = URL(fileURLWithPath: "/tmp/example")
        let urls = AgentTerminal.configurationFiles(home: home, xdgConfigHome: "/tmp/dotfiles")
        #expect(urls.map(\.path) == [
            "/tmp/dotfiles/ghostty/config", "/tmp/dotfiles/ghostty/config.ghostty",
            "/tmp/example/Library/Application Support/com.mitchellh.ghostty/config",
            "/tmp/example/Library/Application Support/com.mitchellh.ghostty/config.ghostty",
        ])
        #expect(AgentTerminal.configurationFiles(home: home, xdgConfigHome: nil).first?.path == "/tmp/example/.config/ghostty/config")
        #expect(AgentTerminal.configurationFiles(home: home, xdgConfigHome: "relative").first?.path == "/tmp/example/.config/ghostty/config")
    }

    @Test func renamedTabsFollowSessionsAndClearWithoutRenumberingOthers() throws {
        let start = Date(timeIntervalSinceReferenceDate: 750_001)
        let one = try #require(AgentTerminalIdentity(pid: 8, launched: start, bundleID: AgentTerminalIdentity.bundleID))
        let two = try #require(AgentTerminalIdentity(pid: 9, launched: start, bundleID: AgentTerminalIdentity.bundleID))
        let later = try #require(AgentTerminalIdentity(pid: 9, launched: start.addingTimeInterval(30),
                                                      bundleID: AgentTerminalIdentity.bundleID))
        var state = AgentTerminalTabs(order: [one, two])
        state.rename(two, to: "   Herdr \n Work   ")
        #expect(state.titles == ["Shell 1", "Herdr Work"])
        state.prune { $0 != one }
        #expect(state.titles == ["Herdr Work"])
        let saved = try JSONEncoder().encode(state.names)
        let names = try JSONDecoder().decode([AgentTerminalIdentity: String].self, from: saved)
        #expect(AgentTerminalTabs(order: [two], names: names).titles == ["Herdr Work"])
        #expect(AgentTerminalTabs(order: [later], names: names).titles == ["Shell 1"])
        state.rename(two, to: String(repeating: "🌊", count: 48))
        #expect(state.titles.first?.count == 40)
        state.rename(two, to: "  \n  ")
        #expect(state.titles == ["Shell 1"])
        #expect(state.names.isEmpty)
    }

    @Test func panelKeysNeverConsumeOrdinaryTerminalInput() {
        func shortcut(_ code: Int, _ flags: CGEventFlags) -> AgentTerminalAction? {
            AgentTerminalTabs.shortcut(keyCode: Int64(code), flags: flags)
        }
        #expect(shortcut(kVK_ANSI_T, .maskCommand) == .newTab)
        #expect(shortcut(kVK_ANSI_R, [.maskCommand, .maskShift]) == .rename)
        #expect(shortcut(kVK_ANSI_R, .maskCommand) == nil)
        #expect(shortcut(kVK_ANSI_1, .maskCommand) == .select(0))
        #expect(shortcut(kVK_ANSI_9, [.maskAlphaShift, .maskCommand]) == .select(8))
        #expect(shortcut(kVK_Tab, .maskControl) == .next)
        #expect(shortcut(kVK_Tab, [.maskControl, .maskShift]) == .prev)
        #expect(shortcut(kVK_ANSI_RightBracket, [.maskCommand, .maskShift]) == .next)
        #expect(shortcut(kVK_ANSI_LeftBracket, [.maskCommand, .maskShift]) == .prev)
        #expect(shortcut(kVK_Tab, []) == nil)
        #expect(shortcut(kVK_Tab, .maskCommand) == nil)
        #expect(shortcut(kVK_ANSI_W, .maskCommand) == nil)
        #expect(shortcut(kVK_ANSI_T, [.maskCommand, .maskAlternate]) == nil)
        #expect(shortcut(kVK_ANSI_T, .maskControl) == nil)
    }
}
