import AirframeProtocol
import Foundation
import os
import XCTest
@testable import aerospace_companion

final class EventTests: XCTestCase {
    @MainActor
    func testSessionSwitchCancelsOldStreamAndDiscardsDelayedEvents() {
        let streams = OSAllocatedUnfairLock(initialState: [ManagerSession: @Sendable (Data) -> Void]())
        let oldReady = expectation(description: "legacy subscription")
        let newReady = expectation(description: "Airframe subscription")
        let cancelled = expectation(description: "both streams cancelled")
        cancelled.expectedFulfillmentCount = 2
        let events = ManagerEvents { session, names, receive in
            streams.withLock { $0[session] = receive }
            if session == Fixtures.legacy {
                XCTAssertEqual(names, ["focus-changed"])
                oldReady.fulfill()
            } else {
                XCTAssertEqual(names, ["state-changed"])
                newReady.fulfill()
            }
            return { cancelled.fulfill() }
        }
        let delivered = expectation(description: "only a current state event reaches the store")
        events.onEvent = { session, event in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(event.revision, 13)
            XCTAssertEqual(event.windowId, 22)
            delivered.fulfill()
        }
        events.retry = { XCTFail("Canceled stream requested a reconnect") }
        events.follow(Fixtures.legacy)
        wait(for: [oldReady], timeout: 2)
        events.follow(Fixtures.airframe)
        wait(for: [newReady], timeout: 2)
        let old = streams.withLock { $0[Fixtures.legacy] }
        let current = streams.withLock { $0[Fixtures.airframe] }
        old?(Data(#"{"_event":"focus-changed","windowId":21}"#.utf8))
        old?(Data())
        current?(Data("""
        {"_event":"state-changed","revision":13,"instance":"\(Fixtures.instance.uuidString)","windowId":22}
        """.utf8))
        wait(for: [delivered], timeout: 2)
        events.stop()
        wait(for: [cancelled], timeout: 2)
        XCTAssertFalse(events.streaming)
    }
}
