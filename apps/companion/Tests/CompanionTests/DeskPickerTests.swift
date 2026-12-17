import AirframeProtocol
import AppKit
import XCTest
@testable import aerospace_companion

final class DeskPickerTests: XCTestCase {
    static func state(active: String = "Home", names: [String] = ["Home", "Work", "Writing Room"],
                      suspended: Bool = false, revision: UInt64 = 10) -> DesktopSnapshot {
        var state = Fixtures.desktop(revision: revision)
        state.monitors = [.init(id: 1, name: "Samsung", screenIndex: 1, isMain: true)]
        state.desks = .init(active: active, names: names, display: "Samsung", desktopCount: 2,
                            linked: true, suspended: suspended)
        return state
    }

    func testSupportedDesksComeFromSingleSnapshotAndWrapInConfiguredOrder() throws {
        let script = Script(.connected(Fixtures.airframe))
        let data = String(decoding: try JSONEncoder().encode(Self.state()), as: UTF8.self)
        let snapshot = script.client { _, _ in Fixtures.reply(data) }.fetch()
        XCTAssertEqual(script.requests.map(\.1), [["snapshot", "--json"]])
        let picker = try XCTUnwrap(DeskPickerState(snapshot))
        XCTAssertEqual(picker.desks.display, "Samsung")
        XCTAssertEqual(picker.desks.active, "Home")
        XCTAssertTrue(picker.desks.linked)
        XCTAssertFalse(picker.canSelect("Home"))
        XCTAssertFalse(picker.canSelect("Unknown"))
        XCTAssertTrue(picker.canSelect("Writing Room"))
        XCTAssertEqual(picker.adjacent(step: -1), "Writing Room")
        XCTAssertEqual(picker.adjacent(step: 1), "Work")
    }

    func testUnsupportedMissingAndInconsistentDesksAreHidden() throws {
        var snapshot = Fixtures.airframeClient(Self.state()).fetch()
        snapshot.capabilities.remove("desk")
        XCTAssertNil(DeskPickerState(snapshot))
        snapshot.capabilities.insert("desk")
        for selection in [ManagerSelection.offline, .unavailable, .conflict, .connected(Fixtures.legacy)] {
            snapshot.selection = selection
            XCTAssertNil(DeskPickerState(snapshot))
        }
        for state in [Fixtures.desktop(), Self.state(names: []), Self.state(names: ["Home", "Home"]),
                      Self.state(names: ["Home", " "]), Self.state(active: "Unknown")] {
            XCTAssertNil(DeskPickerState(Fixtures.airframeClient(state).fetch()))
        }
        let suspended = try XCTUnwrap(DeskPickerState(Fixtures.airframeClient(Self.state(suspended: true)).fetch()))
        XCTAssertNil(suspended.adjacent(step: 1))
        XCTAssertFalse(suspended.canSelect("Work"))
    }

    @MainActor
    func testSwitchPreservesNameAndRevisionAndClearsPriorDeskSelection() throws {
        var initial = Fixtures.airframeClient(Self.state()).fetch()
        initial.capabilities.remove("desk-preview") // Keep coverage of older Airframe managers.
        let after = String(decoding: try JSONEncoder().encode(Self.state(active: "Writing Room", revision: 11)), as: UTF8.self)
        let sent = expectation(description: "one guarded selection")
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(after)
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(args, ["desk", "select", "Writing Room"])
            XCTAssertEqual(revision, 10)
            sent.fulfill()
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(initial)
        store.marked = [21]
        store.hints = [21: "a"]
        store.pinned = ["C"]
        store.close = { XCTFail("Switching desks should leave the overlay open") }
        let restored = expectation(description: "restore keyboard after refreshing the linked desk")
        var slides = 0
        store.beginLinkedDeskChange = { [weak store] in
            slides += 1
            return {
                XCTAssertEqual(store?.snap.desks?.active, "Writing Room")
                restored.fulfill()
            }
        }
        let done = expectation(description: "refreshed after switch")
        store.didSelect = { _ in done.fulfill() }
        store.handleShortcut(Key("[", .ctrl))
        XCTAssertEqual(store.switchingDesk, "Writing Room")
        store.handleShortcut(Key("]", .ctrl))
        wait(for: [sent, done, restored], timeout: 2)
        XCTAssertEqual(slides, 1)
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(store.snap.desks?.active, "Writing Room")
        XCTAssertTrue(store.marked.isEmpty && store.hints.isEmpty)
        XCTAssertEqual(store.pinned, ["C"])
        XCTAssertFalse(store.canUndo)
        XCTAssertNil(store.status?.error)
    }

    @MainActor
    func testCustomDeskShortcutTakesPrecedence() {
        let client = Fixtures.airframeClient(Self.state())
        let store = Store(client: client, interactive: false)
        var config = Config()
        config.commands = [CustomCommand(title: "Mine", key: "ctrl-[", aerospace: "focus left")]
        store.prepareForShow(client.fetch(), config: config)
        XCTAssertFalse(store.showsDeskShortcuts)
    }

    @MainActor
    func testStaleAndSuspendedSelectionsNeverSend() throws {
        let script = Script(.connected(Fixtures.airframe))
        let store = Store(client: script.client { _, _ in XCTFail("Unexpected request"); return Fixtures.reply("") },
                          interactive: false)
        let old = try XCTUnwrap(DeskPickerState(Fixtures.airframeClient(Self.state()).fetch()))
        store.apply(Fixtures.airframeClient(Self.state(revision: 11)).fetch())
        store.selectDesk("Work", from: old)
        store.apply(Fixtures.airframeClient(Self.state(suspended: true, revision: 12)).fetch())
        store.handleShortcut(Key("]", .ctrl))
        store.selectDesk("Work", from: try XCTUnwrap(DeskPickerState(store.snap)))
        store.apply(Fixtures.legacyClient().fetch())
        store.selectDesk("Work", from: old)
        XCTAssertNil(store.switchingDesk)
        XCTAssertTrue(script.requests.isEmpty)
    }

    @MainActor
    func testLinkedNativeDeskErrorIsShownWithoutRetryOrFalseSelection() throws {
        let script = Script(.connected(Fixtures.airframe))
        let json = String(decoding: try JSONEncoder().encode(Self.state()), as: UTF8.self)
        let client = script.client { _, args in
            if args == ["snapshot", "--json"] { return Fixtures.reply(json) }
            return ManagerReply(exitCode: 1, stdout: "", stderr: "Swipe to the macOS desktop linked to 'Work'.")
        }
        let store = Store(client: client, interactive: false)
        store.apply(client.fetch())
        let refreshed = expectation(description: "current state restored")
        store.didSelect = { _ in refreshed.fulfill() }
        store.handleShortcut(Key("]", .ctrl))
        wait(for: [refreshed], timeout: 2)
        XCTAssertEqual(store.status?.error, "Swipe to the macOS desktop linked to 'Work'.")
        XCTAssertEqual(store.snap.desks?.active, "Home")
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(script.requests.map(\.1).filter { $0.first == "desk" }, [["desk", "select", "Work"]])
    }
}
