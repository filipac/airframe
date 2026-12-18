@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct GroupDragInputTest {
    private let frame = CGRect(x: -1890, y: -320, width: 900, height: 750)
    private let start = CGPoint(x: -1350, y: 120)

    @Test func clicksAndJitterReachTheOriginalApp() {
        var motion = GroupDragMotion(start: start, frame: frame)
        #expect(motion.canCapture())
        for point in [start, CGPoint(x: start.x + 3, y: start.y + 2), start] {
            let result = motion.capture(at: point, flags: [.option, .capsLock])
            #expect(result == .click && !motion.dragging)
        }
    }

    @Test func keepsGrabOffsetIncludingOffscreenNegativeOriginsAndReturnToStart() {
        var motion = GroupDragMotion(start: start, frame: frame)
        let first = motion.capture(at: CGPoint(x: start.x - 4, y: start.y), flags: .option)
        #expect(first == .move(CGPoint(x: -1894, y: -320)))
        let moved = motion.capture(at: CGPoint(x: -500, y: -160), flags: .option)
        #expect(moved == .move(CGPoint(x: -1040, y: -600)))
        let returned = motion.capture(at: start, flags: .option)
        #expect(returned == .move(frame.origin) && motion.dragging)
    }

    @Test func excludesAllFourResizeEdgesAndCorners() {
        for point in [CGPoint(x: frame.minX, y: frame.midY), CGPoint(x: frame.maxX - 1, y: frame.midY),
                      CGPoint(x: frame.midX, y: frame.minY + 6), CGPoint(x: frame.midX, y: frame.maxY - 5),
                      frame.origin, CGPoint(x: frame.maxX - 2, y: frame.maxY - 2)] {
            #expect(!GroupDragMotion(start: point, frame: frame).canCapture())
        }
        #expect(GroupDragMotion(start: CGPoint(x: frame.midX, y: frame.minY + 18), frame: frame).canCapture())
    }

    @Test func changingModifiersOrEscapingDiscardsThePressEvenIfOptionReturns() {
        for flags: NSEvent.ModifierFlags in [[], [.option, .control], [.option, .shift], [.option, .command], .option] {
            var motion = GroupDragMotion(start: start, frame: frame)
            if flags == .option { motion.cancel() }
            let changed = motion.capture(at: start, flags: flags)
            let after = motion.capture(at: CGPoint(x: start.x + 700, y: start.y), flags: .option)
            #expect(changed == .discard && after == .discard && motion.cancelled)
        }
    }

    @Test func earlyPressUsesMouseDownHitTestingEvenOnAnOffsetDisplay() throws {
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 0)
        // The raw window under the pointer may be a click-through border.
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: 100)
        let popup = GroupDragInput.receiver(event) { point in
            #expect(point.x == start.x)
            #expect(point == event.unflippedLocation)
            return 101
        }
        #expect(popup == 101)
        #expect(GroupDragInput.receiver(event, hitTest: { _ in 0 }) == nil)
        #expect(GroupDragInput.receiver(event, hitTest: { _ in -1 }) == nil)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 102)
        #expect(GroupDragInput.receiver(event, hitTest: { _ in 101 }) == 102)
    }

    @Test func onlyOptionClicksInsideTheActiveAppReplayTheOriginalPress() throws {
        DeskActions.reset()
        setUpWorkspacesForTests()
        let window = TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        let press = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left))
        press.flags = [.maskAlternate, .maskAlphaShift]
        press.setIntegerValueField(.mouseEventClickState, value: 2)
        guard case .click(let original) = GroupDragInput.Delivery.shortClick(press, on: window, frontmostPID: window.app.pid) else {
            Issue.record("Lost the active app’s Option-click")
            return
        }
        #expect(original === press)
        #expect(original.flags.contains(.maskAlternate))
        #expect(original.getIntegerValueField(.mouseEventClickState) == 2)
        for pid: pid_t? in [42, nil] {
            guard case .focus(let target) = GroupDragInput.Delivery.shortClick(press, on: window, frontmostPID: pid) else {
                Issue.record("A cross-app Option-down would hide the previous application")
                return
            }
            #expect(target === window)
        }
    }

    @Test(arguments: [false, true])
    func shortBodyDragCanCommitBeforeFirstRenderTick(flatten: Bool) async throws {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = flatten
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let column = TilingContainer(parent: root, adaptiveWeight: 900, .v, .tiles, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: column)
        let source = TestWindow.new(id: 2, parent: column)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 900)
        try await ws.layoutWorkspace()
        let a = try #require(source.lastAppliedLayoutPhysicalRect)
        let b = try #require(editor.lastAppliedLayoutPhysicalRect)
        let rect = CGRect(origin: a.topLeftCorner.asCGPoint, size: a.size)
        let end = CGPoint(x: b.maxX - 10, y: b.minY + b.height / 2)
        var motion = GroupDragMotion(start: CGPoint(x: rect.midX, y: rect.midY), frame: rect)
        let target = try GroupDragTarget(#require(GroupDragOrigin(source)))
        _ = motion.capture(at: end, flags: .option)
        let plan = try #require(target.release(at: end.asMyPoint, motion: motion, flags: .option))
        #expect(plan.preview.createsGroup)
        #expect(plan.commit())
        let remaining: TreeNode = flatten ? first : column
        #expect(root.children == [remaining, editor, source])
        #expect(root.allInhabitedLeafWindowsRecursive == [first, editor, source])
    }

    @Test(arguments: [true, false])
    func grabbingTheBackgroundBrowserKeepsBothEditorWindowsVisible(editorsTogether: Bool) async throws {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        let ws = globalFocus.workspace
        let root = ws.rootTilingContainer
        let left = TestWindow.new(id: 1, parent: root, adaptiveWeight: 900)
        let right = TilingContainer(parent: root, adaptiveWeight: 900, .v, .tiles, index: INDEX_BIND_LAST)
        let upper = TestWindow.new(id: 2, parent: right)
        let lower = TestWindow.new(id: 3, parent: right)
        let browser = editorsTogether ? left : upper
        let editor = editorsTogether ? upper : left
        #expect(editor.focusWindow())
        try await ws.layoutWorkspace()
        let a = try #require(browser.lastAppliedLayoutPhysicalRect)
        let b = try #require(editor.lastAppliedLayoutPhysicalRect)
        let frame = CGRect(origin: a.topLeftCorner.asCGPoint, size: a.size)
        let end = b.center
        var motion = GroupDragMotion(start: a.center.asCGPoint, frame: frame)
        var target = try GroupDragTarget(#require(GroupDragOrigin(browser)), press: a.center)
        #expect(motion.capture(at: a.center.asCGPoint, flags: .option) == .click)
        #expect(target.release(at: a.center, motion: motion, flags: .option) == nil)
        #expect(globalFocus.windowOrNil === editor)
        _ = motion.capture(at: end.asCGPoint, flags: .option)
        #expect(target.preview(at: end) != nil)
        #expect(globalFocus.windowOrNil === editor)
        let drop = try #require(target.release(at: end, motion: motion, flags: .option))
        #expect(drop.commit())
        try await ws.layoutWorkspace()
        #expect(root.allInhabitedLeafWindowsRecursive.count == 3)
        for window in [editor, lower, browser] {
            #expect(window.nodeWorkspace === ws)
            #expect(!window.isHiddenInCorner)
            #expect(window.lastAppliedLayoutPhysicalRect != nil)
        }
    }
}
