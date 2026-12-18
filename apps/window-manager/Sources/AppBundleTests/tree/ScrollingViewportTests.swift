@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ScrollingViewportTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.gaps = .zero
        config.singleWindowAspectRatio = nil
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        config.desks.screenModes["Home"] = DeskScreenModes(defaultMode: .scrolling)
        DeskActions.configure()
        _ = Workspace.get(byName: "Z").focusWorkspace()
    }

    private var workspace: Workspace { globalFocus.workspace }
    private var root: TilingContainer { workspace.rootTilingContainer }

    private func run(_ command: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue == 0, "\(command)", sourceLocation: sourceLocation)
        workspace.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
    }

    @Test func browserStackEditorAndNewTerminal() async throws {
        defer { DeskActions.reset() }
        config.gaps = .init(inner: .init(vertical: 0, horizontal: 12), outer: .zero)
        let stack = TilingContainer(parent: root, adaptiveWeight: 1152, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: stack)
        let second = TestWindow.new(id: 2, parent: stack)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 768)
        #expect(editor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(stack.lastAppliedLayoutPhysicalRect?.width == 954)
        #expect(editor.lastAppliedLayoutPhysicalRect?.minX == 966)
        let terminal = TestWindow.new(id: 4, parent: root)
        try await layoutWorkspaces(enabled: true)
        #expect(terminal.isHiddenInCorner && !first.isHiddenInCorner)
        #expect(globalFocus.windowOrNil === editor)
        try await run("focus right")
        #expect(globalFocus.windowOrNil === terminal)
        #expect(workspace.scrollingViewport?.firstIndex == 1)
        #expect(editor.lastAppliedLayoutPhysicalRect?.minX == 0)
        #expect(terminal.lastAppliedLayoutPhysicalRect?.width == 954)
        #expect(first.isHiddenInCorner && second.isHiddenInCorner)
        #expect(!editor.isHiddenInCorner && !terminal.isHiddenInCorner)
        #expect(Point(x: 12, y: 30).findWindowRecursively(in: root, virtual: false, fullscreenCoversAll: false) === editor)
        try await run("focus left")
        #expect(workspace.scrollingViewport?.firstIndex == 1)
        try await run("focus left")
        #expect(workspace.scrollingViewport?.firstIndex == 0)
        #expect(globalFocus.windowOrNil === second)
        try await run("focus up")
        #expect(globalFocus.windowOrNil === first)
        try await run("focus --boundaries workspace --boundaries-action wrap-around-the-workspace left")
        #expect(globalFocus.windowOrNil === terminal)
        try await run("focus-group next")
        #expect(globalFocus.windowOrNil === first)
        #expect(stack.getWeight(.h) == 1152 && editor.getWeight(.h) == 768)
    }

    @Test func focusProjectionsRoundTripAndDisableRevealsAll() async throws {
        defer { DeskActions.reset() }
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        try await run("focus left")
        #expect(workspace.scrollingViewport?.firstIndex == 1)
        try await run("group-zoom on")
        #expect(b.lastAppliedLayoutPhysicalRect?.width == 1920)
        #expect(c.isHiddenInCorner && a.isHiddenInCorner)
        try await run("center-focus on")
        #expect(b.lastAppliedLayoutPhysicalRect?.width == 1728)
        try await run("center-focus off")
        #expect(workspace.isGroupZoomed)
        try await run("group-zoom off")
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
        #expect(b.lastAppliedLayoutPhysicalRect?.minX == 0)
        try await layoutWorkspaces(enabled: false)
        for window in [a, b, c] {
            #expect(!window.isHiddenInCorner)
            #expect(window.lastAppliedLayoutPhysicalRect?.width == 640)
        }
    }

    @Test func resizingMoveLayoutAndReturnToTilingPreserveOrdinaryWeights() async throws {
        defer { DeskActions.reset() }
        let a = TestWindow.new(id: 1, parent: root, adaptiveWeight: 540)
        let b = TestWindow.new(id: 2, parent: root, adaptiveWeight: 600)
        let c = TestWindow.new(id: 3, parent: root, adaptiveWeight: 780)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        try await run("resize smart +240")
        #expect(workspace.scrollingViewport?.preferredWidths == [0.5, 0.625, 0.5])
        #expect(b.lastAppliedLayoutPhysicalRect?.width == 1200)
        #expect(a.isHiddenInCorner && c.isHiddenInCorner)
        try await run("resize width 960")
        try await run("resize width -240")
        #expect(b.lastAppliedLayoutPhysicalRect?.width == 720)
        #expect(c.lastAppliedLayoutPhysicalRect?.width == 960)
        try await run("move-workspace 3")
        #expect(workspace.name == "3" && workspace.scrollingViewport?.firstIndex == 1)
        #expect(workspace.scrollingViewport?.preferredWidths == [0.5, 0.375, 0.5])
        #expect(DeskActions.setScreenMode(.tiling, display: nil))
        try await layoutWorkspaces(enabled: true)
        #expect(workspace.scrollingViewport == nil)
        #expect([a, b, c].map { $0.lastAppliedLayoutPhysicalRect?.width } == [540, 600, 780])
        #expect(DeskActions.setScreenMode(nil, display: nil))
        try await layoutWorkspaces(enabled: true)
        #expect(a.isHiddenInCorner && b.lastAppliedLayoutPhysicalRect?.width == 720)
    }

    @Test func independentDesksWithMatchingNamesAndRestore() async throws {
        defer { DeskActions.reset() }
        let home = workspace
        let tree = DeskTree.active
        let a = TestWindow.new(id: 1, parent: root)
        _ = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        home.restoreScrolling(firstIndex: 1, preferredWidths: [0.75, 0.5, 0.5])
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(home.scrollingViewport?.firstIndex == 1)
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        let work = Workspace.get(byName: "Z")
        let d = TestWindow.new(id: 4, parent: work.rootTilingContainer)
        #expect(d.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(work.scrollingViewport == nil)
        #expect(d.lastAppliedLayoutPhysicalRect?.width == 1920)
        let preview = tree.withTree { home.scrollingViewport }
        #expect(preview?.firstIndex == 1 && preview?.visibleCount == 2)
        #expect(preview?.isSuppressed(a) == true)
        #expect(globalFocus.windowOrNil === d)
        #expect(await DeskActions.perform(.select, name: "Home") == nil)
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === c)
        #expect(home.scrollingViewport?.preferredWidths == [0.75, 0.5, 0.5])
        #expect(a.isHiddenInCorner && !c.isHiddenInCorner)
    }

    @Test func loneAccordionBecomesOneColumnAndCloseReturnsToStack() async throws {
        defer { DeskActions.reset() }
        root.changeOrientation(.v)
        root.layout = .accordion
        let stack = root
        let first = TestWindow.new(id: 1, parent: stack)
        let second = TestWindow.new(id: 2, parent: stack)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(workspace.scrollingViewport?.visibleCount == 1)
        let binding = workspace.newScrollingColumnBinding()
        #expect(binding.parent === root && binding.index == 1 && root !== stack)
        let editor = TestWindow.new(id: 3, parent: root)
        #expect(editor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(first.parent === second.parent && root.children == [stack, editor])
        try await run("focus left")
        #expect(globalFocus.windowOrNil === first)
        #expect(workspace.newScrollingColumnBinding().index == 1)
        try await run("focus right")
        editor.closeAxWindow()
        #expect(globalFocus.windowOrNil === first)
        workspace.normalizeContainers()
        try await layoutWorkspaces(enabled: true)
        #expect(root.layout == .accordion && root.children == [first, second])
    }

    @Test func optionDragOnScrolledDividerPreviewsTheActualColumn() async throws {
        defer { DeskActions.reset() }
        let hidden = TestWindow.new(id: 1, parent: root)
        let browsers = TilingContainer(parent: root, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 2, parent: browsers)
        let second = TestWindow.new(id: 3, parent: browsers)
        let editor = TestWindow.new(id: 4, parent: root)
        #expect(hidden.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(editor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(hidden.isHiddenInCorner && workspace.scrollingViewport?.firstIndex == 1)
        let origin = try #require(GroupDragOrigin(second))
        let drop = try #require(GroupDrop(origin, at: Point(x: 960, y: 440)))
        #expect(drop.preview.createsGroup && drop.preview.index == 2)
        let short = try #require(GroupDrop(origin, at: Point(x: 550, y: 445), from: Point(x: 450, y: 440)))
        #expect(short.preview == drop.preview)
        #expect(short.commit())
        try await layoutWorkspaces(enabled: true)
        #expect(root.children == [hidden, first, second, editor])
        #expect(hidden.isHiddenInCorner && editor.isHiddenInCorner)
        #expect(drop.preview.slot.origin == second.lastAppliedLayoutPhysicalRect?.topLeftCorner.asCGPoint)
        #expect(drop.preview.slot.size == second.lastAppliedLayoutPhysicalRect?.size)
        let source = try #require(GroupDragOrigin(second))
        let join = try #require(GroupDrop(source, at: Point(x: 460, y: 445)))
        #expect(!join.preview.createsGroup && join.commit())
        try await layoutWorkspaces(enabled: true)
        #expect(first.parent === second.parent && second.parent !== hidden.parent)
        #expect(join.preview.slot.origin == second.lastAppliedLayoutPhysicalRect?.topLeftCorner.asCGPoint)
        #expect(join.preview.slot.size == second.lastAppliedLayoutPhysicalRect?.size)
    }

    @Test func switchingOnlyThisWorkspaceToTilingCancelsAnInProgressDrag() async throws {
        defer { DeskActions.reset() }
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let source = TestWindow.new(id: 1, parent: stack)
        _ = TestWindow.new(id: 2, parent: stack)
        _ = TestWindow.new(id: 3, parent: root)
        #expect(source.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let origin = try #require(GroupDragOrigin(source))
        let drop = try #require(GroupDrop(origin, at: Point(x: 520, y: 220), from: Point(x: 400, y: 220)))
        #expect(DeskActions.setScreenMode(.tiling, display: nil, workspace: workspace.name))
        #expect(!drop.commit() && source.parent === stack)
        #expect(!workspace.scrollingEnabled && Workspace.get(byName: "Other").scrollingEnabled)
    }

    @Test func transientAndInvisibleWindowsDoNotBecomeColumns() async throws {
        defer { DeskActions.reset() }
        let a = TestWindow.new(id: 1, parent: root)
        let invisible = TestWindow.new(id: 2, parent: root)
        invisible.lifeStatus = .invisible
        let b = TestWindow.new(id: 3, parent: root)
        let c = TestWindow.new(id: 4, parent: root)
        let panel = TestWindow.new(id: 5, parent: workspace.floatingWindowsContainer,
                                   rect: Rect(topLeftX: 450, topLeftY: 210, width: 400, height: 330))
        #expect(a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(workspace.scrollingViewport?.columns == [a, b, c])
        #expect(panel.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(workspace.scrollingViewport?.firstIndex == 0 && !panel.isHiddenInCorner)
        try await run("focus --window-id 4")
        #expect(workspace.scrollingViewport?.firstIndex == 1 && !panel.isHiddenInCorner)
        let frame = try await panel.getAxRect(.nonCancellable)
        #expect(frame?.topLeftCorner == Point(x: 450, y: 210))
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner && !c.isHiddenInCorner)
    }

    @Test func moveReordersColumnsWithoutNestingAtBoundaries() async throws {
        defer { DeskActions.reset() }
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        try await run("move up")
        try await run("move right")
        #expect(root.children == [a, b, c])
        try await run("move left")
        #expect(root.children == [a, c, b])
        #expect(globalFocus.windowOrNil === c && !c.isHiddenInCorner)
        try await run("move left")
        #expect(root.children == [c, a, b])
        #expect(workspace.scrollingViewport?.firstIndex == 0)
        try await run("move right")
        #expect(root.children == [a, c, b])
        #expect(workspace.scrollingViewport?.firstIndex == 0 && !a.isHiddenInCorner)
        #expect(c.lastAppliedLayoutPhysicalRect?.minX == 960)
    }

    @Test func mouseResizeKeepsStripAndInnerWeightsSeparate() async throws {
        defer { DeskActions.reset(); currentlyManipulatedWithMouseWindowId = nil }
        let left = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1120, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: left, adaptiveWeight: 2)
        let second = TestWindow.new(id: 2, parent: left, adaptiveWeight: 3)
        let right = TestWindow.new(id: 3, parent: root, adaptiveWeight: 800)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let before = try #require(first.lastAppliedLayoutPhysicalRect)
        first.setAxFrame(nil, CGSize(width: 720, height: before.height))
        try await resizeWithMouse(first)
        currentlyManipulatedWithMouseWindowId = nil
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 720)
        #expect(second.lastAppliedLayoutPhysicalRect?.width == 720)
        #expect(right.lastAppliedLayoutPhysicalRect?.width == 960)
        #expect(left.getWeight(.h) == 1120 && right.getWeight(.h) == 800)
        try await run("resize height +100")
        let resized = try #require(first.lastAppliedLayoutPhysicalRect)
        #expect(abs(resized.height - before.height - 100) < 0.0001)
        #expect(left.getWeight(.h) == 1120 && right.getWeight(.h) == 800)
    }

    private struct Display: MonitorInfo, Sendable {
        let monitorAppKitNsScreenScreensId: Int
        var name: String { "Display \(monitorAppKitNsScreenScreensId)" }
        let isMain = false
        let rect: Rect
        var visibleRect: Rect { rect }
        var width: CGFloat { rect.width }
        var height: CGFloat { rect.height }

        init(_ number: Int, x: CGFloat, y: CGFloat) {
            monitorAppKitNsScreenScreensId = number
            rect = Rect(topLeftX: x, topLeftY: y, width: 1280, height: 1080)
        }
    }

    @Test func twoDisplaysKeepIndependentAnchorsAndModeOverrides() async throws {
        defer { DeskActions.reset() }
        let external = Display(2, x: -1280, y: 0)
        try await TestDisplays.$additional.withValue([external]) {
            let main = workspace
            let other = Workspace.get(byName: "2")
            defer {
                _ = mainMonitorInfo.bindWorkspace(other)
                _ = main.focusWorkspace()
                DeskTree.active.monitors.removeValue(forKey: external.rect.topLeftCorner)
            }
            #expect(external.setVisibleWorkspace(other))
            let a = TestWindow.new(id: 1, parent: main.rootTilingContainer)
            _ = TestWindow.new(id: 2, parent: main.rootTilingContainer)
            let c = TestWindow.new(id: 3, parent: main.rootTilingContainer)
            let x = TestWindow.new(id: 4, parent: other.rootTilingContainer)
            _ = TestWindow.new(id: 5, parent: other.rootTilingContainer)
            let z = TestWindow.new(id: 6, parent: other.rootTilingContainer)
            #expect(x.focusWindow())
            try await layoutWorkspaces(enabled: true)
            #expect(c.focusWindow())
            try await layoutWorkspaces(enabled: true)
            #expect(main.scrollingViewport?.firstIndex == 1 && other.scrollingViewport?.firstIndex == 0)
            #expect(a.isHiddenInCorner && z.isHiddenInCorner)
            #expect(x.lastAppliedLayoutPhysicalRect?.minX == -1280 && x.lastAppliedLayoutPhysicalRect?.width == 640)
            // The wheel target is selected from the pointer display, even
            // while a different display is focused and its strip is panned.
            let leftView = try #require(other.scrollingViewport)
            let rightView = try #require(main.scrollingViewport)
            let leftTarget = try #require(ScrollingWheelInput.Target(other, leftView))
            let rightTarget = try #require(ScrollingWheelInput.Target(main, rightView))
            let point = CGPoint(x: -320, y: 120)
            let underPointer = try #require([rightTarget, leftTarget].first { $0.bounds.contains(point) })
            other.scrollingOverrides.wrapOptionScroll = false
            #expect(!underPointer.navigate(-1))
            #expect(globalFocus.windowOrNil === c && other.scrollingViewport?.firstIndex == 0)
            other.scrollingOverrides.wrapOptionScroll = nil
            #expect(globalFocus.windowOrNil === c && underPointer.navigate(-1))
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === z && main.scrollingViewport?.firstIndex == 1)
            #expect(underPointer.navigate(1))
            try await layoutWorkspaces(enabled: true)
            #expect(globalFocus.windowOrNil === x)
            #expect(c.focusWindow())
            #expect(DeskActions.setScreenMode(.tiling, display: external))
            #expect(!underPointer.navigate(1))
            try await layoutWorkspaces(enabled: true)
            #expect(!z.isHiddenInCorner && a.isHiddenInCorner)
            #expect(other.scrollingViewport == nil && main.scrollingViewport?.firstIndex == 1)
            #expect(DeskActions.setScreenMode(nil, display: external))
            try await layoutWorkspaces(enabled: true)
            #expect(other.scrollingViewport?.firstIndex == 0 && z.isHiddenInCorner)
        }
    }

    @Test func safeCornerDoesNotPlaceWindowsOnAdjacentOrDiagonalMonitors() {
        defer { DeskActions.reset() }
        let main = mainMonitorInfo
        let left = Display(2, x: -1280, y: 0)
        let right = Display(3, x: 1920, y: 0)
        let below = Display(4, x: 970, y: 1080)
        let staggered = Display(5, x: 2800, y: 1230)
        #expect(OptimalHideCorner.forScrolling(on: main, among: [main, left]) == .bottomRightCorner)
        #expect(OptimalHideCorner.forScrolling(on: main, among: [main, right]) == .bottomLeftCorner)
        #expect(OptimalHideCorner.forScrolling(on: main, among: [left, main, right]) == .exterior(right.rect.bottomRightCorner))
        let screens: [MonitorInfo] = [left, main, right, below, staggered]
        #expect(OptimalHideCorner.forScrolling(on: main, among: screens) == .exterior(staggered.rect.bottomRightCorner))
    }
}

struct ScrollingGeometryTests {
    @Test func allFocusPositionsAndRestoredAnchorsProduceWholeOnScreenColumns() throws {
        let bounds = Rect(topLeftX: -1721, topLeftY: -440, width: 1611, height: 900)
        let third = 1.0 / 3.0
        let cases: [[Double]] = [
            [0.5, 0.5, 0.5], [1, 0.25, 0.25, 0.5, 1], [third, third, third, 2 * third],
            [0.2, 0.35, 0.25, 0.6, 0.9], [.nan, -Double.infinity, 0, 0.1, 2],
        ]
        for widths in cases {
            for first in -1...widths.count {
                for focus in widths.indices {
                    let plan = ScrollingGeometry(bounds: bounds, gap: 11, fractions: widths, first: first, focus: focus)
                    #expect(plan.range.contains(focus))
                    var left = bounds.minX
                    if let edge = plan.edges.first(where: { $0.isLeft }) {
                        #expect(plan.range.upperBound == widths.count)
                        #expect(edge.frame.minX == bounds.minX)
                        left = edge.frame.maxX + plan.gap
                    }
                    for i in plan.range {
                        let frame = try #require(plan.frame(at: i))
                        #expect(abs(frame.minX - left) < 0.0001)
                        #expect(abs(frame.width - plan.widths[i]) < 0.0001)
                        #expect(frame.width > 0 && frame.maxX <= bounds.maxX + 0.0001)
                        left = frame.maxX + 11
                    }
                }
            }
        }
    }

    @Test func resizingAnOrdinaryColumnShowsTheNearestHiddenNeighborOnTheCorrectSide() throws {
        // Four columns on a 4K screen. Columns 2–4 use about 3468 points,
        // leaving 358 points of wallpaper to the right in build 9.
        let bounds = Rect(topLeftX: 7, topLeftY: 37, width: 3826, height: 2118)
        let wide = 1559.0 / 3833
        for atEnd in [false, true] {
            let widths = atEnd ? [0.25, 0.25, wide, 0.25] : [0.25, wide, 0.25, 0.25]
            let plan = ScrollingGeometry(bounds: bounds, gap: 7, fractions: widths,
                                         first: atEnd ? 1 : 0, focus: atEnd ? 3 : 0, maximum: 4)
            #expect(plan.range == (atEnd ? 1..<4 : 0..<3))
            #expect(plan.edges.count == 1)
            let edge = try #require(plan.edges.first)
            #expect(edge.isLeft == atEnd && edge.index == (atEnd ? 0 : 3))
            #expect(abs(edge.frame.width - 350.5) < 0.001)
            let first = try #require(plan.frame(at: plan.range.lowerBound))
            let last = try #require(plan.frame(at: plan.range.upperBound - 1))
            if atEnd {
                #expect(edge.frame.minX == bounds.minX && last.maxX == bounds.maxX)
                #expect(first.minX - edge.frame.maxX == 7)
            } else {
                #expect(edge.frame.maxX == bounds.maxX && first.minX == bounds.minX)
                #expect(edge.frame.minX - last.maxX == 7)
            }
        }
        let noHidden = ScrollingGeometry(bounds: bounds, gap: 7, fractions: [0.25, wide, 0.25], first: 0, focus: 2)
        #expect(noHidden.edges.isEmpty)
        #expect(noHidden.frame(at: 0)?.minX == bounds.minX)
        let atLimit = ScrollingGeometry(bounds: bounds, gap: 7, fractions: [0.25, 0.25, 0.25],
                                       first: 1, focus: 2, maximum: 2)
        #expect(atLimit.range == 1..<3 && atLimit.edges.isEmpty)
        #expect(atLimit.frame(at: 1)?.minX == bounds.minX)
    }

    @Test func exactFitIncludesDividersAndNeverSkipsAnOversizeNeighbor() {
        let bounds = Rect(topLeftX: -980, topLeftY: 7, width: 980, height: 900)
        func range(_ values: [Double], first: Int, focus: Int) -> Range<Int> {
            ScrollingGeometry(bounds: bounds, gap: 20, fractions: values, first: first, focus: focus).range
        }
        // Widths are 230, 730, 780 and 180. Only the left neighbor fits.
        #expect(range([0.25, 0.751, 0.8, 0.2], first: 1, focus: 1) == 1..<2)
        #expect(range([0.25, 0.75, 0.8, 0.2], first: 1, focus: 1) == 0..<2)
        #expect(range([0.3, 0.5, 0.2], first: 0, focus: 1) == 0..<3)
        #expect(range([0.301, 0.5, 0.2], first: 0, focus: 1) == 0..<2)
        #expect(range([0.6, 0.6, 0.2], first: 0, focus: 0) == 0..<1)
    }

    @Test func centeredLayoutKeepsWholeThirdsAndClipsOnlyTheClosestNeighborsInsideThisDisplay() throws {
        let bounds = Rect(topLeftX: -1900, topLeftY: -140, width: 1900, height: 980)
        let thirds = ScrollingGeometry(bounds: bounds, gap: 8, fractions: Array(repeating: 1 / 3, count: 5),
                                       first: 0, focus: 2, maximum: 3, centered: true)
        #expect(thirds.range == 1..<4 && thirds.edges.isEmpty)
        #expect(thirds.frame(at: 2)?.minX == -1264 && thirds.frame(at: 3)?.maxX == 0)
        for gap in [0.0, 7, 16] {
            let fractions = [0.2, 0.6, 0.3, 0.7, 0.5]
            for i in fractions.indices {
                for capacity in 1...5 {
                    let view = ScrollingGeometry(bounds: bounds, gap: gap, fractions: fractions, first: 0,
                                                 focus: i, maximum: capacity, centered: true)
                    let selected = try #require(view.frame(at: i))
                    #expect(abs(selected.minX + selected.width / 2 + 950) < 0.001)
                    #expect(view.range.count <= capacity)
                    for edge in view.edges {
                        #expect(!view.range.contains(edge.index))
                        #expect(edge.index == (edge.isLeft ? view.range.lowerBound - 1 : view.range.upperBound))
                        #expect(edge.frame.width < edge.fullWidth)
                        #expect(edge.frame.minX >= bounds.minX && edge.frame.maxX <= bounds.maxX + 0.0001)
                        #expect(edge.frame.minY == bounds.minY && edge.frame.maxY == bounds.maxY)
                    }
                }
            }
        }
    }
}
