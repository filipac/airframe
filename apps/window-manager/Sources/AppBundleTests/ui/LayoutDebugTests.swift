@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct LayoutDebugTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.singleWindowAspectRatio = nil
    }

    @Test func commandsAreExplicitAndDoNotChangeTheTreeOrFocus() async throws {
        let overlay = LayoutDebugOverlay.shared
        overlay.isEnabled = false
        defer { overlay.isEnabled = false }
        let ws = globalFocus.workspace
        let win = TestWindow.new(id: 5, parent: ws.rootTilingContainer)
        #expect(win.focusWindow())
        for (command, enabled) in [("debug-layout", true), ("debug-layout on", true),
                                   ("debug-layout toggle", false), ("debug-layout off", false)] {
            let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue == 0)
            #expect(overlay.isEnabled == enabled)
            #expect(globalFocus.windowOrNil === win)
            #expect(ws.rootTilingContainer.children == [win])
        }
        if case .cmd = parseCommand("debug-layout invalid") { Issue.record("Accepted an invalid debug action") }
    }

    @Test func reportsNestedNodesAndLeavesWithoutCreatingContainers() async throws {
        let ws = globalFocus.workspace
        let initial = ws.children
        #expect(LayoutDebugSnapshot.capture(ws, focused: nil).entries.isEmpty)
        #expect(initial == ws.children)
        let root = ws.rootTilingContainer
        root.changeOrientation(.h)
        let a = TestWindow.new(id: 41, parent: root)
        let nested = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let b = TestWindow.new(id: 42, parent: nested)
        let c = TestWindow.new(id: 43, parent: nested)
        #expect(c.focusWindow())
        try await ws.layoutWorkspace()
        let rows = LayoutDebugSnapshot.capture(ws, focused: c).entries
        #expect(rows.map(\.id) == ["N1", "W41", "N2", "W42", "W43"])
        #expect(rows.map(\.depth) == [0, 1, 1, 2, 2])
        #expect(rows.filter(\.focused).map(\.id) == ["N1", "N2", "W43"])
        #expect(rows.allSatisfy { $0.frame != nil })
        #expect(rows[2].name == "Vertical split")
        #expect(rows[0].name == "Horizontal split")
        #expect(root.children == [a, nested] && nested.children == [b, c])
        nested.setTabPresentation(true)
        try await layoutWorkspaces(enabled: true)
        let tabs = LayoutDebugSnapshot.capture(ws, focused: c).entries
        #expect(tabs[2].name == "Tabs")
        #expect(tabs[3].frame == nil && tabs[3].detail == "Inactive tab")
        #expect(tabs[4].frame != nil)
        ws.centerFocusTarget = a
        try await layoutWorkspaces(enabled: true)
        let centered = LayoutDebugSnapshot.capture(ws, focused: a)
        #expect(centered.mode == "Center Focus")
        #expect(centered.entries.compactMap(\.frame).count == 2)
        #expect(centered.entries[0].frame == centered.entries[1].frame)
        #expect(centered.entries[2].frame == nil)
    }

    @Test func scrollingDoesNotOutlineParkedColumns() async throws {
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        config.desks.screenModes["Home"] = DeskScreenModes(defaultMode: .scrolling)
        DeskActions.configure()
        defer { DeskActions.reset() }
        let ws = Workspace.get(byName: "Z")
        _ = ws.focusWorkspace()
        let root = ws.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        _ = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let before = LayoutDebugSnapshot.capture(ws, focused: a)
        #expect(before.mode == "Scrolling")
        #expect(before.entries.last?.frame == nil && before.entries.last?.detail == "Offscreen")
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let after = LayoutDebugSnapshot.capture(ws, focused: c)
        #expect(after.entries.last?.frame != nil && after.entries.last?.focused == true)
        #expect(after.entries[1].frame == nil)
    }
}
