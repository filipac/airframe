@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DeskActionsTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.persistentWorkspaces = ["2", "C"]
        config.workspaceToMonitorForceAssignment = ["2": [.main]]
        config.gaps = .zero
        Workspace.forceAssignWorkspaces()
        _ = Workspace.get(byName: "2").focusWorkspace()
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        DeskActions.configure()
    }

    private func inventory(_ current: UInt64, second: Bool = true, separate: Bool = false) -> NativeSpaceInventory {
        var spaces = [NativeSpaceInventory.Space(id: 1, uuid: nil, type: 0)]
        if second { spaces.insert(.init(id: 2, uuid: "second", type: 0), at: 0) }
        spaces.append(.init(id: 99, uuid: "fullscreen", type: 4))
        var screens: [NativeSpaceInventory.Display] = [
            .init(id: "main", name: "Primary", isMain: true, current: current, spaces: spaces),
        ]
        if separate {
            for id in 3...5 {
                screens.append(.init(id: String(id), name: "Monitor \(id)", isMain: false, current: UInt64(id),
                                     spaces: [.init(id: UInt64(id), uuid: nil, type: 0)]))
            }
        }
        return NativeSpaceInventory(separateDisplays: separate, displays: screens)
    }

    private func startFollowing(_ id: UInt64 = 1, second: Bool = true, separate: Bool = false) {
        config.desks.followNativeSpaces = true
        DeskActions.configure(inventory: inventory(id, second: second, separate: separate), saved: [:])
    }

    @Test func movingALayoutDoesNotMergeMatchingWorkspacesAcrossDesks() async {
        defer { DeskActions.reset() }
        let home = globalFocus.workspace
        let browser = TestWindow.new(id: 1, parent: home.rootTilingContainer)
        #expect(browser.focusWindow())
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        let work = Workspace.get(byName: "C")
        let editor = TestWindow.new(id: 2, parent: work.rootTilingContainer)
        #expect(editor.focusWindow())
        #expect(await DeskActions.perform(.select, name: "Home") == nil)
        let command = parseCommand("move-workspace --workspace 2 C").cmdOrDie
        let outcome = await command.run(.defaultEnv, .emptyStdin)
        #expect(outcome.exitCode.rawValue == 0)
        #expect(home.isEffectivelyEmpty && globalFocus.windowOrNil === browser)
        #expect(globalFocus.workspace.name == "C" && globalFocus.workspace !== work)
        #expect(globalFocus.workspace.allLeafWindowsRecursive == [browser])
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        #expect(work.allLeafWindowsRecursive == [editor] && globalFocus.windowOrNil === editor)
    }

    @Test func refusesWholeLayoutTransferWhileOnNativeFullscreenSpace() async {
        defer { DeskActions.reset() }
        let home = globalFocus.workspace
        let browser = TestWindow.new(id: 1, parent: home.rootTilingContainer)
        startFollowing(99)
        #expect(DeskActions.suspended)
        let command = parseCommand("move-workspace --workspace 2 C").cmdOrDie
        let outcome = await command.run(.defaultEnv, .emptyStdin)
        #expect(outcome.exitCode.rawValue != 0)
        #expect(home.allLeafWindowsRecursive == [browser])
        #expect(Workspace.get(byName: "C").isEffectivelyEmpty)
    }

    @Test func previewReadsTheOtherDeskWithoutChangingFocusOrTheCommittedSnapshot() async throws {
        defer { DeskActions.reset() }
        let state = DesktopState()
        #expect(!state.status.capabilities.contains("desk-preview"))
        state.ready = true
        #expect(state.status.capabilities.contains("desk-preview"))
        let home = globalFocus.workspace
        let browser = TestWindow.new(id: 410, parent: home.rootTilingContainer)
        #expect(browser.focusWindow())
        // No desk is created by a first-visit preview.
        #expect(state.deskPreview("Work", instance: state.instance) == nil)
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        let work = Workspace.get(byName: home.name)
        let terminal = TestWindow.new(id: 411, parent: work.rootTilingContainer)
        let editor = TestWindow.new(id: 412, parent: work.rootTilingContainer)
        #expect(editor.focusWindow())
        _ = await parseCommand("group-zoom on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(await DeskActions.perform(.select, name: "Home") == nil)
        state.refresh()
        let before = try state.json(statusOnly: false)
        let live = DeskTree.active
        let current = state.revision
        #expect(state.deskPreview("Work", instance: nil) == nil)
        #expect(state.deskPreview("Work", instance: UUID()) == nil)
        #expect(state.deskPreview("Unknown", instance: state.instance) == nil)
        let preview = try #require(state.deskPreview("Work", instance: state.instance))
        #expect(preview.desks?.active == "Work")
        #expect(preview.revision == current)
        #expect(preview.focusedWindow == editor.windowId.rawId)
        #expect(preview.focusedMonitor == work.workspaceMonitorInfo.monitorId_oneBased)
        let target = try #require(preview.workspaces.first { $0.focused })
        #expect(target.name == home.name && target.zoomed && target.visible)
        #expect(target.groups.count == 2 && target.groups[target.activeGroup ?? 0].recent == editor.windowId.rawId)
        #expect(Set(preview.windows.map(\.id)) == [terminal.windowId.rawId, editor.windowId.rawId])
        #expect(preview.windows.first { $0.id == terminal.windowId.rawId }?.suppressedByZoom == true)
        #expect(try state.json(statusOnly: false) == before)
        #expect(state.revision == current && DeskTree.active === live)
        #expect(DeskActions.state?.active == "Home")
        #expect(globalFocus.workspace === home && globalFocus.windowOrNil === browser)
        #expect(state.deskPreview("Home", instance: state.instance)?.windows.map(\.id) == [browser.windowId.rawId])
    }

    @Test func zoomAndFocusAreLocalToEachDesk() async throws {
        defer { DeskActions.reset() }
        let home = globalFocus.workspace
        let browser = TestWindow.new(id: 11, parent: home.rootTilingContainer, adaptiveWeight: 3)
        let editor = TestWindow.new(id: 12, parent: home.rootTilingContainer, adaptiveWeight: 2)
        #expect(browser.focusWindow())
        _ = await parseCommand("group-zoom on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(home.isGroupZoomed)
        let weight = browser.getWeight(.h)
        #expect(DeskActions.state?.active == "Home")
        #expect(await DeskActions.perform(.next, name: "Work") == nil)
        let work = Workspace.get(byName: "2")
        #expect(work !== home)
        #expect(!work.isGroupZoomed)
        let mail = TestWindow.new(id: 21, parent: work.rootTilingContainer)
        #expect(mail.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(!mail.isHiddenInCorner && editor.isHiddenInCorner && browser.isHiddenInCorner)
        #expect(await DeskActions.perform(.prev, name: "Home") == nil)
        try await layoutWorkspaces(enabled: true)
        #expect(globalFocus.workspace === home)
        #expect(globalFocus.windowOrNil === browser)
        #expect(home.isGroupZoomed)
        #expect(browser.getWeight(.h) == weight)
        #expect(mail.isHiddenInCorner && editor.isHiddenInCorner && !browser.isHiddenInCorner)
        try await layoutWorkspaces(enabled: false)
        #expect(!mail.isHiddenInCorner && !editor.isHiddenInCorner && !browser.isHiddenInCorner)
    }

    @Test func sendKeepsWorkspaceAndAssignedDisplayWithoutTakingFocus() async throws {
        defer { DeskActions.reset() }
        let source = Workspace.get(byName: "2")
        let browser = TestWindow.new(id: 110, parent: source.rootTilingContainer)
        let other = TestWindow.new(id: 111, parent: source.rootTilingContainer)
        #expect(browser.focusWindow())
        #expect(await DeskActions.perform(.send, name: "Work") == nil)
        #expect(globalFocus.windowOrNil === other)
        #expect(Workspace.get(byName: "2") === source)
        #expect(source.allLeafWindowsRecursive == [other])
        #expect(browser.nodeWorkspace?.name == "2")
        #expect(browser.nodeWorkspace !== source)
        #expect(browser.nodeWorkspace?.workspaceMonitorInfo.isMain == true)
        #expect(DeskActions.state?.active == "Home")
        #expect(DeskActions.validationError(for: DesksConfig()) != nil)
        try await layoutWorkspaces(enabled: true)
        #expect(browser.isHiddenInCorner)
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        #expect(Workspace.get(byName: "2").allLeafWindowsRecursive == [browser])
        #expect(browser.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(!browser.isHiddenInCorner && other.isHiddenInCorner)
        #expect(await DeskActions.perform(.send, name: "Home") == nil)
        #expect(browser.nodeWorkspace === source)
        #expect(await DeskActions.perform(.select, name: "Home") == nil)
        #expect(DeskActions.validationError(for: DesksConfig()) == nil)
    }

    @Test func sendRetainsFloatingWindowAndRejectsBadDestinations() async {
        defer { DeskActions.reset() }
        #expect(await DeskActions.perform(.send, name: "Work") != nil)
        let workspace = globalFocus.workspace
        let floating = TestWindow.new(id: 5, parent: workspace.rootTilingContainer)
        _ = floating.unbindFromParent()
        floating.bindAsFloatingWindow(to: workspace)
        #expect(floating.focusWindow())
        #expect(await DeskActions.perform(.send, name: "Home") != nil)
        #expect(await DeskActions.perform(.send, name: "Invalid") != nil)
        #expect(await DeskActions.perform(.send, name: "Work") == nil)
        #expect(floating.isFloating && floating.nodeWorkspace?.name == "2")
    }

    @Test func sendByIDMovesOnlyTheClickedWindowAndNeverFollowsIt() async {
        defer { DeskActions.reset() }
        let source = globalFocus.workspace
        let browser = TestWindow.new(id: 200, parent: source.rootTilingContainer)
        let editor = TestWindow.new(id: 201, parent: source.rootTilingContainer)
        #expect(editor.focusWindow())
        let command = parseCommand("desk send --window-id 200 Work").cmdOrDie
        let first = await command.run(.defaultEnv, .emptyStdin)
        #expect(first.exitCode.rawValue == 0)
        #expect(DeskActions.state?.active == "Home")
        #expect(globalFocus.windowOrNil === editor)
        #expect(source.allLeafWindowsRecursive == [editor])
        #expect(browser.nodeWorkspace?.name == source.name && browser.nodeWorkspace !== source)
        #expect(browser.nodeWorkspace?.workspaceMonitorInfo.isMain == true)
        let stale = await command.run(.defaultEnv, .emptyStdin)
        #expect(stale.exitCode.rawValue != 0)
        #expect(editor.nodeWorkspace === source)
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        #expect(Workspace.get(byName: source.name).allLeafWindowsRecursive == [browser])
    }

    @Test func linkedSelectionWaitsForMacOSAndPreservesBothTrees() async throws {
        defer { DeskActions.reset() }
        startFollowing()
        let home = globalFocus.workspace
        let window = TestWindow.new(id: 205, parent: home.rootTilingContainer)
        #expect(window.focusWindow())
        var screen = inventory(1)
        var steps: [NativeSpaceSwitch.Direction] = []
        let navigator = NativeSpaceSwitch(
            inventory: { screen },
            post: { direction, _ in
                #expect(DeskActions.suspended)
                if direction == .right {
                    let state = DesktopState()
                    state.ready = true
                    let duringSlide = state.deskPreview("Home", instance: state.instance)
                    #expect(duringSlide?.windows.first?.id == window.windowId.rawId)
                    #expect(duringSlide?.desks?.suspended == false)
                    #expect(DeskActions.state?.active == "Work")
                }
                steps.append(direction)
                return nil
            },
            wait: { _ in
                #expect(!DeskActions.canMoveLayout)
                DeskActions.nativeDisplayChanged()
                #expect(await DeskActions.perform(.select, name: "Home") != nil)
                screen = inventory(steps.count == 1 ? 2 : 1)
            },
        )
        #expect(await DeskActions.perform(.select, name: "Work", navigator: navigator) == nil)
        #expect(steps == [.left])
        #expect(!DeskActions.suspended && DeskActions.state?.active == "Work")
        #expect(globalFocus.workspace !== home)
        #expect(DeskActions.restoringNativeSpace)
        try await layoutWorkspaces(enabled: true)
        #expect(DeskActions.restoringNativeSpace)
        try await layoutWorkspaces(enabled: true, afterInventory: true)
        #expect(!DeskActions.restoringNativeSpace)
        #expect(await DeskActions.perform(.next, name: "Home", navigator: navigator) == nil)
        #expect(steps == [.left, .right])
        #expect(DeskActions.state?.active == "Home")
        #expect(globalFocus.windowOrNil === window)
        #expect(await DeskActions.perform(.select, name: "Home", navigator: navigator) == nil)
        #expect(steps.count == 2)
    }

    @Test func unconfirmedSwitchKeepsSourceUsableAndNeverRepeatsTheShortcut() async {
        defer { DeskActions.reset() }
        startFollowing()
        var steps = 0
        let home = globalFocus.workspace
        let navigator = NativeSpaceSwitch(inventory: { inventory(1) }, post: { _, _ in steps += 1; return nil }, wait: { _ in })
        let issue = await DeskActions.perform(.next, name: "Work", navigator: navigator)
        #expect(issue?.contains("did not confirm") == true)
        #expect(steps == 1)
        #expect(DeskActions.canMoveLayout && DeskActions.state?.active == "Home")
        #expect(globalFocus.workspace === home)
    }

    @Test func nativeSwipesSettleWithoutAnOptimisticReveal() async throws {
        defer { DeskActions.reset() }
        startFollowing()
        DeskActions.reconcile(inventory(2))
        #expect(DeskActions.restoringNativeSpace)
        let cancelled = Task { @MainActor in
            DeskActions.didFinishNativeLayout()
        }
        cancelled.cancel()
        await cancelled.value
        #expect(DeskActions.restoringNativeSpace)
        try await layoutWorkspaces(enabled: true, afterInventory: true)
        #expect(!DeskActions.restoringNativeSpace)
    }

    @Test func aNativeSwipeSelectsItsOwnLayoutWithoutMovingAnyWindows() async throws {
        defer { DeskActions.reset() }
        startFollowing()
        let home = globalFocus.workspace
        let personal = TestWindow.new(id: 23, parent: home.rootTilingContainer)
        #expect(personal.focusWindow())
        #expect(DeskActions.state?.linked == true)
        DeskActions.reconcile(inventory(2))
        #expect(DeskActions.state?.active == "Work")
        #expect(home !== Workspace.get(byName: "2"))
        #expect(Workspace.get(byName: "2").allLeafWindowsRecursive.isEmpty)
        let job = TestWindow.new(id: 24, parent: Workspace.get(byName: "2").rootTilingContainer)
        #expect(job.focusWindow())
        DeskActions.reconcile(inventory(99))
        #expect(DeskActions.suspended)
        #expect(await DeskActions.perform(.bind, name: "Home") != nil)
        #expect(DeskActions.state?.active == "Work")
        DeskActions.reconcile(inventory(1))
        #expect(!DeskActions.suspended)
        #expect(globalFocus.windowOrNil === personal)
        #expect(job.nodeWorkspace !== personal.nodeWorkspace)
        DeskActions.reconcile(inventory(2))
        #expect(globalFocus.windowOrNil === job)
    }

    @Test func rebindingTwoOccupiedDesktopsKeepsTheTreesAndWindowsIntact() async {
        defer { DeskActions.reset() }
        startFollowing()
        let first = TestWindow.new(id: 31, parent: globalFocus.workspace.rootTilingContainer)
        #expect(first.focusWindow())
        DeskActions.reconcile(inventory(2))
        let second = TestWindow.new(id: 32, parent: globalFocus.workspace.rootTilingContainer)
        #expect(second.focusWindow())
        #expect(await DeskActions.perform(.bind, name: "Home") == nil)
        #expect(DeskActions.state?.active == "Home")
        #expect(globalFocus.windowOrNil === second)
        DeskActions.reconcile(inventory(1))
        #expect(DeskActions.state?.active == "Work")
        #expect(globalFocus.windowOrNil === first)
    }

    @Test func aSingleNativeDesktopStillAllowsTwoVirtualDesksAcrossFourScreens() async {
        defer { DeskActions.reset() }
        startFollowing(second: false, separate: true)
        #expect(DeskActions.state?.desktopCount == 1)
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        #expect(DeskActions.state?.linked == false)
        DeskActions.reconcile(inventory(1, second: false, separate: true), changed: false)
        #expect(DeskActions.state?.active == "Work")
        #expect(await DeskActions.perform(.select, name: "Home") == nil)
        #expect(DeskActions.state?.linked == true)
    }

    @Test func hotReloadRemovingAnEmptyDeskDoesNotReplaceAPopulatedTree() async {
        defer { DeskActions.reset() }
        let kept = TestWindow.new(id: 47, parent: globalFocus.workspace.rootTilingContainer)
        #expect(kept.focusWindow())
        #expect(await DeskActions.perform(.select, name: "Work") == nil)
        let new = DesksConfig(enabled: true, names: ["Home", "Away"], followNativeSpaces: false)
        #expect(DeskActions.validationError(for: new) == nil)
        config.desks = new
        DeskActions.configure()
        #expect(globalFocus.windowOrNil === kept)
        #expect(DeskActions.state?.active == "Home")
    }

    @Test func deskParserMakesUnsupportedOperationsExplicit() async {
        defer { DeskActions.reset() }
        for command in ["desk select Work --window-id 8", "desk list --window-id 4", "desk send --window-id nope Work",
                        "desk bind Work --window-id 9", "desk next --window-id 7", "desk", "desk send", "desk list Work", "desk prev --json", "desk bind", "desk next Work"] {
            #expect(parseCommand(command).errorOrNil != nil, "\(command)")
        }
        for command in ["desk list", "desk list --json", "desk select Work", "desk prev", "desk next", "desk bind Work", "desk send Work"] {
            #expect(parseCommand(command).cmdOrNil != nil, "\(command)")
        }
        let result = await parseCommand("desk list --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue == 0)
        let data = Data(result.stdout.joined().utf8)
        let state = try? JSONDecoder().decode(DeskMenuState.self, from: data)
        #expect(state == DeskActions.state)
    }
}

