import AirframeProtocol
import AppKit
import XCTest
@testable import aerospace_companion

final class CompanionTests: XCTestCase {
    func testOwnerSelection() {
        let aero = ManagerProbe.active(Fixtures.legacy)
        let air = ManagerProbe.active(Fixtures.airframe)
        XCTAssertEqual(ManagerSelection(airframe: .offline, aerospace: aero), .connected(Fixtures.legacy))
        XCTAssertEqual(ManagerSelection(airframe: .observing, aerospace: aero), .connected(Fixtures.legacy))
        XCTAssertEqual(ManagerSelection(airframe: air, aerospace: .disabled), .connected(Fixtures.airframe))
        XCTAssertEqual(ManagerSelection(airframe: air, aerospace: aero), .conflict)
        XCTAssertEqual(ManagerSelection(airframe: .observing, aerospace: .disabled), .offline)
        XCTAssertEqual(ManagerSelection(airframe: .unavailable, aerospace: aero), .unavailable)
    }

    func testOfflineConflictAndTimeoutNeverReadOrWriteWindows() {
        for selection in [ManagerSelection.offline, .unavailable, .conflict] {
            let client = ManagerClient(detect: { selection }, send: { _, _ in
                XCTFail("No manager should receive a request")
                throw CocoaError(.coderReadCorrupt)
            })
            XCTAssertEqual(client.fetch().selection, selection)
            XCTAssertNotNil(client.execute([["focus", "left"]], on: Fixtures.legacy).error)
        }
    }

    func testAirframeSnapshotIsAtomicAndKeepsParkedWindows() throws {
        let state = Fixtures.desktop()
        let script = Script(.connected(Fixtures.airframe))
        let client = script.client { _, _ in Fixtures.reply(String(decoding: try JSONEncoder().encode(state), as: UTF8.self)) }
        let snapshot = client.fetch()
        XCTAssertEqual(script.requests.map(\.1), [["snapshot", "--json"]])
        XCTAssertTrue(snapshot.supportsGroups)
        XCTAssertEqual(snapshot.focusedWorkspace?.activeGroup, 0)
        XCTAssertEqual(snapshot.focusedWorkspace?.groups.first?.recent, 22)
        XCTAssertEqual(snapshot.focusedWindow?.nativeId, 1022)
        XCTAssertEqual(snapshot.windows.map(\.id), [21, 22, 23])
        XCTAssertTrue(try XCTUnwrap(snapshot.windows.last).suppressedByZoom)
        XCTAssertNil(snapshot.windows.last?.nativeId)
        XCTAssertEqual(snapshot.hiddenTabs, 0)
    }

    func testObserverStaleInstanceAndDuplicateIDsAreRejected() {
        var duplicate = Fixtures.desktop()
        duplicate.windows.append(duplicate.windows[0])
        for corrupt in [Fixtures.desktop(role: .observing), Fixtures.desktop(instance: UUID()), duplicate] {
            XCTAssertEqual(Fixtures.airframeClient(corrupt).fetch().selection, .unavailable)
        }
    }

    func testLegacyFallbackCachesOnlyTheCurrentSession() {
        let restarted = ManagerSession.aerospace(pid: 72)
        let script = Script(.connected(Fixtures.legacy), .connected(Fixtures.legacy), .connected(restarted))
        let client = script.client { session, args in Fixtures.legacyReply(args, modern: session == restarted) }
        XCTAssertEqual(client.fetch(hideBackgroundTabs: false).focusedWindow?.nativeId, 22)
        XCTAssertEqual(client.fetch(hideBackgroundTabs: false).focusedWindow?.nativeId, 22)
        XCTAssertEqual(client.fetch().focusedWindow?.nativeId, 1022)
        XCTAssertEqual(script.requests.filter { $0.1.last?.contains("window-id-native") == true }.map(\.0),
                       [Fixtures.legacy, restarted])
    }

    func testAeroSpaceHidesOnlyBackgroundTabsWhenRequested() {
        let script = Script(.connected(Fixtures.legacy))
        let client = script.client { _, args in Fixtures.legacyReply(args) }
        let filtered = client.fetch()
        XCTAssertFalse(filtered.supportsGroups)
        XCTAssertEqual(filtered.windows.map(\.id), [23, 22])
        XCTAssertEqual(filtered.hiddenTabs, 1)
        XCTAssertEqual(client.fetch(hideBackgroundTabs: false).windows.count, 3)
    }

    func testFailedReadRechecksOwnershipWithoutReplayingWrites() {
        let script = Script(.connected(Fixtures.airframe), .connected(Fixtures.legacy))
        let client = script.client { session, args in
            if session == Fixtures.airframe { throw CocoaError(.fileReadUnknown) }
            return Fixtures.legacyReply(args)
        }
        XCTAssertEqual(client.fetch().session, Fixtures.legacy)
        XCTAssertEqual(script.requests.first?.1, ["snapshot", "--json"])
        XCTAssertTrue(script.requests.dropFirst().allSatisfy { $0.0 == Fixtures.legacy })
    }

    func testBatchStopsAtHandoffOrLostReply() {
        let commands = [["focus", "--window-id", "22"], ["close", "--window-id", "23"]]
        for next in [ManagerSelection.connected(Fixtures.legacy), .connected(.airframe(pid: 71, instance: UUID())), .conflict] {
            let script = Script(.connected(Fixtures.airframe), next)
            let client = script.client { _, _ in Fixtures.reply("") }
            let result = client.execute(commands, on: Fixtures.airframe)
            XCTAssertEqual(result.completed, 1)
            XCTAssertNotNil(result.error)
            XCTAssertEqual(script.requests.map(\.1), [commands[0]])
        }
        let lost = Script(.connected(Fixtures.legacy), .connected(Fixtures.airframe))
        let client = lost.client { _, _ in throw CocoaError(.fileWriteUnknown) }
        XCTAssertEqual(client.execute(commands, on: Fixtures.legacy).completed, 0)
        XCTAssertEqual(lost.requests.map(\.0), [Fixtures.legacy])
    }

    func testLegacySceneAndOverlappingIdsMatchByTitle() throws {
        let legacy = Data(#"{"name":"C","entries":[{"windowId":21,"bundleId":"net.imput.helium","title":"Design review","workspace":"Notes"}]}"#.utf8)
        let scene = try JSONDecoder().decode(Scene.self, from: legacy)
        let target = Fixtures.airframeClient().fetch()
        XCTAssertNil(scene.sessionKey)
        XCTAssertEqual(scene.plan(in: target).commands, [["move-node-to-workspace", "--window-id", "22", "Notes"]])
        var saved = scene
        saved.sessionKey = Fixtures.legacy.key
        XCTAssertEqual(saved.plan(in: target), scene.plan(in: target))
        saved.sessionKey = target.session?.key
        XCTAssertEqual(saved.plan(in: target).commands.first?[2], "21")
        XCTAssertEqual(try JSONDecoder().decode(Scene.self, from: JSONEncoder().encode(saved)), saved)
    }

    func testAmbiguityInEitherDirectionIsReportedAndSkipped() {
        let source = Fixtures.airframeClient().fetch()
        var scene = Scene(name: "Ambiguous", snapshot: source)
        scene.sessionKey = nil
        scene.entries = [.init(windowId: 21, bundleId: "net.imput.helium", title: "Old title", workspace: "Notes")]
        XCTAssertEqual(scene.plan(in: source).ambiguous, 1)
        XCTAssertTrue(scene.plan(in: source).commands.isEmpty)
        scene.entries = Array(repeating: .init(windowId: 21, bundleId: "net.imput.helium", title: "Architecture", workspace: "Notes"), count: 2)
        var oneWindow = source
        oneWindow.windows = Array(source.windows.prefix(1))
        let plan = scene.plan(in: oneWindow)
        XCTAssertEqual(plan.ambiguous, 2)
        XCTAssertTrue(plan.commands.isEmpty)
        XCTAssertTrue(plan.skipped.contains("ambiguous"))
    }

    func testBrowserMatchingUsesNativeIdAndRejectsAmbiguousTitles() {
        let snapshot = Fixtures.airframeClient().fetch()
        func tab(_ windowId: String) -> BrowserTab {
            BrowserTab(bundleId: "net.imput.helium", app: "Helium", kind: .chromium,
                       windowId: windowId, windowTitle: "", index: 1, title: "", url: "", active: true)
        }
        XCTAssertEqual(snapshot.browserWindow(for: tab("1021"), activeTitle: nil)?.id, 21)
        XCTAssertNil(snapshot.browserWindow(for: tab("21"), activeTitle: nil))
        XCTAssertEqual(snapshot.browserWindow(for: tab("other"), activeTitle: "Design")?.id, 22)
        XCTAssertNil(snapshot.browserWindow(for: tab("other"), activeTitle: ""))
        XCTAssertEqual(snapshot.activatedBrowserWindow(for: tab("other"), previous: snapshot.focusedWindow)?.id, 22)
        XCTAssertNil(snapshot.activatedBrowserWindow(for: tab("other"), previous: Fixtures.legacyClient().fetch().focusedWindow))
    }

    func testTidyReadsJSON5WithoutApplyingUnsupportedConditionsOrShellCommands() {
        let rules = HomeRule.jsonRules(#"""
        {
          // Simulate both single and list commands in the Airframe config.
          'on-window-detected': [
            { if: { 'app-id': 'net.imput.helium' }, run: 'move-node-to-workspace C' },
            { if: { 'app-name-regex-substring': '^Code' }, run: ['layout floating', 'move-node-to-workspace "Work apps"'] },
            { if: { 'app-id': 'test', 'window-title-regex-substring': 'title' }, run: 'move-node-to-workspace 2' },
            { if: { 'app-id': 'test', 'during-aerospace-startup': true }, run: 'move-node-to-workspace 3' },
            { if: { 'app-id': 'test' }, run: 'exec-and-forget aerospace move-node-to-workspace 4' },
          ],
        }
        """#)
        XCTAssertEqual(rules.map(\.workspace), ["C", "Work apps"])
        let windows = Fixtures.airframeClient().fetch().windows
        XCTAssertTrue(rules.first?.matches(windows[0]) == true)
        XCTAssertTrue(rules.last?.matches(windows[2]) == true)
        XCTAssertTrue(HomeRule.jsonRules("invalid").isEmpty)
    }

    func testProjectionPreservesRatiosAndMinimumTargets() {
        XCTAssertEqual(GroupProjection.spans([3, 1], length: 404, minimum: 36), [300, 100])
        XCTAssertEqual(GroupProjection.spans([1, 100, 1], length: 208, minimum: 36), [36, 128, 36])
        XCTAssertEqual(GroupProjection.spans([0, .nan], length: 44, minimum: 36), [20, 20])
        XCTAssertEqual(GroupProjection.spans([], length: 100, minimum: 36), [])
    }
}
