@testable import AppBundle
import AirframeProtocol
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TiledTabTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.persistentWorkspaces = ["C", "Z"]
        config.gaps = .zero
        config.singleWindowAspectRatio = nil
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        DeskActions.configure()
        _ = Workspace.get(byName: "C").focusWorkspace()
    }

    private func run(_ command: String, ok: Bool = true, location: SourceLocation = #_sourceLocation) async throws {
        let reply = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((reply.exitCode.rawValue == 0) == ok, "\(command)", sourceLocation: location)
        try await layoutWorkspaces(enabled: true)
    }

    private func frame(_ window: Window) -> CGRect? {
        window.lastAppliedLayoutPhysicalRect.map { CGRect(origin: $0.topLeftCorner.asCGPoint, size: $0.size) }
    }

    @Test func twoBrowsersBesideEditorToggleWithoutMovingTheEditorOrChangingRatios() async throws {
        defer { DeskActions.reset() }
        config.gaps = Gaps(inner: .init(vertical: 9, horizontal: 13), outer: .init(left: 7, bottom: 8, top: 11, right: 12))
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 970, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: stack, adaptiveWeight: 680)
        let b = TestWindow.new(id: 2, parent: stack, adaptiveWeight: 400)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 950)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let initial = [a, b, editor].map(frame)
        let weights = [a.getWeight(.v), b.getWeight(.v)]
        try await run("column tabs --window-id 1", ok: false)
        try await run("column tabs --window-id 2")
        let strip = try #require(stack.visibleTabs)
        #expect(workspace.scrollingViewport == nil && strip.selected === b)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !editor.isHiddenInCorner)
        #expect(frame(editor) == initial[2])
        #expect(frame(b)?.minY == initial[0]!.minY + 34 && frame(b)?.maxY == initial[1]?.maxY)
        #expect(strip.content.center.findWindowRecursively(in: root, virtual: false, fullscreenCoversAll: false) === b)
        #expect(strip.bar.center.findWindowRecursively(in: root, virtual: true, fullscreenCoversAll: true) == nil)
        let display = workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        #expect(!strip.select(a, in: workspace, display: display + 1))
        #expect(strip.select(a, in: workspace, display: display))
        try await layoutWorkspaces(enabled: true)
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner)
        #expect(!strip.select(b, in: workspace, display: display))
        try await run("focus right")
        #expect(globalFocus.windowOrNil === editor && frame(editor) == initial[2])
        try await run("focus left")
        #expect(globalFocus.windowOrNil === a)
        try await run("focus --boundaries-action wrap-around-the-workspace up")
        #expect(globalFocus.windowOrNil === b)
        try await run("focus --boundaries-action wrap-around-the-workspace down")
        #expect(globalFocus.windowOrNil === a)
        try await run("column tabs")
        #expect(stack.visibleTabs == nil && !a.isHiddenInCorner && !b.isHiddenInCorner)
        #expect([a, b, editor].map(frame) == initial)
        #expect([a.getWeight(.v), b.getWeight(.v)] == weights)
    }

    @Test func neighborJoinPopAndCloseReturnToAnOrdinaryTiledGroup() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await run("column tab-left")
        let group = try #require(a.parent as? TilingContainer)
        #expect(group.visibleTabs?.windows == [a, b] && group.visibleTabs?.selected === b)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
        try await run("column tab-left", ok: false)
        try await run("column pop-right")
        #expect(root.children == [a, b, c] && !a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("column tab-right")
        let next = try #require(c.parent as? TilingContainer)
        #expect(next.visibleTabs?.selected === b && c.isHiddenInCorner)
        b.closeAxWindow()
        workspace.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(root.children == [a, c] && !a.isHiddenInCorner && !c.isHiddenInCorner && !root.isTabbed)
        #expect(c.focusWindow())
        try await run("column tabs")
        #expect(root.visibleTabs?.selected === c)
        c.closeAxWindow()
        workspace.normalizeContainers()
        let replacement = TestWindow.new(id: 4, parent: root)
        try await layoutWorkspaces(enabled: true)
        #expect(!root.isTabbed && !a.isHiddenInCorner && !replacement.isHiddenInCorner)
    }

    @Test func wholeHorizontalGroupKeepsItsOrientationAcrossScrollingAndDisabling() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        #expect(a.focusWindow())
        try await run("column tabs")
        #expect(root.orientation == .h && root.visibleTabs?.selected === a && b.isHiddenInCorner)
        try await run("focus down")
        #expect(root.visibleTabs?.selected === b && a.isHiddenInCorner)
        try await run("desk mode scrolling --workspace C --columns 3")
        #expect(workspace.scrollingViewport?.columns.count == 1 && workspace.scrollingViewport?.tabs.first?.selected === b)
        try await run("desk mode tiling --workspace C")
        #expect(workspace.scrollingViewport == nil && root.visibleTabs?.selected === b && a.isHiddenInCorner)
        try await layoutWorkspaces(enabled: false)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && frame(a)?.width == 960 && frame(b)?.width == 960)
        try await layoutWorkspaces(enabled: true)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("column pop-left")
        #expect(root.children != [a, b] && workspace.rootTilingContainer.children == [b, a])
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner)
    }

    @Test func nestedTabsCoexistAndRejectComplexJoinsOrStaleClicks() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let left = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let top = TilingContainer.newHTiles(parent: left, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: top)
        let b = TestWindow.new(id: 2, parent: top)
        let bottom = TestWindow.new(id: 3, parent: left)
        let right = TilingContainer(parent: root, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST)
        let c = TestWindow.new(id: 4, parent: right)
        let d = TestWindow.new(id: 5, parent: right)
        #expect(a.focusWindow())
        try await run("column tabs")
        let strip = try #require(top.visibleTabs)
        #expect(strip.content.maxY == frame(bottom)?.minY && b.isHiddenInCorner)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === d)
        try await run("column tabs")
        try await run("column tab-left", ok: false)
        #expect(right.visibleTabs?.selected === d && c.isHiddenInCorner && top.visibleTabs?.selected === a)
        try await run("focus left")
        #expect(globalFocus.windowOrNil === a)
        let display = ws.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        try await run("center-focus on")
        #expect(!strip.select(b, in: ws, display: display) && bottom.isHiddenInCorner)
        try await run("center-focus off")
        #expect(b.isHiddenInCorner && c.isHiddenInCorner && !bottom.isHiddenInCorner)
        try await run("workspace Z")
        #expect(!strip.select(b, in: ws, display: display))
        try await run("workspace C")
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner && !d.isHiddenInCorner && c.isHiddenInCorner)
        try await run("column center", ok: false)
        try await run("column pin-right", ok: false)
    }

    @Test func unnormalizedTreeResizesTheOuterTileAndRestoresTheInnerSplit() async throws {
        defer { DeskActions.reset() }
        config.enableNormalizationFlattenContainers = false
        config.enableNormalizationOppositeOrientationForNestedContainers = false
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let editor = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await run("column tab-left")
        let group = try #require(a.parent as? TilingContainer)
        let width = try #require(frame(b)?.width)
        let weights = [a.getWeight(.v), b.getWeight(.v)]
        try await run("resize smart +100")
        #expect(frame(b)?.width == width + 100 && frame(b)?.maxX == frame(editor)?.minX)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner)
        #expect([a.getWeight(.v), b.getWeight(.v)] == weights)
        try await run("column tabs")
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && group.visibleTabs == nil)
        #expect(frame(a)?.maxY == frame(b)?.minY && frame(a)?.width == width + 100)
        try await run("column tabs")
        try await run("column pop-left")
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && !editor.isHiddenInCorner)
        #expect(frame(b)?.maxX == frame(a)?.minX && frame(a)?.maxX == frame(editor)?.minX)
    }

    @Test func optionDropJoinsTheTabsWithoutCoveringTheOtherTile() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let group = TilingContainer.newVTiles(parent: root, adaptiveWeight: 960, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let source = TestWindow.new(id: 3, parent: root)
        let editor = TestWindow.new(id: 4, parent: root)
        #expect(b.focusWindow())
        try await run("column tabs")
        let bounds = try #require(group.visibleTabs?.content)
        let origin = try #require(GroupDragOrigin(source))
        let drop = try #require(GroupDrop(origin, at: bounds.center))
        #expect(drop.preview.joinsTabs)
        #expect(drop.commit())
        try await layoutWorkspaces(enabled: true)
        let strip = try #require(group.visibleTabs)
        #expect(strip.windows.count == 3 && strip.selected === source)
        #expect(a.isHiddenInCorner && b.isHiddenInCorner && !source.isHiddenInCorner)
        #expect(!editor.isHiddenInCorner && frame(source)?.maxX == frame(editor)?.minX)
        #expect(!drop.commit())
    }

    @Test func companionHasOnlyTheActionsForTheVisibleFocusedTile() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let group = TilingContainer.newVTiles(parent: root, adaptiveWeight: 960, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let editor = TestWindow.new(id: 3, parent: root)
        let state = DesktopState()
        state.ready = true
        func snapshot() throws -> DesktopSnapshot {
            state.refresh()
            return try #require(state.deskPreview("Home", instance: state.instance))
        }
        #expect(b.focusWindow())
        try await run("column tabs")
        let first = try snapshot()
        let c = try #require(first.workspaces.first { $0.name == "C" })
        let controls = try #require(c.tiledTabs)
        #expect(controls.window == b.windowId.rawId && controls.tabbed && controls.canToggle)
        #expect(!controls.canJoinLeft && controls.canJoinRight && c.columnControls == nil)
        #expect(first.windows.filter(\.suppressedByZoom).map(\.id) == [a.windowId.rawId])
        try await run("group-zoom")
        #expect(try snapshot().workspaces.first { $0.name == "C" }?.tiledTabs == nil)
        try await run("group-zoom")
        try await run("center-focus on")
        #expect(try snapshot().workspaces.first { $0.name == "C" }?.tiledTabs == nil)
        try await run("center-focus off")
        try await run("focus right")
        let second = try snapshot()
        let plain = try #require(second.workspaces.first { $0.name == "C" }?.tiledTabs)
        #expect(plain.window == editor.windowId.rawId && !plain.tabbed && !plain.canToggle)
        #expect(plain.canJoinLeft && !plain.canJoinRight)
        try await run("column tabs --window-id 2", ok: false)
        #expect(!b.isHiddenInCorner && a.isHiddenInCorner && globalFocus.windowOrNil === editor)
    }

    @Test(arguments: [false, true])
    func horizontalMovesCarryBothTabsWhileHyperBracketsDetachOnlyOne(scrolling: Bool) async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let group = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1100, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group, adaptiveWeight: 700)
        let b = TestWindow.new(id: 2, parent: group, adaptiveWeight: 380)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 820)
        #expect(b.focusWindow())
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        try await run("column tabs")
        let start = [b, editor].map(frame)
        let weights = [a.getWeight(.v), b.getWeight(.v)]
        try await run("move right")
        #expect(root.children == [editor, group] && group.children == [a, b])
        #expect(group.visibleTabs?.selected === b && globalFocus.windowOrNil === b)
        #expect(frame(editor)?.minX == 0 && frame(b)?.maxX == 1920 && frame(b)?.width == start[0]?.width)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("move right")
        try await run("move --boundaries-action fail right", ok: false)
        try await run("column move right", ok: false)
        #expect(root.children == [editor, group] && group.children == [a, b])
        try await run("column move left --window-id 2")
        #expect(root.children == [group, editor] && group.visibleTabs?.selected === b)
        #expect([b, editor].map(frame) == start && weights == [a.getWeight(.v), b.getWeight(.v)])
        try await run("move --boundaries-action stop left")
        try await run("move left")
        #expect(root.children == [group, editor] && group.children == [a, b])
        try await run("column move right --window-id 1", ok: false)
        try await run("column move right --window-id 2")
        try await run("move left")
        #expect(root.children == [group, editor] && group.visibleTabs?.selected === b)

        let template = parseConfig(airframeConfigTemplate, json5: true)
        #expect(template.errors.isEmpty)
        let bindings = try #require(template.config.modes[mainModeId]?.bindings)
        func pop(_ bracket: String) async throws {
            let binding = try #require(bindings["alt-ctrl-cmd-shift-\(bracket)SquareBracket"])
            #expect(binding.modifiers == [.option, .control, .command, .shift])
            let result = await binding.commands.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue == 0)
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === b)
            #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && !editor.isHiddenInCorner)
        }
        try await pop("right")
        #expect(root.children == [a, b, editor])
        try await run("column tab-left")
        try await pop("left")
        #expect(root.children == [b, a, editor])
    }

    @Test func movingTabsPastASubtreeKeepsItsSplitAndOtherGroupsIntact() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let group = TilingContainer.newVTiles(parent: root, adaptiveWeight: 700, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let right = TilingContainer.newVTiles(parent: root, adaptiveWeight: 900, index: INDEX_BIND_LAST)
        let upper = TilingContainer.newHTiles(parent: right, adaptiveWeight: 400, index: INDEX_BIND_LAST)
        let c = TestWindow.new(id: 3, parent: upper)
        let d = TestWindow.new(id: 4, parent: upper)
        let lower = TestWindow.new(id: 5, parent: right)
        let last = TestWindow.new(id: 6, parent: root, adaptiveWeight: 320)
        #expect(a.focusWindow())
        try await run("column tabs")
        let menu = try #require(TiledTabActions(a)?.controls)
        #expect(!menu.canJoinRight && menu.canMoveRight == true && menu.canMoveLeft == false)
        try await run("move right")
        #expect(root.children == [right, group, last] && group.children == [a, b])
        #expect(right.children == [upper, lower] && upper.children == [c, d])
        #expect(group.visibleTabs?.selected === a && b.isHiddenInCorner)
        try await run("move right")
        #expect(root.children == [right, last, group])
        try await run("move left")
        try await run("move left")
        #expect(root.children == [group, right, last])
        #expect(c.focusWindow())
        try await run("column tabs")
        try await run("move left")
        #expect(root.children == [upper, group, lower, last])
        #expect(upper.children == [c, d] && upper.visibleTabs?.selected === c)
        #expect(group.visibleTabs?.selected === a && globalFocus.windowOrNil === c)
    }

    @Test func horizontalMoveNeverTearsATabOutOfASingleGroup() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        #expect(a.focusWindow())
        try await run("column tabs")
        try await run("move right")
        try await run("move left")
        try await run("column move right", ok: false)
        try await run("column move first", ok: false)
        #expect(root.children == [a, b] && root.visibleTabs?.selected === a)
        try await run("desk mode scrolling --workspace C")
        try await run("move right")
        try await run("move left")
        #expect(root.children == [a, b] && root.visibleTabs?.selected === a)
    }

    @Test(arguments: [false, true])
    func popThenJoinRestoresTheFormerPairInItsOriginalOrder(scrolling: Bool) async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        let editor = TestWindow.new(id: 3, parent: root)
        #expect(second.focusWindow())
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        try await run("column tab-left")
        try await run("column pop-left")
        #expect(root.children == [second, first, editor] && !root.isTabbed)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner)
        try await run("join-with right")
        let group = try #require(first.parent as? TilingContainer)
        let tabs = try #require(group.visibleTabs)
        #expect(tabs.windows == [first, second] && tabs.selected === second)
        #expect(first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner)
        try await run("column pop-right")
        #expect(first.focusWindow())
        try await run("join-with right")
        let reverse = try #require((first.parent as? TilingContainer)?.visibleTabs)
        #expect(reverse.windows == [first, second] && reverse.selected === first)
    }

    @Test(arguments: [false, true])
    func optionDragIntoAnotherSplitThenBackPreviewsAndRestoresTabs(scrolling: Bool) async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        let editor = TestWindow.new(id: 3, parent: root)
        #expect(second.focusWindow())
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        try await run("column tab-left")
        func drop(on target: Window) throws -> GroupDrop {
            let origin = try #require(GroupDragOrigin(second))
            let point = try #require(target.lastAppliedLayoutPhysicalRect?.center)
            return try #require(GroupDrop(origin, at: point))
        }
        let away = try drop(on: editor)
        #expect(!away.preview.joinsTabs && away.commit())
        try await layoutWorkspaces(enabled: true)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner)
        #expect(second.parent === editor.parent && first.parent === root)
        let back = try drop(on: first)
        #expect(back.preview.joinsTabs && back.preview.caption == "Join tabs")
        #expect(second.parent === editor.parent && !first.isHiddenInCorner)
        #expect(back.commit())
        try await layoutWorkspaces(enabled: true)
        let tabs = try #require((first.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [first, second] && tabs.selected === second)
        #expect(frame(second) == back.preview.slot && editor.parent === root)
        #expect(first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner)
        #expect(!back.commit())
        try await run("column tabs")
        let split = try drop(on: editor)
        #expect(split.commit())
        try await layoutWorkspaces(enabled: true)
        let again = try drop(on: first)
        #expect(!again.preview.joinsTabs && again.commit())
        try await layoutWorkspaces(enabled: true)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner)
    }

    @Test(arguments: [false, true])
    func joiningOutOfAPairAndBackKeepsTheSelectedTabAndOtherFocus(flatten: Bool) async throws {
        defer { DeskActions.reset() }
        config.enableNormalizationFlattenContainers = flatten
        let root = globalFocus.workspace.rootTilingContainer
        let group = TilingContainer.newVTiles(parent: root, adaptiveWeight: 900, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(a.focusWindow())
        try await run("column tabs")
        try await run("join-with right")
        #expect(a.parent === c.parent && a.parent !== b.parent)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
        try await run("join-with left")
        let strip = try #require((b.parent as? TilingContainer)?.visibleTabs)
        #expect(strip.windows == [a, b] && strip.selected === a)
        try await run("column pop-left")
        #expect(c.focusWindow())
        try await run("join-with right --window-id 1")
        #expect(globalFocus.windowOrNil === c && !c.isHiddenInCorner)
        #expect((b.parent as? TilingContainer)?.visibleTabs?.windows == [a, b])
    }

    @Test func draggingFromFullWidthTabsAndBackKeepsOrderAndMatchesThePreview() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        #expect(first.focusWindow())
        try await run("column tabs")
        let start = try #require(root.visibleTabs?.content.center)
        let origin = try #require(GroupDragOrigin(first))
        let detach = try #require(GroupDrop(origin, at: start + Point(x: 120, y: 0), from: start))
        #expect(detach.preview.createsGroup && detach.commit())
        try await layoutWorkspaces(enabled: true)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner)
        let back = try #require(GroupDragOrigin(first))
        let target = try #require(second.lastAppliedLayoutPhysicalRect?.center)
        let drop = try #require(GroupDrop(back, at: target))
        #expect(drop.preview.joinsTabs && drop.preview.index == 0 && drop.commit())
        try await layoutWorkspaces(enabled: true)
        #expect((first.parent as? TilingContainer)?.visibleTabs?.windows == [first, second])
        #expect(frame(first) == drop.preview.slot && second.isHiddenInCorner)
    }

    @Test func explicitStackClearsTabPreferenceAndAReusedIDDoesNotInheritTheOldSlot() async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        #expect(b.focusWindow())
        try await run("desk mode scrolling --workspace C --columns 3")
        try await run("column tab-left")
        try await run("column pop-right")
        try await run("column stack-left")
        try await run("column pop-right")
        try await run("join-with left")
        #expect((a.parent as? TilingContainer)?.visibleTabs == nil && !a.isHiddenInCorner && !b.isHiddenInCorner)
        #expect(a.focusWindow())
        try await run("column tabs")
        try await run("column pop-right")
        a.closeAxWindow()
        let replacement = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        #expect(replacement.focusWindow())
        try await run("join-with left")
        let tabs = try #require((b.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [b, replacement] && tabs.selected === replacement)
    }

    @Test(arguments: [false, true])
    func aDifferentWindowCanJoinTheRemainingTileFromAnOrdinarySplit(scrolling: Bool) async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        #expect(b.focusWindow())
        try await run("column tab-left")
        try await run("join-with right")
        #expect(b.parent === c.parent && !b.isHiddenInCorner && !c.isHiddenInCorner)
        #expect(c.focusWindow())
        try await run("join-with left")
        let pair = try #require((a.parent as? TilingContainer)?.visibleTabs)
        #expect(pair.windows == [a, c] && pair.selected === c)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
        #expect(b.focusWindow())
        try await run("join-with left")
        let three = try #require((a.parent as? TilingContainer)?.visibleTabs)
        #expect(three.windows == [a, c, b] && three.selected === b)
    }

    @Test(arguments: [false, true])
    func optionDragPreviewsANewTabOnlyOnTheSurvivingTile(scrolling: Bool) async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        #expect(b.focusWindow())
        try await run("column tab-left")
        try await run("column pop-left")
        let newcomer = TestWindow.new(id: 3, parent: globalFocus.workspace.rootTilingContainer)
        #expect(newcomer.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && !newcomer.isHiddenInCorner)
        let origin = try #require(GroupDragOrigin(newcomer))
        let ordinaryPoint = try #require(b.lastAppliedLayoutPhysicalRect?.center)
        let ordinary = try #require(GroupDrop(origin, at: ordinaryPoint))
        #expect(!ordinary.preview.joinsTabs)
        let dropPoint = try #require(a.lastAppliedLayoutPhysicalRect?.center)
        let drop = try #require(GroupDrop(origin, at: dropPoint))
        #expect(drop.preview.caption == "Join tabs" && drop.preview.index == 1)
        #expect(drop.commit())
        try await layoutWorkspaces(enabled: true)
        let tabs = try #require((a.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [a, newcomer] && tabs.selected === newcomer)
        #expect(frame(newcomer) == drop.preview.slot)
        #expect(!b.isHiddenInCorner)
    }

    @Test(arguments: [false, true])
    func movingAnotherTileOntoTheRemainingTabWorksWithOrWithoutFlattening(flatten: Bool) async throws {
        defer { DeskActions.reset() }
        config.enableNormalizationFlattenContainers = flatten
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await run("column tab-left")
        try await run("column pop-left")
        #expect(c.focusWindow())
        try await run("move left")
        let tabs = try #require((a.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [a, c] && tabs.selected === c && !b.isHiddenInCorner)
    }

    @Test(arguments: [false, true], [false, true])
    func sendingATabElsewhereLeavesThePreferenceAtHome(scrolling: Bool, anotherDesk: Bool) async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        if scrolling { try await run("desk mode scrolling --workspace C --columns 3") }
        #expect(b.focusWindow())
        try await run("column tab-left")
        try await run(anotherDesk ? "desk send Work" : "move-node-to-workspace Z")
        #expect(b.nodeWorkspace !== a.nodeWorkspace)
        #expect(c.focusWindow())
        try await run("join-with left")
        let tabs = try #require((a.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [a, c] && tabs.selected === c)
        try await run(anotherDesk ? "desk select Work" : "workspace Z")
        #expect(b.focusWindow())
        let d = TestWindow.new(id: 4, parent: globalFocus.workspace.rootTilingContainer)
        #expect(d.focusWindow())
        try await run("join-with left")
        #expect(b.parent === d.parent && !b.isHiddenInCorner && !d.isHiddenInCorner)
    }
}
