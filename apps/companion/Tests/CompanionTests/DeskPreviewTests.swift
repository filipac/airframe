import AirframeProtocol
import AppKit
import Combine
import XCTest
import os
@testable import aerospace_companion

final class DeskPreviewTests: XCTestCase {
    private static let read = ["snapshot", "--desk", "Work", "--json"]
    private static let select = ["desk", "select", "Work"]

    private static func work(_ revision: UInt64 = 10, title: String = "Prototype", native: UInt32 = 4040) -> DesktopSnapshot {
        var state = DeskPickerTests.state(active: "Work", revision: revision)
        state.windows = [
            .init(id: 40, nativeId: native, pid: 400, app: "Editor", bundleId: "test.editor",
                  title: title, workspace: "Notes", layout: "h_tiles", fullscreen: false, suppressedByZoom: false),
        ]
        state.workspaces = [
            .init(name: "Notes", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
        ]
        state.focusedWindow = 40
        return state
    }

    private static func reply(_ state: DesktopSnapshot) throws -> ManagerReply {
        Fixtures.reply(String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
    }

    @MainActor
    func testClickShowsFirstVisitBeforeSelectionReturnsAndOnlyConfirmedStateIsActionable() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let preview = try Self.reply(Self.work())
        let after = try Self.reply(Self.work(11, title: "Final"))
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "one guarded select in flight")
        let finished = expectation(description: "authoritative state")
        let shown = expectation(description: "preview arrived while select was blocked")
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return after
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(revision, 10)
            if args == Self.read { return preview }
            XCTAssertEqual(args, Self.select)
            started.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(home)
        store.thumbnails[21] = NSImage(size: .init(width: 4, height: 4))
        store.pinned = ["Notes"]
        store.marked = [21]
        store.didSelect = { _ in finished.fulfill() }
        let watch = store.$deskSwitch.compactMap { $0?.preview }.first().sink { _ in shown.fulfill() }
        defer { watch.cancel() }
        store.selectDesk("Work", from: try XCTUnwrap(DeskPickerState(home)))
        XCTAssertEqual(store.loadingDesk, "Work")
        XCTAssertTrue(store.displayedSnapshot.windows.isEmpty)
        XCTAssertTrue(store.displayedThumbnails.isEmpty)
        wait(for: [started, shown], timeout: 2)
        XCTAssertEqual(store.snap, home)
        XCTAssertEqual(store.switchingDesk, "Work")
        XCTAssertEqual(store.displayedSnapshot.windows.map(\.title), ["Prototype"])
        XCTAssertEqual(store.pinnedWorkspaces(in: store.displayedSnapshot).map(\.name), ["Notes"])
        XCTAssertTrue(store.displayedThumbnails.isEmpty)
        store.exec(["close"])
        store.handleShortcut(Key("]", .ctrl))
        store.saveScene(named: "No speculative scene")
        store.toggleBrowserMode()
        store.withDesktop(home) { XCTFail("Old menu must not run while switching") }
        XCTAssertFalse(store.browserMode)
        XCTAssertTrue(store.scenes.isEmpty)
        XCTAssertFalse(store.drop(home.windows[0].dragToken, on: home.workspaces[0]))
        release.signal()
        wait(for: [finished], timeout: 2)
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(store.displayedSnapshot, store.snap)
        XCTAssertEqual(store.snap.desks?.active, "Work")
        XCTAssertEqual(store.snap.windows.map(\.title), ["Final"])
        XCTAssertTrue(store.marked.isEmpty)
        XCTAssertTrue(store.displayedThumbnails.isEmpty)
        store.withDesktop(home) { XCTFail("The old menu must not cross desks") }
    }

    @MainActor
    func testKeyboardWarmPreviewIsSynchronousAndFailureRestoresSourceImages() throws {
        let work = Fixtures.airframeClient(Self.work(9)).fetch()
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let script = Script(.connected(Fixtures.airframe))
        let client = script.client { _, args in
            if args == Self.read { return try Self.reply(Self.work()) }
            if args == Self.select { return ManagerReply(exitCode: 1, stdout: "", stderr: "Desktop not linked") }
            XCTAssertEqual(args, ["snapshot", "--json"])
            return try Self.reply(DeskPickerTests.state())
        }
        let store = Store(client: client, interactive: false)
        store.apply(work)
        let workImage = NSImage(size: .init(width: 10, height: 8))
        store.thumbnails[40] = workImage
        store.apply(home)
        let homeImage = NSImage(size: .init(width: 6, height: 8))
        store.thumbnails[21] = homeImage
        let finished = expectation(description: "restored Home")
        store.didSelect = { _ in finished.fulfill() }
        store.handleShortcut(Key("]", .ctrl))
        // Same actor turn, before either RPC can deliver anything.
        XCTAssertEqual(store.switchingDesk, "Work")
        XCTAssertEqual(store.displayedSnapshot, work)
        XCTAssertTrue(store.displayedThumbnails[40] === workImage)
        XCTAssertNil(store.displayedThumbnails[21])
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(store.status?.error, "Desktop not linked")
        XCTAssertEqual(store.displayedSnapshot, home)
        XCTAssertTrue(store.displayedThumbnails[21] === homeImage)
        XCTAssertNil(store.displayedThumbnails[40])
        XCTAssertNil(store.busyDesk)
        XCTAssertEqual(script.requests.filter { $0.1.first == "desk" }.count, 1)
    }

    @MainActor
    func testSlowPreviewDoesNotBlockSelectAndLateReadCannotReplaceCurrentDesk() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let stalled = DispatchSemaphore(value: 0)
        let started = expectation(description: "preview in flight")
        let completed = expectation(description: "select finished independently")
        let returned = expectation(description: "late reply returned")
        let client = Script(.connected(Fixtures.airframe)).client { _, args in
            if args == Self.read {
                started.fulfill()
                XCTAssertEqual(stalled.wait(timeout: .now() + 3), .success)
                defer { returned.fulfill() }
                return try Self.reply(Self.work())
            }
            if args == Self.select { return Fixtures.reply("") }
            return try Self.reply(Self.work(11, title: "Live"))
        }
        let store = Store(client: client, interactive: false)
        store.apply(home)
        store.didSelect = { _ in completed.fulfill() }
        store.handleShortcut(Key("]", .ctrl))
        wait(for: [started, completed], timeout: 2)
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(store.displayedSnapshot.windows.map(\.title), ["Live"])
        stalled.signal()
        wait(for: [returned], timeout: 2)
        XCTAssertEqual(store.displayedSnapshot.windows.map(\.title), ["Live"])
    }

    @MainActor
    func testNewerEventDefersUnlockUntilFreshRead() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let script = Script(.connected(Fixtures.airframe))
        let client = script.client { _, args in
            if args == Self.read { return Fixtures.reply("", exit: 2) }
            if args == Self.select { return Fixtures.reply("") }
            let count = reads.withLock { value in value += 1; return value }
            return try Self.reply(Self.work(count == 1 ? 11 : 12))
        }
        let store = Store(client: client, interactive: false)
        store.apply(home)
        let finished = expectation(description: "read catches up to event")
        store.didSelect = { _ in finished.fulfill() }
        store.handleShortcut(Key("]", .ctrl))
        let event = ManagerEvent(_event: "state-changed", instance: Fixtures.instance, revision: 12, windowId: 40)
        store.receive(event, from: Fixtures.airframe, visible: false)
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(store.snap.revision, 12)
        XCTAssertEqual(store.snap.desks?.active, "Work")
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(script.requests.filter { $0.1.first == "desk" }.count, 1)
        store.receive(.init(_event: "state-changed", instance: Fixtures.instance, revision: 13, windowId: 40),
                      from: Fixtures.airframe, visible: false)
        store.handleShortcut(Key("[", .ctrl))
        XCTAssertNil(store.switchingDesk, "A pending newer event makes the old picker stale")
    }

    @MainActor
    func testRepeatedStaleReadFailsClosedWithoutPollingOrReplayingSelection() {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let script = Script(.connected(Fixtures.airframe))
        let client = script.client { _, args in
            if args == Self.read { return Fixtures.reply("", exit: 2) }
            if args == Self.select { return Fixtures.reply("") }
            return try Self.reply(Self.work(11))
        }
        let store = Store(client: client, interactive: false)
        store.apply(home)
        let stopped = expectation(description: "waiting for a reliable manager")
        store.didSelect = { session in
            XCTAssertNil(session)
            stopped.fulfill()
        }
        store.handleShortcut(Key("]", .ctrl))
        store.receive(.init(_event: "state-changed", instance: Fixtures.instance, revision: 12, windowId: 40),
                      from: Fixtures.airframe, visible: false)
        wait(for: [stopped], timeout: 2)
        XCTAssertEqual(store.snap.selection, .unavailable)
        XCTAssertNil(store.busyDesk)
        XCTAssertTrue(store.displayedSnapshot.windows.isEmpty)
        XCTAssertEqual(script.requests.filter { $0.1.first == "desk" }.count, 1)
        XCTAssertEqual(script.requests.filter { $0.1 == ["snapshot", "--json"] }.count, 2)
    }

    @MainActor
    func testManagerHandoffDiscardsInFlightPreviewAndSelection() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let work = Fixtures.airframeClient(Self.work(9)).fetch()
        let legacy = Fixtures.legacyClient().fetch()
        let gate = DispatchSemaphore(value: 0)
        let client = Script(.connected(Fixtures.airframe)).client { _, args in
            if args == Self.read { return try Self.reply(Self.work()) }
            if args == Self.select {
                XCTAssertEqual(gate.wait(timeout: .now() + 3), .success)
                return Fixtures.reply("")
            }
            return try Self.reply(Self.work(11))
        }
        let store = Store(client: client, interactive: false)
        store.apply(work)
        store.thumbnails[40] = NSImage(size: .init(width: 4, height: 6))
        store.apply(home)
        let completed = expectation(description: "original switch returned")
        store.beginLinkedDeskChange = { { completed.fulfill() } }
        store.handleShortcut(Key("]", .ctrl))
        XCTAssertNotNil(store.displayedThumbnails[40])
        store.apply(legacy)
        gate.signal()
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(store.displayedSnapshot, legacy)
        XCTAssertTrue(store.displayedThumbnails.isEmpty)
        XCTAssertNil(store.switchingDesk)
        XCTAssertNil(store.status)
    }

    func testPreviewRejectsOtherDesksInstancesAndMalformedOrOldData() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        var wrong = Self.work()
        wrong.status = ManagerStatus(instance: UUID(), role: .managing)
        var duplicate = Self.work()
        duplicate.windows += duplicate.windows
        var unsupported = home
        unsupported.capabilities.remove("desk-preview")
        let noRead = Script(.connected(Fixtures.airframe))
        let unavailable = noRead.client { _, _ in XCTFail("Unexpected request"); return Fixtures.reply("") }
        XCTAssertNil(unavailable.deskPreview("Work", from: unsupported))
        XCTAssertNil(unavailable.deskPreview("Home", from: home))
        XCTAssertNil(unavailable.deskPreview("Missing", from: home))
        XCTAssertNil(unavailable.deskPreview("Work", from: Fixtures.legacyClient().fetch()))
        for invalid in [wrong, duplicate, Self.work(9), DeskPickerTests.state(),
                        DeskPickerTests.state(active: "Work", suspended: true),
                        DeskPickerTests.state(active: "Work", names: ["Home", "Work"])] {
            let client = Script(.connected(Fixtures.airframe)).client { _, _ in try Self.reply(invalid) }
            XCTAssertNil(client.deskPreview("Work", from: home))
        }
    }

    func testOnlyPreviewReadCanRetryAfterRevisionRaceOnSameManager() throws {
        let home = Fixtures.airframeClient(DeskPickerTests.state()).fetch()
        let client = ManagerClient(detect: { XCTFail("Preview must stay pinned"); return .offline }, send: { session, args in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(args, Self.read)
            return try Self.reply(Self.work(11))
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(args, Self.read)
            XCTAssertEqual(revision, 10)
            return ManagerReply(exitCode: 2, stdout: "", stderr: "Desktop changed. Read a fresh snapshot first.")
        })
        XCTAssertEqual(client.deskPreview("Work", from: home)?.revision, 11)
    }

    @MainActor
    func testCacheInvalidatesMovedWindowsAndNeverReusesSwappedNativeImages() throws {
        let work = Fixtures.airframeClient(Self.work()).fetch()
        let home = Fixtures.airframeClient(DeskPickerTests.state(revision: 11)).fetch()
        let image = NSImage(size: .init(width: 6, height: 6))
        var cache = DeskPreviewCache()
        cache.update(from: work, thumbnails: [40: image], to: home)
        let cached = try XCTUnwrap(cache.preview(for: "Work", from: home))
        XCTAssertTrue(cached.images(matching: work)[40] === image)
        XCTAssertTrue(cached.images(matching: Fixtures.airframeClient(Self.work(native: 4041)).fetch()).isEmpty)
        XCTAssertTrue(cached.images(matching: Fixtures.airframeClient(Self.work(title: "New tab")).fetch()).isEmpty)
        var moved = home
        moved.windows.append(work.windows[0])
        cache.update(from: home, thumbnails: [:], to: moved)
        XCTAssertNil(cache.preview(for: "Work", from: moved))
        cache.update(from: work, thumbnails: [40: image], to: home)
        cache.update(from: home, thumbnails: [:], to: Snapshot(selection: .offline))
        XCTAssertNil(cache.preview(for: "Work", from: home))
    }
}
