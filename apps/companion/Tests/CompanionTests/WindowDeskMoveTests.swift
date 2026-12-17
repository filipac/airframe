import AirframeProtocol
import Foundation
import XCTest
import os
@testable import aerospace_companion

final class WindowDeskMoveTests: XCTestCase {
    private func snapshot(active: String = "Home", names: [String] = ["Home", "Work", "Writing Room"]) -> Snapshot {
        var snapshot = Fixtures.airframeClient(DeskPickerTests.state(active: active, names: names)).fetch()
        snapshot.capabilities.insert("desk-send-window")
        return snapshot
    }

    func testDestinationsKeepConfiguredOrderAndTargetLogicalWindowID() throws {
        let before = snapshot()
        let clicked = try XCTUnwrap(before.windows.first)
        XCTAssertTrue(WindowDeskMove.available(in: before))
        XCTAssertNotEqual(clicked.id, before.focusedWindowId)
        XCTAssertNotEqual(clicked.id, clicked.nativeId)
        let choices = WindowDeskMove.choices(for: clicked, in: before)
        XCTAssertEqual(choices.map(\.destination), ["Work", "Writing Room"])
        XCTAssertEqual(choices.last?.command, ["desk", "send", "--window-id", "21", "Writing Room"])
        XCTAssertEqual(choices.last?.label, "Helium → Writing Room · Workspace C")
        let work = snapshot(active: "Work", names: ["Home", "Work"])
        XCTAssertEqual(WindowDeskMove.choices(for: clicked, in: work).map(\.destination), ["Home"])
        let parked = try XCTUnwrap(before.windows.last)
        XCTAssertTrue(parked.suppressedByZoom)
        XCTAssertEqual(WindowDeskMove.choices(for: parked, in: before).first?.command,
                       ["desk", "send", "--window-id", "23", "Work"])
    }

    func testOnlyTiledAndFloatingWindowsFromTheCurrentAirframeSessionCanMove() throws {
        let before = snapshot()
        let clicked = try XCTUnwrap(before.windows.first)
        let move = try XCTUnwrap(WindowDeskMove.choices(for: clicked, in: before).first)
        for capability in ["desk", "desk-send-window", "expected-revision"] {
            var changed = before
            changed.capabilities.remove(capability)
            XCTAssertTrue(WindowDeskMove.choices(for: clicked, in: changed).isEmpty)
            XCTAssertFalse(WindowDeskMove.available(in: changed))
        }
        for selection in [ManagerSelection.offline, .unavailable, .conflict, .connected(Fixtures.legacy),
                          .connected(.airframe(pid: 71, instance: UUID()))] {
            var changed = before
            changed.selection = selection
            XCTAssertFalse(move.isCurrent(in: changed))
        }
        for layout in ["floating", "h_tiles", "v_tiles", "h_accordion", "v_accordion", "macos_native_minimized",
                       "macos_native_fullscreen", "macos_native_window_of_hidden_app", "unknown"] {
            var changed = before
            let window = AWindow(id: 21, nativeId: 1021, app: "Helium", bundleId: "net.imput.helium", title: "",
                                 workspace: "C", layout: layout, fullscreen: false, session: Fixtures.airframe)
            changed.windows[0] = window
            let eligible = !layout.hasPrefix("macos_native_") && layout != "unknown"
            XCTAssertEqual(!WindowDeskMove.choices(for: window, in: changed).isEmpty, eligible, layout)
            XCTAssertFalse(move.isCurrent(in: changed))
        }
        var changed = before
        changed.revision = nil
        XCTAssertFalse(move.isCurrent(in: changed))
        changed = before
        changed.desks = DeskPickerTests.state(suspended: true).desks
        XCTAssertFalse(WindowDeskMove.available(in: changed))
        XCTAssertFalse(move.isCurrent(in: changed))
        changed = before
        changed.windows.removeFirst()
        XCTAssertFalse(move.isCurrent(in: changed))
        XCTAssertFalse(move.isCurrent(in: snapshot(active: "Writing Room")))
        XCTAssertFalse(move.isCurrent(in: snapshot(names: ["Home", "Writing Room"])))
    }

    @MainActor
    func testStaleMenuCannotMoveAWindowAfterANewerSnapshotOrPendingEvent() throws {
        let before = snapshot()
        let move = try XCTUnwrap(WindowDeskMove.choices(for: before.windows[0], in: before).first)
        let script = Script(.connected(Fixtures.airframe))
        let store = Store(client: script.client { _, _ in XCTFail("Stale move sent"); return Fixtures.reply("") },
                          interactive: false)
        store.apply(before)
        store.receive(ManagerEvent(_event: "state-changed", instance: Fixtures.instance, revision: 11, windowId: nil),
                      from: Fixtures.airframe, visible: false)
        store.sendWindow(move)
        XCTAssertNotNil(store.status?.error)
        var changed = before
        changed.revision = 11
        store.apply(changed)
        store.status = nil
        store.sendWindow(move)
        XCTAssertNotNil(store.status?.error)
        XCTAssertNil(store.busyDesk)
        XCTAssertTrue(script.requests.isEmpty)
    }

    @MainActor
    func testMovesOnlyClickedWindowWithoutSelectingDeskOrChangingFocus() throws {
        let before = snapshot()
        let move = try XCTUnwrap(WindowDeskMove.choices(for: before.windows[0], in: before).last)
        var after = DeskPickerTests.state(revision: 11)
        after.windows.removeFirst()
        let json = String(decoding: try JSONEncoder().encode(after), as: UTF8.self)
        let requests = OSAllocatedUnfairLock(initialState: [[String]]())
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(json)
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(revision, 10)
            requests.withLock { $0.append(args) }
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(before)
        store.marked = [21, 22]
        store.close = { XCTFail("Sending a window should keep the companion open") }
        let done = expectation(description: "refreshed source desk")
        store.didSelect = { _ in done.fulfill() }
        store.sendWindow(move)
        XCTAssertEqual(store.busyDesk, "Writing Room")
        XCTAssertNil(store.switchingDesk)
        store.sendWindow(move)
        store.handleShortcut(Key("]", .ctrl))
        wait(for: [done], timeout: 2)
        XCTAssertEqual(requests.withLock { $0 }, [["desk", "send", "--window-id", "21", "Writing Room"]])
        XCTAssertNil(store.busyDesk)
        XCTAssertEqual(store.snap.desks?.active, "Home")
        XCTAssertEqual(store.snap.focusedWindowId, 22)
        XCTAssertEqual(store.marked, [22])
        XCTAssertEqual(store.status, Status(command: move.label, error: nil))
        XCTAssertFalse(store.canUndo)
    }

    @MainActor
    func testRefusedTransferShowsManagerErrorWithoutReplay() throws {
        let before = snapshot()
        let move = try XCTUnwrap(WindowDeskMove.choices(for: before.windows[0], in: before).first)
        let script = Script(.connected(Fixtures.airframe))
        let json = String(decoding: try JSONEncoder().encode(DeskPickerTests.state()), as: UTF8.self)
        let client = script.client { _, args in
            if args == ["snapshot", "--json"] { return Fixtures.reply(json) }
            return ManagerReply(exitCode: 1, stdout: "", stderr: "The window changed.")
        }
        let store = Store(client: client, interactive: false)
        store.apply(before)
        let done = expectation(description: "source desk restored")
        store.didSelect = { _ in done.fulfill() }
        store.sendWindow(move)
        wait(for: [done], timeout: 2)
        XCTAssertEqual(script.requests.map(\.1), [move.command, ["snapshot", "--json"]])
        XCTAssertEqual(store.status, Status(command: move.label, error: "The window changed."))
        XCTAssertNil(store.busyDesk)
        XCTAssertEqual(store.snap.windows, before.windows)
        XCTAssertFalse(store.canUndo)
    }
}
