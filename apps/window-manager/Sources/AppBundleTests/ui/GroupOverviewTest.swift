@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct GroupOverviewTest {
    init() { setUpWorkspacesForTests() }

    @Test func centerShortcutTracksTheCurrentModeAndOnlyAnUntargetedToggle() {
        let previous = activeMode
        defer { activeMode = previous; setUpWorkspacesForTests() }
        activeMode = mainModeId
        for (command, visible) in [("center-focus", true), ("center-focus toggle", true), ("group-zoom", false),
                                   ("center-focus on", false), ("center-focus --window-id 1", false)] {
            let parsed = parseConfig("[mode.main.binding]\nalt-shift-backslash = '\(command)'")
            #expect(parsed.errors.isEmpty)
            config.modes = parsed.config.modes
            #expect(GroupOverview(globalFocus.workspace).hasCenterShortcut == visible)
        }
        activeMode = nil
        #expect(!GroupOverview(globalFocus.workspace).hasCenterShortcut)
    }

    @Test func centeredWindowTakesPriorityWithoutLosingZoomOrNavigation() async throws {
        defer { setUpWorkspacesForTests(); updateTrayText() }
        let workspace = Workspace.get(byName: "C")
        let root = workspace.rootTilingContainer
        let browser = TestWindow.new(id: 1, parent: root)
        let editor = TestWindow.new(id: 2, parent: root)
        _ = browser.focusWindow()
        _ = await parseCommand("group-zoom on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        _ = await parseCommand("center-focus on --window-id 1").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        let model = TrayMenuModel.shared
        let centered = try #require(model.overview)
        #expect(centered.isZoomed && centered.isCentered)
        #expect(!centered.canZoom && centered.canNavigate)
        #expect(centered.centerLabel == "Restore Layout")
        #expect(centered.centerTarget?.id == browser.windowId)
        #expect(model.trayText.contains("C◎"))
        #expect(!model.trayText.contains("↗"))
        _ = await parseCommand("focus-group next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.overview?.centerTarget?.id == editor.windowId)
        _ = await parseCommand("center-focus off --window-id 2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.trayText.contains("C↗2/2"))
        #expect(model.overview?.canZoom == true)
        #expect(model.overview?.centerLabel == "Center Focus")
    }

    @Test func floatingWindowsCanBeCenteredWithoutAnyTiledGroups() async {
        let workspace = globalFocus.workspace
        #expect(GroupOverview(workspace).centerTarget == nil)
        let frame = Rect(topLeftX: 44, topLeftY: 72, width: 400, height: 300)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: frame)
        _ = window.focusWindow()
        #expect(GroupOverview(workspace).centerTarget?.floating == true)
        _ = await parseCommand("center-focus on --window-id 1").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let centered = GroupOverview(workspace)
        #expect(centered.isCentered)
        #expect(centered.groups.isEmpty)
        #expect(!centered.canZoom && !centered.canNavigate)
    }

    @Test func onlyTiledGroupsAreShown() {
        let workspace = globalFocus.workspace
        _ = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer).focusWindow()
        #expect(GroupOverview(workspace).groups.isEmpty)
        let root = workspace.rootTilingContainer
        _ = TestWindow.new(id: 2, parent: root).focusWindow()
        let single = GroupOverview(workspace)
        #expect(single.groups.count == 1)
        #expect(!single.canZoom)
        #expect(single.activeGroup?.recent == 2)
        root.changeOrientation(.v)
        TestWindow.new(id: 3, parent: root)
        let stacked = GroupOverview(workspace)
        #expect(stacked.groups.count == 2)
        #expect(!stacked.horizontal)
        #expect(stacked.canZoom)
    }

    @Test func trayFollowsGroupFocusAndZoomWithoutLosingTheOriginalSplit() async throws {
        defer {
            setUpWorkspacesForTests()
            updateTrayText()
        }
        let workspace = Workspace.get(byName: "C")
        let root = workspace.rootTilingContainer
        let browsers = TilingContainer.newVTiles(parent: root, adaptiveWeight: 3)
        TestWindow.new(id: 1, parent: browsers)
        let recent = TestWindow.new(id: 2, parent: browsers)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 2)
        _ = recent.focusWindow()
        let model = TrayMenuModel.shared
        updateTrayText()
        let split = try #require(model.overview)
        #expect(split.workspace == "C")
        #expect(split.groups.map(\.windowCount) == [2, 1])
        #expect(split.groups.map(\.weight) == [3, 2])
        #expect(split.groups.first?.horizontal == false)
        #expect(split.activeGroup?.recent == recent.windowId)
        #expect(!model.trayText.contains("↗"))

        _ = await parseCommand("group-zoom on --window-id 2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.trayText.contains("C↗1/2"))
        #expect(model.overview?.isZoomed == true)
        _ = await parseCommand("focus-group next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.overview?.activeGroup?.recent == editor.windowId)
        #expect(model.trayText.contains("C↗2/2"))
        _ = await parseCommand("focus --window-id 2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.trayText.contains("C↗1/2"))

        _ = await parseCommand("group-zoom off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        updateTrayText()
        #expect(model.overview == split)
        #expect(!model.trayText.contains("↗"))
    }
}

