@testable import AppBundle
import AirframeProtocol
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DeskScreenModeTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.workspaceToMonitorForceAssignment = [:]
        config.persistentWorkspaces = ["C", "Z"]
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        DeskActions.configure()
        _ = Workspace.get(byName: "C").focusWorkspace()
    }

    private func run(_ command: String) async {
        let reply = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(reply.exitCode.rawValue == 0, "\(command)")
    }

    @Test func optionScrollDefaultsCanBeDisabledReversedOrBounded() {
        defer { DeskActions.reset() }
        let base = parseConfig("{}", json5: true).config.desks
        #expect(base.optionScroll && !base.invertOptionScroll)
        #expect(globalFocus.workspace.wrapOptionScroll)
        let parsed = parseConfig("""
        {desks:{'option-scroll':false,'invert-option-scroll':true,'wrap-option-scroll':false}}
        """, json5: true)
        #expect(parsed.errors.isEmpty && !parsed.config.desks.optionScroll && parsed.config.desks.invertOptionScroll)
        #expect(parsed.config.desks.scrolling.wrapOptionScroll == false)
        #expect(!parseConfig("{desks:{'option-scroll':42}}", json5: true).errors.isEmpty)
        #expect(!parseConfig("{desks:{'wrap-option-scroll':'false'}}", json5: true).errors.isEmpty)
    }

    @Test func modeBelongsToTheNamedWorkspaceOnThisDesk() async {
        defer { DeskActions.reset() }
        let current = globalFocus.workspace
        let z = Workspace.get(byName: "Z")
        await run("desk mode scrolling --workspace C")
        #expect(current.scrollingEnabled && !z.scrollingEnabled)
        await run("desk select Work")
        #expect(!Workspace.get(byName: "C").scrollingEnabled && current.scrollingEnabled)
        await run("desk select Home")
        #expect(globalFocus.workspace === current)
        await run("desk mode config --workspace C")
        #expect(!current.scrollingEnabled && !z.scrollingEnabled)
    }

    @Test func workspaceBeatsDisplayAndDeskAndReloadPreservesUnrelatedChoices() async {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let z = Workspace.get(byName: "Z")
        await run("desk mode scrolling")
        #expect(c.scrollingEnabled && z.scrollingEnabled)
        await run("desk mode tiling --monitor 1")
        #expect(!c.scrollingEnabled && !z.scrollingEnabled)
        await run("desk mode scrolling --workspace C")
        #expect(c.scrollingEnabled && !z.scrollingEnabled)
        await run("desk mode config --monitor focused")
        #expect(c.scrollingEnabled && z.scrollingEnabled)
        await run("desk mode tiling")
        #expect(c.scrollingEnabled && !z.scrollingEnabled)
        config.desks.screenModes["Work"] = .init(defaultMode: .scrolling)
        DeskActions.configure()
        #expect(c.scrollingEnabled)
        config.desks.screenModes["Home"] = .init(defaultMode: .tiling, workspaces: ["Z": .scrolling])
        DeskActions.configure()
        #expect(!c.scrollingEnabled && z.scrollingEnabled)
        #expect(DeskActions.modeOverrides.isEmpty)
        let result = await parseCommand("desk mode scrolling --monitor 999").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue != 0 && !c.scrollingEnabled)
    }

    @Test func parserSupportsDeskScopedWorkspacesAndRejectsTypos() {
        defer { DeskActions.reset() }
        let parsed = parseConfig("""
            {desks: {enabled:true, 'screen-modes': {
                Personal: {default:'tiling', workspaces:{C:'scrolling'},
                    displays:{'Portrait':'scrolling'}},
                Work:{default:'scrolling',workspaces:{C:'tiling'}},
            }, names:['Personal','Work']}}
            """, json5: true)
        #expect(parsed.errors.isEmpty)
        #expect(parsed.config.desks.screenModes["Personal"]?.workspaces["C"] == .scrolling)
        #expect(parsed.config.desks.screenModes["Work"]?.workspaces["C"] == .tiling)
        #expect(parsed.config.desks.screenModes["Personal"]?.displays["Portrait"] == .scrolling)
        for value in ["{Other:{}}", "{Home:{default:'scroll'}}", "{Home:{workspaces:[]}}",
                      "{Work:{displays:{Laptop:'tiles'}}}", "{Home:{workspace:{}}}", "{Home:null}"] {
            #expect(!parseConfig("{desks:{'screen-modes':\(value)}}", json5: true).errors.isEmpty)
        }
        let newer = parseConfig("{desks:{'screen-modes':{Home:{workspaces:{C:'scrolling'}}}}}", json5: true)
        let old = parseConfig("{}", json5: true)
        #expect(ConfigChanges.describe(from: old.config, to: newer.config).contains("Home · C → Scrolling"))
        for bad in ["desk mode", "desk mode flip", "desk mode scrolling --monitor 0",
                    "desk mode scrolling --monitor 1 --workspace C", "desk mode config --json",
                    "desk mode scrolling --window-id 1", "desk send Home --workspace C", "desk list --monitor 1"] {
            #expect(parseCommand(bad).errorOrNil != nil, "\(bad)")
        }
    }

    @Test func snapshotExposesViewportAndWidthChangesEvenAtTheSameIndex() async throws {
        defer { DeskActions.reset() }
        await run("desk mode scrolling --workspace C")
        let root = globalFocus.workspace.rootTilingContainer
        let first = TestWindow.new(id: 5, parent: root)
        _ = TestWindow.new(id: 6, parent: root)
        _ = TestWindow.new(id: 7, parent: root)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let state = DesktopState()
        state.ready = true
        state.refresh()
        let revision = state.revision
        let previous = try #require(state.deskPreview("Home", instance: state.instance))
        let space = try #require(previous.workspaces.first { $0.name == "C" })
        #expect(space.screenMode == "scrolling" && space.scrollingVisibleCount == 2 && space.scrollingFirst == 0)
        #expect(space.scrollingWidths == [0.5, 0.5, 0.5])
        await run("resize width -40")
        state.refresh()
        #expect(state.revision > revision)
    }

    @Test func visibleCountAppliesOnlyToTheTargetDeskAndWorkspace() async throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let z = Workspace.get(byName: "Z")
        await run("desk mode scrolling --workspace C --columns 3")
        #expect(c.scrollingCapacity == 3 && z.scrollingCapacity == 2)
        let state = DesktopState()
        state.ready = true
        state.refresh()
        let empty = try #require(state.deskPreview("Home", instance: state.instance))
        #expect(empty.workspaces.first { $0.name == "C" }?.scrollingCapacity == 3)

        let root = c.rootTilingContainer
        let stack = TilingContainer(parent: root, adaptiveWeight: 740, .v, .tiles, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: stack)
        let second = TestWindow.new(id: 2, parent: stack)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 510)
        let mail = TestWindow.new(id: 4, parent: root, adaptiveWeight: 430)
        let fourth = TestWindow.new(id: 5, parent: root, adaptiveWeight: 240)
        #expect(second.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let view = try #require(c.scrollingViewport)
        #expect(view.visibleCount == 3 && view.columns.count == 4 && view.capacity == 3)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner && !mail.isHiddenInCorner)
        #expect(fourth.isHiddenInCorner)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == editor.lastAppliedLayoutPhysicalRect?.width)
        await run("resize width 840")
        #expect(c.scrollingViewport?.preferredWidths.first != view.preferredWidths.first)
        #expect(c.scrollingViewport?.capacity == 3)
        await run("desk mode scrolling --columns 3 --workspace C")
        #expect(c.scrollingViewport?.preferredWidths == view.preferredWidths)
        for count in 1...5 {
            await run("desk mode scrolling --workspace C --columns \(count)")
            try await layoutWorkspaces(enabled: true)
            #expect(c.scrollingViewport?.visibleCount == min(count, 4))
            #expect(c.scrollingViewport?.capacity == count)
        }
        let new = TestWindow.new(id: 6, parent: root)
        #expect(new.scrollingFraction == nil && c.scrollingViewport?.visibleCount == 5)
        await run("desk select Work")
        #expect(Workspace.get(byName: "C").scrollingCapacity == 2)
        await run("desk select Home")
        #expect(c.scrollingCapacity == 5)
        await run("desk mode config --workspace C")
        #expect(!c.scrollingEnabled && c.scrollingCapacity == 2 && DeskActions.modeOverrides.isEmpty)
    }

    @Test func countValidationAndConfigReload() async throws {
        defer { DeskActions.reset() }
        let json = "{desks:{enabled:true,'screen-modes':{Home:{workspaces:{C:'scrolling'},columns:{C:3}}}}}"
        let parsed = parseConfig(json, json5: true)
        #expect(parsed.errors.isEmpty)
        let c = globalFocus.workspace
        config.desks.screenModes = parsed.config.desks.screenModes
        DeskActions.configure()
        #expect(c.scrollingCapacity == 3 && c.scrollingEnabled)
        let first = TestWindow.new(id: 501, parent: c.rootTilingContainer)
        TestWindow.new(id: 502, parent: c.rootTilingContainer)
        #expect(first.focusWindow())
        #expect(c.scrollingViewport?.capacity == 3)
        await run("desk mode scrolling --workspace C --columns 1")
        #expect(c.scrollingViewport?.capacity == 1)
        let saved = config
        config.desks.screenModes["Home"]?.columns = ["C": 4]
        DeskActions.configure()
        #expect(c.scrollingViewport?.capacity == 4)
        #expect(ConfigChanges.describe(from: saved, to: config).contains("Home · C → 4 columns"))
        for bad in ["0", "6", "1.5", "'3'", "true", "[]"] {
            let input = json.replacingOccurrences(of: "C:3", with: "C:\(bad)")
            #expect(!parseConfig(input, json5: true).errors.isEmpty)
        }
        for bad in ["desk mode scrolling --columns 2", "desk mode tiling --workspace C --columns 2",
                    "desk mode scrolling --workspace C --columns 6", "desk mode scrolling --workspace C --columns -1",
                    "desk mode config --columns 1 --workspace X", "desk list --columns 2",
                    "desk mode scrolling --workspace C --columns 3.2", "desk mode scrolling --workspace C --columns"] {
            #expect(parseCommand(bad).errorOrNil != nil, "\(bad)")
        }
    }

    @Test func maximumTracksOpenColumnsWithoutLeavingEmptySlots() async throws {
        defer { DeskActions.reset() }
        config.gaps = .zero
        config.singleWindowAspectRatio = nil
        let c = globalFocus.workspace
        let root = c.rootTilingContainer
        await run("desk mode scrolling --workspace C --columns 3")
        let first = TestWindow.new(id: 1, parent: root)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 1920)
        let second = TestWindow.new(id: 2, parent: root)
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 960)
        #expect(second.lastAppliedLayoutPhysicalRect?.width == 960)
        #expect(c.scrollingViewport?.capacity == 3 && c.scrollingViewport?.indicator == nil)
        let third = TestWindow.new(id: 3, parent: root)
        try await layoutWorkspaces(enabled: true)
        #expect([first, second, third].allSatisfy { $0.lastAppliedLayoutPhysicalRect?.width == 640 })
        let fourth = TestWindow.new(id: 4, parent: root)
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(fourth.isHiddenInCorner && c.scrollingViewport?.indicator != nil)
        #expect(fourth.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(first.isHiddenInCorner && !fourth.isHiddenInCorner)
        fourth.closeAxWindow()
        third.closeAxWindow()
        #expect(first.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(c.scrollingViewport?.preferredWidths == [0.5, 0.5])
        #expect(c.scrollingViewport?.firstIndex == 0 && c.scrollingViewport?.capacity == 3)
        second.closeAxWindow()
        try await layoutWorkspaces(enabled: true)
        #expect(first.lastAppliedLayoutPhysicalRect?.width == 1920 && first.scrollingFraction == nil)
    }

    @Test func countsVerticalStackOnceAndKeepsLimitWithNarrowManualColumns() async throws {
        defer { DeskActions.reset() }
        let c = globalFocus.workspace
        let root = c.rootTilingContainer
        let group = TilingContainer(parent: root, adaptiveWeight: 800, .v, .tiles, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: group)
        TestWindow.new(id: 2, parent: group)
        let second = TestWindow.new(id: 3, parent: root)
        #expect(first.focusWindow())
        await run("desk mode scrolling --workspace C --columns 3")
        try await layoutWorkspaces(enabled: true)
        #expect(c.scrollingViewport?.preferredWidths == [0.5, 0.5])
        let third = TestWindow.new(id: 4, parent: root)
        let fourth = TestWindow.new(id: 5, parent: root)
        for column in [group, second, third, fourth] as [TreeNode] { column.scrollingFraction = 0.2 }
        try await layoutWorkspaces(enabled: true)
        #expect(c.scrollingViewport?.geometry.range == 0..<3)
        #expect(fourth.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(c.scrollingViewport?.geometry.range == 1..<4)
        #expect(first.isHiddenInCorner && !fourth.isHiddenInCorner)
    }

    @Test func columnCommandsAreDiscoverableAndSnapshotsReportTheProjection() async throws {
        defer { DeskActions.reset() }
        for bad in ["column", "column center again", "column full", "column cycle-width --window-id unknown"] {
            #expect(parseCommand(bad).errorOrNil != nil, "\(bad)")
        }
        let root = globalFocus.workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let selected = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root)
        #expect(selected.focusWindow())
        await run("desk mode scrolling --workspace C --columns 2")
        await run("column center")
        await run("column full-width")
        try await layoutWorkspaces(enabled: true)
        let state = DesktopState()
        state.ready = true
        state.refresh()
        let space = try #require(state.deskPreview("Home", instance: state.instance)?.workspaces.first { $0.name == "C" })
        #expect(space.scrollingCentered == true && space.scrollingFullWidthColumn == 1)
        #expect(space.scrollingFocusedColumn == 1 && space.scrollingVisibleCount == 1)
        #expect(space.scrollingCapacity == 2 && space.scrollingWidths == [0.5, 0.5, 0.5])
    }

    @Test func pinTraversalCanFollowTheConfigOrOverrideItOnJustOneWorkspace() async {
        defer { DeskActions.reset() }
        #expect(parseConfig("{}", json5: true).config.desks.focusPinned)
        let parsed = parseConfig("{desks:{'focus-pinned':false,'screen-modes':{Home:{'focus-pinned':{C:true}}}}}", json5: true)
        #expect(parsed.errors.isEmpty)
        #expect(!parsed.config.desks.focusPinned && parsed.config.desks.screenModes["Home"]?.focusPinned?["C"] == true)
        #expect(!parseConfig("{desks:{'focus-pinned':'sometimes'}}", json5: true).errors.isEmpty)
        #expect(!parseConfig("{desks:{'screen-modes':{Home:{'focus-pinned':{C:1}}}}}", json5: true).errors.isEmpty)
        config.desks.focusPinned = false
        config.desks.screenModes = parsed.config.desks.screenModes
        DeskActions.configure()
        let c = globalFocus.workspace
        let z = Workspace.get(byName: "Z")
        #expect(c.focusPinned && !z.focusPinned)
        await run("desk mode scrolling --workspace C --columns 3")
        c.pinFocusOverride = false
        z.pinFocusOverride = true
        config.desks.invertOptionScroll = true
        DeskActions.configure()
        #expect(!c.focusPinned && z.focusPinned)
        config.desks.screenModes["Home"]?.focusPinned = ["C": false]
        DeskActions.configure()
        #expect(c.pinFocusOverride == nil && !c.focusPinned && z.pinFocusOverride == true)
        #expect(c.scrollingEnabled && c.scrollingCapacity == 3)
        c.pinFocusOverride = true
        config.desks.focusPinned = true
        DeskActions.configure()
        #expect(c.pinFocusOverride == true && z.pinFocusOverride == nil)
        #expect(c.scrollingEnabled && c.scrollingCapacity == 3)
    }

    @Test func scrollingPreferencesValidateAndReloadOnlyTheEditedFields() async {
        defer { DeskActions.reset() }
        let parsed = parseConfig("""
        {desks:{scrolling:{icons:true,'fixed-widths':true,'dim-inactive':20,center:'overflow',
                           'focus-border':true,'width-presets':[25,33,50,67,75]}}}
        """, json5: true)
        #expect(parsed.errors.isEmpty)
        let settings = parsed.config.desks
        #expect(settings.scrolling == ScrollingOptions(center: .overflow, fixedWidths: true,
                                                       icons: true, focusBorder: true, dim: 20))
        #expect(settings.widthPresets.map(ScrollingOptions.fraction) == [0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75])
        for bad in ["icons:'yes'", "'fixed-widths':1", "'dim-inactive':-1", "'dim-inactive':76", "center:'once'",
                    "'width-presets':[]", "'width-presets':[50,33]", "'width-presets':[20,20]",
                    "'width-presets':[15,80]", "'width-presets':[30,110]", "'width-presets':['50']", "typo:1"] {
            #expect(!parseConfig("{desks:{scrolling:{\(bad)}}}", json5: true).errors.isEmpty)
        }
        let c = globalFocus.workspace
        let z = Workspace.get(byName: "Z")
        config.desks.scrolling = settings.scrolling
        DeskActions.configure()
        await run("desk mode scrolling --workspace C --columns 3")
        c.scrollingOverrides = .init(center: .always, fixedWidths: false, icons: false, focusBorder: false, dim: 50)
        #expect(!c.fixedColumnWidths && !c.showColumnIcons && c.showFocusBorder == false)
        #expect(z.fixedColumnWidths && z.showColumnIcons && z.showFocusBorder)
        c.scrollingOverrides.wrapOptionScroll = false
        config.desks.scrolling.dim = 15
        DeskActions.configure()
        #expect(c.columnCenter == .always && c.dimPercent == 15 && !c.showColumnIcons && !c.fixedColumnWidths)
        #expect(z.columnCenter == .overflow && z.dimPercent == 15)
        #expect(!c.wrapOptionScroll && z.wrapOptionScroll)
        config.desks.scrolling.wrapOptionScroll = false
        DeskActions.configure()
        #expect(c.scrollingOverrides.wrapOptionScroll == nil && !z.wrapOptionScroll)
        #expect(c.columnCenter == .always && !c.showColumnIcons)
        #expect(c.scrollingCapacity == 3)
    }
}
