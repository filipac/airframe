import AppKit
import XCTest
@testable import aerospace_companion

final class OverlayPanelTests: XCTestCase {
    @MainActor func testCompanionCoversTerminalChromeWithoutCoveringMenus() async {
        _ = NSApplication.shared
        let overlay = OverlayPanel()
        // The Agent Terminal strip is floating + 1 and its name editor is + 2.
        XCTAssertGreaterThan(overlay.level.rawValue, NSWindow.Level.floating.rawValue + 2)
        XCTAssertLessThan(overlay.level.rawValue, NSWindow.Level.popUpMenu.rawValue)
        XCTAssertTrue(overlay.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(overlay.isFloatingPanel)
        XCTAssertFalse(overlay.isVisible)
    }
}
