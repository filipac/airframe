@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FloatingFrameTests {
    private let start = Rect(topLeftX: 120, topLeftY: 210, width: 650, height: 440)

    init() {
        setUpWorkspacesForTests()
        config.gaps = .zero
    }

    private func panel() -> TestWindow {
        let w = TestWindow.new(id: 1, parent: globalFocus.workspace.floatingWindowsContainer, rect: start)
        #expect(w.focusWindow())
        return w
    }

    private func run(_ command: String, succeeds: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((result.exitCode.rawValue == 0) == succeeds, "\(command)", sourceLocation: sourceLocation)
    }

    private func expectFrame(_ frame: Rect?, _ expected: Rect, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(frame?.topLeftCorner == expected.topLeftCorner, sourceLocation: sourceLocation)
        #expect(frame?.size == expected.size, sourceLocation: sourceLocation)
    }

    @Test func rapidKeypressesAccumulateAndIdleRefreshLeavesExternalMovementAlone() async throws {
        let panel = panel()
        try await layoutWorkspaces(enabled: true)
        expectFrame(panel.lastFloatingFrame, start)
        await run("move right")
        await run("move right")
        await run("move up")
        await run("resize smart +100")
        await run("resize width +100")
        await run("resize smart-opposite -40")
        let goal = Rect(topLeftX: 280, topLeftY: 130, width: 850, height: 400)
        expectFrame(panel.pendingFloatingFrame, goal)
        try await layoutWorkspaces(enabled: true)
        expectFrame(try await panel.getAxRect(.nonCancellable), goal)
        #expect(panel.pendingFloatingFrame == nil && panel.lastAppliedLayoutPhysicalRect == nil)
        panel.setAxFrame(start.topLeftCorner, start.size)
        try await layoutWorkspaces(enabled: true)
        expectFrame(panel.lastFloatingFrame, start)
        expectFrame(try await panel.getAxRect(.nonCancellable), start)
    }

    @Test func movementAndExplicitResizeStayInUsableScreen() async throws {
        let panel = panel()
        await run("move left")
        await run("move left")
        await run("resize width 2400")
        await run("resize height 1000")
        try await layoutWorkspaces(enabled: true)
        expectFrame(try await panel.getAxRect(.nonCancellable),
                    Rect(topLeftX: 0, topLeftY: 80, width: 1920, height: 1000))
        let remote = Rect(topLeftX: -1600, topLeftY: -900, width: 1600, height: 900)
        expectFrame(start.fittingFloatingFrame(in: remote),
                    Rect(topLeftX: -650, topLeftY: -440, width: 650, height: 440))
    }

    @Test func projectedFloatingWindowDoesNotLoseItsRestoreDestination() async throws {
        let panel = panel()
        for projection in ["fullscreen", "center-focus"] {
            await run(projection)
            try await layoutWorkspaces(enabled: true)
            try await layoutWorkspaces(enabled: true)
            if projection == "fullscreen" {
                #expect(panel.isFullscreen)
                expectFrame(panel.preFullscreenFrame, start)
            } else {
                #expect(globalFocus.workspace.centerFocusedWindow === panel)
            }
            await run("move right", succeeds: false)
            await run("resize width +100", succeeds: false)
            await run(projection)
            try await layoutWorkspaces(enabled: true)
            expectFrame(try await panel.getAxRect(.nonCancellable), start)
            #expect(!panel.isFullscreen && panel.preCenterFocusFrame == nil && panel.preFullscreenFrame == nil)
        }
    }

    @Test func toggleToTilingRetainsTheLastRequestedFloatingSize() async throws {
        let panel = panel()
        await run("resize width +100")
        await run("layout tiling")
        try await layoutWorkspaces(enabled: true)
        #expect(!panel.isFloating && panel.pendingFloatingFrame == nil)
        await run("layout floating")
        try await layoutWorkspaces(enabled: true)
        #expect(panel.isFloating)
        let final = try await panel.getAxRect(.nonCancellable)
        #expect(final?.width == start.width + 100 && final?.height == start.height)
    }
}
