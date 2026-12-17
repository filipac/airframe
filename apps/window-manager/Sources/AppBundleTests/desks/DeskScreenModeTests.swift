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
}
