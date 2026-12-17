@testable import AppBundle
import AppKit
import Common
import Testing

struct ScrollingWheelTests {
    @Test func horizontalOnlyAndOptionAloneLeaveOtherInputWithTheApp() {
        var input = OptionScrollGesture()
        for flags: NSEvent.ModifierFlags in [[], .shift, .control, [.option, .command], [.option, .shift], [.option, .control]] {
            let action = input.receive(x: 4, y: 0, flags: flags, phase: [], momentum: [], precise: false, time: 1)
            #expect(action == .pass)
        }
        for y in [1.0, -2, 3, 10] {
            #expect(input.receive(x: 1, y: y, flags: .option, phase: [], momentum: [], precise: false, time: 1) == .pass)
        }
        func tick(_ x: CGFloat, _ time: TimeInterval) -> OptionScrollGesture.Delivery {
            input.receive(x: x, y: 0, flags: .option, phase: [], momentum: [], precise: false, time: time)
        }
        #expect(tick(-1, 2) == .step(1))
        #expect(tick(-1, 2.05) == .consume)
        #expect(tick(-1, 2.21) == .step(1))
        #expect(tick(1, 2.45) == .step(-1))
    }

    @Test func phasedGestureConsumesTrailingInertiaWithoutScrollingThroughApps() {
        var input = OptionScrollGesture()
        func tick(_ x: CGFloat, _ phase: NSEvent.Phase, _ time: TimeInterval,
                  _ momentum: NSEvent.Phase = [], _ flags: NSEvent.ModifierFlags = .option) -> OptionScrollGesture.Delivery {
            input.receive(x: x, y: 0, flags: flags, phase: phase, momentum: momentum, precise: true, time: time)
        }
        #expect(tick(8, .began, 1) == .consume)
        #expect(tick(15, .changed, 1.1) == .step(-1))
        #expect(tick(30, .changed, 1.16) == .consume)
        #expect(tick(0, .ended, 1.2) == .consume)
        #expect(tick(32, [], 1.3, .began, []) == .consume)
        #expect(tick(15, [], 1.35, .changed, []) == .consume)
        #expect(tick(0, [], 1.38, .ended, []) == .consume)
        #expect(tick(33, [], 1.45, .changed, []) == .pass)
        #expect(tick(-32, .began, 2) == .step(1))
        #expect(tick(-32, .began, 3, [], []) == .pass)
    }

    @MainActor
    @Test func nativeMouseWheelNotchesMatchTheBottomIndicatorWithoutPostingEvents() throws {
        for x: Int32 in [-1, 1] {
            let raw = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                           wheel1: 0, wheel2: x, wheel3: 0))
            raw.flags = .maskAlternate
            let event = try #require(NSEvent(cgEvent: raw))
            var input = OptionScrollGesture()
            var helper = ScrollingIndicatorWheel()
            let expected = helper.receive(x: event.scrollingDeltaX, y: event.scrollingDeltaY, phase: event.phase,
                                          momentum: event.momentumPhase, precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
            let result = input.receive(x: event.scrollingDeltaX, y: event.scrollingDeltaY, flags: event.modifierFlags,
                                       phase: event.phase, momentum: event.momentumPhase,
                                       precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
            #expect(expected == .step(x < 0 ? 1 : -1))
            #expect(result == .step(x < 0 ? 1 : -1))
        }
    }
}
