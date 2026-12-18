@testable import AppBundle
import AirframeProtocol
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TrialRestartTests {
    init() { reset() }

    private func reset() {
        TrialRestart.prepare(nil)
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.persistentWorkspaces = ["C", "Z"]
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        DeskActions.configure()
        _ = Workspace.get(byName: "C").focusWorkspace()
    }

    private func capture() throws -> TrialLayout {
        let state = DesktopState()
        #expect(state.trialLayout(instance: state.instance) == nil)
        state.ready = true
        #expect(state.trialLayout(instance: UUID()) == nil)
        let layout = try #require(state.trialLayout(instance: state.instance))
        #expect(layout.valid)
        #expect(layout.desks.allSatisfy { $0.snapshot.windows.allSatisfy { $0.title.isEmpty } })
        return try JSONDecoder().decode(TrialLayout.self, from: JSONEncoder().encode(layout))
    }

    @Test func roundTripRebindsNestedSplitsByIdentityAndKeepsNewWindows() throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let outer = c.rootTilingContainer
        let left = TilingContainer(parent: outer, adaptiveWeight: 773, .v, .accordion, index: INDEX_BIND_LAST)
        let nested = TilingContainer(parent: left, adaptiveWeight: 100, .h, .tiles, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: nested, adaptiveWeight: 222)
        TestWindow.new(id: 2, parent: nested, adaptiveWeight: 453)
        TestWindow.new(id: 3, parent: left, adaptiveWeight: 400)
        TestWindow.new(id: 4, parent: outer, adaptiveWeight: 890)
        #expect(first.focusWindow())
        let saved = try capture().desks[0]
        reset()
        let z = Workspace.get(byName: "Z")
        let temporary = z.rootTilingContainer
        let one = TestWindow.new(id: 404, parent: temporary)
        let two = TestWindow.new(id: 302, parent: temporary)
        let four = TestWindow.new(id: 103, parent: temporary)
        let extra = TestWindow.new(id: 101, parent: temporary)
        // The third window closed during the build and another window opened.
        saved.restore([1: one, 2: two, 4: four], frames: [:], active: true)
        let root = globalFocus.workspace.rootTilingContainer
        #expect(globalFocus.workspace.name == "C")
        #expect(globalFocus.windowOrNil === one)
        #expect(extra.nodeWorkspace === z)
        #expect(root.allLeafWindowsRecursive.map(\.windowId.rawId) == [404, 302, 103])
        let column = try #require(root.children.first as? TilingContainer)
        #expect(column.layout == .accordion && column.orientation == .v)
        #expect(column.getWeight(.h) == 773 && four.getWeight(.h) == 890)
        let own = try #require(one.parent as? TilingContainer)
        #expect(own.parent === column)
        #expect(one.getWeight(.h) == 222 && two.getWeight(.h) == 453)
    }

    @Test func preservesFloatingFrameAndCenteredTile() throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let center = TestWindow.new(id: 1, parent: c.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: c.rootTilingContainer)
        floating.bindAsFloatingWindow(to: c)
        let rect = Rect(topLeftX: 45, topLeftY: 50, width: 320, height: 160)
        floating.lastFloatingFrame = rect
        #expect(center.focusWindow())
        c.centerFocusTarget = center
        let saved = try capture().desks[0]
        reset()
        let root = globalFocus.workspace.rootTilingContainer
        let tile = TestWindow.new(id: 92, parent: root)
        let panel = TestWindow.new(id: 91, parent: root)
        saved.restore([1: tile, 2: panel], frames: [:], active: true)
        #expect(globalFocus.workspace.centerFocusedWindow === tile)
        let restored = try #require(panel.pendingFloatingFrame)
        #expect(panel.isFloating && restored.topLeftCorner == rect.topLeftCorner && restored.size == rect.size)
    }

    @Test func legacySnapshotRestoresAccordionAndZoom() throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let root = c.rootTilingContainer
        let left = TilingContainer(parent: root, adaptiveWeight: 773, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: left)
        TestWindow.new(id: 2, parent: left)
        TestWindow.new(id: 3, parent: root, adaptiveWeight: 883)
        #expect(first.focusWindow())
        c.zoomedGroupContainer = root
        var saved = try capture().desks[0]
        saved.roots = nil
        reset()
        let next = globalFocus.workspace.rootTilingContainer
        let one = TestWindow.new(id: 41, parent: next)
        let two = TestWindow.new(id: 42, parent: next)
        let three = TestWindow.new(id: 43, parent: next)
        saved.restore([1: one, 2: two, 3: three], frames: [:], active: true)
        let column = try #require(one.parent as? TilingContainer)
        #expect(column === two.parent && column.layout == .accordion)
        #expect(column.getWeight(.h) == 773 && three.getWeight(.h) == 883)
        #expect(globalFocus.workspace.zoomedGroupContainer === globalFocus.workspace.rootTilingContainer)
    }

    @Test func restoreOverridesOnlyWhenConfigStillAgrees() throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let first = TestWindow.new(id: 21, parent: root)
        #expect(first.focusWindow())
        DeskActions.modeOverrides["Home"] = .init(workspaces: ["C": .scrolling])
        let saved = try capture().desks[0]
        reset()
        saved.restore([:], frames: [:], active: true)
        #expect(globalFocus.workspace.scrollingEnabled)
        reset()
        config.desks.screenModes["Home"] = .init(workspaces: ["C": .tiling])
        saved.restore([:], frames: [:], active: true)
        #expect(!globalFocus.workspace.scrollingEnabled)
    }

    @Test func rejectsDuplicateLeavesReusedNativeIDsAndMalformedTrees() throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        let original = try capture()
        var invalid = original
        invalid.desks[0].roots?["C"]?.children.append(.init(window: 1))
        #expect(!invalid.valid)
        invalid = original
        invalid.desks[0].snapshot.windows = original.desks[0].snapshot.windows.map {
            .init(id: $0.id, nativeId: 99, pid: $0.pid, app: $0.app, bundleId: $0.bundleId, title: "",
                  workspace: $0.workspace, layout: $0.layout, fullscreen: false, suppressedByZoom: false)
        }
        #expect(!invalid.valid)
        invalid = original
        invalid.desks[0].roots?["C"]?.weight = .infinity
        #expect(!invalid.valid)
        invalid = original
        invalid.desks.append(original.desks[0])
        #expect(!invalid.valid)
    }

    @Test func restoresOnlyExplicitWidthsAndLetsAutomaticColumnsGrow() throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        #expect(first.focusWindow())
        #expect(DeskActions.setScreenMode(.scrolling, display: nil, workspace: "C", columns: 3))
        globalFocus.workspace.restoreScrolling(firstIndex: 0, preferredWidths: [1 / 3, 1 / 3])
        #expect(globalFocus.workspace.scrollingViewport?.preferredWidths == [0.5, 0.5])
        second.scrollingFraction = 0.5
        let saved = try capture().desks[0]
        #expect(saved.viewport?["C"]?.manual == [1])
        reset()
        let temporary = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: temporary)
        let b = TestWindow.new(id: 32, parent: temporary)
        saved.restore([1: a, 2: b], frames: [:], active: true)
        let current = globalFocus.workspace
        #expect(current.scrollingCapacity == 3 && current.scrollingViewport?.preferredWidths == [0.5, 0.5])
        TestWindow.new(id: 33, parent: current.rootTilingContainer)
        #expect(current.scrollingViewport?.preferredWidths == [1 / 3, 0.5, 1 / 3])
    }

    @Test func centeredAndFullWidthRestoreWithOriginalWidthsUnderneath() throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let first = TestWindow.new(id: 1, parent: c.rootTilingContainer)
        TestWindow.new(id: 2, parent: c.rootTilingContainer)
        #expect(first.focusWindow())
        #expect(DeskActions.setScreenMode(.scrolling, display: nil, workspace: "C", columns: 2))
        first.scrollingFraction = 0.42
        c.scrollingCentered = true
        c.scrollingFullWidthColumn = first
        let saved = try capture().desks[0]
        #expect(saved.viewport?["C"]?.fullWidth == 0)
        reset()
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: root)
        let b = TestWindow.new(id: 32, parent: root)
        saved.restore([1: a, 2: b], frames: [:], active: true)
        let current = globalFocus.workspace
        #expect(current.scrollingCentered && current.scrollingFullWidthColumn === a)
        #expect(current.scrollingViewport?.preferredWidths == [0.42, 0.5])
        #expect(current.scrollingViewport?.geometry.edges.isEmpty == true)
        current.scrollingFullWidthColumn = nil
        #expect(current.scrollingViewport?.geometry.edges.first?.index == 1)
    }

    @Test func trialRestoresAPinnedReferenceAndTheMovingStripByIdentity() throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let first = TestWindow.new(id: 1, parent: c.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: c.rootTilingContainer)
        let third = TestWindow.new(id: 3, parent: c.rootTilingContainer)
        #expect(DeskActions.setScreenMode(.scrolling, display: nil, workspace: "C", columns: 2))
        second.scrollingFraction = 0.42
        c.pinFocusOverride = false
        c.scrollingPin = ScrollingPin(branch: second, edge: .right, fraction: 0.31)
        #expect(third.focusWindow())
        _ = c.prepareScrollingViewport()
        #expect(second.focusWindow())
        _ = c.prepareScrollingViewport()
        let saved = try capture().desks[0]
        #expect(saved.viewport?["C"]?.pinWindow == second.windowId.rawId)
        #expect(saved.viewport?["C"]?.movingWindow == third.windowId.rawId)
        reset()
        let root = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: root)
        let b = TestWindow.new(id: 32, parent: root)
        let d = TestWindow.new(id: 33, parent: root)
        saved.restore([first.windowId.rawId: a, 2: b, 3: d], frames: [:], active: true)
        let current = globalFocus.workspace
        let view = try #require(current.scrollingViewport)
        #expect(view.pin?.branch === b && view.pin?.edge == .right && current.scrollingPin?.fraction == 0.31)
        #expect(view.focusedWindow === d && view.columns == [a, d] && view.firstIndex == 1)
        #expect(b.scrollingFraction == 0.42)
        #expect(current.pinFocusOverride == false && !current.focusPinned)
    }

    @Test func trialRestoresSelectedTabInsideAnUnfocusedColumnAndHonorsNewPinPolicy() throws {
        defer { DeskActions.reset() }
        let workspace = globalFocus.workspace
        #expect(DeskActions.setScreenMode(.scrolling, display: nil, workspace: "C", columns: 2))
        let root = workspace.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 700, .v, .tiles, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: group)
        TestWindow.new(id: 2, parent: group)
        let editor = TestWindow.new(id: 3, parent: root)
        group.isTabbed = true
        workspace.pinFocusOverride = true
        workspace.scrollingOverrides = .init(center: .overflow, fixedWidths: true, icons: true, focusBorder: true, dim: 29,
                                             wrapOptionScroll: false)
        #expect(first.focusWindow() && editor.focusWindow())
        _ = workspace.prepareScrollingViewport()
        let saved = try capture().desks[0]
        reset()
        config.desks.focusPinned = false
        config.desks.scrolling.dim = 42
        DeskActions.configure()
        let next = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: next)
        let b = TestWindow.new(id: 32, parent: next)
        let c = TestWindow.new(id: 33, parent: next)
        saved.restore([1: a, 2: b, 3: c], frames: [:], active: true)
        let restored = globalFocus.workspace
        #expect(globalFocus.windowOrNil === c)
        let tabs = try #require(restored.scrollingViewport?.tabs.first)
        #expect(tabs.selected === a && tabs.windows == [a, b])
        #expect(!restored.focusPinned && restored.pinFocusOverride == nil)
        #expect(restored.columnCenter == .overflow && restored.fixedColumnWidths && restored.showColumnIcons)
        #expect(!restored.wrapOptionScroll)
        #expect(restored.showFocusBorder && restored.dimPercent == 42 && restored.scrollingOverrides.dim == nil)
    }

    @Test(arguments: [true, false])
    func restartPreservesTiledTabSelectionAndReleasesALoneSurvivor(bothOpen: Bool) async throws {
        defer { DeskActions.reset() }
        let root = globalFocus.workspace.rootTilingContainer
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 860, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: stack, adaptiveWeight: 300)
        TestWindow.new(id: 2, parent: stack, adaptiveWeight: 780)
        let editor = TestWindow.new(id: 3, parent: root)
        stack.isTabbed = true
        #expect(first.focusWindow() && editor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let saved = try capture().desks[0]
        reset()
        let next = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: next)
        let c = TestWindow.new(id: 33, parent: next)
        var windows: [UInt64: Window] = [1: a, 3: c]
        if bothOpen { windows[2] = TestWindow.new(id: 32, parent: next) }
        saved.restore(windows, frames: [:], active: true)
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.windowOrNil === c && !globalFocus.workspace.scrollingEnabled)
        #expect(!a.isHiddenInCorner && !c.isHiddenInCorner)
        let restored = try #require(a.parent as? TilingContainer)
        if bothOpen {
            let tabs = try #require(restored.visibleTabs)
            #expect(tabs.selected === a && tabs.windows.last === windows[2] && tabs.windows.count == 2)
            #expect(windows[2]?.isHiddenInCorner == true)
        } else {
            #expect(!restored.isTabbed && restored.visibleTabs == nil)
        }
    }

    @Test(arguments: [true, false])
    func restartWhileApartRestoresTabsAndOnlyReusesTheSlotForTheOriginalWindow(bothOpen: Bool) async throws {
        defer { DeskActions.reset() }
        config.enableNormalizationFlattenContainers = true
        let root = globalFocus.workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        #expect(first.focusWindow())
        root.isTabbed = true
        #expect(TiledTabActions(first)?.perform(.popRight) == true)
        try await layoutWorkspaces(enabled: true)
        let saved = try capture().desks[0]
        reset()
        config.enableNormalizationFlattenContainers = true
        let next = globalFocus.workspace.rootTilingContainer
        let a = TestWindow.new(id: 31, parent: next)
        let b = TestWindow.new(id: 32, parent: next)
        saved.restore(bothOpen ? [1: a, 2: b] : [2: b], frames: [:], active: true)
        try await layoutWorkspaces(enabled: true)
        #expect(!a.isHiddenInCorner && !b.isHiddenInCorner)
        #expect(a.focusWindow())
        let result = await parseCommand("join-with left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue == 0)
        try await layoutWorkspaces(enabled: true)
        let group = try #require(b.parent as? TilingContainer)
        let tabs = try #require(group.visibleTabs)
        #expect(tabs.windows == (bothOpen ? [a, b] : [b, a]))
        #expect(tabs.selected === a)
    }

    @Test func restartKeepsTheTilePreferenceAfterTheFormerTabClosedBeforeSaving() async throws {
        defer { DeskActions.reset() }
        config.enableNormalizationFlattenContainers = true
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root)
        let survivor = TestWindow.new(id: 2, parent: root)
        #expect(first.focusWindow())
        root.isTabbed = true
        #expect(TiledTabActions(first)?.perform(.popRight) == true)
        first.closeAxWindow()
        workspace.normalizeContainers()
        #expect(survivor.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let saved = try capture().desks[0]
        reset()
        config.enableNormalizationFlattenContainers = true
        let remaining = TestWindow.new(id: 32, parent: globalFocus.workspace.rootTilingContainer)
        saved.restore([2: remaining], frames: [:], active: true)
        let next = TestWindow.new(id: 33, parent: globalFocus.workspace.rootTilingContainer)
        #expect(next.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(!remaining.isHiddenInCorner && !next.isHiddenInCorner)
        let result = await parseCommand("join-with left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue == 0)
        try await layoutWorkspaces(enabled: true)
        let tabs = try #require((remaining.parent as? TilingContainer)?.visibleTabs)
        #expect(tabs.windows == [remaining, next] && tabs.selected === next)
    }
}
