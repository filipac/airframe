@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveWorkspaceCommandTest {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.persistentWorkspaces = ["3", "Z"]
        config.gaps = .zero
        config.singleWindowAspectRatio = nil
        _ = Workspace.get(byName: "3").focusWorkspace()
    }

    private func run(_ command: String, succeeds: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect((result.exitCode.rawValue == 0) == succeeds, "\(command)", sourceLocation: sourceLocation)
    }

    private struct ExtraDisplay: MonitorInfo, Sendable {
        let monitorAppKitNsScreenScreensId = 2
        let name = "Portable"
        let isMain = false
        let width: CGFloat = 1280
        let height: CGFloat = 800
        var rect: Rect { Rect(topLeftX: 1920, topLeftY: 0, width: width, height: height) }
        var visibleRect: Rect { rect }
    }

    @Test func parsesNamedSourcesAndRejectsBadDestinations() {
        for command in ["move-workspace Z", "move-workspace --workspace 3 Z", "move-workspace --workspace 3 -- Z"] {
            #expect(parseCommand(command).cmdOrNil != nil, "\(command)")
        }
        for command in ["move-workspace", "move-workspace --workspace 3", "move-workspace Z X",
                        "move-workspace next", "move-workspace --window-id 1 Z", "move-workspace --workspace 3 --workspace Z Q"] {
            #expect(parseCommand(command).errorOrNil != nil, "\(command)")
        }
    }

    @Test func roundTripKeepsAccordionWeightsFocusZoomCenterAndFloatingFrame() async throws {
        let source = globalFocus.workspace
        let destination = Workspace.get(byName: "Z")
        _ = destination.rootTilingContainer
        _ = destination.floatingWindowsContainer
        let root = source.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 1152, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: group, adaptiveWeight: 300)
        let second = TestWindow.new(id: 2, parent: group, adaptiveWeight: 700)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 768)
        let floatingRect = Rect(topLeftX: 250, topLeftY: 200, width: 580, height: 410)
        let panel = TestWindow.new(id: 4, parent: source.floatingWindowsContainer, rect: floatingRect)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        func frame(_ rect: Rect?) -> [CGFloat]? {
            rect.map { [$0.minX, $0.minY, $0.width, $0.height] }
        }
        let original = source.allLeafWindowsRecursive.map { frame($0.lastAppliedLayoutPhysicalRect) }
        let order = Array(source._mruChildren)
        await run("group-zoom on")
        await run("center-focus on")
        try await layoutWorkspaces(enabled: true)
        await run("move-workspace --workspace 3 -- Z")
        try await layoutWorkspaces(enabled: true)
        #expect(source.isEffectivelyEmpty && !source.isVisible)
        #expect(source.zoomedGroupContainer == nil && source.centerFocusTarget == nil)
        #expect(destination === globalFocus.workspace && destination.isVisible)
        #expect(destination.centerFocusedWindow === first && destination.isGroupZoomed)
        #expect(globalFocus.windowOrNil === first)
        #expect(destination.rootTilingContainer === root)
        #expect(root.children == [group, editor] && group.children == [first, second])
        #expect(Array(destination._mruChildren) == order)
        #expect(panel.nodeWorkspace === destination && panel.isFloating)
        #expect(group.hWeight == 1152 && editor.hWeight == 768)
        #expect(group.layout == .accordion && group.orientation == .v && group.mostRecentChild === first)
        await run("center-focus off")
        await run("group-zoom off")
        try await layoutWorkspaces(enabled: true)
        let restored = try await panel.getAxRect(.nonCancellable)
        #expect(frame(restored) == frame(floatingRect))
        #expect(destination.allLeafWindowsRecursive.map { frame($0.lastAppliedLayoutPhysicalRect) } == original)
        await run("move-workspace 3")
        #expect(source.rootTilingContainer === root && destination.isEffectivelyEmpty)
        #expect(globalFocus.windowOrNil === first && globalFocus.workspace === source)
    }

    @Test func rejectsInvalidOrOccupiedTargetsBeforeChangingEitherTree() async {
        let source = globalFocus.workspace
        await run("move-workspace --workspace missing Z", succeeds: false)
        await run("move-workspace other", succeeds: false)
        #expect(DeskTree.active.workspaces["missing"] == nil && DeskTree.active.workspaces["other"] == nil)
        let window = TestWindow.new(id: 1, parent: source.rootTilingContainer)
        #expect(window.focusWindow())
        await run("move-workspace 3", succeeds: false)
        let target = Workspace.get(byName: "Z")
        let occupied = TestWindow.new(id: 2, parent: target.floatingWindowsContainer)
        await run("move-workspace Z", succeeds: false)
        occupied.bind(to: target.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        await run("move-workspace Z", succeeds: false)
        occupied.bind(to: target.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        await run("move-workspace Z", succeeds: false)
        #expect(target.allLeafWindowsRecursive == [occupied])
        #expect(source.allLeafWindowsRecursive == [window])
        #expect(globalFocus.workspace === source && globalFocus.windowOrNil === window)
        #expect(source.isVisible && !target.isVisible)
    }

    @Test func backgroundSourceAndDestinationDoNotStealFocusAndUndoRecreatesCollectedSource() async {
        config.persistentWorkspaces = []
        let source = globalFocus.workspace
        let a = TestWindow.new(id: 1, parent: source.rootTilingContainer)
        let active = Workspace.get(byName: "T")
        let b = TestWindow.new(id: 2, parent: active.rootTilingContainer)
        #expect(b.focusWindow())
        await run("move-workspace --workspace 3 Z")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(DeskTree.active.workspaces["3"] == nil)
        #expect(globalFocus.workspace === active && globalFocus.windowOrNil === b)
        #expect(a.nodeWorkspace?.name == "Z" && a.nodeWorkspace?.isVisible == false)
        await run("move-workspace --workspace Z 3")
        #expect(a.nodeWorkspace?.name == "3" && globalFocus.windowOrNil === b)
    }

    @Test func visibleSourceOnAnotherDisplayRevealsDestinationAndKeepsCurrentFocus() async {
        await TestDisplays.$additional.withValue([ExtraDisplay()]) {
            defer { DeskTree.active.monitors.removeValue(forKey: ExtraDisplay().rect.topLeftCorner) }
            let source = globalFocus.workspace
            let a = TestWindow.new(id: 1, parent: source.rootTilingContainer)
            let active = Workspace.get(byName: "T")
            #expect(ExtraDisplay().setVisibleWorkspace(active))
            let b = TestWindow.new(id: 2, parent: active.rootTilingContainer)
            #expect(b.focusWindow())
            await run("move-workspace --workspace 3 Z")
            #expect(mainMonitorInfo.visibleWorkspace.name == "Z")
            #expect(ExtraDisplay().visibleWorkspace === active)
            #expect(globalFocus.windowOrNil === b && globalFocus.workspace === active)
            #expect(a.nodeWorkspace === mainMonitorInfo.visibleWorkspace)
            #expect(mainMonitorInfo.setVisibleWorkspace(active))
        }
    }

    @Test func differentMonitorUsesAssignedDisplayAndScalesInsteadOfEqualizing() async throws {
        try await TestDisplays.$additional.withValue([ExtraDisplay()]) {
            let source = globalFocus.workspace
            defer {
                config.workspaceToMonitorForceAssignment = [:]
                _ = mainMonitorInfo.bindWorkspace(Workspace.get(byName: "Z"))
                _ = source.focusWorkspace()
                DeskTree.active.monitors.removeValue(forKey: ExtraDisplay().rect.topLeftCorner)
            }
            config.workspaceToMonitorForceAssignment = ["Z": [.sequenceNumber(2)]]
            let a = TestWindow.new(id: 1, parent: source.rootTilingContainer, adaptiveWeight: 1440)
            let b = TestWindow.new(id: 2, parent: source.rootTilingContainer, adaptiveWeight: 480)
            #expect(b.focusWindow())
            await run("move-workspace Z")
            let destination = globalFocus.workspace
            #expect(destination.name == "Z" && destination.workspaceMonitorInfo.name == "Portable")
            #expect(globalFocus.windowOrNil === b)
            try await layoutWorkspaces(enabled: true)
            #expect(a.hWeight == 960 && b.hWeight == 320)
            #expect(!destination.scaleWeightsOnNextLayout)
            await run("move-workspace 3")
            try await layoutWorkspaces(enabled: true)
            #expect(a.hWeight == 1440 && b.hWeight == 480)
            #expect(globalFocus.workspace === source && globalFocus.windowOrNil === b)
        }
    }
}
