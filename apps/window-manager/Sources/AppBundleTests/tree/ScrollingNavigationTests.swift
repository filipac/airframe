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
}
