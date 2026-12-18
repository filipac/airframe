@testable import AppBundle
import AppKit
import Testing

@MainActor
struct WindowDeckQuitTest {
    private final class Fake {
        var held = true
        var sent: [[WindowlessApps.Candidate]] = []
        var scans = 0
        var cancellations = 0
        var apps: [WindowlessApps.Candidate] = [
            .init(pid: -1, name: "Notes", bundleID: "test.notes", launchedAt: .distantPast),
            .init(pid: -2, name: "Browser", bundleID: "test.browser", launchedAt: .distantPast),
        ]

        @MainActor func action() -> WindowDeckQuit {
            WindowDeckQuit(
                scan: { self.scans += 1; return self.apps },
                send: { apps in self.sent.append(apps); return apps.count },
                interact: { self.held },
                onCancel: { self.cancellations += 1 },
            )
        }
    }

    @Test func checkingAndEmptyResultsHaveNoAction() async {
        let fake = Fake()
        let action = fake.action()
        #expect(action.count == nil)
        #expect(!action.canReview)
        fake.apps = []
        await action.refresh()?.value
        #expect(action.count == 0)
        #expect(action.help.contains("minimized"))
        #expect(action.help.contains("other desktops"))
        #expect(!action.canReview)
        action.review()
        #expect(action.confirm() == nil)
        #expect(fake.sent.isEmpty)
    }

    @Test func reviewShowsNamesAndCancelReturnsToPickerWithoutSending() async {
        let fake = Fake()
        let action = fake.action()
        await action.refresh()?.value
        #expect(action.canReview && action.count == 2)
        #expect(action.help.contains("Notes, Browser"))
        #expect(action.confirm() == nil)
        action.review()
        #expect(action.state == .reviewing(fake.apps))
        #expect(action.blocksSwitching)
        #expect(action.count == 2 && !action.canReview)
        action.cancel()
        #expect(fake.cancellations == 1)
        #expect(!action.blocksSwitching)
        #expect(action.confirm() == nil)
        #expect(fake.sent.isEmpty)
        action.close()
    }

    @Test func releasingTheGestureDuringReviewOrBeforeAClickPreventsAnyRequest() async {
        let fake = Fake()
        let action = fake.action()
        await action.refresh()?.value
        fake.held = false
        action.review()
        #expect(!action.blocksSwitching)
        fake.held = true
        action.review()
        fake.held = false
        #expect(action.confirm() == nil)
        action.close()
        fake.held = true
        #expect(action.confirm() == nil)
        #expect(action.refresh() == nil)
        #expect(action.state == .closed && fake.sent.isEmpty)
    }

    @Test func deferredScanCannotReopenClosedDeck() async {
        let fake = Fake()
        let action = fake.action()
        let scan = action.refresh()
        action.close()
        await scan?.value
        #expect(action.state == .closed)
        #expect(!action.canReview)
    }

    @Test func onlyTheReviewedLaunchesCanBeConfirmedAndOnlyOnceAcrossDisplays() async throws {
        let fake = Fake()
        let action = fake.action()
        let center = WindowDeckModel(isRail: false, displayName: "Studio", quit: action, entries: [])
        let rail = WindowDeckModel(isRail: true, displayName: "Laptop", quit: action, entries: [])
        await action.refresh()?.value
        let reviewed = fake.apps
        center.quit?.review()
        #expect(rail.quit?.state == .reviewing(reviewed))
        fake.apps.append(.init(pid: -3, name: "New app", bundleID: "test.new", launchedAt: .distantFuture))
        #expect(action.refresh() == nil)
        let request = try #require(rail.quit?.confirm())
        #expect(center.quit?.confirm() == nil)
        await request.value
        #expect(action.state == .finished(2))
        #expect(action.blocksSwitching)
        #expect(fake.sent == [reviewed])
    }

    @Test func closingAfterExplicitConfirmationLeavesTheRequestIntactButNeverReopensTheDeck() async {
        let fake = Fake()
        let action = fake.action()
        await action.refresh()?.value
        action.review()
        let request = action.confirm()
        action.close()
        await request?.value
        #expect(fake.sent == [fake.apps])
        #expect(action.state == .closed)
    }

    @Test func reviewFitsBothLayoutsAndLongListsScroll() {
        for rail in [true, false] {
            for screen in [CGSize(width: 374, height: 667), CGSize(width: 1728, height: 1090)] {
                let plain = WindowDeckView.preferredSize(rail: rail, entries: 4, available: screen)
                let withAction = WindowDeckView.preferredSize(rail: rail, entries: 4, available: screen, showsQuit: true)
                #expect(plain.width == withAction.width)
                #expect(withAction.height == plain.height + (plain.width < 500 ? 40 : 0))
                let one = WindowDeckView.reviewSize(apps: 1, available: withAction)
                let many = WindowDeckView.reviewSize(apps: 100, available: withAction)
                #expect(one.height < many.height && many.height < withAction.height)
                #expect(many.width < withAction.width && many.width <= 456)
                #expect(many == WindowDeckView.reviewSize(apps: 300, available: withAction))
            }
        }
    }

    @Test func navigationReturnAndReleaseCannotActOnTheReview() {
        for mode: WindowDeckConfig.Trigger in [.option, .optionCommand, .controlOption] {
            var hold = WindowDeckTrigger(mode: mode)
            _ = hold.flagsChanged(mode.modifiers, keyCode: 58, mouseButtons: 0)
            _ = hold.timeout(1, stillAlone: true)
            hold.navigated(true)
            let action = WindowDeckQuit(scan: { [] }, send: { _ in 0 }, interact: {
                hold.navigated(false)
                return true
            })
            action.hovered()
            for code: UInt32 in [36, 76, 48, 123, 124, 125, 126] {
                let key = hold.keyDown(keyCode: code, modifiers: mode.modifiers, allowSelection: false)
                #expect(key.handled && key.effect == .none)
            }
            #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .dismiss)
        }
    }
}
