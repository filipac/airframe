@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct CenterFocusCommandTest {
    init() {
        setUpWorkspacesForTests()
        config.gaps = .zero
        config.accordionPadding = 5
    }

    private let panelFrame = Rect(topLeftX: 321, topLeftY: 165, width: 540, height: 330)

    private func run(_ command: String, succeeds: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((result.exitCode.rawValue == 0) == succeeds, "\(command)", sourceLocation: sourceLocation)
    }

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

    private func assertRect(_ actual: Rect?, _ expected: Rect, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(actual?.topLeftCorner == expected.topLeftCorner, sourceLocation: sourceLocation)
        #expect(actual?.size == expected.size, sourceLocation: sourceLocation)
    }

    @Test func bindingsModesAndTargetValidation() async {
        let parsed = parseConfig("""
        [mode.main.binding]
        alt-c = 'center-focus toggle'
        """)
        #expect(parsed.errors.isEmpty)
        for command in ["center-focus", "center-focus toggle", "center-focus --window-id 1 on", "center-focus off --window-id 2"] {
            #expect(parseCommand(command).cmdOrNil != nil, "\(command)")
        }
        for command in ["center-focus yes", "center-focus on off", "center-focus --window-id abc",
                        "center-focus --window-id 1 --window-id 2", "center-focus --workspace 1"] {
            #expect(parseCommand(command).errorOrNil != nil, "\(command)")
        }
        await run("center-focus off")
        await run("center-focus on", succeeds: false)
        await run("center-focus --window-id 999", succeeds: false)
        #expect(globalFocus.workspace.centerFocusedWindow == nil)
    }

    @Test func leafUsesPaddedDisplayWithoutAspectCapOrAncestorOffsets() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        let panel = TestWindow.new(id: 4, parent: ws.floatingWindowsContainer, rect: panelFrame)
        config.gaps = Gaps(inner: .init(vertical: 8, horizontal: 14), outer: .init(left: 20, bottom: 40, top: 60, right: 100))
        config.centerFocus.smallWidth = 1000
        config.singleWindowAspectRatio = .init(width: 1, height: 1)
        try await layoutWorkspaces(enabled: true)
        let original = try #require(second.lastAppliedLayoutPhysicalRect)
        let editorFrame = try #require(editor.lastAppliedLayoutPhysicalRect)
        await run("center-focus")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow === second)
        let expected = Rect(topLeftX: 380, topLeftY: 256, width: 1080, height: 588)
        assertRect(second.lastAppliedLayoutPhysicalRect, expected)
        assertRect(second.lastAppliedLayoutVirtualRect, expected)
        #expect(!second.isHiddenInCorner && !second.isSuppressedByCenterFocus)
        #expect([first, editor, panel].allSatisfy { $0.isHiddenInCorner && $0.isSuppressedByCenterFocus })
        assertRect(editor.preParkFrame, editorFrame)
        assertRect(panel.preParkFrame, panelFrame)
        let root = ws.rootTilingContainer
        #expect(expected.center.findWindowRecursively(in: root, virtual: false, fullscreenCoversAll: true) === second)
        let outside = Point(x: 1700, y: 120)
        #expect(outside.findWindowRecursively(in: root, virtual: false, fullscreenCoversAll: true) == nil)
        #expect(outside.findWindowRecursively(in: root, virtual: true, fullscreenCoversAll: true) == nil)
        await run("center-focus toggle")
        try await layoutWorkspaces(enabled: true)
        assertRect(second.lastAppliedLayoutPhysicalRect, original)
        #expect([first, second, editor, panel].allSatisfy { !$0.isHiddenInCorner && $0.preParkFrame == nil })
    }

    @Test func centeredSingletonIgnoresNormalNarrowAspect() async throws {
        let ws = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        config.singleWindowAspectRatio = .init(width: 1, height: 1)
        #expect(window.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let original = try #require(window.lastAppliedLayoutPhysicalRect)
        #expect(original.width == 1079)
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        assertRect(window.lastAppliedLayoutPhysicalRect, Rect(topLeftX: 96, topLeftY: 54, width: 1728, height: 972))
        await run("center-focus off")
        try await layoutWorkspaces(enabled: true)
        assertRect(window.lastAppliedLayoutPhysicalRect, original)
    }

    @Test func focusInsideAccordionAndBetweenGroupsPreservesGroupZoom() async throws {
        let (ws, browsers, first, second, editor) = makeSplit()
        await run("group-zoom on")
        try await layoutWorkspaces(enabled: true)
        let normalZoom = try #require(second.lastAppliedLayoutPhysicalRect)
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        #expect(first.isHiddenInCorner && !second.isHiddenInCorner && editor.isHiddenInCorner)
        await run("focus up")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow === first && !first.isHiddenInCorner && second.isHiddenInCorner)
        await run("focus-group next")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow === editor && !editor.isHiddenInCorner && first.isHiddenInCorner)
        assertRect(editor.lastAppliedLayoutPhysicalRect, centerFocusRect(for: ws.workspaceMonitorInfo))
        await run("focus-group prev")
        #expect(ws.centerFocusedWindow === first)
        await run("focus down")
        #expect(ws.centerFocusedWindow === second)
        await run("center-focus off")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.zoomedGroupScope?.activeBranch === browsers)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner && editor.isHiddenInCorner)
        assertRect(second.lastAppliedLayoutPhysicalRect, normalZoom)
        await run("group-zoom off")
        try await layoutWorkspaces(enabled: true)
        #expect(!editor.isHiddenInCorner && !ws.isGroupZoomed)
    }

    @Test func repeatedCenteringLeavesTreeAndWeightsUntouched() async throws {
        let (ws, browsers, first, second, editor) = makeSplit(.tiles, orientation: .h)
        try await layoutWorkspaces(enabled: true)
        let original = try #require(second.lastAppliedLayoutPhysicalRect)
        for _ in 0 ..< 100 {
            await run("center-focus on --window-id 1")
            try await layoutWorkspaces(enabled: true)
            await run("focus right")
            #expect(ws.centerFocusedWindow === second)
            try await layoutWorkspaces(enabled: true)
            await run("center-focus off")
            try await layoutWorkspaces(enabled: true)
        }
        #expect(ws.rootTilingContainer.children == [browsers, editor])
        #expect(browsers.children == [first, second])
        #expect(browsers.getWeight(.h) == 1152 && editor.getWeight(.h) == 768)
        #expect(first.getWeight(.h) == 288 && second.getWeight(.h) == 864)
        assertRect(second.lastAppliedLayoutPhysicalRect, original)
    }

    @Test func floatingPanelRestoresExactFrameAfterHandoffsAndIdempotentOn() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        let panel = TestWindow.new(id: 4, parent: ws.floatingWindowsContainer, rect: panelFrame)
        let expected = centerFocusRect(for: ws.workspaceMonitorInfo)
        await run("center-focus --window-id 4 on")
        try await layoutWorkspaces(enabled: true)
        #expect([first, second, editor].allSatisfy { $0.isHiddenInCorner })
        #expect(panel.isFloating && ws.centerFocusedWindow === panel)
        assertRect(try await panel.getAxRect(.nonCancellable), expected)
        await run("center-focus on")
        await run("focus --window-id 3")
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow === editor && !editor.isHiddenInCorner && panel.isHiddenInCorner)
        assertRect(panel.preParkFrame, panelFrame)
        await run("focus --window-id 4")
        try await layoutWorkspaces(enabled: true)
        #expect(!panel.isHiddenInCorner && ws.centerFocusedWindow === panel)
        assertRect(try await panel.getAxRect(.nonCancellable), expected)
        await run("center-focus off")
        try await layoutWorkspaces(enabled: true)
        #expect(panel.preCenterFocusFrame == nil && panel.lastAppliedLayoutPhysicalRect == nil)
        #expect(panel.parent === ws.floatingWindowsContainer)
        assertRect(try await panel.getAxRect(.nonCancellable), panelFrame)
    }

    @Test func alreadyParkedPanelKeepsPreParkFrameAndUnreadablePanelFailsSafely() async throws {
        let (ws, _, _, second, _) = makeSplit()
        let panel = TestWindow.new(id: 4, parent: ws.floatingWindowsContainer, rect: panelFrame)
        TestWindow.new(id: 5, parent: ws.floatingWindowsContainer)
        TestWindow.new(id: 6, parent: ws.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 0, height: 1))
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        panel.setAxFrame(Point(x: 1919, y: 1079), nil)
        try await layoutWorkspaces(enabled: true)
        assertRect(panel.preParkFrame, panelFrame)
        await run("center-focus on --window-id 5", succeeds: false)
        await run("center-focus on --window-id 6", succeeds: false)
        #expect(ws.centerFocusedWindow === second)
        await run("focus --window-id 4")
        try await layoutWorkspaces(enabled: true)
        assertRect(panel.preCenterFocusFrame, panelFrame)
        await run("center-focus off")
        try await layoutWorkspaces(enabled: true)
        assertRect(try await panel.getAxRect(.nonCancellable), panelFrame)
    }

    @Test func fullscreenAndExplicitZoomTakePrecedence() async throws {
        let (ws, _, _, second, editor) = makeSplit()
        await run("fullscreen on")
        #expect(second.isFullscreen)
        await run("center-focus on --window-id 3")
        #expect(!second.isFullscreen && ws.centerFocusedWindow === editor)
        await run("group-zoom on")
        #expect(ws.isGroupZoomed && ws.centerFocusedWindow == nil)
        await run("center-focus on")
        await run("fullscreen on")
        #expect(editor.isFullscreen && !ws.isGroupZoomed && ws.centerFocusedWindow == nil)
        try await layoutWorkspaces(enabled: true)
        #expect(!second.isHiddenInCorner)
    }

    @Test func workspaceSwitchAndDisableRestoreAllWindows() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        let other = Workspace.get(byName: "other")
        let panel = TestWindow.new(id: 4, parent: other.floatingWindowsContainer, rect: panelFrame)
        await run("group-zoom on")
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        #expect(panel.isHiddenInCorner)
        await run("center-focus on --window-id 4")
        try await layoutWorkspaces(enabled: true)
        #expect(other.centerFocusedWindow === panel && ws.centerFocusedWindow === second)
        #expect(!panel.isHiddenInCorner && [first, second, editor].allSatisfy { $0.isHiddenInCorner })
        assertRect(try await panel.getAxRect(.nonCancellable), centerFocusRect(for: other.workspaceMonitorInfo))
        #expect(ws.focusWorkspace())
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow === second && !second.isHiddenInCorner && panel.isHiddenInCorner)
        try await layoutWorkspaces(enabled: false)
        #expect(ws.centerFocusedWindow == nil && other.centerFocusedWindow == nil && !ws.isGroupZoomed)
        #expect([first, second, editor, panel].allSatisfy { !$0.isHiddenInCorner })
        assertRect(try await panel.getAxRect(.nonCancellable), panelFrame)
    }

    @Test func backgroundBindingCannotDisplaceCenteredLeafOnWorkspaceReturn() async throws {
        let (ws, _, _, second, _) = makeSplit()
        await run("center-focus on")
        await run("workspace other")
        let other = globalFocus.workspace
        let terminal = TestWindow.new(id: 4, parent: other.rootTilingContainer)
        #expect(terminal.focusWindow())
        let background = TestWindow.new(id: 5, parent: ws.rootTilingContainer)
        #expect(!terminal.isSuppressedByCenterFocus)
        #expect(ws.focusWorkspace())
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === second && ws.centerFocusedWindow === second)
        #expect(background.isHiddenInCorner && background.isSuppressedByCenterFocus)
        #expect(!second.isHiddenInCorner && other.centerFocusedWindow == nil)
    }

    @Test func invisibleTargetEndsProjectionAndCannotBeReactivatedUntilItReturns() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        second.lifeStatus = .invisible
        ws.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow == nil && !first.isHiddenInCorner && !editor.isHiddenInCorner)
        await run("center-focus on --window-id 2", succeeds: false)
        second.lifeStatus = .alive
        #expect(ws.centerFocusedWindow == nil)
        await run("center-focus on --window-id 2")
        #expect(ws.centerFocusedWindow === second)
    }

    @Test func closingOrMovingTargetCannotHideSurvivingWindows() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        second.closeAxWindow()
        ws.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow == nil && !first.isHiddenInCorner && !editor.isHiddenInCorner)
        await run("center-focus on --window-id 3")
        await run("move-node-to-workspace other")
        ws.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow == nil && !first.isHiddenInCorner)
        #expect(editor.nodeWorkspace?.name == "other" && editor.isHiddenInCorner)
    }

    @Test func disableDuringParkingCancelsTheOutgoingPass() async throws {
        let (ws, _, first, second, editor) = makeSplit()
        await run("center-focus on")
        first.onNextHide = { try await layoutWorkspaces(enabled: false) }
        try await layoutWorkspaces(enabled: true)
        #expect(ws.centerFocusedWindow == nil)
        #expect([first, second, editor].allSatisfy { !$0.isHiddenInCorner })
    }
}
