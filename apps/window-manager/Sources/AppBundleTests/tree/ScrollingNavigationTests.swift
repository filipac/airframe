@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ScrollingNavigationTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.gaps = .zero
        config.singleWindowAspectRatio = nil
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        config.desks.screenModes["Home"] = .init(workspaces: ["C": .scrolling])
        DeskActions.configure()
        _ = Workspace.get(byName: "C").focusWorkspace()
    }

    @Test func panRevealsNextHiddenColumnAndReturnsToLastMemberOfStack() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let stack = TilingContainer(parent: root, adaptiveWeight: 960, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: stack)
        let browser = TestWindow.new(id: 2, parent: stack)
        let editor = TestWindow.new(id: 3, parent: root)
        let terminal = TestWindow.new(id: 4, parent: root)
        #expect(browser.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let start = try #require(workspace.scrollingViewport)
        let state = try #require(start.indicator)
        #expect(state.first == 0 && state.visible == 2 && state.total == 3 && state.focused == 0)
        #expect(start.destination(.step(-1)) == nil && start.destination(.select(9)) == nil)
        #expect(start.destination(.step(1)) === terminal)
        #expect(workspace.navigateScrolling(.step(1), from: state, target: terminal.windowId))
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === terminal && first.isHiddenInCorner && browser.isHiddenInCorner)
        let end = try #require(workspace.scrollingViewport)
        let range = try #require(end.indicator)
        #expect(range.first == 1 && range.focused == 2 && end.destination(.step(-1)) === browser)
        #expect(!workspace.navigateScrolling(.step(1), from: state, target: terminal.windowId))
        #expect(!workspace.navigateScrolling(.select(0), from: range, target: first.windowId))
        #expect(workspace.navigateScrolling(.select(1), from: range, target: editor.windowId))
        try await layoutWorkspaces(enabled: true)
        let middle = try #require(workspace.scrollingViewport?.indicator)
        #expect(middle.first == 1 && middle.focused == 1)
        #expect(workspace.navigateScrolling(.step(-1), from: middle, target: browser.windowId))
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === browser && !first.isHiddenInCorner && terminal.isHiddenInCorner)
    }

    @Test func staleActionsCannotStealFocusFromAnotherWorkspaceOrProjection() async throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let root = c.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        let last = TestWindow.new(id: 3, parent: root)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let state = try #require(c.scrollingViewport?.indicator)
        func step() -> Bool { c.navigateScrolling(.step(1), from: state, target: last.windowId) }
        c.centerFocusTarget = first
        #expect(!step())
        c.centerFocusTarget = nil
        c.zoomedGroupContainer = root
        #expect(!step())
        c.zoomedGroupContainer = nil
        first.isFullscreen = true
        #expect(!step())
        first.isFullscreen = false
        #expect(Workspace.get(byName: "Z").focusWorkspace())
        #expect(!step())
        #expect(globalFocus.workspace.name == "Z")
    }

    @Test func shrinkingWithTheMouseRevealsAWholeNeighborAtTheExactThreshold() async throws {
        defer {
            currentlyManipulatedWithMouseWindowId = nil
            DeskActions.reset()
        }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(DeskActions.setScreenMode(.scrolling, display: nil, workspace: "C", columns: 3))
        a.scrollingFraction = 641 / 1920
        b.scrollingFraction = 1 / 3
        c.scrollingFraction = 1 / 3
        #expect(a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(c.isHiddenInCorner && workspace.scrollingViewport?.visibleCount == 2)
        let height = try #require(a.lastAppliedLayoutPhysicalRect?.height)
        a.setAxFrame(nil, CGSize(width: 640, height: height))
        try await resizeWithMouse(a)
        currentlyManipulatedWithMouseWindowId = nil
        try await layoutWorkspaces(enabled: true)
        #expect(!c.isHiddenInCorner && workspace.scrollingViewport?.visibleCount == 3)
        #expect(c.lastAppliedLayoutPhysicalRect?.maxX == 1920 && c.lastAppliedLayoutPhysicalRect?.width == 640)
        #expect(workspace.scrollingViewport?.indicator == nil)
        #expect(globalFocus.windowOrNil === a)
    }

    private func run(_ command: String, ok: Bool = true, location: SourceLocation = #_sourceLocation) async throws {
        let reply = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((reply.exitCode.rawValue == 0) == ok, "\(command)", sourceLocation: location)
        try await layoutWorkspaces(enabled: true)
    }

    @Test func ordinaryResizesMakePartialNeighborsClickableAndFollowTheLastWindow() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let left = TestWindow.new(id: 1, parent: root)
        let middle = TestWindow.new(id: 2, parent: root)
        let right = TestWindow.new(id: 3, parent: root)
        #expect(left.focusWindow())
        try await run("resize width 660")
        let start = try #require(workspace.scrollingViewport)
        let bar = try #require(start.indicator)
        #expect(!start.geometry.centered && start.geometry.range == 0..<2)
        let next = try #require(start.geometry.edges.first)
        #expect(!next.isLeft && next.index == 2 && next.frame.width == 300)
        #expect(start.destination(.select(next.index)) === right)
        #expect(workspace.navigateScrolling(.select(next.index), from: bar, target: right.windowId))
        try await run("resize width 740")
        let end = try #require(workspace.scrollingViewport)
        let previous = try #require(end.geometry.edges.first)
        #expect(previous.index == 0 && previous.isLeft && previous.frame.width == 220)
        #expect(end.destination(.select(previous.index)) === left)
        #expect(left.isHiddenInCorner && !middle.isHiddenInCorner && !right.isHiddenInCorner)
        #expect(right.lastAppliedLayoutPhysicalRect?.maxX == 1920)
        #expect(middle.lastAppliedLayoutPhysicalRect?.minX == 220)
        // A maximum of two must still win when three narrow columns fit.
        try await run("resize width 384")
        #expect(workspace.scrollingViewport?.visibleCount == 2 && left.isHiddenInCorner)
        try await run("desk mode scrolling --workspace C --columns 3")
        try await run("resize width 741")
        #expect(workspace.scrollingViewport?.geometry.edges.first?.isLeft == true)
        try await run("resize width 640")
        #expect(workspace.scrollingViewport?.geometry.edges.isEmpty == true && !left.isHiddenInCorner)
    }

    @Test func centerFollowsFocusAndEdgesNavigateToTheWholeStack() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let stack = TilingContainer(parent: root, adaptiveWeight: 777, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: stack)
        let b = TestWindow.new(id: 2, parent: stack)
        let editor = TestWindow.new(id: 3, parent: root)
        let terminal = TestWindow.new(id: 4, parent: root)
        #expect(b.focusWindow())
        #expect(editor.focusWindow())
        try await run("column center --window-id 3")
        let view = try #require(workspace.scrollingViewport)
        #expect(view.visibleCount == 1 && view.firstIndex == 1 && view.geometry.centered)
        #expect(editor.lastAppliedLayoutPhysicalRect?.minX == 480)
        #expect(editor.lastAppliedLayoutPhysicalRect?.width == 960)
        #expect(a.isHiddenInCorner && b.isHiddenInCorner && !editor.isHiddenInCorner && terminal.isHiddenInCorner)
        #expect(view.geometry.edges.map(\.index) == [0, 2])
        #expect(view.geometry.edges.map(\.frame.width) == [480, 480])
        #expect(view.geometry.edges.map(\.frame.minX) == [0, 1440])
        let state = try #require(view.indicator)
        #expect(!workspace.navigateScrolling(.select(0), from: state, target: a.windowId))
        #expect(workspace.navigateScrolling(.select(0), from: state, target: b.windowId))
        try await layoutWorkspaces(enabled: true)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && editor.isHiddenInCorner)
        #expect(a.lastAppliedLayoutPhysicalRect?.minX == 480 && b.lastAppliedLayoutPhysicalRect?.minX == 480)
        #expect(workspace.scrollingViewport?.geometry.edges.map(\.index) == [1])
        #expect(globalFocus.windowOrNil === b)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === editor && editor.lastAppliedLayoutPhysicalRect?.minX == 480)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === terminal && terminal.lastAppliedLayoutPhysicalRect?.minX == 480)
        try await run("column center")
        #expect(!workspace.scrollingCentered && workspace.scrollingViewport?.visibleCount == 2)
        #expect(terminal.lastAppliedLayoutPhysicalRect?.maxX == 1920 && editor.lastAppliedLayoutPhysicalRect?.minX == 0)
    }

    @Test func widthCommandsRestoreManualSizeAndNeverSplitAStack() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let stack = TilingContainer(parent: root, adaptiveWeight: 729, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: stack)
        let b = TestWindow.new(id: 2, parent: stack)
        let other = TestWindow.new(id: 3, parent: root)
        #expect(a.focusWindow())
        try await run("resize width 711")
        let previous = stack.getWeight(.h)
        try await run("column full-width")
        #expect(workspace.scrollingFullWidthColumn === stack)
        #expect(a.lastAppliedLayoutPhysicalRect?.width == 1920 && b.lastAppliedLayoutPhysicalRect?.width == 1920)
        #expect(other.isHiddenInCorner && !a.isFullscreen && !workspace.isGroupZoomed)
        #expect(b.focusWindow())
        try await run("column full-width")
        #expect(a.lastAppliedLayoutPhysicalRect?.width == 711 && b.lastAppliedLayoutPhysicalRect?.width == 711)
        #expect(!other.isHiddenInCorner && workspace.scrollingFullWidthColumn == nil)
        for width in [960, 1280, 1440, 480, 640] {
            try await run("column cycle-width")
            #expect(a.lastAppliedLayoutPhysicalRect?.width == CGFloat(width))
        }
        try await run("column reset-width")
        #expect(stack.scrollingFraction == nil && a.lastAppliedLayoutPhysicalRect?.width == 960)
        try await run("column full-width")
        try await run("resize width 801")
        #expect(workspace.scrollingFullWidthColumn == nil && a.lastAppliedLayoutPhysicalRect?.width == 801)
        #expect(stack.getWeight(.h) == previous && a.parent === stack && b.parent === stack)
    }

    @Test func commandsRejectUnfocusedWindowsTilingAndOtherProjections() async throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: c.rootTilingContainer)
        TestWindow.new(id: 2, parent: c.rootTilingContainer)
        #expect(a.focusWindow())
        try await run("column full-width --window-id 2", ok: false)
        try await run("column center --window-id 666", ok: false)
        #expect(!c.scrollingCentered && c.scrollingFullWidthColumn == nil)
        try await run("group-zoom on")
        try await run("column center", ok: false)
        try await run("group-zoom off")
        try await run("center-focus on")
        try await run("column cycle-width", ok: false)
        try await run("center-focus off")
        try await run("desk mode tiling --workspace C")
        try await run("column full-width", ok: false)
        #expect(!c.scrollingCentered && c.scrollingFullWidthColumn == nil)
    }

    @Test func movingAWorkspaceCarriesTheFullWidthColumnAndKeepsLocalCentering() async throws {
        defer { DeskActions.reset() }
        let source = globalFocus.workspace
        let destination = Workspace.get(byName: "Z")
        config.persistentWorkspaces = ["C", "Z"]
        let first = TestWindow.new(id: 1, parent: source.rootTilingContainer)
        TestWindow.new(id: 2, parent: source.rootTilingContainer)
        #expect(first.focusWindow())
        try await run("desk mode scrolling --workspace Z --columns 3")
        try await run("column center")
        try await run("column full-width")
        try await run("move-workspace Z")
        #expect(destination.scrollingFullWidthColumn === first && source.scrollingFullWidthColumn == nil)
        #expect(source.scrollingCentered && !destination.scrollingCentered && destination.scrollingCapacity == 3)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 1920)
        try await run("move-workspace C")
        #expect(source.scrollingFullWidthColumn === first && destination.scrollingFullWidthColumn == nil)
        try await run("column full-width")
        #expect(first.lastAppliedLayoutPhysicalRect?.minX == 480 && first.lastAppliedLayoutPhysicalRect?.width == 960)
    }

    @Test func hyperArrowsPinSwitchSidesAndReleaseTheFocusedColumn() async throws {
        defer { DeskActions.reset() }
        let template = parseConfig(airframeConfigTemplate, json5: true)
        #expect(template.errors.isEmpty)
        let bindings = try #require(template.config.modes[mainModeId]?.bindings)
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)

        func press(_ direction: String) async throws {
            let binding = try #require(bindings["alt-ctrl-cmd-shift-\(direction)"])
            #expect(binding.modifiers == [.option, .control, .command, .shift])
            let result = await binding.commands.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue == 0)
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === b)
            #expect(root.children == [a, b, c])
        }

        try await press("left")
        #expect(workspace.scrollingPin?.edge == .left && b.lastAppliedLayoutPhysicalRect?.minX == 0)
        try await press("right")
        #expect(workspace.scrollingPin?.edge == .right && b.lastAppliedLayoutPhysicalRect?.maxX == 1920)
        try await press("right")
        #expect(workspace.scrollingPin == nil)
        try await press("left")
        try await press("left")
        #expect(workspace.scrollingPin == nil)
    }

    @Test func pinStaysAtAnEdgeWithoutReorderingOrLosingTheOriginalWidth() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await run("resize width 720")
        try await run("column pin-left")
        #expect(workspace.scrollingViewport?.columns == [a, c])
        #expect(b.lastAppliedLayoutPhysicalRect?.minX == 0 && b.lastAppliedLayoutPhysicalRect?.width == 720)
        try await run("column full-width", ok: false)
        try await run("move right", ok: false)
        try await run("resize width 640")
        #expect(b.lastAppliedLayoutPhysicalRect?.width == 640 && b.scrollingFraction == 0.375)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === a && a.lastAppliedLayoutPhysicalRect?.minX == 640)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === c && a.isHiddenInCorner)
        #expect(c.lastAppliedLayoutPhysicalRect?.minX == 640 && c.lastAppliedLayoutPhysicalRect?.maxX == 1920)
        #expect(!b.isHiddenInCorner && b.lastAppliedLayoutPhysicalRect?.minX == 0)
        try await run("focus-group next")
        #expect(globalFocus.windowOrNil === b && !c.isHiddenInCorner)
        try await run("column pin-right")
        #expect(b.lastAppliedLayoutPhysicalRect?.maxX == 1920 && b.lastAppliedLayoutPhysicalRect?.width == 640)
        try await run("focus left")
        #expect(globalFocus.windowOrNil === c)
        try await run("column unpin")
        #expect(workspace.scrollingViewport?.pin == nil && root.children == [a, b, c])
        #expect(b.scrollingFraction == 0.375 && b.lastAppliedLayoutPhysicalRect?.width == 720)
        try await run("column pin-right")
        try await run("column pin-right")
        #expect(workspace.scrollingPin == nil)
        try await run("column pin-right")
        try await run("desk mode scrolling --workspace C --columns 1")
        #expect(workspace.scrollingPin == nil && c.lastAppliedLayoutPhysicalRect?.width == 1920)
        try await run("column pin-left", ok: false)
    }

    @Test func pinCoversEveryStackMemberAndUsesOnlyOneSlot() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 800, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: stack)
        let b = TestWindow.new(id: 2, parent: stack)
        #expect(a.focusWindow())
        try await run("column pin-left", ok: false)
        let c = TestWindow.new(id: 3, parent: root)
        let d = TestWindow.new(id: 4, parent: root)
        try await run("column pin-right")
        // A newly created window can already be the most recent on the strip.
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(a.focusWindow())
        try await run("focus down")
        #expect(globalFocus.windowOrNil === b)
        #expect(!a.isHiddenInCorner && a.lastAppliedLayoutPhysicalRect?.maxX == 1920)
        #expect(!b.isHiddenInCorner && b.lastAppliedLayoutPhysicalRect?.maxX == 1920)
        try await run("focus left")
        #expect(globalFocus.windowOrNil === c && d.isHiddenInCorner)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === d && c.isHiddenInCorner && !a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === b)
        try await run("column unpin")
        #expect(root.children == [stack, c, d])
    }

    @Test func wrappingFocusTraversesEveryMovingColumnOnBothSidesOfAPin() async throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let pin = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        let d = TestWindow.new(id: 4, parent: root)
        for side in ["left", "right"] {
            #expect(pin.focusWindow())
            try await run("column pin-\(side)")
            let order = side == "left" ? [pin, a, c, d] : [a, c, d, pin]
            for capacity in [2, 3] {
                try await run("desk mode scrolling --workspace C --columns \(capacity)")
                let fixed = pin.lastAppliedLayoutPhysicalRect
                for direction in ["right", "left"] {
                    let step = direction == "right" ? 1 : -1
                    let start = direction == "right" ? d : a
                    #expect(start.focusWindow())
                    try await layoutWorkspaces(enabled: true)
                    let origin = try #require(order.firstIndex(of: start))
                    for i in 1...8 {
                        let target = order[(origin + step * i + 8) % order.count]
                        try await run("focus --boundaries-action wrap-around-the-workspace \(direction)")
                        #expect(globalFocus.windowOrNil === target)
                        #expect(!target.isHiddenInCorner && !pin.isHiddenInCorner)
                        #expect(pin.lastAppliedLayoutPhysicalRect?.minX == fixed?.minX)
                        #expect(pin.lastAppliedLayoutPhysicalRect?.width == fixed?.width)
                    }
                }
            }
        }
    }

    @Test func wheelCyclesThroughVisibleAndParkedColumnsAndIgnoresAStaleDisplay() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        #expect(a.focusWindow())
        let single = try #require(ws.scrollingViewport)
        #expect(ScrollingWheelInput.Target(ws, single) == nil)
        let b = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        let c = TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        #expect(b.focusWindow() && a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let viewport = try #require(ws.scrollingViewport)
        let target = try #require(ScrollingWheelInput.Target(ws, viewport))
        for window in [b, c, a] {
            #expect(target.navigate(1))
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === window && !window.isHiddenInCorner)
        }
        try await run("column pin-right")
        #expect(target.navigate(-1) && globalFocus.windowOrNil === c)
        try await layoutWorkspaces(enabled: true)
        #expect(target.navigate(-1) && globalFocus.windowOrNil === b)
        config.desks.optionScroll = false
        #expect(ws.scrollingViewport?.controls(in: ws, focused: b).style?.wrapOptionScroll == nil)
        #expect(!target.navigate(1))
        config.desks.optionScroll = true
        #expect(Workspace.get(byName: "X").focusWorkspace())
        #expect(!target.navigate(1))
        #expect(globalFocus.workspace.name == "X")
    }

    @Test func optionWheelStopsAtBothEndsAndReversesWithoutChangingKeyboardWrap() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let first = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let middle = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        let last = TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let view = try #require(ws.scrollingViewport)
        let target = try #require(ScrollingWheelInput.Target(ws, view))
        #expect(view.controls(in: ws, focused: first).style?.wrapOptionScroll == true)
        try await run("column wrap-option-scroll --window-id 2", ok: false)
        #expect(ws.wrapOptionScroll)
        try await run("column wrap-option-scroll --window-id 1")
        #expect(view.controls(in: ws, focused: first).style?.wrapOptionScroll == false)
        #expect(!target.navigate(-1) && globalFocus.windowOrNil === first)
        for window in [middle, last] {
            #expect(target.navigate(1))
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === window && !window.isHiddenInCorner)
        }
        for _ in 0..<3 { #expect(!target.navigate(1)) }
        #expect(globalFocus.windowOrNil === last)
        #expect(target.navigate(-1) && globalFocus.windowOrNil === middle)
        try await layoutWorkspaces(enabled: true)
        #expect(target.navigate(-1) && globalFocus.windowOrNil === first)
        try await layoutWorkspaces(enabled: true)
        #expect(!target.navigate(-1))
        try await run("focus --boundaries-action wrap-around-the-workspace left")
        #expect(globalFocus.windowOrNil === last)
        try await run("column reset-options")
        #expect(target.navigate(1) && globalFocus.windowOrNil === first)
    }

    @Test(arguments: ["left", "right"])
    func boundedOptionWheelHonorsBothPinPolicies(side: String) async throws {
        defer { DeskActions.reset() }
        config.desks.scrolling.wrapOptionScroll = false
        let ws = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let pin = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        let b = TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        #expect(pin.focusWindow())
        try await run("column pin-\(side)")
        let view = try #require(ws.scrollingViewport)
        let target = try #require(ScrollingWheelInput.Target(ws, view))
        let step = side == "left" ? -1 : 1
        let near = side == "left" ? a : b
        let far = side == "left" ? b : a
        #expect(far.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(!target.navigate(-step))
        #expect(target.navigate(step) && globalFocus.windowOrNil === near)
        try await layoutWorkspaces(enabled: true)
        #expect(target.navigate(step) && globalFocus.windowOrNil === pin)
        try await layoutWorkspaces(enabled: true)
        #expect(!target.navigate(step) && globalFocus.windowOrNil === pin)
        #expect(target.navigate(-step) && globalFocus.windowOrNil === near)
        try await run("column focus-pinned skip")
        #expect(!target.navigate(step) && globalFocus.windowOrNil === near)
        #expect(target.navigate(-step) && globalFocus.windowOrNil === far)
        try await layoutWorkspaces(enabled: true)
        #expect(!target.navigate(-step) && globalFocus.windowOrNil === far)
        try await run("column wrap-option-scroll")
        #expect(target.navigate(-step) && globalFocus.windowOrNil === near)
    }

    @Test func skipPinWrapsOnlyMovingColumnsAndClickingThePinReturnsToTheLastOne() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let pin = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        let c = TestWindow.new(id: 3, parent: ws.rootTilingContainer)
        for side in ["left", "right"] {
            #expect(pin.focusWindow())
            try await run("column pin-\(side)")
            try await run("column focus-pinned skip --window-id 1", ok: false)
            #expect(ws.focusPinned)
            try await run("column focus-pinned skip --window-id 2")
            #expect(!ws.focusPinned && pin.isHiddenInCorner == false)
            #expect(a.focusWindow())
            try await layoutWorkspaces(enabled: true)
            let fixed = pin.lastAppliedLayoutPhysicalRect
            for direction in ["right", "left"] {
                let step = direction == "right" ? 1 : -1
                for expected in [c, a, c] {
                    let view = try #require(ws.scrollingViewport)
                    #expect(view.optionScrollDestination(from: globalFocus.windowOrNil, step: step) === expected)
                    try await run("focus --boundaries-action wrap-around-the-workspace \(direction)")
                    #expect(globalFocus.windowOrNil === expected)
                    #expect(!expected.isHiddenInCorner && !pin.isHiddenInCorner && pin.lastAppliedLayoutPhysicalRect?.minX == fixed?.minX)
                }
                #expect(pin.focusWindow())
                try await layoutWorkspaces(enabled: true)
                #expect(ws.scrollingViewport?.optionScrollDestination(from: pin, step: step) === c)
                try await run("focus --boundaries-action wrap-around-the-workspace \(direction)")
                #expect(globalFocus.windowOrNil === c)
                #expect(a.focusWindow())
                try await layoutWorkspaces(enabled: true)
            }
            try await run("column focus-pinned include")
            #expect(ws.focusPinned && ws.pinFocusOverride == true)
            try await run("focus --boundaries-action wrap-around-the-workspace left")
            #expect(globalFocus.windowOrNil === pin)
            try await run("column focus-pinned config")
            #expect(ws.focusPinned && ws.pinFocusOverride == nil)
        }
    }

    @Test func tabbedStackKeepsWeightsAndItsLastSelectionAsColumnsMove() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 960, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let c = TestWindow.new(id: 3, parent: root)
        a.setWeight(.v, 700)
        b.setWeight(.v, 300)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let original = a.lastAppliedLayoutPhysicalRect
        try await run("column tabs")
        let tabs = try #require(ws.scrollingViewport?.tabs.first)
        #expect(tabs.selected === b && tabs.windows == [a, b])
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
        #expect(tabs.content.minY == tabs.bar.minY + 34 && b.lastAppliedLayoutPhysicalRect?.height == tabs.content.height)
        let display = ws.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        #expect(!tabs.select(c, in: ws, display: display))
        #expect(!tabs.select(a, in: ws, display: display + 1))
        #expect(tabs.select(a, in: ws, display: display))
        try await layoutWorkspaces(enabled: true)
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner)
        try await run("column move last")
        #expect(root.children == [c, group] && globalFocus.windowOrNil === a)
        try await run("column focus first")
        #expect(globalFocus.windowOrNil === c)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === a)
        try await run("focus --boundaries-action wrap-around-the-workspace up")
        #expect(globalFocus.windowOrNil === b)
        try await run("column move 1")
        try await run("column tabs")
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner && a.lastAppliedLayoutPhysicalRect?.height == original?.height)
        #expect(!tabs.select(a, in: ws, display: display))
        try await run("column balance")
        #expect(a.getWeight(.v) == b.getWeight(.v))
    }

    @Test func tabJoinAndPopWorkWhenTheLastTwoColumnsNormalizeIntoOne() async throws {
        config.enableNormalizationFlattenContainers = true
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: ws.rootTilingContainer)
        let b = TestWindow.new(id: 2, parent: ws.rootTilingContainer)
        #expect(b.focusWindow())
        try await run("column tab-left")
        let view = try #require(ws.scrollingViewport)
        #expect(view.tabs.count == 1 && view.tabs.first?.selected === b)
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("focus up")
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner && globalFocus.windowOrNil === a)
        try await run("column pop-left")
        #expect(ws.scrollingViewport?.columns == [a, b] && ws.scrollingViewport?.tabs.isEmpty == true)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("column stack-right")
        #expect(ws.scrollingViewport?.tabs.isEmpty == true)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner)
        try await run("column tabs")
        #expect(!a.isHiddenInCorner && b.isHiddenInCorner)
        try await run("column pop-right")
        #expect(ws.scrollingViewport?.columns == [b, a] && b.isHiddenInCorner == false)
    }

    @Test func draggingFromAParkedTabMovesItsWholeColumnAroundThePin() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 720, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let pin = TestWindow.new(id: 3, parent: root)
        let c = TestWindow.new(id: 4, parent: root)
        let d = TestWindow.new(id: 5, parent: root)
        #expect(b.focusWindow())
        try await run("column tabs")
        #expect(pin.focusWindow())
        try await run("column pin-right")
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let state = try #require(ws.scrollingViewport?.indicator)
        #expect(state.first == 1 && state.visible == 1 && state.total == 3 && b.isHiddenInCorner)
        let move = ScrollingIndicatorAction.reorder(from: 0, to: 2)
        #expect(!ws.navigateScrolling(move, from: state, target: a.windowId))
        #expect(ws.navigateScrolling(move, from: state, target: b.windowId))
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === b && !b.isHiddenInCorner && !pin.isHiddenInCorner)
        #expect(root.children == [c, pin, d, group] && group.children == [a, b])
        #expect(ws.scrollingViewport?.tabs.first?.selected === b)
        #expect(!ws.navigateScrolling(move, from: state, target: b.windowId))
        let reverse = try #require(ws.scrollingViewport?.indicator)
        #expect(ws.navigateScrolling(.reorder(from: 2, to: 0), from: reverse, target: b.windowId))
        try await run("column unpin")
        #expect(root.children == [group, pin, c, d])
    }

    @Test func dragRejectsAClosedMemberAndAWorkspaceChangeEvenAtTheSameIndex() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 500, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: group)
        let b = TestWindow.new(id: 2, parent: group)
        let c = TestWindow.new(id: 3, parent: root)
        let d = TestWindow.new(id: 4, parent: root)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let state = try #require(ws.scrollingViewport?.indicator)
        let move = ScrollingIndicatorAction.reorder(from: 1, to: 0)
        a.closeAxWindow()
        TestWindow.new(id: 5, parent: group)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(ws.scrollingViewport?.indicator?.stacks != state.stacks)
        #expect(!ws.navigateScrolling(move, from: state, target: c.windowId))
        #expect(root.children == [group, c, d] && globalFocus.windowOrNil === b)
        let current = try #require(ws.scrollingViewport?.indicator)
        #expect(Workspace.get(byName: "Z").focusWorkspace())
        #expect(!ws.navigateScrolling(move, from: current, target: c.windowId))
        #expect(globalFocus.workspace.name == "Z")
    }

    @Test func optionalFixedWidthsAndIconsDoNotChangeTheDefaultMaximum() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        #expect(a.focusWindow())
        try await run("desk mode scrolling --workspace C --columns 3")
        #expect(ws.scrollingViewport?.geometry.widths == [960, 960] && ws.scrollingViewport?.indicator == nil)
        try await run("column fixed-widths")
        try await run("column icons")
        #expect(ws.scrollingViewport?.geometry.widths == [640, 640])
        #expect(ws.scrollingViewport?.indicator?.icons == true)
        try await run("column focus-border")
        try await run("column dim-inactive")
        try await run("column focus-pinned skip")
        #expect(ws.showFocusBorder && ws.dimPercent == 22 && !ws.focusPinned)
        #expect(ScrollingDimmer.inactiveTiles(ws, focused: a) == [b])
        try await run("column reset-options")
        #expect(ws.scrollingViewport?.geometry.widths == [960, 960])
        #expect(!ws.showColumnIcons && !ws.showFocusBorder && ws.scrollingOverrides == .init())
        #expect(ws.focusPinned && ScrollingDimmer.inactiveTiles(ws, focused: a).isEmpty)
    }

    @Test func centeringOnceClearsOnNavigationAndOverflowOnlyCentersWhenNeeded() async throws {
        defer { DeskActions.reset() }
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(b.focusWindow())
        try await run("column center-once")
        #expect(ws.scrollingViewport?.geometry.centered == true && ws.columnCenter == .never)
        #expect(b.lastAppliedLayoutPhysicalRect?.minX == 480)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === c && ws.scrollingCenterOnce == nil)
        try await run("focus left")
        try await run("column center-overflow")
        #expect(ws.columnCenter == .overflow && ws.scrollingViewport?.geometry.centered == false)
        try await run("resize width 1200")
        #expect(ws.scrollingViewport?.geometry.centered == true && b.lastAppliedLayoutPhysicalRect?.minX == 360)
        try await run("column dim-inactive")
        #expect(a.isHiddenInCorner && c.isHiddenInCorner && ScrollingDimmer.inactiveTiles(ws, focused: b).isEmpty)
        try await run("column reset-width")
        #expect(ws.scrollingViewport?.geometry.centered == false)
        #expect(ScrollingDimmer.inactiveTiles(ws, focused: b) == [c])
        ws.zoomedGroupContainer = root
        #expect(ScrollingDimmer.inactiveTiles(ws, focused: b).isEmpty)
        ws.zoomedGroupContainer = nil
    }

    @Test func barTracksAppKitClicksDragsAndLayoutChangesWithoutActivatingAWindow() async throws {
        defer { DeskActions.reset() }
        _ = NSApplication.shared
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        #expect(a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var actions: [ScrollingIndicatorAction] = []
        let input = ScrollingIndicatorInput()
        let bar = ScrollingIndicatorBar(input: input)
        let panel = NSPanel(contentRect: display, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.contentView = bar
        func refresh() throws -> ScrollingIndicatorLayout {
            let view = try #require(ws.scrollingViewport)
            let state = try #require(view.indicator)
            let layout = try #require(ScrollingIndicatorLayout(state, in: display))
            #expect(input.update(layout) { actions.append($0) })
            bar.update(layout, viewport: view)
            return layout
        }
        let layout = try refresh()
        func event(_ type: NSEvent.EventType, _ index: Int, in layout: ScrollingIndicatorLayout) throws -> NSEvent {
            let frame = layout.target(.select(index))
            let point = bar.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                  timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                  eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let button = try #require(bar.subviews.compactMap { $0 as? NSButton }.first { $0.frame == layout.target(.select(0)) })
        let down = try event(.leftMouseDown, 0, in: layout)
        let up = try event(.leftMouseUp, 2, in: layout)
        button.mouseDown(with: down)
        button.mouseUp(with: try event(.leftMouseUp, 0, in: layout))
        button.mouseDown(with: down)
        button.mouseDragged(with: try event(.leftMouseDragged, 2, in: layout))
        #expect(bar.destination == 2 && button.isHighlighted)
        button.mouseUp(with: up)
        #expect(bar.destination == nil && !button.isHighlighted)
        #expect(actions == [.select(0), .reorder(from: 0, to: 2)])
        button.mouseDown(with: down)
        #expect(b.focusWindow())
        try await run("column icons")
        let updated = try refresh()
        button.mouseUp(with: up)
        #expect(actions.count == 2 && !panel.isVisible)
        button.mouseDown(with: try event(.leftMouseDown, 0, in: updated))
        button.mouseUp(with: try event(.leftMouseUp, 1, in: updated))
        #expect(actions.last == .reorder(from: 0, to: 1))
    }
}
