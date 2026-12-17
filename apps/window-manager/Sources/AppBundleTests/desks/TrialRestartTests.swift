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
}
