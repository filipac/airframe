import AirframeProtocol
import Foundation
import XCTest

final class SnapshotTests: XCTestCase {
    func testSnapshotRoundTripPreservesLogicalIDsAndIndependentDeskContext() throws {
        let status = ManagerStatus(instance: UUID(), role: .managing)
        XCTAssertTrue(Set(["center-focus", "desk", "desk-send-window", "animated-layout", "expected-revision"]).isSubset(of: status.capabilities))
        let logical = UInt64.max - 1
        var state = DesktopSnapshot(status: status)
        state.revision = 42
        state.focusedWindow = logical
        state.focusedMonitor = 1
        state.desks = .init(active: "Home", names: ["Home", "Work"], display: "Main", desktopCount: 2,
                            linked: true, suspended: false)
        state.monitors = [.init(id: 1, name: "Main", screenIndex: 0, isMain: true)]
        state.workspaces = [.init(name: "Z", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                                  groups: [.init(windows: [logical, 12], recent: logical, layout: "v_accordion", weight: 0.6),
                                           .init(windows: [20], recent: 20, layout: "window", weight: 0.4)],
                                  activeGroup: 0, zoomed: true, centerFocusedWindow: logical)]
        state.windows = [.init(id: logical, nativeId: 456, pid: 80, app: "Browser", bundleId: "example.browser",
                               title: "Design • 側", workspace: "Z", layout: "v_accordion",
                               fullscreen: false, suppressedByZoom: false)]
        let payload = try JSONEncoder().encode(state)
        let reply = ManagerReply(exitCode: 0, stdout: String(decoding: payload, as: UTF8.self), stderr: "")
        XCTAssertEqual(try reply.decode(DesktopSnapshot.self), state)
        XCTAssertEqual(try JSONDecoder().decode(DesktopSnapshot.self, from: payload).windows[0].nativeId, 456)
    }

    func testSchemaOneWithoutOptionalDeskOrCenterFieldsIsStillReadable() throws {
        let json = """
        {"status":{"schema":1,"instance":"\(UUID().uuidString)","role":"managing","capabilities":["snapshot"]},
         "revision":1,"monitors":[],"modes":["main"],"configPath":"config.json5","windows":[],
         "workspaces":[{"name":"C","monitor":1,"focused":true,"visible":true,"layout":"h_tiles","groups":[],"zoomed":false}]}
        """
        let data = try ManagerReply(exitCode: 0, stdout: json, stderr: "").decode(DesktopSnapshot.self)
        XCTAssertNil(data.desks)
        XCTAssertNil(data.workspaces[0].centerFocusedWindow)
        XCTAssertEqual(data.status.capabilities, ["snapshot"])
    }

    func testRejectsFailedRepliesEvenWhenThePayloadIsValid() throws {
        let reply = ManagerReply(exitCode: 2, stdout: "false", stderr: "layout changed")
        XCTAssertThrowsError(try reply.decode(Bool.self)) { error in
            XCTAssertEqual(error as? LocalClient.Failure, .rejected("layout changed"))
        }
        let malformed = ManagerReply(exitCode: 0, stdout: "{}", stderr: "")
        XCTAssertThrowsError(try malformed.decode(ManagerStatus.self))
        let offline = LocalClient(path: NSTemporaryDirectory() + UUID().uuidString)
        XCTAssertThrowsError(try offline.request(["status"], timeoutMS: 0)) { error in
            XCTAssertEqual(error as? LocalClient.Failure, .timeout)
        }
    }

    func testAeroSpaceNeverReusesAirframeIdentities() {
        let instance = UUID()
        let current = ManagerSession.airframe(pid: 88, instance: instance)
        let restarted = ManagerSession.airframe(pid: 88, instance: UUID())
        let aero = ManagerSession.aerospace(pid: 88)
        XCTAssertEqual(current.instance, instance)
        XCTAssertNil(aero.instance)
        XCTAssertNotEqual(current, restarted)
        XCTAssertNotEqual(current, aero)
        XCTAssertNotEqual(current.client.path, aero.client.path)
        XCTAssertEqual(Set([current, restarted, aero]).count, 3)
    }
}
