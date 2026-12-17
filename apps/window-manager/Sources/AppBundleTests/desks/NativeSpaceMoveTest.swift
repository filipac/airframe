@testable import AppBundle
import Testing

@MainActor
@Suite(.serialized)
struct NativeSpaceMoveTest {
    private typealias Inventory = NativeSpaceInventory
    private let window: UInt32 = 123
    private let source: UInt64 = 7
    private let destination: UInt64 = (1 << 54) + 1

    private func inventory(
        display: String = "A",
        sourceType: Int = 0,
        targetType: Int = 0,
        targetUUID: String = "target",
        active: UInt64? = nil,
    ) -> Inventory {
        .init(separateDisplays: true, displays: [
            .init(id: display, name: "Screen", isMain: true, current: active ?? source, spaces: [
                .init(id: source, uuid: nil, type: sourceType),
                .init(id: destination, uuid: targetUUID, type: targetType),
            ]),
        ])
    }

    /// There is deliberately no system request implementation in this test harness.
    @MainActor private final class Fixture {
        var before: Inventory?
        var after: Inventory?
        var observations: [Set<UInt64>?]
        var submitted: [(UInt32, UInt64)] = []
        var queried: [UInt32] = []
        var delays: [Duration] = []
        var available = true
        var cancelWait = false

        init(_ inventory: Inventory?, _ observations: [Set<UInt64>?]) {
            self.before = inventory
            self.after = inventory
            self.observations = observations
        }

        func move(_ id: UInt32, from source: UInt64, to target: UInt64) async -> Bool {
            await NativeSpaceMove.perform(
                id, from: source, to: target,
                inventory: { self.submitted.isEmpty ? self.before : self.after },
                membership: { id in
                    self.queried.append(id)
                    return self.observations.isEmpty ? nil : self.observations.removeFirst()
                },
                request: { id, space in
                    self.submitted.append((id, space))
                    return self.available
                },
                wait: { delay in
                    self.delays.append(delay)
                    if self.cancelWait { throw CancellationError() }
                },
            )
        }
    }

    @Test func rejectsInvalidIDsAndNoOpWithoutSubmitting() async {
        let fixture = Fixture(inventory(), [[source]])
        #expect(await !fixture.move(0, from: source, to: destination))
        #expect(await !fixture.move(window, from: 0, to: destination))
        #expect(await !fixture.move(window, from: source, to: 0))
        #expect(await !fixture.move(window, from: source, to: source))
        #expect(fixture.queried.isEmpty && fixture.submitted.isEmpty)
    }

    @Test func rejectsUnavailableInactiveFullscreenAndCrossDisplayTransfers() async {
        let separate = Inventory(separateDisplays: true, displays: [
            .init(id: "A", name: "Same name", isMain: true, current: source,
                  spaces: [.init(id: source, uuid: nil, type: 0)]),
            .init(id: "B", name: "Same name", isMain: false, current: destination,
                  spaces: [.init(id: destination, uuid: "target", type: 0)]),
        ])
        let fixtures: [Inventory?] = [
            nil, separate, inventory(active: destination), inventory(sourceType: 4),
            inventory(targetType: 4), inventory(sourceType: 2), inventory(targetType: 77),
        ]
        for snapshot in fixtures {
            let fixture = Fixture(snapshot, [[source]])
            #expect(await !fixture.move(window, from: source, to: destination))
            #expect(fixture.submitted.isEmpty)
        }
    }

    @Test func rejectsStickyOrStaleWindowAndUnavailableBridge() async {
        let invalid: [Set<UInt64>?] = [nil, [], [source, destination], [destination], [42]]
        for spaces in invalid {
            let fixture = Fixture(inventory(), [spaces])
            #expect(await !fixture.move(window, from: source, to: destination))
            #expect(fixture.submitted.isEmpty)
        }
        let unavailable = Fixture(inventory(), [[source], [destination]])
        unavailable.available = false
        #expect(await !unavailable.move(window, from: source, to: destination))
        #expect(unavailable.queried == [window] && unavailable.delays.isEmpty)
    }

    @Test func submitsOnceAndWaitsForExclusiveMembership() async {
        let fixture = Fixture(inventory(), [[source], [source], nil, [source, destination], [destination]])
        #expect(await fixture.move(window, from: source, to: destination))
        #expect(fixture.submitted.count == 1)
        #expect(fixture.submitted.first?.0 == window)
        #expect(fixture.submitted.first?.1 == destination)
        #expect(fixture.queried == Array(repeating: window, count: 5))
        #expect(fixture.delays == [.milliseconds(20), .milliseconds(40), .milliseconds(80)])
    }

    @Test func refusesUnconfirmedMovesAndReleasesInFlightGuard() async {
        let timeout = Fixture(inventory(), [[source], [source]])
        #expect(await !timeout.move(window, from: source, to: destination))
        #expect(timeout.submitted.count == 1)
        #expect(timeout.delays.reduce(.zero, +) == .milliseconds(900))
        let foreign = Fixture(inventory(), [[source], [91], [destination]])
        #expect(await !foreign.move(window, from: source, to: destination))
        #expect(foreign.delays.isEmpty)
        let next = Fixture(inventory(), [[source], [destination]])
        #expect(await next.move(window, from: source, to: destination))
        #expect(next.delays.isEmpty)
    }

    @Test func cancellationChecksAnAlreadySubmittedRequestOnceWithoutRetrying() async {
        let early = Fixture(inventory(), [[source], [destination]])
        let pending = Task { @MainActor in await early.move(window, from: source, to: destination) }
        pending.cancel()
        #expect(await !pending.value)
        #expect(early.submitted.isEmpty)
        for observed in [source, destination] {
            let interrupted = Fixture(inventory(), [[source], [source], [observed]])
            interrupted.cancelWait = true
            let verified = await interrupted.move(window, from: source, to: destination)
            #expect(verified == (observed == destination))
            #expect(interrupted.submitted.count == 1 && interrupted.delays.count == 1)
        }
    }

    @Test func rechecksDisplayAndDesktopIdentityAfterTransfer() async {
        let invalid: [Inventory?] = [nil, inventory(display: "B"), inventory(targetUUID: "replacement"), inventory(targetType: 4)]
        for snapshot in invalid {
            let fixture = Fixture(inventory(), [[source], [destination]])
            fixture.after = snapshot
            #expect(await !fixture.move(window, from: source, to: destination))
            #expect(fixture.submitted.count == 1)
        }
    }

    @Test func overlappingRequestsCannotSubmitTheSameWindowTwice() async {
        let second = Fixture(inventory(), [[source], [destination]])
        var moved = false
        let first = await NativeSpaceMove.perform(
            window, from: source, to: destination,
            inventory: { inventory() },
            membership: { _ in moved ? [destination] : [source] },
            request: { _, _ in true },
            wait: { _ in
                #expect(NativeSpaceMove.isPending(window))
                #expect(!NativeSpaceMove.isPending(window + 1))
                #expect(await !second.move(window, from: source, to: destination))
                moved = true
            },
        )
        #expect(first && second.submitted.isEmpty)
        #expect(!NativeSpaceMove.isPending(window))
    }
}
