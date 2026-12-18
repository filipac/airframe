@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

@MainActor
@Suite(.serializedGlobally)
struct InspectorLayoutTests {
    init() {
        DeskActions.reset()
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.singleWindowAspectRatio = nil
    }

    private var workspace: Workspace { globalFocus.workspace }
    private var root: TilingContainer { workspace.rootTilingContainer }
    private var layout: InspectorLayout { InspectorLayout(workspace) }

    @Test func joinFromOutsideReorderThenPullOutAtTheDivider() throws {
        let a = TestWindow.new(id: 1, parent: root, adaptiveWeight: 6)
        let b = TestWindow.new(id: 2, parent: root, adaptiveWeight: 7)
        let c = TestWindow.new(id: 3, parent: root, adaptiveWeight: 5)
        #expect(a.focusWindow())
        let before = layout
        let target = InspectorLayout.Target.window(2, before: false)
        #expect(before.preview(3, target)?.caption == "Stack below")
        #expect(globalFocus.windowOrNil === a && root.children == [a, b, c])
        #expect(before.commit(3, target))
        let stack = try #require(b.parent as? TilingContainer)
        #expect(root.children == [a, stack])
        #expect(stack.orientation == .v && stack.getWeight(.h) == 7)
        #expect(stack.children == [b, c] && globalFocus.windowOrNil === c)
        #expect(layout.commit(3, .window(2, before: true)))
        #expect(stack.children == [c, b])
        #expect(layout.commit(3, .gap(1)))
        #expect(root.children == [a, c, b])
        #expect(globalFocus.windowOrNil === c && b.getWeight(.h) == 7)
    }

    @Test func singleStackCanBecomeColumnsThenRestoreTabs() async throws {
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        root.changeOrientation(.v)
        root.setTabPresentation(true)
        #expect(a.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(b.isHiddenInCorner)
        #expect(layout.singleStack && layout.groups.first?.label == "Tabs")
        #expect(layout.groups.first?.members.map(\.id) == [1, 2])
        #expect(layout.commit(2, .gap(0)))
        try await layoutWorkspaces(enabled: true)
        #expect(!root.isTabbed && root.orientation == .h && root.children == [b, a])
        #expect(!b.isHiddenInCorner && globalFocus.windowOrNil === b)
        let hint = try #require(layout.preview(2, .window(1, before: true)))
        #expect(hint.caption == "Join tabs")
        #expect(hint.target == .window(1, before: true))
        #expect(hint.marker == .window(1, before: false))
        #expect(layout.commit(2, .window(1, before: true)))
        try await layoutWorkspaces(enabled: true)
        #expect(root.isTabGroup && root.children == [a, b])
        #expect(a.isHiddenInCorner && !b.isHiddenInCorner)
        #expect(layout.commit(1, .window(2, before: false)))
        #expect(root.isTabGroup && root.children == [b, a])
    }

    @Test func joiningAnExistingTabStripSelectsTheMovedWindowAndKeepsTheStrip() async throws {
        let a = TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let b = TestWindow.new(id: 2, parent: stack)
        let c = TestWindow.new(id: 3, parent: stack)
        stack.setTabPresentation(true)
        #expect(c.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(layout.preview(1, .window(2, before: false))?.caption == "Join tabs")
        #expect(layout.commit(1, .window(2, before: false)))
        try await layoutWorkspaces(enabled: true)
        #expect(root.isTabGroup && root.children == [b, a, c])
        #expect(a === globalFocus.windowOrNil && a === root.visibleTabs?.selected)
    }

    @Test func reorderPreservesWeightsAndSkipsNativeTombstones() {
        let a = TestWindow.new(id: 1, parent: root, adaptiveWeight: 3)
        let hidden = TestWindow.new(id: 9, parent: root)
        hidden.lifeStatus = .invisible
        let b = TestWindow.new(id: 2, parent: root, adaptiveWeight: 7)
        let c = TestWindow.new(id: 3, parent: root)
        #expect(a.focusWindow())
        #expect(layout.groups.map { $0.members.map(\.id) } == [[1], [2], [3]])
        #expect(!layout.commit(1, .gap(0)) && !layout.commit(1, .gap(1)))
        #expect(!layout.commit(1, .gap(-1)) && !layout.commit(1, .gap(4)))
        #expect(!layout.commit(9, .gap(3)) && !layout.commit(3, .window(9, before: false)))
        #expect(layout.commit(1, .gap(2)))
        #expect(root.children == [hidden, b, a, c] && a.getWeight(.h) == 3)
        #expect(layout.commit(3, .gap(0)))
        #expect(root.children == [hidden, c, b, a] && b.getWeight(.h) == 7)
    }

    @Test func aStaleTargetOrProjectionDoesNothing() {
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        #expect(a.focusWindow())
        let before = layout
        let target = InspectorLayout.Target.window(2, before: false)
        workspace.zoomedGroupContainer = root
        #expect(!before.commit(1, target) && !layout.commit(1, target))
        workspace.zoomedGroupContainer = nil
        workspace.centerFocusTarget = a
        #expect(!layout.commit(1, target))
        workspace.centerFocusTarget = nil
        a.isFullscreen = true
        #expect(!layout.commit(1, target))
        a.isFullscreen = false
        _ = b.unbindFromParent()
        let replacement = TestWindow.new(id: 2, parent: root)
        #expect(!before.commit(1, target))
        #expect(a === globalFocus.windowOrNil && root.children == [a, replacement])
        let old = layout
        let other = Workspace.get(byName: "B")
        #expect(other.focusWorkspace())
        #expect(!old.commit(1, target))
        #expect(a.parent === replacement.parent)
    }

    @Test func scrollToAnOffscreenColumnButLeavePinsAlone() async throws {
        config.desks = DesksConfig(enabled: true, followNativeSpaces: false)
        config.desks.screenModes["Home"] = DeskScreenModes(defaultMode: .scrolling)
        DeskActions.configure()
        defer { DeskActions.reset() }
        _ = Workspace.get(byName: "Z").focusWorkspace()
        let a = TestWindow.new(id: 1, parent: root)
        let b = TestWindow.new(id: 2, parent: root)
        let c = TestWindow.new(id: 3, parent: root)
        c.scrollingFraction = 0.55
        workspace.scrollingPin = ScrollingPin(branch: a, edge: .left)
        #expect(b.focusWindow())
        try await layoutWorkspaces(enabled: true)
        #expect(layout.groups.first?.pinned == true)
        #expect(!layout.commit(1, .gap(3)))
        #expect(!layout.commit(2, .window(1, before: true)))
        #expect(layout.commit(2, .window(3, before: true)))
        try await layoutWorkspaces(enabled: true)
        #expect(a === workspace.scrollingViewport?.pin?.branch)
        #expect(b.parent === c.parent && globalFocus.windowOrNil === b)
        #expect((b.parent as? TilingContainer)?.scrollingFraction == 0.55)
    }

    @Test func mapHasDistinctTargetsAndReachableTilesInBothDirections() throws {
        let a = TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 5)
        for id: UInt64 in 2...10 { TestWindow.new(id: OpaqueWindowId(id), parent: stack) }
        #expect(a.focusWindow())
        for axis in [Orientation.h, .v] {
            root.changeOrientation(axis)
            let map = InspectorMap(layout, available: CGSize(width: 350, height: 190))
            #expect(map.gaps.count == 3 && map.cards.count == 2)
            #expect(map.target(at: CGPoint(x: -1, y: 30)) == nil)
            #expect(map.target(at: CGPoint(x: 55, y: map.size.height + 1)) == nil)
            for (slot, rect) in map.gaps.enumerated() {
                #expect(map.target(at: CGPoint(x: rect.midX, y: rect.midY)) == .gap(slot))
            }
            for tile in map.cards.flatMap(\.tiles) {
                let frame = tile.frame
                let point = CGPoint(x: frame.midX, y: frame.midY)
                #expect(map.tile(at: point)?.member.id == tile.member.id)
                #expect(map.target(at: point) == .window(tile.member.id, before: false))
                #expect(map.target(at: CGPoint(x: frame.minX + 2, y: frame.minY + 2)) == .window(tile.member.id, before: true))
            }
        }
    }

    @Test func paletteRoutesRealAppKitMouseEventsWithoutMovingUntilRelease() async throws {
        _ = NSApplication.shared
        let model = TrayMenuModel.shared
        defer {
            model.inspector = nil
            setUpWorkspacesForTests()
            updateTrayText()
        }
        let left = TestWindow.new(id: 21, parent: root)
        let right = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let browser = TestWindow.new(id: 22, parent: right)
        let editor = TestWindow.new(id: 23, parent: right)
        #expect(left.focusWindow())
        try await layoutWorkspaces(enabled: true)
        model.inspector = layout
        updateTrayText()

        let frame = CGRect(x: 0, y: 0, width: 512, height: 576)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = NSHostingView(rootView: WorkspaceInspector(model: model))
        panel.contentView = host
        defer { panel.contentView = nil }
        host.layoutSubtreeIfNeeded()
        func input(in view: NSView) -> InspectorMouseView? {
            if let surface = view as? InspectorMouseView { return surface }
            for child in view.subviews {
                if let value = input(in: child) { return value }
            }
            return nil
        }
        let surface = try #require(input(in: host))
        let map = try #require(surface.map)
        #expect(surface.bounds.width == map.size.width && surface.bounds.height == map.size.height)
        #expect(map.cards.count == 2 && !panel.isVisible)
        var actions: [InspectorLayout.Target?] = []
        surface.submit = { snapshot, id, target in
            #expect(snapshot == self.layout && id == browser.windowId)
            actions.append(target)
        }
        func event(_ type: NSEvent.EventType, _ rect: CGRect) throws -> NSEvent {
            let pt = surface.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            return try #require(NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                                                  timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                  eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let start = map.cards[1].tiles[0].frame
        let gap = map.gaps[1]
        let down = try event(.leftMouseDown, start)
        #expect(host.hitTest(down.locationInWindow) === surface)
        surface.mouseDown(with: down)
        surface.mouseUp(with: try event(.leftMouseUp, start))
        surface.mouseDown(with: down)
        surface.mouseDragged(with: try event(.leftMouseDragged, gap))
        host.layoutSubtreeIfNeeded()
        #expect(actions == [nil])
        #expect(right.children == [browser, editor])
        surface.mouseUp(with: try event(.leftMouseUp, gap))
        #expect(actions == [nil, .gap(1)])
        surface.mouseDown(with: down)
        surface.mouseDragged(with: try event(.leftMouseDragged, gap))
        surface.mouseUp(with: try event(.leftMouseUp, gap.offsetBy(dx: 600, dy: 0)))
        surface.mouseDown(with: down)
        surface.mouseDragged(with: try event(.leftMouseDragged, gap))
        #expect(editor.focusWindow())
        surface.map = InspectorMap(layout, available: map.size)
        surface.mouseUp(with: try event(.leftMouseUp, gap))
        #expect(actions.count == 2 && !panel.isVisible)
    }
}
