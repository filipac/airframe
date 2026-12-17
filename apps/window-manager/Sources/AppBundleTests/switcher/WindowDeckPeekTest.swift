@testable import AppBundle
import AppKit
import Testing

struct WindowDeckPeekTest {
    private func entry(desk: String = "Work", workspace: String = "Z", isApp: Bool = false) -> WindowDeckEntry {
        WindowDeckEntry(id: "window-55", title: "Sprint plan", applicationName: "Example", bundleID: "test.example",
                        pid: 89, workspace: workspace, group: nil, displayName: "Display", isApp: isApp,
                        isFocused: false, isParked: true, windowID: isApp ? nil : 55, desk: desk, windowless: isApp)
    }

    @Test func quickSpaceRemainsFreeAndReleasingSpaceBeforeModifiersReturnsToDeck() {
        var key = WindowDeckPeekKey.idle
        #expect(key.press(repeated: false, available: false) == false)
        #expect(key.release() == false)
        #expect(key.press(repeated: true, available: true) == false)
        #expect(key.press(repeated: false, available: true) == true)
        #expect(key == .held)
        #expect(key.press(repeated: true, available: true) == true)
        #expect(key.release() == true)
        #expect(key == .idle)
        #expect(key.release() == false)
    }

    @Test func closingDuringPeekConsumesOnlyTheOutstandingPress() {
        var key = WindowDeckPeekKey.idle
        #expect(key.press(repeated: false, available: true) == true)
        key.close()
        #expect(key == .draining)
        #expect(key.press(repeated: true, available: false) == true)
        #expect(key.release() == true)
        #expect(key == .idle)
        #expect(key.press(repeated: false, available: false) == false)
        key = .draining
        #expect(key.press(repeated: false, available: false) == false)
        #expect(key.release() == false)
    }

    @Test func wrongOwnerOrStaleNativeTabCannotProvideAnImage() {
        let target = WindowDeckPeekRequest(entry: entry(), native: 43)
        #expect(target.matches(id: 43, pid: 89, bundle: "test.example"))
        #expect(!target.matches(id: 44, pid: 89, bundle: "test.example"))
        #expect(!target.matches(id: 43, pid: 90, bundle: "test.example"))
        #expect(!target.matches(id: 43, pid: 89, bundle: "test.other"))
        #expect(!WindowDeckPeekRequest(entry: entry(isApp: true), native: 43)
            .matches(id: 43, pid: 89, bundle: "test.example"))
        #expect(target != WindowDeckPeekRequest(entry: entry(), native: 44))
        #expect(target != WindowDeckPeekRequest(entry: entry(desk: "Home"), native: 43))
        #expect(target != WindowDeckPeekRequest(entry: entry(workspace: "C"), native: 43))
    }

    @Test func aChangingTitleDoesNotTurnAPeekIntoAStream() {
        let target = WindowDeckPeekRequest(entry: entry(), native: 43)
        let updated = WindowDeckEntry(id: "window-55", title: "Sprint plan · 20%",
                                      applicationName: "Example", bundleID: "test.example", pid: 89,
                                      workspace: "Z", group: nil, displayName: "Display", isApp: false,
                                      isFocused: true, isParked: false, windowID: 55, desk: "Work")
        #expect(target == WindowDeckPeekRequest(entry: updated, native: 43))
    }

    @Test func missingTargetsAndAppOnlyRowsNeverAttemptScreenCapture() async {
        for row in [entry(), entry(isApp: true)] {
            let request = WindowDeckPeekRequest(entry: row, native: nil)
            guard case .unavailable = await request.capture() else {
                Issue.record("An unresolved window should use only its app details")
                continue
            }
        }
    }

    @Test func boundedPixelsPreserveAspectOnPortraitAndRetinaDisplays() {
        #expect(WindowDeckPeekRequest.pixels(for: .zero, scale: 2) == nil)
        #expect(WindowDeckPeekRequest.pixels(for: CGSize(width: 720, height: 480), scale: 2) ==
                CGSize(width: 1440, height: 960))
        #expect(WindowDeckPeekRequest.pixels(for: CGSize(width: 2160, height: 3840), scale: 2) ==
                CGSize(width: 1440, height: 2560))
        #expect(WindowDeckPeekRequest.pixels(for: CGSize(width: 6144, height: 3456), scale: 1) ==
                CGSize(width: 2560, height: 1440))
    }

    @Test func previewStaysCenteredOnTheSelectedDisplay() {
        for screen in [CGRect(x: -1920, y: -240, width: 1920, height: 1056),
                       CGRect(x: 0, y: 0, width: 3840, height: 2136),
                       CGRect(x: 3840, y: 960, width: 900, height: 1440),
                       CGRect(x: 240, y: 20, width: 360, height: 520)] {
            for size: CGSize? in [nil, CGSize(width: 1400, height: 340), CGSize(width: 720, height: 1300)] {
                let frame = WindowDeckPeekPanel.placement(image: size, within: screen)
                #expect(screen.contains(frame))
                #expect(abs(frame.midX - screen.midX) <= 0.5)
                #expect(abs(frame.midY - screen.midY) <= 0.5)
                #expect(frame.width >= 300 && frame.height >= 120)
            }
        }
    }
}
