@testable import AppBundle
import AppKit
import Testing

struct AgentTerminalTabStripTests {
    @Test @MainActor
    func onlyDoubleClicksRenameTabs() throws {
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: 0, windowNumber: 0, context: nil,
                                                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        #expect(!AgentTerminalTabStrip.isRenameClick(nil))
        #expect(!AgentTerminalTabStrip.isRenameClick(key))
        for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown, .rightMouseUp] {
            for clicks in 1...3 {
                let event = try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                                                           timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
                                                           clickCount: clicks, pressure: 1))
                #expect(AgentTerminalTabStrip.isRenameClick(event) == (type != .rightMouseUp && clicks == 2))
            }
        }
    }

    private let left = CGRect(x: -3840, y: -160, width: 3840, height: 2120)

    @Test func centersOneThroughNineShellsOutsideTheTerminal() throws {
        let panel = left.insetBy(dx: 630, dy: 350)
        for count in 1...9 {
            let frame = try #require(AgentTerminalTabLayout(above: panel, in: left, count: count)?.frame)
            #expect(left.contains(frame))
            #expect(!frame.intersects(panel))
            #expect(abs(frame.midX - panel.midX) <= 0.5)
            #expect(frame.maxY + AgentTerminalTabLayout.gap == panel.minY)
            if count <= 3 { #expect(frame.width <= 340) }
        }
    }

    @Test func flipsOnlyTheYAxisFromAccessibilityCoordinates() throws {
        let upper = CGRect(x: -500, y: -1000, width: 1600, height: 960)
        let panel = upper.insetBy(dx: 210, dy: 100)
        let layout = try #require(AgentTerminalTabLayout(above: panel, in: upper, count: 2))
        let appKit = layout.appKitFrame(primaryHeight: 1080)
        #expect(appKit.minX == layout.frame.minX)
        #expect(appKit.minY == 1080 - layout.frame.maxY)
        #expect(appKit.size == layout.frame.size)
    }

    @Test func adaptsToFreeEdgesOrYieldsToAFullScreenShell() throws {
        let screen = CGRect(x: 0, y: 29, width: 1024, height: 700)
        let top = CGRect(x: 5, y: 29, width: 400, height: 600)
        let lower = try #require(AgentTerminalTabLayout(above: top, in: screen, count: 9)?.frame)
        #expect(lower.minY > top.maxY && screen.contains(lower))
        let tall = screen.insetBy(dx: 320, dy: 0)
        let side = try #require(AgentTerminalTabLayout(above: tall, in: screen, count: 9)?.frame)
        #expect(!side.intersects(tall) && screen.contains(side))
        #expect(AgentTerminalTabLayout(above: screen, in: screen, count: 1) == nil)
        for count in [0, 10] {
            #expect(AgentTerminalTabLayout(above: top, in: screen, count: count) == nil)
        }
    }
}
