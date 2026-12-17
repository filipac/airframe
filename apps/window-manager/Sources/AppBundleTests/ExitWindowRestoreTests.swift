@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ExitWindowRestoreTests {
    private let main = Rect(topLeftX: 0, topLeftY: 28, width: 1440, height: 900)
    private let external = Rect(topLeftX: -1680, topLeftY: 20, width: 1680, height: 1050)
    private let panel = Rect(topLeftX: 145, topLeftY: 90, width: 660, height: 410)
    private let tile = Rect(topLeftX: -1600, topLeftY: 45, width: 840, height: 990)
    private var screens: WindowRestoration { WindowRestoration(visibleFrames: [main, external]) }

    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.gaps = .zero
    }

    private func expectFrame(_ frame: Rect?, _ expected: Rect, at location: SourceLocation = #_sourceLocation) {
        #expect(frame?.topLeftCorner == expected.topLeftCorner, sourceLocation: location)
        #expect(frame?.size == expected.size, sourceLocation: location)
    }

    @Test func unboundParkedWindowKeepsItsNegativeDisplayPositionWithoutAXReads() async throws {
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer, rect: tile)
        try await window.hideInCorner(.bottomRightCorner)
        _ = window.unbindFromParent()
        window.lastAppliedLayoutPhysicalRect = main
        func unexpectedRead() -> Rect? {
            Issue.record("Saved geometry must not block on AX")
            return nil
        }
        expectFrame(screens.frame(for: window, current: unexpectedRead()), tile)
        window.preFullscreenFrame = panel
        expectFrame(screens.frame(for: window), panel)
        window.preCenterFocusFrame = external
        expectFrame(screens.frame(for: window), external)
    }

    @Test func validSavedFramesWinOverInvalidCoordinatesAndParkingCorners() async throws {
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer, rect: tile)
        try await window.hideInCorner(.bottomLeftCorner)
        window.preCenterFocusFrame = Rect(topLeftX: .nan, topLeftY: 40, width: 600, height: 500)
        window.preFullscreenFrame = Rect(topLeftX: 80, topLeftY: 55, width: .infinity, height: 700)
        expectFrame(screens.frame(for: window), tile)
        window.preParkFrame = Rect(topLeftX: main.maxX - 1, topLeftY: main.maxY - 1, width: 550, height: 300)
        window.lastAppliedLayoutPhysicalRect = panel
        expectFrame(screens.frame(for: window), panel)
        window.preParkFrame = Rect(topLeftX: 980, topLeftY: 0, width: 550, height: 300)
        expectFrame(screens.frame(for: window), Rect(topLeftX: 890, topLeftY: 28, width: 550, height: 300))
    }

    @Test func preserveAWindowSpanningTwoDisplaysWhileBothRemainConnected() {
        let floating = TestWindow.new(id: 1, parent: globalFocus.workspace.floatingWindowsContainer)
        let spanning = Rect(topLeftX: -175, topLeftY: 70, width: 550, height: 430)
        floating.preCenterFocusFrame = spanning
        expectFrame(screens.frame(for: floating), spanning)
        let laptopOnly = WindowRestoration(visibleFrames: [main])
        expectFrame(laptopOnly.frame(for: floating), Rect(topLeftX: 0, topLeftY: 70, width: 550, height: 430))
    }

    @Test func disconnectedDisplayFallsBackToTheCurrentDisplayAndClampsOversizedWindows() async throws {
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.floatingWindowsContainer)
        try await window.hideInCorner(.bottomRightCorner)
        let parked = Rect(topLeftX: -1, topLeftY: 1069, width: 350, height: 170)
        window.preParkFrame = Rect(topLeftX: 4500, topLeftY: 22, width: 600, height: 410)
        expectFrame(screens.frame(for: window, current: parked), Rect(topLeftX: -1140, topLeftY: 340, width: 600, height: 410))
        window.preParkFrame = nil
        window.lastFloatingSize = CGSize(width: 3500, height: 1800)
        expectFrame(screens.frame(for: window, current: parked), external)
        window.lastFloatingSize = .zero
        expectFrame(screens.frame(for: window, current: parked), Rect(topLeftX: -1015, topLeftY: 460, width: 350, height: 170))
        #expect(WindowRestoration(visibleFrames: []).frame(for: window) == nil)
    }

    @Test func untouchedInvisibleAndSuspendedWindowsNeverGetAFrame() async throws {
        defer { DeskActions.reset() }
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer, rect: panel)
        window.lastAppliedLayoutPhysicalRect = tile
        #expect(screens.frame(for: window) == nil)
        try await window.hideInCorner(.bottomRightCorner)
        for status in [WindowLifeStatus.invisible, .dead] {
            window.lifeStatus = status
            #expect(screens.frame(for: window) == nil)
        }
        window.lifeStatus = .alive
        config.desks = DesksConfig(enabled: true, followNativeSpaces: true)
        let fullscreen = NativeSpaceInventory.Display(id: "main", name: "Primary", isMain: true, current: 99,
                                                       spaces: [.init(id: 99, uuid: "full", type: 4)])
        DeskActions.configure(inventory: .init(separateDisplays: false, displays: [fullscreen]), saved: [:])
        #expect(DeskActions.suspended)
        #expect(screens.frame(for: window) == nil)
        #expect(window.isHiddenInCorner)
    }

    @Test func centeredFloatingWindowAndParkedSiblingRecoverTheirOriginalFrames() async throws {
        let workspace = globalFocus.workspace
        let browser = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, rect: panel)
        #expect(floating.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let before = try #require(browser.lastAppliedLayoutPhysicalRect)
        _ = await parseCommand("center-focus on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(!floating.isHiddenInCorner && browser.isHiddenInCorner)
        expectFrame(WindowRestoration.current.frame(for: floating), panel)
        expectFrame(WindowRestoration.current.frame(for: browser), before)
    }

    @Test func tiledWindowKeepsItsSplitAcrossCenterAndFullscreenHandoffs() async throws {
        let root = globalFocus.workspace.rootTilingContainer
        let browser = TestWindow.new(id: 1, parent: root, adaptiveWeight: 3)
        let editor = TestWindow.new(id: 2, parent: root, adaptiveWeight: 2)
        #expect(editor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let tile = try #require(editor.lastAppliedLayoutPhysicalRect)
        let sibling = try #require(browser.lastAppliedLayoutPhysicalRect)
        let restoration = WindowRestoration.current
        #expect(restoration.frame(for: editor) == nil)
        for action in ["center-focus on", "fullscreen on", "center-focus on"] {
            let result = await parseCommand(action).cmdOrDie.run(.defaultEnv, .emptyStdin)
            #expect(result.exitCode.rawValue == 0)
            try await layoutWorkspaces(enabled: true)
            #expect(editor.lastAppliedLayoutPhysicalRect?.size != tile.size)
            expectFrame(restoration.frame(for: editor), tile)
            if browser.isHiddenInCorner { expectFrame(restoration.frame(for: browser), sibling) }
        }
        _ = await parseCommand("center-focus off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(restoration.frame(for: editor) == nil)
        expectFrame(editor.lastAppliedLayoutPhysicalRect, tile)
    }

    @Test func floatingFullscreenAndAnInterruptedRevealUseTheIntendedFrame() async throws {
        let floating = TestWindow.new(id: 3, parent: globalFocus.workspace.floatingWindowsContainer, rect: panel)
        #expect(floating.focusWindow())
        try await layoutWorkspaces(enabled: true)
        _ = await parseCommand("fullscreen on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        expectFrame(WindowRestoration.current.frame(for: floating), panel)
        _ = await parseCommand("fullscreen off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(screens.frame(for: floating) == nil)
        floating.needsReveal = true
        floating.pendingFloatingFrame = tile
        expectFrame(screens.frame(for: floating), tile)
    }

    @Test func pausingAlsoRestoresParkedWindowsFromAnInactiveDesk() async throws {
        defer { DeskActions.reset() }
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        DeskActions.configure()
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.floatingWindowsContainer, rect: panel)
        #expect(window.focusWindow())
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        try await layoutWorkspaces(enabled: true)
        #expect(window.isHiddenInCorner)
        window.setAxFrame(Point(x: 1919, y: 1079), main.size)
        DeskActions.revealInactive()
        #expect(!window.isHiddenInCorner)
        expectFrame(try await window.getAxRect(.nonCancellable), panel)
    }
}
