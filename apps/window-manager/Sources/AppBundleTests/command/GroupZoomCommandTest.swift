@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct GroupZoomCommandTest {
    init() {
        setUpWorkspacesForTests()
        config.gaps = .zero
        config.accordionPadding = 5
    }

    private func run(_ command: String, succeeds: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((result.exitCode.rawValue == 0) == succeeds, "\(command)", sourceLocation: sourceLocation)
    }

    /// The two browsers on the left have a nontrivial MRU order. The editor on the right is a leaf.
    private func makeSplit(_ layout: Layout = .accordion, orientation: Orientation = .v)
        -> (Workspace, TilingContainer, TestWindow, TestWindow, TestWindow)
    {
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        root.layout = .tiles
        let browsers = TilingContainer(parent: root, adaptiveWeight: 1152, orientation, layout, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: browsers, adaptiveWeight: 288)
        let second = TestWindow.new(id: 2, parent: browsers, adaptiveWeight: 864)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 768)
        #expect(second.focusWindow())
        return (ws, browsers, first, second, editor)
    }

    @Test func parsesCommandsAndRejectsInvalidTargets() async {
        let parsed = parseConfig("""
        [mode.main.binding]
        alt-backslash = 'group-zoom toggle'
        alt-h = 'focus --boundaries-action wrap-around-the-workspace left'
        alt-l = 'focus --boundaries-action wrap-around-the-workspace right'
        alt-shift-h = 'focus-group prev'
        alt-shift-l = 'focus-group next'
        """)
        #expect(parsed.errors.isEmpty)
        for command in ["group-zoom", "group-zoom toggle", "group-zoom --window-id 1 on", "group-zoom off --window-id 2",
                        "focus-group next", "focus-group prev --window-id 123", "focus-group --window-id 2 next"] {
            #expect(parseCommand(command).cmdOrNil != nil, "\(command)")
        }
        for command in ["group-zoom sideways", "group-zoom on off", "focus-group", "focus-group up",
                        "focus-group next prev", "focus-group prev --window-id invalid", "group-zoom --window-id 1 --window-id 2"] {
            #expect(parseCommand(command).errorOrNil != nil, "\(command)")
        }
        await run("group-zoom on --window-id 900", succeeds: false)
        await run("focus-group --window-id 900 next", succeeds: false)
        await run("group-zoom")
        #expect(!globalFocus.workspace.isGroupZoomed)
        TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        await run("focus-group next")
        await run("group-zoom on")
        #expect(!globalFocus.workspace.isGroupZoomed)
        #expect(globalFocus.workspace.groupScope?.branches.count == 1)
    }

    @Test func accordionAndEditorFollowDirectionalFocusWithPaddingAndRestore() async throws {
        let (ws, browsers, first, second, editor) = makeSplit()
        config.gaps = Gaps(inner: .init(vertical: 7, horizontal: 10), outer: .init(left: 14, bottom: 12, top: 20, right: 6))
        config.singleWindowAspectRatio = .init(width: 16, height: 9)
        try await layoutWorkspaces(enabled: true)
        let originalWidth = browsers.getWeight(.h)
        let originalEditorX = editor.lastAppliedLayoutPhysicalRect?.minX
        await run("group-zoom toggle")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.isGroupZoomed)
        #expect(ws.groupScope?.activeBranch === browsers)
        #expect(first.lastAppliedLayoutPhysicalRect?.minY == 20)
        #expect(second.lastAppliedLayoutPhysicalRect?.minY == 25)
        #expect(second.lastAppliedLayoutPhysicalRect?.maxY == CGFloat(1080 - 12))
        #expect(second.lastAppliedLayoutPhysicalRect?.minX == 14)
        #expect(second.lastAppliedLayoutPhysicalRect?.width == 1900)
        #expect(editor.isHiddenInCorner && editor.isSuppressedByGroupZoom)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner)
        await run("focus --boundaries-action wrap-around-the-workspace up")
        #expect(globalFocus.windowOrNil === first)
        await run("focus --boundaries-action wrap-around-the-workspace right")
        #expect(globalFocus.windowOrNil === editor)
        try await layoutWorkspaces(enabled: true)
        #expect(editor.lastAppliedLayoutPhysicalRect?.width == 1900)
        #expect(editor.lastAppliedLayoutPhysicalRect?.height == CGFloat(1080 - 20 - 12))
        #expect(!editor.isHiddenInCorner && first.isHiddenInCorner && second.isHiddenInCorner)
        await run("focus --boundaries-action wrap-around-the-workspace left")
        #expect(globalFocus.windowOrNil === first)
        await run("focus down")
        #expect(globalFocus.windowOrNil === second)
        await run("group-zoom")
        try await layoutWorkspaces(enabled: true)
        #expect(!ws.isGroupZoomed)
        #expect(!editor.isHiddenInCorner && !first.isHiddenInCorner && !second.isHiddenInCorner)
        #expect(browsers.getWeight(.h) == originalWidth)
        #expect(editor.lastAppliedLayoutPhysicalRect?.minX == originalEditorX)
        #expect(globalFocus.windowOrNil === second)
    }

    @Test func zoomRemovesWidthCapOnlyForTheProjection() async throws {
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        root.layout = .accordion
        config.singleWindowAspectRatio = .init(width: 16, height: 9)
        config.applyAspectToAccordion = .all
        config.gaps.outer = .init(left: 30, bottom: 80, top: 100, right: 30)
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let constrained = try #require(first.lastAppliedLayoutPhysicalRect?.width)
        #expect(constrained < 1600)
        await run("group-zoom on")
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.minX == 30)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 1860)
        #expect(second.isHiddenInCorner)
        await run("group-zoom off")
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == constrained)
        #expect(!second.isHiddenInCorner)
    }

    @Test func repeatedZoomPreservesSplitAndNestedTileProportions() async throws {
        let (ws, browsers, first, second, editor) = makeSplit(.tiles, orientation: .h)
        try await ws.layoutWorkspace()
        for _ in 0 ..< 100 {
            await run("group-zoom on")
            try await ws.layoutWorkspace()
            #expect(first.lastAppliedLayoutPhysicalRect?.width == 480)
            #expect(second.lastAppliedLayoutPhysicalRect?.width == 1440)
            await run("focus-group next")
            try await ws.layoutWorkspace()
            await run("focus-group prev")
            await run("group-zoom off")
            try await ws.layoutWorkspace()
        }
        #expect(ws.rootTilingContainer.children == [browsers, editor])
        #expect(browsers.children == [first, second])
        #expect(browsers.getWeight(.h) == 1152 && editor.getWeight(.h) == 768)
        #expect(first.getWeight(.h) == 288 && second.getWeight(.h) == 864)
        #expect(globalFocus.windowOrNil === second)
    }

    @Test func focusAcrossNestedSameAxisRestoresMRUEvenWhenWrapping() async {
        let (ws, _, first, second, editor) = makeSplit(.tiles, orientation: .h)
        await run("group-zoom on --window-id 1")
        #expect(globalFocus.windowOrNil === first)
        await run("focus-group next")
        #expect(globalFocus.windowOrNil === editor)
        await run("focus left")
        #expect(globalFocus.windowOrNil === first)
        await run("focus right")
        #expect(globalFocus.windowOrNil === second)
        await run("focus right")
        await run("focus right --boundaries-action wrap-around-the-workspace")
        #expect(globalFocus.windowOrNil === second)
        await run("focus --window-id 3")
        #expect(ws.groupScope?.activeIndex == 1)
        await run("focus-group --window-id 1 next")
        #expect(globalFocus.windowOrNil === editor)
        await run("group-zoom --window-id 2 on")
        #expect(ws.isGroupZoomed && globalFocus.windowOrNil === second)
        await run("group-zoom off")
        await run("focus-group prev")
        #expect(!ws.isGroupZoomed && globalFocus.windowOrNil === editor)
    }

    @Test func hitTestingIgnoresParkedSiblingsAndRespectsInnerGaps() async throws {
        let (ws, _, first, second, editor) = makeSplit(.tiles)
        config.gaps.inner = .init(vertical: 12, horizontal: 0)
        let root = ws.rootTilingContainer
        func hit(_ x: CGFloat, _ y: CGFloat, virtual: Bool = false) -> Window? {
            Point(x: x, y: y).findWindowRecursively(in: root, virtual: virtual, fullscreenCoversAll: true)
        }
        try await layoutWorkspaces(enabled: true)
        #expect(hit(1700, 100) === editor)
        await run("group-zoom")
        try await layoutWorkspaces(enabled: true)
        #expect(hit(1700, 100) === first)
        #expect(hit(1700, 800) === second)
        let edge = try #require(first.lastAppliedLayoutVirtualRect?.maxY)
        #expect(hit(1700, edge) == nil)
        #expect(hit(1700, edge, virtual: true) === second)
        await run("focus-group next")
        try await layoutWorkspaces(enabled: true)
        #expect(hit(100, 100) === editor)
        #expect(hit(100, 100, virtual: true) === editor)
        #expect(hit(-10, 100) == nil)
    }

    @Test func independentWorkspaceHidingAndDisableRevealEveryWindow() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        await run("group-zoom")
        let other = Workspace.get(byName: "other")
        let a = TestWindow.new(id: 10, parent: other.rootTilingContainer)
        let b = TestWindow.new(id: 11, parent: other.rootTilingContainer)
        #expect(a.focusWindow())
        await run("group-zoom on")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.isGroupZoomed && other.isGroupZoomed)
        #expect(first.isHiddenInCorner && second.isHiddenInCorner && editor.isHiddenInCorner)
        #expect(!second.isSuppressedByGroupZoom && editor.isSuppressedByGroupZoom)
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner)
        #expect(ws.focusWorkspace())
        try await layoutWorkspaces(enabled: true)
        #expect(!second.isHiddenInCorner && editor.isHiddenInCorner)
        #expect(a.isHiddenInCorner && b.isHiddenInCorner)
        try await layoutWorkspaces(enabled: false)
        #expect(!ws.isGroupZoomed && !other.isGroupZoomed)
        #expect([first, second, editor, a, b].allSatisfy { !$0.isHiddenInCorner })
        #expect(editor.lastAppliedLayoutPhysicalRect?.width == 768)
    }

    @Test func disableSupersedesAnOlderLayoutStillParkingWindows() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        let terminal = TestWindow.new(id: 4, parent: ws.rootTilingContainer)
        await run("group-zoom on")
        editor.onNextHide = { try await layoutWorkspaces(enabled: false) }
        try await layoutWorkspaces(enabled: true)
        #expect(!ws.isGroupZoomed)
        #expect([first, second, editor, terminal].allSatisfy { !$0.isHiddenInCorner })
    }

    @Test func utilityWindowLeavesActiveGroupInPlaceAndCanToggleOff() async throws {
        let (ws, browsers, _, second, editor) = makeSplit()
        await run("group-zoom on")
        let dialog = TestWindow.new(id: 4, parent: ws.floatingWindowsContainer,
                                    rect: Rect(topLeftX: 250, topLeftY: 200, width: 220, height: 100))
        #expect(dialog.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(ws.zoomedGroupScope?.activeBranch === browsers)
        #expect(!dialog.isSuppressedByGroupZoom && !dialog.isHiddenInCorner)
        #expect(!second.isHiddenInCorner && editor.isHiddenInCorner)
        await run("group-zoom toggle")
        #expect(globalFocus.windowOrNil === dialog && !ws.isGroupZoomed)
        await run("group-zoom on", succeeds: false)
        await run("group-zoom on --window-id 3")
        #expect(globalFocus.windowOrNil === editor && ws.isGroupZoomed)
    }

    @Test func disappearingSiblingDoesNotZoomInsideTheSurvivingAccordion() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        config.enableNormalizationFlattenContainers = true
        await run("group-zoom")
        try await layoutWorkspaces(enabled: true)
        editor.unbindFromParent()
        ws.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(!ws.isGroupZoomed)
        #expect(ws.rootTilingContainer.children == [first, second])
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner)
        #expect(ws.rootTilingContainer.layout == .accordion)
    }

    @Test func closingFocusedWindowStaysInGroupThenAdvancesInLayoutOrder() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        let terminal = TestWindow.new(id: 4, parent: ws.rootTilingContainer)
        // Make terminal more recent than editor. The next group in layout order is still editor.
        #expect(terminal.focusWindow())
        await run("group-zoom on --window-id 2")
        second.closeAxWindow()
        ws.normalizeContainers()
        #expect(globalFocus.windowOrNil === first)
        first.closeAxWindow()
        ws.normalizeContainers()
        #expect(ws.isGroupZoomed && globalFocus.windowOrNil === editor)
        try await layoutWorkspaces(enabled: true)
        #expect(terminal.isHiddenInCorner && !editor.isHiddenInCorner)
        editor.closeAxWindow()
        ws.normalizeContainers()
        #expect(!ws.isGroupZoomed && globalFocus.windowOrNil === terminal)
    }

    @Test func backgroundWindowBindingCannotReplaceLastFocusedBrowser() async {
        let (ws, browsers, _, second, editor) = makeSplit()
        await run("group-zoom on")
        let background = TestWindow.new(id: 5, parent: browsers)
        #expect(ws.groupScope?.recentWindow(at: 0) === second)
        await run("focus-group next")
        #expect(globalFocus.windowOrNil === editor)
        await run("focus-group prev")
        #expect(globalFocus.windowOrNil === second)
        await run("focus --window-id 5")
        #expect(globalFocus.windowOrNil === background)
        await run("focus-group next")
        await run("focus-group prev")
        #expect(globalFocus.windowOrNil === background)
    }

    @Test func movingLastMemberToAnotherWorkspacePreservesOtherGroups() async throws {
        let (ws, _, _, _, editor) = makeSplit()
        let terminal = TestWindow.new(id: 4, parent: ws.rootTilingContainer)
        await run("group-zoom on --window-id 3")
        await run("move-node-to-workspace other")
        ws.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(ws.isGroupZoomed)
        #expect(globalFocus.windowOrNil?.windowId == terminal.windowId)
        #expect(editor.nodeWorkspace?.name == "other")
        #expect(editor.isHiddenInCorner)
        #expect(!editor.isSuppressedByGroupZoom)
        #expect(!terminal.isHiddenInCorner)
    }

    @Test func skipsWrappersAndDeadBranchesAcrossNormalization() async throws {
        let ws = globalFocus.workspace
        let wrapper = ws.rootTilingContainer
        let inner = TilingContainer.newVTiles(parent: wrapper, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: inner)
        let invisible = TestWindow.new(id: 2, parent: inner)
        let last = TestWindow.new(id: 3, parent: inner)
        invisible.lifeStatus = .invisible
        #expect(first.focusWindow())
        await run("group-zoom")
        #expect(ws.zoomedGroupScope?.container === inner)
        #expect(ws.groupScope?.branches == [first, last])
        config.enableNormalizationFlattenContainers = true
        ws.normalizeContainers()
        #expect(ws.zoomedGroupScope?.container === wrapper)
        await run("focus-group next")
        #expect(globalFocus.windowOrNil === last)
        last.lifeStatus = .dead
        ws.normalizeContainers()
        #expect(!ws.isGroupZoomed)
        last.lifeStatus = .alive
        ws.normalizeContainers()
        #expect(!ws.isGroupZoomed)
    }

    @Test func editsWithinProjectionPersistAndCrossGroupEditsRevealSplit() async throws {
        let (ws, browsers, first, second, editor) = makeSplit(.tiles, orientation: .h)
        try await ws.layoutWorkspace()
        await run("group-zoom on --window-id 1")
        try await ws.layoutWorkspace()
        await run("resize width +100")
        try await ws.layoutWorkspace()
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 580)
        #expect(ws.isGroupZoomed)
        #expect(first.getWeight(.h) == 348 && second.getWeight(.h) == 804)
        await run("swap right")
        #expect(ws.isGroupZoomed && browsers.children == [second, first])
        await run("swap right")
        #expect(!ws.isGroupZoomed)
        #expect(editor.parent === browsers && first.parent === ws.rootTilingContainer)
        await run("group-zoom")
        await run("layout --root vertical")
        #expect(!ws.isGroupZoomed)
    }

    @Test func mouseResizeScalesOnlyVisibleDividers() async throws {
        let (ws, browsers, first, second, editor) = makeSplit(.tiles, orientation: .h)
        defer { currentlyManipulatedWithMouseWindowId = nil }
        try await ws.layoutWorkspace()
        await run("group-zoom on --window-id 1")
        try await ws.layoutWorkspace()
        first.setAxFrame(nil, CGSize(width: 580, height: 1079))
        try await resizeWithMouse(first)
        #expect(first.getWeight(.h) == 348 && second.getWeight(.h) == 804)
        // The outer edge of the second tile has no visible divider with the parked editor.
        second.setAxFrame(nil, CGSize(width: 1500, height: 1079))
        try await resizeWithMouse(second)
        #expect(browsers.getWeight(.h) == 1152 && editor.getWeight(.h) == 768)
        #expect(ws.isGroupZoomed)
    }

    @Test func fullscreenAndZoomAreMutuallyExclusive() async throws {
        let (ws, _, _, second, editor) = makeSplit()
        await run("fullscreen on")
        #expect(second.isFullscreen)
        await run("group-zoom --window-id 3 on")
        #expect(ws.isGroupZoomed && !second.isFullscreen)
        await run("fullscreen on")
        try await layoutWorkspaces(enabled: true)
        #expect(!ws.isGroupZoomed && editor.isFullscreen)
        #expect(!second.isHiddenInCorner)
    }
}
