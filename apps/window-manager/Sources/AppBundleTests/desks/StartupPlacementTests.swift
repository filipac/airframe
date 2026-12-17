@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct StartupPlacementTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.afterStartupCommand = .empty
        config.startupWorkspace = nil
    }

    private struct Display: MonitorInfo {
        let monitorAppKitNsScreenScreensId: Int
        let name: String
        let isMain: Bool
        let width: CGFloat = 1920
        let height: CGFloat = 1080
        var rect: Rect {
            Rect(topLeftX: CGFloat(monitorAppKitNsScreenScreensId - 1) * width, topLeftY: 0, width: width, height: height)
        }
        var visibleRect: Rect { rect }
    }

    @Test func explicitPreferenceBeatsNumericallyEarlierAssignmentsBeforeRegistration() throws {
        let prior = DeskTree.active
        defer { prior.activate() }
        let parsed = parseConfig("""
        config-version = 2
        startup-workspace = 'Z'
        after-startup-command = ['workspace 3']
        [workspace-to-monitor-force-assignment]
        3 = 'main'
        Z = 'main'
        """)
        #expect(parsed.errors.isEmpty)
        config = parsed.config
        let desk = DeskTree()
        desk.activate()
        #expect(mainMonitorInfo.visibleWorkspace.name == "Z")
        #expect(globalFocus.workspace.name == "Z")
        let windowFrame = Rect(topLeftX: 120, topLeftY: 140, width: 900, height: 750)
        #expect(desk.workspaceForNewWindow(windowFrame).name == "Z")
        #expect(desk.workspaceForNewWindow(nil).name == "Z")

        // Simulate a frontmost window matching an on-window-detected rule for workspace 3.
        let ruled = TestWindow.new(id: 1, parent: Workspace.get(byName: "3").rootTilingContainer)
        #expect(ruled.focusWindow())
        Workspace.garbageCollectUnusedWorkspaces()
        let unruled = TestWindow.new(id: 2, parent: desk.workspaceForNewWindow(windowFrame).rootTilingContainer)
        #expect(ruled.nodeWorkspace?.name == "3" && unruled.nodeWorkspace?.name == "Z")
        #expect(try desk.completeWindowInventory())
        #expect(desk.workspaceForNewWindow(windowFrame).name == "3")
    }

    @Test func legacyDirectHookIsReadAsAHintWithoutExecutingAnything() throws {
        let prior = DeskTree.active
        defer { prior.activate() }
        let parsed = parseConfig("""
        after-startup-command = ['workspace Z']
        [workspace-to-monitor-force-assignment]
        3 = 'main'
        Z = 'main'
        """)
        #expect(parsed.errors.isEmpty)
        config = parsed.config
        #expect(config.startupWorkspace == nil && config.preferredStartupWorkspace == "Z")
        let desk = DeskTree()
        desk.activate()
        #expect(desk.workspaceForNewWindow(nil).name == "Z")
        #expect(globalFocus.workspace.name == "Z")
        #expect(try desk.completeWindowInventory())
    }

    @Test func relativeConditionalAndMultiCommandHooksAreNotPlacementHints() {
        for value in ["['workspace next']", "['workspace --auto-back-and-forth Z']", "['workspace --fail-if-noop Z']",
                      "['workspace Z', 'workspace 3']", "['workspace Z && workspace 3']", "['exec-and-forget echo workspace Z']"] {
            let parsed = parseConfig("after-startup-command = \(value)")
            #expect(parsed.errors.isEmpty, "\(value)")
            #expect(parsed.config.preferredStartupWorkspace == nil, "\(value)")
        }
    }

    @Test func connectedAssignmentsBeatFallbacksAndNamesSortNaturallyOnEveryDisplay() throws {
        let displays: [MonitorInfo] = [
            Display(monitorAppKitNsScreenScreensId: 1, name: "Samsung", isMain: true),
            Display(monitorAppKitNsScreenScreensId: 2, name: "Dell", isMain: false),
            Display(monitorAppKitNsScreenScreensId: 3, name: "LG", isMain: false),
            Display(monitorAppKitNsScreenScreensId: 4, name: "Studio", isMain: false),
        ]
        let missing = try #require(MonitorDescription.pattern("Disconnected"))
        var selection = config
        selection.startupWorkspace = "Z"
        for display in displays {
            let match = try #require(MonitorDescription.pattern(display.name))
            let names = ["1", "3", "work10", "work2"]
            selection.workspaceToMonitorForceAssignment = [
                "1": [missing], "3": [missing, match], "work10": [match], "work2": [match],
            ]
            let candidates = names.map { Workspace.get(byName: $0) }
            #expect(selection.firstWorkspace(candidates, monitors: displays)?.name == "work2")
            #expect(selection.firstWorkspace(candidates.reversed(), monitors: displays)?.name == "work2")
            #expect(selection.firstWorkspace(Array(candidates.prefix(2)), monitors: displays)?.name == "3")
            if display.isMain {
                let withPreferred = candidates + [Workspace.get(byName: "Z")]
                #expect(selection.firstWorkspace(withPreferred, monitors: displays)?.name == "Z")
            }
        }
    }

    @Test func persistentWorkspaceBeatsDisconnectedAssignmentAndEmptyStub() {
        let prior = DeskTree.active
        defer { prior.activate() }
        config.persistentWorkspaces = ["work10", "work2"]
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(99)]]
        DeskTree().activate()
        #expect(globalFocus.workspace.name == "work2")
        #expect(mainMonitorInfo.visibleWorkspace.name == "work2")
    }

    @Test func newDesksUseCurrentPreferenceAndResumedDesksKeepTheirSelections() throws {
        let prior = DeskTree.active
        defer { prior.activate() }
        config.startupWorkspace = "Z"
        let first = DeskTree()
        first.activate()
        #expect(first.workspaceForNewWindow(nil).name == "Z")
        #expect(try first.completeWindowInventory())
        #expect(Workspace.get(byName: "A").focusWorkspace())

        config.startupWorkspace = "B"
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        #expect(globalFocus.workspace.name == "A" && first.workspaceForNewWindow(nil).name == "A")
        let second = DeskTree()
        second.activate()
        #expect(second.workspaceForNewWindow(nil).name == "B")
        #expect(try second.completeWindowInventory())
        #expect(Workspace.get(byName: "C").focusWorkspace())
        first.activate()
        #expect(globalFocus.workspace.name == "A" && mainMonitorInfo.visibleWorkspace.name == "A")
        #expect(first.initialWorkspaces == nil)
        second.activate()
        #expect(globalFocus.workspace.name == "C" && mainMonitorInfo.visibleWorkspace.name == "C")
        #expect(second.initialWorkspaces == nil)
    }

    @Test func cancellationAndInactiveDeskCannotConsumeInitialSelection() async throws {
        let prior = DeskTree.active
        defer { prior.activate() }
        config.startupWorkspace = "Z"
        let desk = DeskTree()
        desk.activate()
        let cancelled = Task { @MainActor in try desk.completeWindowInventory() }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(desk.initialWorkspaces != nil)
        #expect(Workspace.get(byName: "3").focusWorkspace())
        prior.activate()
        #expect(try !desk.completeWindowInventory())
        desk.activate()
        #expect(globalFocus.workspace.name == "3")
        #expect(desk.workspaceForNewWindow(nil).name == "Z")
        #expect(try desk.completeWindowInventory())
        #expect(desk.workspaceForNewWindow(nil).name == "3")
    }
}
