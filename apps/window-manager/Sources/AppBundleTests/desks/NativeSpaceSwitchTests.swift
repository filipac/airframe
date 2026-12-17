@testable import AppBundle
import AppKit
import Testing

@MainActor
struct NativeSpaceSwitchTests {
    private typealias Direction = NativeSpaceSwitch.Direction

    private func inventory(_ active: UInt64, order: [UInt64] = [1, 29]) -> NativeSpaceInventory {
        let spaces: [NativeSpaceInventory.Space] = order.map {
            .init(id: $0, uuid: $0 == 1 ? nil : "space-\($0)", type: $0 == 99 ? 4 : 0)
        }
        return .init(separateDisplays: false, displays: [
            .init(id: "Main", name: "Primary", isMain: true, current: active, spaces: spaces),
        ])
    }

    private func links(_ snapshot: NativeSpaceInventory) throws -> DeskLinks {
        try #require(DeskLinks(config: .init(enabled: true), inventory: snapshot, stored: [:]))
    }

    @Test func defaultMissionControlBindingsUseOnlyControlAndArrowFlags() throws {
        for (direction, key, pref) in [(Direction.left, 123, "79"), (.right, 124, "81")] {
            #expect(direction.usesDefaultShortcut([:]))
            #expect(direction.usesDefaultShortcut([pref: ["enabled": true]]))
            #expect(!direction.usesDefaultShortcut([pref: ["enabled": false]]))
            func shortcut(_ code: Int, _ flags: Int) -> [String: Any] {
                [pref: ["enabled": true, "value": ["parameters": [65535, code, flags]]]]
            }
            #expect(direction.usesDefaultShortcut(shortcut(key, 1 << 18)))
            #expect(!direction.usesDefaultShortcut(shortcut(key, 1 << 19)))
            #expect(!direction.usesDefaultShortcut(shortcut(34, 1 << 18)))
            // Event construction is local. No input is posted by this suite.
            let (down, up) = try #require(direction.events())
            #expect(down.type == .keyDown && up.type == .keyUp)
            for event in [down, up] {
                #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(key))
                #expect(event.flags == [.maskControl, .maskSecondaryFn, .maskNumericPad])
            }
        }
    }

    @Test func movesRightThroughEmptyDesktopsOnlyAfterConfirmingEachStep() async throws {
        let order: [UInt64] = [1, 29, 6]
        var observed: UInt64 = 1
        var sent: [Direction] = []
        var delays = 0
        let route = try links(inventory(1, order: order))
        let driver = NativeSpaceSwitch(
            inventory: { inventory(observed, order: order) },
            post: { direction, _ in
                #expect(observed == order[sent.count])
                sent.append(direction)
                return nil
            },
            wait: { _ in
                delays += 1
                if delays >= 2 { observed = order[sent.count] }
            },
        )
        #expect(await driver.navigate(from: route, to: 6) == nil)
        #expect(sent == [.right, .right])
    }

    @Test func waitsForTheDesktopToStopSlidingAfterTheSpaceIDChanges() async throws {
        let route = try links(inventory(1))
        var sent = 0
        var waits = 0
        let driver = NativeSpaceSwitch(
            inventory: { inventory(sent == 0 ? 1 : 29) },
            post: { _, _ in sent += 1; return nil },
            wait: { _ in waits += 1 },
            isAnimating: { _ in sent == 1 && waits < 3 },
        )
        #expect(await driver.navigate(from: route, to: 29) == nil)
        #expect(sent == 1 && waits >= 3)
    }

    @Test func rejectsFullscreenReorderedAndMissingDesktopsBeforePosting() async throws {
        let before = try links(inventory(1))
        let full = try links(inventory(1, order: [1, 99, 29]))
        var sent = 0
        for (route, snapshot) in [(before, inventory(1, order: [29, 1])), (before, inventory(1, order: [1])),
                                  (full, inventory(1, order: [1, 99, 29]))] {
            let driver = NativeSpaceSwitch(inventory: { snapshot }, post: { _, _ in sent += 1; return nil }, wait: { _ in })
            #expect(await driver.navigate(from: route, to: 29) != nil)
        }
        #expect(sent == 0)
    }

    @Test func cancellationAndUnexpectedLandingsStopTheSequence() async throws {
        let order: [UInt64] = [1, 29, 6, 8]
        let route = try links(inventory(1, order: order))
        for cancel in [false, true] {
            var sent = 0
            let driver = NativeSpaceSwitch(
                inventory: { inventory(sent == 0 ? 1 : 8, order: order) },
                post: { _, _ in sent += 1; return nil },
                wait: { _ in if cancel { throw CancellationError() } },
            )
            #expect(await driver.navigate(from: route, to: 6) != nil)
            #expect(sent == 1)
        }
    }
}
