@testable import AppBundle
import SwiftUI
import Testing

struct ConfigReloadHUDTest {
    @Test func messagesStayCompactAndErrorsStayLonger() {
        let changes = [" First ", "", "Second", " \n", "Third", "Fourth", "Fifth"]
        let notice = ConfigReloadNotice(title: "Airframe config reloaded", details: changes, isError: false)
        #expect(notice.details == ["First", "Second", "Third"])
        #expect(notice.remaining == 2)
        #expect(notice.announcement.contains("And 2 more"))
        let error = ConfigReloadNotice(title: " ", details: ["Unknown shortcut"], isError: true)
        #expect(!error.title.isEmpty)
        #expect(error.duration > notice.duration)
    }

    @Test func respectsMenuBarNotchAndDockOnSecondaryDisplay() {
        let frame = CGRect(x: -1600, y: 120, width: 1600, height: 1000)
        let visible = CGRect(x: -1540, y: 120, width: 1540, height: 975)
        let bounds = ConfigReloadHUD.safeBounds(frame: frame, visible: visible,
                                                insets: NSEdgeInsets(top: 36, left: 0, bottom: 0, right: 0))
        let hud = ConfigReloadHUD.placement(size: CGSize(width: 424, height: 100), within: bounds)
        #expect(visible.contains(hud))
        #expect(hud.midX == visible.midX)
        #expect(hud.maxY == frame.maxY - 36 - 18)
        let huge = ConfigReloadHUD.placement(size: CGSize(width: 3000, height: 3000), within: bounds)
        #expect(huge == bounds)
    }

    @MainActor @Test func lightAndDarkNoticesRenderWithoutAWindow() throws {
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let notices = [
                ConfigReloadNotice(title: "Config reloaded", details: [], isError: false),
                ConfigReloadNotice(title: "Config unchanged", details: [String(repeating: "Unknown key. ", count: 40)], isError: true),
                ConfigReloadNotice(title: "Config reloaded", details: ["Bindings", "Layout", "Effects", "Workspaces"], isError: false),
            ]
            var heights: [Int] = []
            for notice in notices {
                let content = ConfigReloadView(notice: notice, width: notice.width).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 1
                let bitmap = try #require(renderer.cgImage)
                #expect(bitmap.width == Int(notice.width))
                #expect((40...180).contains(bitmap.height))
                heights.append(bitmap.height)
            }
            #expect(heights[0] < heights[1] && heights[0] < heights[2])
        }
    }
}
