import AirframeProtocol
import AppKit
import XCTest
@testable import aerospace_companion

final class StoreTests: XCTestCase {
    @MainActor
    func testSessionChangeClearsEphemeralStateAndRejectsLateGestures() throws {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        store.apply(client.fetch())
        let old = try XCTUnwrap(store.snap.focusedWindow)
        store.pinned = ["C"]
        store.saveScene(named: "Before")
        let done = expectation(description: "command completed")
        store.didSelect = { _ in done.fulfill() }
        store.exec(["focus-group", "next"], inverse: [["focus-group", "prev"]])
        wait(for: [done], timeout: 2)
        store.didSelect = nil
        XCTAssertTrue(store.canUndo)
        store.noteFocus(21)
        store.marked.insert(old.id)
        store.hints[old.id] = "a"
        store.pending = Pending(kind: .raw, buffer: "close")
        store.frames["window-22"] = .zero
        store.thumbnails[old.id] = NSImage(size: .init(width: 4, height: 4))

        store.apply(Fixtures.legacyClient().fetch())
        XCTAssertFalse(store.canUndo)
        XCTAssertNil(store.pending)
        XCTAssertTrue(store.hints.isEmpty)
        XCTAssertTrue(store.marked.isEmpty)
        XCTAssertTrue(store.thumbnails.isEmpty)
        XCTAssertTrue(store.frames.isEmpty)
        XCTAssertTrue(store.groupCommands.isEmpty)
        XCTAssertEqual(store.pinned, ["C"])
        XCTAssertEqual(store.scenes.map(\.name), ["Before"])
        XCTAssertFalse(store.drop(old.dragToken, on: try XCTUnwrap(store.snap.focusedWorkspace)))
        store.close = { XCTFail("Stale window click closed the overlay") }
        store.focus(window: old)
        store.withSession(old.session) { XCTFail("Stale menu invoked a command") }
        store.apply(Snapshot(selection: .conflict))
        store.saveScene(named: "Before")
        XCTAssertEqual(store.scenes.first?.entries.count, 3)
    }

    @MainActor
    func testWarmLegacyPaintIsReadOnlyAndFreshCompletionIsInteractive() {
        let script = Script(.connected(Fixtures.legacy))
        let client = script.client { _, args in Fixtures.legacyReply(args) }
        let store = Store(client: client, interactive: false)
        store.apply(client.fetch())
        var order: [String] = []
        let ready = expectation(description: "fresh snapshot")
        store.open(preview: { snapshot in
            order.append("preview")
            XCTAssertEqual(snapshot.session, Fixtures.legacy)
            XCTAssertTrue(store.awaitingSnapshot)
            store.exec(["close", "--window-id", "22"])
            store.saveScene(named: "Stale")
        }) { _ in
            order.append("fresh")
            XCTAssertFalse(store.awaitingSnapshot)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(order, ["preview", "fresh"])
        XCTAssertTrue(store.scenes.isEmpty)
        XCTAssertTrue(script.requests.allSatisfy { $0.1.first?.hasPrefix("list-") == true })
    }

    @MainActor
    func testOldOpenCannotWinARaceWithNewSession() {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        store.apply(Fixtures.legacyClient().fetch())
        let done = expectation(description: "new open")
        store.open(preview: { _ in XCTFail("Canceled preview") }) { _ in XCTFail("Canceled open") }
        store.cancelOpen()
        store.open(preview: { _ in XCTFail("No cached cross-manager preview") }) { snapshot in
            XCTAssertEqual(snapshot.session, Fixtures.airframe)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    @MainActor
    func testEventsRejectPreviousInstancesAndOutOfOrderRevisions() {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        store.apply(client.fetch())
        func receive(_ revision: UInt64, _ window: UInt64, instance: UUID = Fixtures.instance) {
            let session = ManagerSession.airframe(pid: 71, instance: instance)
            let event = ManagerEvent(_event: "state-changed", instance: instance, revision: revision, windowId: window)
            store.receive(event, from: session, visible: false)
        }
        receive(12, 21)
        receive(11, 23)
        receive(13, 23, instance: UUID())
        XCTAssertEqual(store.recentWindows.first?.id, 21)
        store.apply(Fixtures.airframeClient(Fixtures.desktop(zoomed: false, revision: 11)).fetch())
        XCTAssertEqual(store.recentWindows.first?.id, 21)
        store.apply(Fixtures.airframeClient(Fixtures.desktop(zoomed: false, revision: 5)).fetch())
        XCTAssertTrue(store.snap.focusedWorkspace?.zoomed == true)
        store.apply(Fixtures.legacyClient().fetch())
        receive(14, 21)
        XCTAssertEqual(store.recentWindows.first?.id, 22)
        let event = ManagerEvent(_event: "focus-changed", instance: nil, revision: nil, windowId: 23)
        store.receive(event, from: Fixtures.legacy, visible: false)
        XCTAssertEqual(store.recentWindows.first?.id, 23)
    }

    @MainActor
    func testTabSwapInvalidatesOnlyTheChangedPreview() {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        var snapshot = client.fetch()
        store.apply(snapshot)
        for id in [21, 22] { store.thumbnails[id] = NSImage(size: .init(width: 4, height: 4)) }
        let old = snapshot.windows[1]
        snapshot.windows[1] = AWindow(id: old.id, nativeId: 5000, app: old.app, bundleId: old.bundleId,
                                      title: old.title, workspace: old.workspace, layout: old.layout,
                                      fullscreen: old.fullscreen, session: old.session)
        snapshot.revision = 11
        store.apply(snapshot)
        XCTAssertNil(store.thumbnails[22])
        XCTAssertNotNil(store.thumbnails[21])
    }

    @MainActor
    func testZoomUndoUsesLogicalIDsAndNeverCrossesSessions() {
        let normal = Fixtures.airframeClient(Fixtures.desktop(zoomed: false)).fetch()
        let full = Fixtures.airframeClient().fetch()
        XCTAssertEqual(Store.inverse(of: [["group-zoom", "toggle"]], before: normal, after: full),
                       [["group-zoom", "off", "--window-id", "22"]])
        XCTAssertEqual(Store.inverse(of: [["group-zoom", "off"]], before: full, after: normal),
                       [["group-zoom", "on", "--window-id", "22"]])
        XCTAssertTrue(Store.inverse(of: [["group-zoom"]], before: full, after: Fixtures.legacyClient().fetch()).isEmpty)
    }

    @MainActor
    func testLayoutDebugFollowsManagerCapabilityAndCustomBindings() throws {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        var snapshot = client.fetch()
        snapshot.capabilities.insert("debug-layout")
        store.apply(snapshot)
        let debug = try XCTUnwrap(store.commandGroups.flatMap(\.commands).first { $0.title == "Layout debug" })
        XCTAssertEqual(store.shortcut(for: debug), "I")
        guard case .run(["debug-layout", "toggle"], true) = debug.action else { return XCTFail("Should dismiss the panel and toggle the overlay") }
        var config = Config()
        config.commands = [CustomCommand(title: "Mine", key: "i", aerospace: "focus left")]
        store.prepareForShow(snapshot, config: config)
        XCTAssertNil(store.shortcut(for: debug))
        snapshot.capabilities.remove("debug-layout")
        store.apply(snapshot)
        XCTAssertFalse(store.commandGroups.flatMap(\.commands).contains { $0.title == "Layout debug" })
    }

    @MainActor
    func testGroupShortcutsAndTargeting() throws {
        let script = Script(.connected(Fixtures.airframe))
        let state = Fixtures.desktop()
        let client = script.client { _, args in
            if args.first == "snapshot" { return Fixtures.reply(String(decoding: try JSONEncoder().encode(state), as: UTF8.self)) }
            return Fixtures.reply("")
        }
        let store = Store(client: client, interactive: false)
        store.apply(client.fetch())
        XCTAssertEqual(store.groupCommands.compactMap(store.shortcut), ["⌘[", "Z", "⌘]"])
        let done = expectation(description: "all group actions")
        done.expectedFulfillmentCount = 4
        store.didSelect = { _ in done.fulfill() }
        store.handleShortcut(Key("[", .cmd))
        store.handleShortcut(Key("z"))
        store.handleShortcut(Key("]", .cmd))
        store.zoom(window: try XCTUnwrap(store.snap.windows.last), restore: false)
        wait(for: [done], timeout: 2)
        store.didSelect = nil
        XCTAssertEqual(script.requests.map(\.1).filter { $0.first != "snapshot" },
                       [["focus-group", "prev"], ["group-zoom", "toggle"], ["focus-group", "next"],
                        ["group-zoom", "on", "--window-id", "23"]])
        var config = Config()
        config.commands = [CustomCommand(title: "Mine", key: "z", aerospace: "focus left")]
        store.prepareForShow(store.snap, config: config)
        XCTAssertEqual(store.groupCommands.compactMap(store.shortcut), ["⌘[", "⌘]"])
    }

    @MainActor
    func testSceneShortcutsAvailableOnBothManagers() {
        for client in [Fixtures.airframeClient(), Fixtures.legacyClient()] {
            let store = Store(client: client, interactive: false)
            store.apply(client.fetch())
            store.handleShortcut(Key("y"))
            XCTAssertEqual(store.pending?.kind, .restoreScene)
            store.pending = nil
            store.handleShortcut(Key("y", .shift))
            XCTAssertEqual(store.pending?.kind, .saveScene)
        }
    }

    @MainActor
    func testGroupMapAndOptionalOfflineRendering() throws {
        let client = Fixtures.airframeClient()
        let store = Store(client: client, interactive: false)
        store.prepareForShow(client.fetch(), config: Config(mail: false, lemon: false))
        store.pinned = ["C"]
        XCTAssertEqual(store.pinnedWorkspaces.first?.groups.map(\.windows), [[21, 22], [23]])
        // Opt-in so headless CI needs no WindowServer. No panels are ordered on screen.
        if let directory = ProcessInfo.processInfo.environment["AIRFRAME_RENDER_FIXTURE"] {
            _ = NSApplication.shared
            func render(_ name: String, _ size: NSSize) throws {
                let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
                renderOverlay(to: url.path, size: size, store: store)
                XCTAssertGreaterThan(try Data(contentsOf: url).count, 1_000)
            }
            try render("groups", .init(width: 1280, height: 800))
            store.apply(Snapshot(selection: .conflict))
            try render("conflict", .init(width: 1050, height: 660))
        }
    }
}
