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

    @Test func frontmostPanelBlocksTheTileUnderneath() {
        func row(_ number: CGWindowID, _ rect: CGRect, _ alpha: Double = 1) -> [String: Any] {
            [kCGWindowNumber as String: number, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: rect.dictionaryRepresentation]
        }
        let popup = CGRect(x: start.x - 15, y: start.y - 5, width: 130, height: 80)
        let stack = [row(100, frame, 0), row(101, popup), row(102, frame)]
        #expect(GroupDragInput.frontWindow(stack, at: start) == 101)
        #expect(GroupDragInput.frontWindow(stack, at: CGPoint(x: frame.minX + 120, y: 0)) == 102)
        #expect(GroupDragInput.frontWindow(stack, at: .zero) == nil)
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
}
