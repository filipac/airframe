@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct GroupDropTest {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.gaps = Gaps(inner: .init(vertical: 7, horizontal: 11), outer: .init(left: 14, bottom: 12, top: 20, right: 6))
        config.accordionPadding = 5
        config.singleWindowAspectRatio = nil
    }

    private var workspace: Workspace { globalFocus.workspace }
    private var root: TilingContainer { workspace.rootTilingContainer }

    private func split() async throws -> (TestWindow, TestWindow, TestWindow) {
        let browsers = TilingContainer(parent: root, adaptiveWeight: 1152, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: browsers)
        let second = TestWindow.new(id: 2, parent: browsers)
        let editor = TestWindow.new(id: 3, parent: root, adaptiveWeight: 748)
        #expect(second.focusWindow())
        try await workspace.layoutWorkspace()
        return (first, second, editor)
    }

    private func checkPreview(_ preview: GroupDropPreview, _ window: Window,
                              sourceLocation: SourceLocation = #_sourceLocation) throws {
        let rect = try #require(window.lastAppliedLayoutPhysicalRect)
        for (x, y) in [(preview.slot.minX, rect.minX), (preview.slot.minY, rect.minY),
                       (preview.slot.width, rect.width), (preview.slot.height, rect.height)] {
            #expect(abs(x - y) < 0.001, sourceLocation: sourceLocation)
        }
    }

    @Test(arguments: [true, false])
    func fromAccordionToSingleEditor(above: Bool) async throws {
        let (first, second, editor) = try await split()
        let group = try #require(first.parent)
        let before = try #require(editor.lastAppliedLayoutPhysicalRect)
        let source = try #require(GroupDragOrigin(second))
        let point = Point(x: before.center.x, y: above ? before.minY + 2 : before.maxY - 2)
        let drop = try #require(GroupDrop(source, at: point))
        #expect(drop.preview.index == (above ? 0 : 1))
        #expect(drop.preview.layout == .tiles && drop.preview.axis == .v)
        #expect(root.children == [group, editor])
        #expect(group.children == [first, second])
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        let joined = try #require(editor.parent as? TilingContainer)
        #expect(joined !== root && root.children == [first, joined])
        #expect(joined.children == (above ? [second, editor] : [editor, second]))
        #expect(joined.getWeight(.h) == 748)
        #expect(first.getWeight(.h) == 1152)
        #expect(globalFocus.windowOrNil === second)
        try checkPreview(drop.preview, second)
        #expect(!drop.commit())
    }

    @Test(arguments: [Layout.tiles, .accordion])
    func existingDestinationKeepsItsOwnLayout(layout: Layout) async throws {
        let left = TilingContainer(parent: root, adaptiveWeight: 760, .v, .accordion, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: left)
        let b = TestWindow.new(id: 2, parent: left)
        let c = TestWindow.new(id: 3, parent: left)
        let right = TilingContainer(parent: root, adaptiveWeight: 1140, .v, layout, index: INDEX_BIND_LAST)
        let d = TestWindow.new(id: 4, parent: right, adaptiveWeight: 262)
        let e = TestWindow.new(id: 5, parent: right, adaptiveWeight: 786)
        #expect(e.focusWindow())
        #expect(b.focusWindow())
        try await workspace.layoutWorkspace()
        let point = Point(x: 1250, y: 380)
        let origin = try #require(GroupDragOrigin(b))
        let drop = try #require(GroupDrop(origin, at: point))
        #expect(drop.preview.index == 1)
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(left.layout == .accordion && left.children == [a, c])
        #expect(right.layout == layout && right.children == [d, b, e])
        #expect(right.mostRecentInhabitedChild === b)
        #expect(abs(d.vWeight / e.vWeight - 1.0 / 3.0) < 0.0001)
        try checkPreview(drop.preview, b)
    }

    @Test func lastSourceWindowExpandsDestinationAndHonorsAspectCap() async throws {
        let (first, second, editor) = try await split()
        config.singleWindowAspectRatio = .init(width: 4, height: 3)
        config.applyAspectToAccordion = .all
        #expect(editor.focusWindow())
        let source = try #require(GroupDragOrigin(editor))
        let drop = try #require(GroupDrop(source, at: .init(x: 500, y: 720)))
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.layout == .accordion && root.orientation == .v)
        #expect(root.children == [first, second, editor])
        #expect(root.mostRecentInhabitedChild === editor)
        try checkPreview(drop.preview, editor)
    }

    @Test func redistributesEmptySourceAmongRemainingGroups() async throws {
        let one = TestWindow.new(id: 1, parent: root, adaptiveWeight: 380)
        let two = TestWindow.new(id: 2, parent: root, adaptiveWeight: 380)
        let three = TestWindow.new(id: 3, parent: root, adaptiveWeight: 1140)
        #expect(one.focusWindow())
        try await workspace.layoutWorkspace()
        let origin = try #require(GroupDragOrigin(one))
        let point = try #require(three.lastAppliedLayoutPhysicalRect?.center)
        let drop = try #require(GroupDrop(origin, at: point))
        // On mouse-up the dragged window can cover the destination. Its
        // physical frame becomes the animation origin just before the commit.
        one.lastAppliedLayoutPhysicalRect = three.lastAppliedLayoutPhysicalRect
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.children.count == 2 && root.children.first === two)
        #expect(abs(two.hWeight / (three.parent?.getWeight(.h) ?? 1) - 1.0 / 3.0) < 0.0001)
        try checkPreview(drop.preview, one)
    }

    @Test func preservesNestedTargetsAndSkipsInvisibleChildren() async throws {
        let left = TilingContainer(parent: root, adaptiveWeight: 760, .v, .tiles, index: INDEX_BIND_LAST)
        let a = TestWindow.new(id: 1, parent: left, adaptiveWeight: 250)
        let b = TestWindow.new(id: 2, parent: left, adaptiveWeight: 48)
        let c = TestWindow.new(id: 3, parent: left, adaptiveWeight: 750)
        let right = TilingContainer(parent: root, adaptiveWeight: 1140, .v, .tiles, index: INDEX_BIND_LAST)
        let panel = TilingContainer.newHTiles(parent: right, adaptiveWeight: 524, index: INDEX_BIND_LAST)
        let d = TestWindow.new(id: 4, parent: panel)
        let e = TestWindow.new(id: 5, parent: panel)
        let hidden = TestWindow.new(id: 6, parent: right)
        hidden.lifeStatus = .invisible
        let f = TestWindow.new(id: 7, parent: right, adaptiveWeight: 524)
        #expect(b.focusWindow())
        try await workspace.layoutWorkspace()
        let source = try #require(GroupDragOrigin(b))
        let drop = try #require(GroupDrop(source, at: Point(x: 1700, y: 590)))
        #expect(drop.preview.index == 1 && drop.preview.count == 3)
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(right.children == [panel, hidden, b, f])
        #expect(panel.children == [d, e])
        #expect(left.children == [a, c])
        #expect(abs(a.vWeight / c.vWeight - 1.0 / 3.0) < 0.0001)
        try checkPreview(drop.preview, b)
    }

    @Test func outsideTheLayoutSameGroupInteriorAndAnotherDisplayAreNotTargets() async throws {
        let (first, second, editor) = try await split()
        let source = try #require(GroupDragOrigin(second))
        for point in [Point(x: -1500, y: 320), Point(x: 20, y: 1), Point(x: 700, y: 500), Point(x: 1920, y: 300)] {
            #expect(GroupDrop(source, at: point) == nil)
        }
        #expect(first.parent === second.parent && editor.parent === root)
        #expect(root.children.count == 2)
    }

    @Test(arguments: [-1, 1])
    func shortDragWithinSourcePeelsOffAnAdjacentColumn(direction: Int) async throws {
        let (first, source, editor) = try await split()
        let origin = try #require(GroupDragOrigin(source))
        let press = Point(x: 530, y: 740)
        var target = GroupDragTarget(origin, press: press)
        #expect(target.preview(at: Point(x: 575, y: 742)) == nil)
        #expect(target.preview(at: Point(x: 640, y: 480)) == nil)
        let release = Point(x: 530 + CGFloat(direction * 98), y: 731)
        let planned = target.preview(at: release)
        let preview = try #require(planned)
        #expect(preview.createsGroup && preview.index == (direction < 0 ? 0 : 1))
        #expect(target.preview(at: Point(x: 1450, y: 600))?.createsGroup == false)
        #expect(target.preview(at: press) == nil)
        let drop = try #require(GroupDrop(origin, at: release, from: press))
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.children == (direction < 0 ? [source, first, editor] : [first, source, editor]))
        try checkPreview(preview, source)
    }

    @Test func widerEdgeAndDividerLeaveTheInteriorForJoining() async throws {
        let (_, source, _) = try await split()
        let origin = try #require(GroupDragOrigin(source))
        #expect(GroupDrop(origin, at: Point(x: 96, y: 720))?.preview.index == 0)
        #expect(GroupDrop(origin, at: Point(x: 1212, y: 720))?.preview.index == 1)
        #expect(GroupDrop(origin, at: Point(x: 1838, y: 720))?.preview.index == 2)
        #expect(GroupDrop(origin, at: Point(x: 1610, y: 720))?.preview.createsGroup == false)
        #expect(GroupDrop(origin, at: Point(x: 30, y: 720), from: Point(x: 29, y: 710)) == nil)
    }

    @Test(arguments: [0, 1, 2])
    func detachesIntoAColumnAtEitherEdgeOrTheDivider(index: Int) async throws {
        let (first, source, editor) = try await split()
        let origin = try #require(GroupDragOrigin(source))
        let point = Point(x: [2, 1166, 1919][index], y: 450)
        let drop = try #require(GroupDrop(origin, at: point))
        #expect(drop.preview.caption == "New column")
        #expect(drop.preview.index == index && drop.preview.count == 3)
        #expect(source.parent === first.parent && root.children.count == 2)
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        var expected: [TreeNode] = [first, editor]
        expected.insert(source, at: index)
        #expect(root.children == expected)
        #expect(workspace.groupScope?.activeBranch === source)
        #expect(abs(first.hWeight / editor.hWeight - 1152.0 / 748.0) < 0.0001)
        try checkPreview(drop.preview, source)
        #expect(!drop.commit())
    }

    @Test func canPullAWindowBackOutAfterJoiningTheLastTwoWindows() async throws {
        let source = TestWindow.new(id: 1, parent: root)
        let editor = TestWindow.new(id: 2, parent: root)
        #expect(source.focusWindow())
        try await workspace.layoutWorkspace()
        let origin = try #require(GroupDragOrigin(source))
        let join = try #require(GroupDrop(origin, at: Point(x: 1350, y: 700)))
        #expect(join.commit())
        try await workspace.layoutWorkspace()
        #expect(root.orientation == .v && root.children == [editor, source])
        let combined = try #require(GroupDragOrigin(source))
        let detach = try #require(GroupDrop(combined, at: .init(x: 25, y: 660)))
        #expect(detach.preview.caption == "New column")
        #expect(detach.commit())
        try await workspace.layoutWorkspace()
        #expect(root.orientation == .h && root.children == [source, editor])
        try checkPreview(detach.preview, source)
    }

    @Test func detachesFromAnAspectLimitedAccordionWithoutLosingItsOrder() async throws {
        config.singleWindowAspectRatio = .init(width: 4, height: 3)
        config.applyAspectToAccordion = .all
        root.changeOrientation(.v)
        root.layout = .accordion
        let first = TestWindow.new(id: 1, parent: root)
        let source = TestWindow.new(id: 2, parent: root)
        let last = TestWindow.new(id: 3, parent: root)
        #expect(source.focusWindow())
        try await workspace.layoutWorkspace()
        let origin = try #require(GroupDragOrigin(source))
        let drop = try #require(GroupDrop(origin, at: Point(x: 1919, y: 500)))
        #expect(drop.preview.caption == "New column")
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.orientation == .h && root.children == [origin.split, source])
        #expect(origin.split.children == [first, last] && origin.split.layout == .accordion)
        try checkPreview(drop.preview, source)
    }

    @Test func horizontalGroupsCanSplitIntoNewRowsWithNoGaps() async throws {
        config.gaps = .zero
        root.changeOrientation(.v)
        let group = TilingContainer.newHTiles(parent: root, adaptiveWeight: 540, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: group)
        let source = TestWindow.new(id: 2, parent: group)
        let last = TestWindow.new(id: 3, parent: root, adaptiveWeight: 540)
        #expect(source.focusWindow())
        try await workspace.layoutWorkspace()
        let origin = try #require(GroupDragOrigin(source))
        let drop = try #require(GroupDrop(origin, at: Point(x: 390, y: 541)))
        #expect(drop.preview.caption == "New row" && drop.preview.index == 1)
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.children == [first, source, last])
        try checkPreview(drop.preview, source)
    }

    @Test func insertingPreservesHiddenNativeTabsAndRejectsStaleNeighbors() async throws {
        let (first, source, editor) = try await split()
        let hidden = TestWindow.new(id: 4, parent: root)
        hidden.bind(to: root, adaptiveWeight: 10, index: 1)
        hidden.lifeStatus = .invisible
        try await workspace.layoutWorkspace()
        let origin = try #require(GroupDragOrigin(source))
        let point = Point(x: 1168, y: 290)
        let stale = try #require(GroupDrop(origin, at: point))
        editor.unbindFromParent()
        let replacement = TestWindow.new(id: 3, parent: root, adaptiveWeight: 748)
        try await workspace.layoutWorkspace()
        #expect(!stale.commit())
        let drop = try #require(GroupDrop(origin, at: point))
        #expect(drop.commit())
        try await workspace.layoutWorkspace()
        #expect(root.children == [first, hidden, source, replacement])
        try checkPreview(drop.preview, source)
    }

    @Test func staleHoverDoesNotBindToAClosedOrReplacedGroup() async throws {
        let (first, second, editor) = try await split()
        let origin = try #require(GroupDragOrigin(second))
        let drop = try #require(GroupDrop(origin, at: Point(x: 1500, y: 300)))
        editor.unbindFromParent()
        let replacement = TestWindow.new(id: 3, parent: root, adaptiveWeight: 748)
        try await workspace.layoutWorkspace()
        #expect(!drop.commit())
        #expect(first.parent === second.parent && replacement.parent === root)
    }

    @Test func unavailableProjectionsAreNotDragTargets() async throws {
        let (_, second, editor) = try await split()
        let source = try #require(GroupDragOrigin(second))
        let drop = try #require(GroupDrop(source, at: Point(x: 1500, y: 300)))
        workspace.zoomedGroupContainer = root
        #expect(!drop.commit())
        workspace.zoomedGroupContainer = nil
        workspace.centerFocusTarget = second
        #expect(!drop.commit())
        workspace.centerFocusTarget = nil
        editor.isFullscreen = true
        #expect(!drop.commit())
        editor.isFullscreen = false
        second.lifeStatus = .invisible
        #expect(!drop.commit())
    }

    @Test func releaseHonorsPreviewAndCannotRearmAfterEscapeOrResize() async throws {
        let (first, source, editor) = try await split()
        var target = GroupDragTarget(try #require(GroupDragOrigin(source)))
        let frame = CGRect(x: 14, y: 25, width: 1146, height: 1032)
        let point = Point(x: 1550, y: 625)
        var motion = GroupDragMotion(start: .init(x: 140, y: 34), frame: frame)
        #expect(target.release(at: point, motion: motion, flags: .option) == nil)
        _ = motion.observe(frame.offsetBy(dx: 800, dy: 450), pointer: point.asCGPoint)
        #expect(target.release(at: point, motion: motion, flags: []) == nil)
        #expect(target.release(at: point, motion: motion, flags: [.option, .command]) == nil)
        let fast = try #require(target.release(at: point, motion: motion, flags: .option))
        let hovered = target.preview(at: point)
        let preview = try #require(hovered)
        #expect(fast.preview == preview)
        var resize = motion
        _ = resize.observe(frame.insetBy(dx: 5, dy: 6), pointer: point.asCGPoint)
        #expect(target.release(at: point, motion: resize, flags: .option) == nil)
        var escaped = motion
        escaped.cancel()
        _ = escaped.observe(frame.offsetBy(dx: 818, dy: 430), pointer: point.asCGPoint)
        #expect(target.release(at: point, motion: escaped, flags: .option) == nil)
        #expect(first.parent === source.parent && editor.parent === root)
        // The last few pixels can cross a midpoint before the next timer tick.
        let above = try #require(target.release(at: .init(x: 1550, y: 100), motion: motion, flags: .option))
        #expect(above.preview.index == 0 && preview.index == 1)
        #expect(above.commit())
        try await workspace.layoutWorkspace()
        try checkPreview(above.preview, source)
    }

    @Test func closingAnEditorUnderAStationaryPointerCancelsTheDrop() async throws {
        let (first, source, editor) = try await split()
        var target = GroupDragTarget(try #require(GroupDragOrigin(source)))
        let point = Point(x: 1550, y: 500)
        let frame = CGRect(x: 14, y: 25, width: 1146, height: 1032)
        var motion = GroupDragMotion(start: .init(x: 140, y: 34), frame: frame)
        _ = motion.observe(frame.offsetBy(dx: 800, dy: 450), pointer: point.asCGPoint)
        let hovered = target.preview(at: point)
        let preview = try #require(hovered)
        editor.unbindFromParent()
        let replacement = TestWindow.new(id: 3, parent: root, adaptiveWeight: 748)
        try await workspace.layoutWorkspace()
        let next = target.preview(at: point)
        #expect(next == preview)
        let cached = try #require(target.release(at: point, motion: motion, flags: .option))
        #expect(!cached.commit())
        #expect(first.parent === source.parent && replacement.parent === root)
    }

    @Test func contentDragsSymmetricResizesAndEscape() {
        let frame = CGRect(x: 100, y: 50, width: 850, height: 700)
        let start = CGPoint(x: 150, y: 60)
        let end = CGPoint(x: 980, y: 127)
        #expect(GroupDragMotion.matches([.option, .capsLock]))
        #expect(!GroupDragMotion.matches([.command, .option]))
        #expect(!GroupDragMotion.matches([]))
        var press = GroupDragMotion(start: start, frame: frame)
        let motion0 = press.observe(frame, pointer: end)
        #expect(motion0)
        #expect(!press.dragging)
        let motion1 = !press.observe(frame.insetBy(dx: 6, dy: 8), pointer: end)
        #expect(motion1)
        #expect(!press.dragging)
        var drag = GroupDragMotion(start: start, frame: frame)
        let motion2 = drag.observe(frame.offsetBy(dx: 10, dy: 1), pointer: end)
        #expect(motion2)
        #expect(drag.dragging)
        drag.cancel()
        let motion3 = drag.observe(frame.offsetBy(dx: 820, dy: 85), pointer: end)
        #expect(motion3)
        #expect(drag.dragging && drag.cancelled)
    }
}
