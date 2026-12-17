import AirframeProtocol
import Foundation
import XCTest
import os
@testable import aerospace_companion

final class WorkspaceLayoutMoveTests: XCTestCase {
    /// Simulate a zoomed layout with a floating panel on the visible, nonfocused monitor.
    private func state(moved: Bool = false, revision: UInt64 = 10) -> DesktopSnapshot {
        var state = DeskPickerTests.state(revision: revision)
        let groups = state.workspaces[0].groups
        let source = moved ? "next" : "Side by Side"
        state.monitors.append(.init(id: 2, name: "LG", screenIndex: 2, isMain: false))
        state.workspaces = [
            .init(name: "Main", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
            .init(name: source, monitor: 2, focused: false, visible: true, layout: "h_tiles",
                  groups: groups, activeGroup: 0, zoomed: true),
            .init(name: "Writing Room", monitor: 1, focused: false, visible: false, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
            .init(name: "Float", monitor: 2, focused: false, visible: false, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
        ]
        if !moved {
            state.workspaces.append(.init(name: "next", monitor: 2, focused: false, visible: false, layout: "h_tiles",
                                          groups: [], activeGroup: nil, zoomed: false))
        }
        state.windows = state.windows.map {
            .init(id: $0.id, nativeId: $0.nativeId, pid: $0.pid, app: $0.app, bundleId: $0.bundleId,
                  title: $0.title, workspace: source, layout: $0.layout, fullscreen: false,
                  suppressedByZoom: $0.suppressedByZoom)
        }
        for (id, name) in [(24, source), (25, "Float"), (26, "Main")] {
            state.windows.append(.init(id: UInt64(id), nativeId: nil, pid: 103, app: "Panel", bundleId: "test.panel",
                                       title: "", workspace: name, layout: "floating", fullscreen: false,
                                       suppressedByZoom: false))
        }
        state.focusedWindow = 26
        return state
    }

    private func snapshot(moved: Bool = false) -> Snapshot {
        Fixtures.airframeClient(state(moved: moved, revision: moved ? 11 : 10)).fetch()
    }

    func testEmptyDestinationsAndExplicitNonfocusedSource() throws {
        let before = snapshot()
        let source = try XCTUnwrap(before.workspaces.first { $0.name == "Side by Side" })
        XCTAssertTrue(source.visible && !source.focused && source.zoomed)
        XCTAssertEqual(before.windows(in: source.name).count, 4)
        let moves = WorkspaceLayoutMove.choices(for: source, in: before)
        XCTAssertEqual(moves.map(\.destination), ["Writing Room", "next"])
        XCTAssertEqual(moves.first?.command, ["move-workspace", "--workspace", "Side by Side", "--", "Writing Room"])
        XCTAssertEqual(moves.last?.command, ["move-workspace", "--workspace", "Side by Side", "--", "next"])
        let empty = try XCTUnwrap(before.workspaces.last)
        XCTAssertTrue(WorkspaceLayoutMove.choices(for: empty, in: before).isEmpty)
        let floating = try XCTUnwrap(before.workspaces.first { $0.name == "Float" })
        XCTAssertEqual(WorkspaceLayoutMove.choices(for: floating, in: before).count, 2)
    }

    func testUnavailableAndStaleManagersNeverOfferMoves() throws {
        var before = snapshot()
        let source = try XCTUnwrap(before.focusedWorkspace)
        XCTAssertFalse(WorkspaceLayoutMove.choices(for: source, in: before).isEmpty)
        for capability in ["move-workspace", "expected-revision"] {
            var old = before
            old.capabilities.remove(capability)
            XCTAssertTrue(WorkspaceLayoutMove.choices(for: source, in: old).isEmpty)
        }
        var suspended = before
        suspended.desks = DeskPickerTests.state(suspended: true).desks
        XCTAssertTrue(WorkspaceLayoutMove.choices(for: source, in: suspended).isEmpty)
        for selection in [ManagerSelection.offline, .connected(Fixtures.legacy), .connected(.airframe(pid: 8, instance: UUID()))] {
            var other = before
            other.selection = selection
            XCTAssertTrue(WorkspaceLayoutMove.choices(for: source, in: other).isEmpty)
        }
        before.revision = nil
        XCTAssertTrue(WorkspaceLayoutMove.choices(for: source, in: before).isEmpty)
    }

    @MainActor
    func testOpenMenuRejectsNewRevisionDeskOrOccupiedDestination() throws {
        let before = snapshot()
        let move = try XCTUnwrap(WorkspaceLayoutMove.choices(for: before.workspaces[1], in: before).last)
        let script = Script(.connected(Fixtures.airframe))
        let store = Store(client: script.client { _, _ in XCTFail("Stale menu sent an action"); return Fixtures.reply("") },
                          interactive: false)
        var changed = before
        changed.windows.append(AWindow(id: 90, nativeId: nil, app: "Panel", bundleId: "test", title: "",
                                       workspace: move.destination, layout: "floating", fullscreen: false, session: Fixtures.airframe))
        store.apply(changed)
        store.moveLayout(move)
        XCTAssertNotNil(store.status?.error)
        changed = before
        changed.desks = DeskPickerTests.state(active: "Work").desks
        store.apply(changed)
        store.moveLayout(move)
        XCTAssertNotNil(store.status?.error)
        store.apply(before)
        store.receive(ManagerEvent(_event: "state-changed", instance: Fixtures.instance, revision: 11, windowId: nil),
                      from: Fixtures.airframe, visible: false)
        store.moveLayout(move)
        XCTAssertNotNil(store.status?.error)
        changed = before
        changed.revision = 11
        store.apply(changed)
        XCTAssertFalse(move.isCurrent(in: changed))
        store.moveLayout(move)
        XCTAssertTrue(script.requests.isEmpty)
    }

    func testUndoRejectsDifferentMembersAnotherDeskAndAnOccupiedSource() throws {
        let before = snapshot()
        let move = try XCTUnwrap(WorkspaceLayoutMove.choices(for: before.workspaces[1], in: before).last)
        let after = snapshot(moved: true)
        XCTAssertFalse(after.workspaces.contains { $0.name == move.source })
        XCTAssertEqual(move.reversed(in: after)?.command, ["move-workspace", "--workspace", "next", "--", "Side by Side"])
        XCTAssertEqual(move.reversed(in: after)?.revision, 11)
        var changed = after
        changed.windows.removeAll { $0.id == 24 }
        XCTAssertNil(move.reversed(in: changed))
        changed = after
        changed.windows.append(AWindow(id: 90, nativeId: nil, app: "Panel", bundleId: "test", title: "",
                                       workspace: move.source, layout: "floating", fullscreen: false, session: Fixtures.airframe))
        XCTAssertNil(move.reversed(in: changed))
        changed = after
        changed.desks = DeskPickerTests.state(active: "Work").desks
        XCTAssertNil(move.reversed(in: changed))
        changed = after
        changed.selection = .connected(.airframe(pid: 77, instance: UUID()))
        XCTAssertNil(move.reversed(in: changed))
    }

    @MainActor
    func testOneRevisionCheckedTransactionEachWayWithoutWindowByWindowReplay() throws {
        let requests = OSAllocatedUnfairLock(initialState: [[String]]())
        let after = String(decoding: try JSONEncoder().encode(state(moved: true, revision: 11)), as: UTF8.self)
        let restored = String(decoding: try JSONEncoder().encode(state(revision: 12)), as: UTF8.self)
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(requests.withLock { $0.count == 1 } ? after : restored)
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            let count = requests.withLock { $0.append(args); return $0.count }
            XCTAssertEqual(revision, count == 1 ? 10 : 11)
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        let before = snapshot()
        store.apply(before)
        let move = try XCTUnwrap(WorkspaceLayoutMove.choices(for: before.workspaces[1], in: before).last)
        let moved = expectation(description: "layout moved")
        store.didSelect = { _ in moved.fulfill() }
        store.moveLayout(move)
        wait(for: [moved], timeout: 2)
        XCTAssertTrue(store.canUndo)
        XCTAssertEqual(store.snap.windows(in: "next").count, 4)
        XCTAssertTrue(Store.inverse(of: [move.command], before: before, after: store.snap).isEmpty)
        let undone = expectation(description: "layout restored")
        store.didSelect = { _ in undone.fulfill() }
        store.undo()
        wait(for: [undone], timeout: 2)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(requests.withLock { $0 }, [move.command, ["move-workspace", "--workspace", "next", "--", "Side by Side"]])
    }
}
