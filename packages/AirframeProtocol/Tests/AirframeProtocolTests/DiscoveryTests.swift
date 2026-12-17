import XCTest
import AirframeProtocol

final class DiscoveryTests: XCTestCase {
    let a = ManagerSession.airframe(pid: 1, instance: UUID())
    let b = ManagerSession.aerospace(pid: 2)
    func testExclusiveOwnership() {
        for idle in [ManagerProbe.offline, .disabled, .observing] {
            XCTAssertEqual(ManagerSelection(airframe: idle, aerospace: .active(b)), .connected(b))
            XCTAssertEqual(ManagerSelection(airframe: .active(a), aerospace: idle), .connected(a))
            XCTAssertEqual(ManagerSelection(airframe: idle, aerospace: .offline), .offline)
        }
        XCTAssertEqual(ManagerSelection(airframe: .active(a), aerospace: .active(b)), .conflict)
        XCTAssertEqual(ManagerSelection(airframe: .unavailable, aerospace: .active(b)), .unavailable)
        XCTAssertEqual(ManagerSelection(airframe: .active(a), aerospace: .unavailable), .unavailable)
    }
    func testOfflineAndInvalidEndpoints() {
        let absent = LocalClient(path: "/tmp/" + UUID().uuidString)
        XCTAssertEqual(ManagerProbe.airframe(client: absent), .offline)
        XCTAssertEqual(ManagerProbe.aerospace(client: absent), .offline)
        XCTAssertEqual(ManagerProbe.airframe(client: LocalClient(path: String(repeating: "a", count: 150))), .unavailable)
    }
}
