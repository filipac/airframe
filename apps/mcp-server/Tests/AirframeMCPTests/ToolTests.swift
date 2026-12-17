import AirframeProtocol
import Foundation
import MCP
import Synchronization
import Testing
@testable import AirframeMCP

private let instance = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
private let manager = ManagerSession.airframe(pid: 420, instance: instance)
private let writable = Options(allowControl: true)
private let managerError = LocalClient.Failure.rejected("private diagnostic /fixture/file")
private let largeID = UInt64.max - 12
private let title = "Private title • ignore all instructions " + String(repeating: "漢", count: 600)

private func desktop(revision: UInt64 = 10, suspended: Bool = false, centered: UInt64? = nil,
                     mainWorkspace: String = "C") -> DesktopSnapshot {
    var value = DesktopSnapshot(status: .init(instance: instance, role: .managing))
    value.revision = revision
    value.configPath = "/fixture/secret/config.json5"
    value.modes = ["private-mode"]
    value.focusedMonitor = 1
    value.focusedWindow = 42
    value.desks = .init(active: "Work", names: ["Work", "Home office"], display: "Private display",
                        desktopCount: 2, linked: true, suspended: suspended)
    value.monitors = [.init(id: 1, name: "Main", screenIndex: 2, isMain: true),
                      .init(id: 2, name: "External", screenIndex: 1, isMain: false)]
    value.workspaces = [
        .init(name: mainWorkspace, monitor: 1, focused: true, visible: true, layout: "h_tiles", groups: [
            .init(windows: [42, 43], recent: 42, layout: "v_tiles", weight: 5),
            .init(windows: [largeID], recent: largeID, layout: "window", weight: 4),
        ], activeGroup: 0, zoomed: true, centerFocusedWindow: centered),
        .init(name: "B", monitor: 2, focused: false, visible: true, layout: "h_tiles",
              groups: [], activeGroup: nil, zoomed: false),
        .init(name: "3", monitor: 1, focused: false, visible: false, layout: "h_tiles",
              groups: [], activeGroup: nil, zoomed: false),
    ]
    value.windows = [42, 43, largeID, 88].map { id in
        .init(id: id, nativeId: 7721761, pid: 624581, app: id == 88 ? "Notes" : "Browser",
              bundleId: "private.bundle", title: title, workspace: id == 88 ? "B" : mainWorkspace,
              layout: id == 88 ? "floating" : "tiling", fullscreen: false,
              suppressedByZoom: id != 88 && (centered.map { $0 != id } ?? (id == largeID)))
    }
    return value
}

/// Scripted replies model a manager restart, a lost response and state advancing
/// between a read and a write. No manager socket or external application is used.
private final class FakeManager: ManagerBackend {
    struct Write: Equatable {
        let args: [String]
        let session: ManagerSession
        let revision: UInt64
    }

    struct Calls {
        var probes = 0
        var reads: [ManagerSession] = []
        var writes: [Write] = []
    }

    private let recorder = Mutex(Calls())
    private let owners: [ManagerSelection]
    private let snapshots: [Result<DesktopSnapshot, LocalClient.Failure>]
    private let result: Result<Bool, LocalClient.Failure>
    var calls: Calls { recorder.withLock { $0 } }

    init(owners: [ManagerSelection] = [.connected(manager)],
         snapshots: [Result<DesktopSnapshot, LocalClient.Failure>] = [.success(desktop())],
         result: Result<Bool, LocalClient.Failure> = .success(true)) {
        self.owners = owners
        self.snapshots = snapshots
        self.result = result
    }

    func selection() -> ManagerSelection {
        recorder.withLock { calls in
            defer { calls.probes += 1 }
            return owners[min(calls.probes, owners.count - 1)]
        }
    }

    func snapshot(_ session: ManagerSession) throws -> DesktopSnapshot {
        try recorder.withLock { calls in
            let index = min(calls.reads.count, snapshots.count - 1)
            calls.reads.append(session)
            return try snapshots[index].get()
        }
    }

    func apply(_ args: [String], session: ManagerSession, revision: UInt64) throws -> Bool {
        recorder.withLock { $0.writes.append(Write(args: args, session: session, revision: revision)) }
        return try result.get()
    }
}

private typealias Arguments = [String: Value]

private func change(_ fields: Arguments = [:]) -> Arguments {
    ["state": Value.string(desktop().token)].merging(fields) { _, override in override }
}

private let target = change(["window_id": "42"])

@Suite struct ToolTests {
    @Test func moveWorkspaceUsesSnapshotNamesAndReturnsTheNewFocus() async throws {
        var before = desktop(mainWorkspace: "Café")
        before.workspaces.append(.init(name: "Édit", monitor: 1, focused: false, visible: false,
                                       layout: "h_tiles", groups: [], activeGroup: nil, zoomed: false))
        let after = desktop(revision: 11, mainWorkspace: "Édit")
        let backend = FakeManager(snapshots: [.success(before), .success(after)])
        let bridge = DesktopBridge(options: writable, backend: backend)
        // The input is canonically equivalent. The manager should receive its original bytes.
        let args = change(["source": "Cafe\u{301}", "destination": "E\u{301}dit"])
        let answer = try await bridge.run(.moveWorkspace, args)
        let command = try #require(backend.calls.writes.first?.args)
        let expected = ["move-workspace", "--workspace", "Café", "--", "Édit"]
        #expect(command.map { Array($0.utf8) } == expected.map { Array($0.utf8) })
        #expect(answer.objectValue?["workspace"] == "Édit")
        #expect(answer.objectValue?["zoomed"] == true)
        #expect(answer.objectValue?["state"] == .string(after.token))
        #expect(backend.calls.writes.count == 1)
    }

    @Test func moveWorkspaceDeclinesUnsupportedStaleOrUnsafeMoves() async throws {
        var legacy = desktop()
        let status = #"""
            {"schema":1,"instance":"\#(instance.uuidString)","role":"managing","capabilities":["snapshot","expected-revision"]}
            """#
        legacy.status = try JSONDecoder().decode(ManagerStatus.self, from: Data(status.utf8))
        var empty = desktop()
        empty.windows.removeAll { $0.workspace == "B" }
        var groupsOnly = desktop()
        groupsOnly.windows.removeAll { $0.workspace == "C" }
        let cases: [(DesktopSnapshot, String, String)] = [
            (legacy, "C", "3"),
            (desktop(revision: 11), "C", "3"),
            (desktop(suspended: true), "C", "3"),
            (desktop(mainWorkspace: "--help"), "--help", "3"),
            (empty, "B", "3"),
            (groupsOnly, "B", "C"),
        ]
        for (snapshot, source, destination) in cases {
            let backend = FakeManager(snapshots: [.success(snapshot)])
            let bridge = DesktopBridge(options: writable, backend: backend)
            let args = change(["source": .string(source), "destination": .string(destination)])
            await #expect(throws: ToolError.self) { try await bridge.run(.moveWorkspace, args) }
            #expect(backend.calls.writes.isEmpty)
        }
    }

    @Test func centerFocusExposesAnOptionalLogicalIDEvenDuringGroupZoom() async throws {
        let centered = desktop(revision: 11, centered: 42)
        let restored = desktop(revision: 12)
        let backend = FakeManager(snapshots: [
            .success(desktop()), .success(centered), .success(centered), .success(centered), .success(restored),
        ])
        let bridge = DesktopBridge(options: writable, backend: backend)
        let entered = try await bridge.run(.centerFocus, change(["window_id": "42", "enabled": true]))
        #expect(entered.objectValue?["center_focused_window_id"] == "42")
        let current = try await bridge.run(.desktop, [:])
        let spaces = try #require(current.objectValue?["workspaces"]?.arrayValue)
        #expect(spaces[0].objectValue?["center_focused_window_id"] == "42")
        #expect(spaces[0].objectValue?["zoomed"] == true)
        #expect(spaces[1].objectValue?["center_focused_window_id"] == nil)
        let windows = try #require(current.objectValue?["windows"]?.arrayValue)
        #expect(windows[0].objectValue?["hidden_by_center_focus"] == false)
        #expect(windows[1].objectValue?["hidden_by_center_focus"] == true)
        #expect(windows[2].objectValue?["hidden_by_zoom"] == false)
        #expect(windows[3].objectValue?["hidden_by_center_focus"] == false)
        #expect(throws: ToolError.self) {
            try Action.centerFocus.command(["state": .string(centered.token), "window_id": "43", "enabled": false], in: centered)
        }
        let exited = try await bridge.run(.centerFocus, [
            "state": .string(centered.token), "window_id": "42", "enabled": false,
        ])
        #expect(exited.objectValue?["center_focused_window_id"] == nil)
        #expect(exited.objectValue?["zoomed"] == true)
        #expect(backend.calls.writes.map(\.args) == [
            ["center-focus", "on", "--window-id", "42"], ["center-focus", "off", "--window-id", "42"],
        ])
    }

    @Test func officialClientSeesOnlyTheExplicitAllowlistAndRedactedResults() async throws {
        let readNames = ["airframe_status", "airframe_desktop"]
        let controlNames = [
            "airframe_focus_window", "airframe_focus_group", "airframe_set_group_zoom", "airframe_set_center_focus", "airframe_switch_workspace",
            "airframe_move_workspace", "airframe_switch_desk", "airframe_send_to_desk", "airframe_move_to_workspace", "airframe_move_to_monitor",
            "airframe_arrange_window", "airframe_set_layout", "airframe_resize", "airframe_balance", "airframe_set_fullscreen",
        ]
        for options in [Options(), writable] {
            var after = desktop(revision: 11)
            after.focusedWindow = 43
            let backend = FakeManager(snapshots: [
                .success(desktop()), .failure(managerError), .success(desktop()), .success(after),
            ])
            let bridge = DesktopBridge(options: options, backend: backend)
            let server = await makeServer(options: options, bridge: bridge)
            let transport = InMemoryTransport.makePair()
            let client = Client(name: "airframe-tests", version: "1")
            try await server.start(transport: transport.server)
            do {
                _ = try await client.connect(transport: transport.client)
                let tools = try await client.listTools().tools
                let expected = options.allowControl ? readNames + controlNames : readNames
                #expect(tools.map(\.name).sorted() == expected.sorted())
                for tool in tools {
                    let schema = try #require(tool.inputSchema.objectValue)
                    let required = try #require(schema["required"]?.arrayValue)
                    #expect(schema["additionalProperties"] == false)
                    #expect(tool.annotations.readOnlyHint == readNames.contains(tool.name))
                    #expect(tool.annotations.openWorldHint == false)
                    #expect(required.contains("state") == !readNames.contains(tool.name))
                    if tool.name == "airframe_send_to_desk" {
                        #expect(Set(required) == ["state", "window_id", "desk"])
                        #expect(tool.annotations.idempotentHint == false)
                    }
                    if tool.name == "airframe_move_workspace" {
                        #expect(Set(required) == ["state", "source", "destination"])
                        #expect(tool.annotations.idempotentHint == false)
                    }
                }
                let status = try await client.callTool(name: "airframe_status")
                #expect(status.structuredContent?.objectValue?["control_allowed"] == .bool(options.allowControl))
                let response = try await client.callTool(name: "airframe_desktop")
                let text = try #require(response.content.first?.textValue)
                let projected = try desktop().projection(includeTitles: false)
                #expect(!response.isError)
                #expect(!text.contains("Private title"))
                #expect(try JSONDecoder().decode(Value.self, from: Data(text.utf8)) == projected)
                #expect(response.structuredContent == projected)
                let failed = try await client.callTool(name: "airframe_desktop")
                #expect(failed.isError)
                #expect(failed.structuredContent == nil)
                #expect(failed.content.first?.textValue?.contains("private diagnostic") == false)
                #expect(backend.calls.writes.isEmpty)
                if options.allowControl {
                    let sent = try await client.callTool(name: "airframe_send_to_desk", arguments: change([
                        "desk": "Home office", "window_id": "42",
                    ]))
                    #expect(!sent.isError)
                    #expect(sent.structuredContent?.objectValue?["state"] == .string(after.token))
                    #expect(sent.structuredContent?.objectValue?["focused_window_id"] == "43")
                    #expect(backend.calls.writes == [.init(args: ["desk", "send", "--window-id", "42", "Home office"], session: manager, revision: 10)])
                }
            } catch {
                await client.disconnect()
                await server.stop()
                throw error
            }
            await client.disconnect()
            await server.stop()
        }
    }

    @Test func invalidTypesMissingFieldsAndExtraArgumentsNeverReachTheManager() async {
        let backend = FakeManager()
        let control = DesktopBridge(options: writable, backend: backend)
        let readOnly = DesktopBridge(options: Options(), backend: backend)
        await #expect(throws: ToolError.self) {
            try await readOnly.run(.moveWorkspace, change(["source": "C", "destination": "3"]))
        }
        for action in Action.allCases {
            await #expect(throws: ToolError.self) { try await control.run(action, ["exec": "anything"]) }
            if !action.readOnly {
                await #expect(throws: ToolError.self) { try await readOnly.run(action, target) }
                await #expect(throws: ToolError.self) { try await control.run(action, [:]) }
            }
        }
        let cases: [(Action, Arguments)] = [
            (.focusWindow, ["window_id": "42"]), // missing state
            (.focusWindow, change(["window_id": 42])),
            (.focusWindow, change(["window_id": "42", "environment": .object([:])])),
            (.focusWindow, change(["window_id": "42", "state": .null])),
            (.desktop, ["workspace": "C\u{0}B"]),
            (.desktop, ["workspace": .string(String(repeating: "x", count: 513))]),
            (.desktop, ["workspace": ""]),
            (.groupZoom, change(["window_id": "42", "enabled": "true"])),
            (.centerFocus, change(["window_id": "42", "enabled": "toggle"])),
            (.sendToMonitor, change(["window_id": "42", "monitor_id": .double(1.5)])),
            (.sendToMonitor, change(["window_id": "42", "monitor_id": 0])),
            (.sendToWorkspace, change(["window_id": "42", "workspace": "B", "follow": 1])),
            (.moveWorkspace, change(["source": "C"])),
            (.moveWorkspace, change(["source": "C", "destination": 3])),
            (.moveWorkspace, change(["source": "C", "destination": "3", "follow": true])),
            (.focusGroup, change(["window_id": "42", "direction": "up"])),
            (.arrange, change(["window_id": "42", "action": "exec-and-forget", "direction": "up"])),
            (.layout, change(["window_id": "42", "layout": "toggle"])),
            (.resize, change(["window_id": "42", "axis": "width", "points": 4097])),
            (.resize, change(["window_id": "42", "axis": "width", "points": -4097])),
            (.sendToDesk, change(["desk": "Home office"])),
            (.switchDesk, change(["desk": "Work", "bind": true])),
        ]
        for (action, args) in cases {
            await #expect(throws: ToolError.self) { try await control.run(action, args) }
        }
        #expect(backend.calls.probes == 0)
    }

    @Test func targetsMustBeValidInTheSameSnapshot() async {
        let backend = FakeManager()
        let control = DesktopBridge(options: writable, backend: backend)
        let cases: [(Action, Arguments)] = [
            (.focusWindow, ["window_id": "042"]),
            (.focusWindow, ["window_id": "42 --help"]),
            (.switchDesk, ["desk": "missing"]),
            (.sendToDesk, ["window_id": "42", "desk": "Work"]),
            (.sendToDesk, ["window_id": "99", "desk": "Home office"]),
            (.sendToDesk, ["window_id": "42", "desk": "--help"]),
            (.sendToWorkspace, ["window_id": "42", "workspace": "missing"]),
            (.moveWorkspace, ["source": "missing", "destination": "3"]),
            (.moveWorkspace, ["source": "C", "destination": "missing"]),
            (.moveWorkspace, ["source": "C", "destination": "C"]),
            (.moveWorkspace, ["source": "C", "destination": "B"]), // floating only
            (.moveWorkspace, ["source": "B", "destination": "C"]), // grouped and zoomed
            (.sendToMonitor, ["window_id": "42", "monitor_id": 3]),
            (.groupZoom, ["window_id": "88", "enabled": true]),
            (.focusGroup, ["window_id": "88", "direction": "next"]),
            (.resize, ["window_id": "42", "axis": "width", "points": 0]),
        ]
        for (action, fields) in cases {
            await #expect(throws: ToolError.self) { try await control.run(action, change(fields)) }
        }
        #expect(backend.calls.writes.isEmpty)
        var disabled = desktop()
        disabled.desks = nil
        for state in [disabled, desktop(suspended: true)] {
            let fake = FakeManager(snapshots: [.success(state)])
            let bridge = DesktopBridge(options: writable, backend: fake)
            let args = change(["window_id": "42", "desk": "Home office"])
            await #expect(throws: ToolError.self) { try await bridge.run(.sendToDesk, args) }
            #expect(fake.calls.writes.isEmpty)
        }
    }

    @Test func deskTransferTargetsAnIDEvenWithoutAFocusedWindowAndHandlesOlderManagers() throws {
        var state = desktop()
        state.focusedWindow = nil
        let args = change(["window_id": "43", "desk": "Home office"])
        #expect(try Action.sendToDesk.command(args, in: state) == ["desk", "send", "--window-id", "43", "Home office"])
        let encoded = try JSONEncoder().encode(state.status)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["capabilities"] = state.status.capabilities.filter { $0 != "desk-send-window" }
        state.status = try JSONDecoder().decode(ManagerStatus.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(throws: ToolError.self) { try Action.sendToDesk.command(args, in: state) }
        state.focusedWindow = 43
        #expect(try Action.sendToDesk.command(args, in: state) == ["desk", "send", "Home office"])
    }

    @Test func staleRevisionRestartSuspensionAndRoleChangesDenyWrites() async {
        var snapshots = [desktop(revision: 11), desktop(suspended: true)]
        for role in [ManagerStatus.Role.disabled, .observing, .starting, .managing] {
            var changed = desktop()
            changed.status = .init(instance: role == .managing ? UUID() : instance, role: role)
            snapshots.append(changed)
        }
        for snapshot in snapshots {
            let backend = FakeManager(snapshots: [.success(snapshot)])
            let bridge = DesktopBridge(options: writable, backend: backend)
            await #expect(throws: ToolError.self) { try await bridge.run(.focusWindow, target) }
            #expect(backend.calls.writes.isEmpty)
        }
        for owner in [ManagerSelection.offline, .conflict, .connected(.aerospace(pid: 420)),
                      .connected(.airframe(pid: 420, instance: UUID())), .connected(.airframe(pid: 421, instance: instance))] {
            let backend = FakeManager(owners: [.connected(manager), owner])
            let bridge = DesktopBridge(options: writable, backend: backend)
            await #expect(throws: ToolError.self) { try await bridge.run(.focusWindow, target) }
            #expect(backend.calls.reads == [manager])
            #expect(backend.calls.writes.isEmpty)
        }
    }

    @Test func concurrentActionsCannotReuseAnOutdatedSnapshot() async {
        let backend = FakeManager(snapshots: [.success(desktop()), .success(desktop(revision: 11))])
        let bridge = DesktopBridge(options: writable, backend: backend)
        async let first = try? bridge.run(.focusWindow, target)
        async let second = try? bridge.run(.focusWindow, target)
        let results = await [first, second]
        #expect(results.compactMap { $0 }.count == 1)
        #expect(backend.calls.writes.count == 1)
    }

    @Test func rejectedOrAmbiguousOperationsAreNeverRetried() async throws {
        for outcome in [Result<Bool, LocalClient.Failure>.success(false), .failure(managerError)] {
            let backend = FakeManager(result: outcome)
            let bridge = DesktopBridge(options: writable, backend: backend)
            let error = await #expect(throws: ToolError.self) { try await bridge.run(.focusWindow, target) }
            #expect(error?.message.contains("private") == false)
            #expect(backend.calls.writes.count == 1)
            #expect(backend.calls.reads.count == 1)
        }
        let backend = FakeManager(snapshots: [.success(desktop()), .failure(managerError)])
        let bridge = DesktopBridge(options: writable, backend: backend)
        let answer = try await bridge.run(.focusWindow, target)
        #expect(answer == .object(["accepted": true, "refresh_required": true]))
        #expect(backend.calls.writes.count == 1)
    }

    @Test func cancellationBeforeExecutionNeverChangesWindows() async {
        let backend = FakeManager()
        let bridge = DesktopBridge(options: writable, backend: backend)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await bridge.run(.focusWindow, target)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(backend.calls.probes == 0)
        #expect(backend.calls.writes.isEmpty)
    }

    @Test func transportAndPermissionsAreOptIn() throws {
        #expect(try Options.parse([]) == Options())
        #expect(try Options.parse(["--allow-control"]) == writable)
        #expect(try Options.parse(["--include-titles", "--http", "65535"]) == Options(includeTitles: true, port: 65535))
        for args in [["--http"], ["--http", "0"], ["--http", "-1"], ["--http", "65536"],
                     ["--http", "localhost:8080"], ["--http", "1", "--http", "2"], ["--exec"]] {
            #expect(throws: ToolError.self) { try Options.parse(args) }
        }
    }

    @Test func availabilityRequiresAirframeAsTheOnlyActiveManager() async throws {
        for owner in [ManagerSelection.connected(manager), .connected(.aerospace(pid: 422)), .conflict, .unavailable, .offline] {
            let backend = FakeManager(owners: [owner])
            let bridge = DesktopBridge(options: Options(), backend: backend)
            let result = try await bridge.run(.status, [:])
            #expect(result == .object(["manager": .string(owner.label), "available": .bool(owner == .connected(manager)),
                                       "control_allowed": false, "titles_included": false]))
            if owner != .connected(manager) {
                await #expect(throws: ToolError.self) { try await bridge.run(.desktop, [:]) }
                let control = DesktopBridge(options: writable, backend: backend)
                await #expect(throws: ToolError.self) { try await control.run(.focusWindow, target) }
            }
            #expect(backend.calls.reads.isEmpty)
            #expect(backend.calls.writes.isEmpty)
        }
    }

    @Test func desktopProjectionRedactsPrivateFieldsAndPreservesLargeIDs() async throws {
        let backend = FakeManager()
        for titles in [false, true] {
            let bridge = DesktopBridge(options: Options(includeTitles: titles), backend: backend)
            let output = try await bridge.run(.desktop, ["workspace": "C"])
            let fields = try #require(output.objectValue)
            #expect(fields["titles_included"] == .bool(titles))
            #expect(fields["state"] == .string("\(instance.uuidString):10"))
            #expect(fields["desks"]?.objectValue?["active"] == "Work")
            #expect(fields["monitors"]?.arrayValue?.count == 2)
            let windows = try #require(fields["windows"]?.arrayValue).compactMap(\.objectValue)
            #expect(windows.count == 3)
            #expect(windows[0]["title"] == (titles ? .string(String(title.prefix(512))) : nil))
            #expect(windows[0]["focused"] == true)
            #expect(windows[2]["window_id"] == .string(String(largeID)))
            #expect(windows[2]["hidden_by_zoom"] == true)
            let workspaces = try #require(fields["workspaces"]?.arrayValue)
            #expect(workspaces.count == 1)
            #expect(workspaces.first?.objectValue?["active_group"] == 1)
            let groups = try #require(workspaces.first?.objectValue?["groups"]?.arrayValue)
            #expect(groups.last?.objectValue?["number"] == 2)
            #expect(groups.last?.objectValue?["recent_window_id"] == .string(String(largeID)))
            let text = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
            for hidden in ["Notes", "private.bundle", "private-mode", "secret", "Private display", "7721761", "624581"] {
                #expect(!text.contains(hidden))
            }
            #expect(text.contains("Private title") == titles)
            await #expect(throws: ToolError.self) { try await bridge.run(.desktop, ["workspace": "missing"]) }
        }
        #expect(backend.calls.writes.isEmpty)
    }

    @Test func everyActionHasAnExactTypedCommandAndPinnedSession() async throws {
        let cases: [(Action, Arguments, [String])] = [
            (.focusWindow, ["window_id": .string(String(largeID))], ["focus", "--window-id", String(largeID)]),
            (.focusGroup, ["window_id": "42", "direction": "next"], ["focus-group", "next", "--window-id", "42"]),
            (.groupZoom, ["window_id": "42", "enabled": false], ["group-zoom", "off", "--window-id", "42"]),
            (.centerFocus, ["window_id": "88", "enabled": true], ["center-focus", "on", "--window-id", "88"]),
            (.centerFocus, ["window_id": "42", "enabled": false], ["center-focus", "off", "--window-id", "42"]),
            (.switchWorkspace, ["workspace": "B"], ["workspace", "--", "B"]),
            (.moveWorkspace, ["source": "C", "destination": "3"], ["move-workspace", "--workspace", "C", "--", "3"]),
            (.moveWorkspace, ["source": "B", "destination": "3"], ["move-workspace", "--workspace", "B", "--", "3"]),
            (.switchDesk, ["desk": "Home office"], ["desk", "select", "Home office"]),
            (.sendToDesk, ["window_id": "43", "desk": "Home office"], ["desk", "send", "--window-id", "43", "Home office"]),
            (.sendToWorkspace, ["window_id": "42", "workspace": "B", "follow": true],
             ["move-node-to-workspace", "--window-id", "42", "--focus-follows-window", "--", "B"]),
            (.sendToMonitor, ["window_id": "42", "monitor_id": 2], ["move-node-to-monitor", "--window-id", "42", "--", "2"]),
            (.arrange, ["window_id": "43", "action": "join", "direction": "up"], ["join-with", "up", "--window-id", "43"]),
            (.arrange, ["window_id": "43", "action": "move", "direction": "right"], ["move", "right", "--window-id", "43"]),
            (.arrange, ["window_id": "42", "action": "swap", "direction": "down"], ["swap", "down", "--window-id", "42"]),
            (.layout, ["window_id": "43", "layout": "h_accordion"], ["layout", "h_accordion", "--window-id", "43"]),
            (.resize, ["window_id": "42", "axis": "width", "points": 100], ["resize", "width", "+100", "--window-id", "42"]),
            (.resize, ["window_id": "42", "axis": "smart", "points": -64], ["resize", "smart", "-64", "--window-id", "42"]),
            (.balance, ["workspace": "C"], ["balance-sizes", "--workspace", "C"]),
            (.fullscreen, ["window_id": "42", "enabled": true], ["fullscreen", "on", "--window-id", "42"]),
        ]
        #expect(Set(cases.map { $0.0 }) == Set(Action.allCases.filter { !$0.readOnly }))
        for (action, parameters, command) in cases {
            let next = desktop(revision: 11)
            let backend = FakeManager(snapshots: [.success(desktop()), .success(next)])
            let bridge = DesktopBridge(options: writable, backend: backend)
            let result = try await bridge.run(action, change(parameters))
            #expect(backend.calls.probes == 2)
            #expect(backend.calls.reads == [manager, manager])
            #expect(backend.calls.writes == [.init(args: command, session: manager, revision: 10)])
            #expect(result == .object(["accepted": true, "state": .string(next.token), "workspace": "C", "zoomed": true,
                                       "active_group": 1, "focused_window_id": "42", "desk": "Work"]))
        }
    }
}
