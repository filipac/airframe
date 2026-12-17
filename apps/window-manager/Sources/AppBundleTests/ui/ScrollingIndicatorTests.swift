@testable import AppBundle
import AppKit
import Testing

struct ScrollingIndicatorTests {
    let display = CGRect(x: -1920, y: -140, width: 1920, height: 1040)
    let state = ScrollingIndicatorState(first: 1, visible: 2, total: 5, focused: 2)

    @Test func noOverlayForFittingOrInvalidLayouts() {
        let invalid: [ScrollingIndicatorState] = [
            .init(first: 0, visible: 0, total: 0, focused: 0),
            .init(first: 0, visible: 1, total: 1, focused: 0),
            .init(first: 0, visible: 3, total: 3, focused: 2),
            .init(first: 0, visible: 0, total: 4, focused: 1),
            .init(first: 3, visible: 2, total: 4, focused: 3),
            .init(first: -1, visible: 1, total: 4, focused: 0),
            .init(first: 2, visible: 1, total: 4, focused: 4),
        ]
        for item in invalid {
            #expect(ScrollingIndicatorLayout(item, in: display) == nil)
        }
        for frame in [CGRect.null, .infinite, .zero, CGRect(x: 0, y: 0, width: 80, height: 40),
                      CGRect(x: CGFloat.nan, y: 0, width: 1280, height: 800)] {
            #expect(ScrollingIndicatorLayout(state, in: frame) == nil)
        }
    }

    @Test func anchoredAboveDockOnItsOwnDisplayAtNegativeCoordinates() throws {
        let layout = try #require(ScrollingIndicatorLayout(state, in: display))
        #expect(layout.state.positions == "2–3")
        #expect(layout.marks == 0..<5)
        #expect(display.contains(layout.frame))
        #expect(layout.frame.midX == display.midX && layout.frame.minY == display.minY + 8)
        #expect(layout.frame.height == 32)
        #expect(layout.frame.width < 230)
        var frames = [layout.target(.step(-1))]
        frames += layout.marks.map { layout.target(.select($0)) }
        frames.append(layout.label)
        frames.append(layout.target(.step(1)))
        for frame in frames { #expect(layout.bounds.contains(frame)) }
        for (a, b) in zip(frames, frames.dropFirst()) { #expect(a.maxX <= b.minX) }
    }

    @Test func longStripsKeepAbsoluteIndicesAndFixedWidth() throws {
        for width: CGFloat in [240, 450, 3840] {
            let screen = CGRect(x: 228, y: 2050, width: width, height: 1300)
            var previous: CGRect?
            for first in [0, 1, 8, 41, 98] {
                let item = ScrollingIndicatorState(first: first, visible: 2, total: 100, focused: first + 1)
                let layout = try #require(ScrollingIndicatorLayout(item, in: screen))
                #expect(layout.marks.count <= 11 && layout.frame.width <= 360)
                #expect(layout.marks.contains(first) && layout.marks.contains(first + 1))
                #expect(layout.frame.width < width)
                #expect(item.allows(.step(-1)) == (first > 0))
                #expect(item.allows(.step(1)) == (first < 98))
                #expect(!item.allows(.select(100)) && !item.allows(.select(-1)))
                if let previous { #expect(previous == layout.frame) }
                previous = layout.frame
            }
        }
        let wide = ScrollingIndicatorState(first: 50, visible: 16, total: 240, focused: 65)
        let layout = try #require(ScrollingIndicatorLayout(wide, in: display))
        #expect(layout.marks.contains(65))
    }

    @Test func trackpadFiresOncePerHorizontalGestureAndIgnoresMomentum() {
        var wheel = ScrollingIndicatorWheel()
        #expect(wheel.receive(x: -10, y: 0, phase: .began, momentum: [], precise: true, time: 1) == nil)
        #expect(wheel.receive(x: -12, y: 1, phase: .changed, momentum: [], precise: true, time: 1.1) == .step(1))
        #expect(wheel.receive(x: -60, y: 1, phase: .changed, momentum: [], precise: true, time: 1.6) == nil)
        #expect(wheel.receive(x: 0, y: 0, phase: .ended, momentum: [], precise: true, time: 1.7) == nil)
        #expect(wheel.receive(x: -60, y: 1, phase: [], momentum: .changed, precise: true, time: 1.9) == nil)
        #expect(wheel.receive(x: 24, y: 30, phase: .began, momentum: [], precise: true, time: 2) == nil)
        #expect(wheel.receive(x: 24, y: 0, phase: .changed, momentum: [], precise: true, time: 2.1) == .step(-1))
    }

    @Test func horizontalMouseWheelTicksAreBounded() {
        var wheel = ScrollingIndicatorWheel()
        #expect(wheel.receive(x: 1, y: 0, phase: [], momentum: [], precise: false, time: 10) == .step(-1))
        #expect(wheel.receive(x: 1, y: 0, phase: [], momentum: [], precise: false, time: 10.1) == nil)
        #expect(wheel.receive(x: -1, y: 0, phase: [], momentum: [], precise: false, time: 10.2) == .step(1))
    }

    @MainActor
    @Test func swappingHandlersKeepsTheGestureAndNeverRunsAStaleAction() throws {
        let input = ScrollingIndicatorInput()
        let layout = try #require(ScrollingIndicatorLayout(state, in: display))
        var actions: [ScrollingIndicatorAction] = []
        #expect(input.update(layout) { _ in Issue.record("Stale callback fired") })
        #expect(input.wheel.receive(x: -12, y: 0, phase: .began, momentum: [], precise: true, time: 1) == nil)
        #expect(!input.update(layout) { actions.append($0) })
        let command = input.wheel.receive(x: -10, y: 0, phase: .changed, momentum: [], precise: true, time: 1.1)
        input.perform(try #require(command))
        let next = try #require(ScrollingIndicatorLayout(.init(first: 3, visible: 2, total: 5, focused: 3), in: display))
        #expect(input.update(next) { actions.append($0) })
        #expect(input.wheel.receive(x: -50, y: 0, phase: .changed, momentum: [], precise: true, time: 1.3) == nil)
        input.perform(.step(1))
        input.perform(.select(0))
        input.hide()
        input.perform(.step(-1))
        #expect(actions == [.step(1), .select(0)])
    }

    @MainActor
    @Test func drawCompactPillsOffscreen() throws {
        let states: [ScrollingIndicatorState] = [
            state,
            .init(first: 0, visible: 1, total: 3, focused: 0),
            .init(first: 13, visible: 3, total: 45, focused: 14),
        ]
        let image = try #require(unsafe NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 720, pixelsHigh: 288,
                                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                                         bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: image))
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 720, height: 288))
        context.cgContext.scaleBy(x: 2, y: 2)
        for (i, state) in states.enumerated() {
            let layout = try #require(ScrollingIndicatorLayout(state, in: display))
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: (360 - layout.frame.width) / 2, y: 104 - CGFloat(i) * 48)
            layout.draw(opaque: true)
            context.cgContext.restoreGState()
        }
        #expect(image.colorAt(x: 2, y: 2)?.alphaComponent == 0)
        for y in [48, 144, 240] {
            #expect(image.colorAt(x: 360, y: y)?.alphaComponent == 1)
            let colors = stride(from: 40, to: 680, by: 2).compactMap { image.colorAt(x: $0, y: y) }
            #expect(colors.contains { $0.greenComponent > 0.9 && $0.redComponent < 0.6 })
        }
        if ProcessInfo.processInfo.environment["AIRFRAME_INDICATOR_FIXTURE"] == "1" {
            let url = projectRoot.appending(path: ".build/scrolling-indicator.png")
            try #require(image.representation(using: .png, properties: [:])).write(to: url)
        }
    }

    @Test func edgeCropsShowTheAdjoiningSideWithNoStretch() {
        let image = CGSize(width: 1920, height: 2160)
        let half = CGSize(width: 480, height: 1080)
        #expect(ScrollingPreviewCrop.source(image: image, visible: half, fullWidth: 960, left: true)
            == CGRect(x: 960, y: 0, width: 960, height: 2160))
        #expect(ScrollingPreviewCrop.source(image: image, visible: half, fullWidth: 960, left: false)
            == CGRect(x: 0, y: 0, width: 960, height: 2160))
        #expect(ScrollingPreviewCrop.source(image: .zero, visible: half, fullWidth: 960, left: true) == nil)
        #expect(ScrollingPreviewCrop.source(image: image, visible: half, fullWidth: .infinity, left: false) == nil)
        let square = CGSize(width: 1920, height: 1920)
        let crop = ScrollingPreviewCrop.source(image: image, visible: square, fullWidth: 1920, left: false)
        #expect(crop == CGRect(x: 0, y: 240, width: 1920, height: 1920))
    }

    @MainActor @Test func previewCannotTakeFocusOrCoverAnOversizeApp() {
        _ = NSApplication.shared
        let preview = ScrollingEdgePreview()
        #expect(!preview.canBecomeMain && !preview.canBecomeKey && preview.level.rawValue < NSWindow.Level.normal.rawValue)
        #expect(preview.styleMask.contains(.nonactivatingPanel))
        #expect(!preview.isVisible)
        preview.hidePreview()
    }

    @MainActor @Test func tabTargetsFollowSelectionInCompactAndWideColumns() throws {
        _ = NSApplication.shared
        let view = ScrollingTabBar(frame: CGRect(x: 0, y: 0, width: 290, height: 30))
        let items = (0..<8).map { ScrollingTabBar.Item(title: "Window \($0)", icon: nil) }
        var presses: [Int] = []
        view.update(items, selected: 5) { presses.append($0) }
        var buttons = view.subviews.compactMap { $0 as? NSButton }
        #expect(buttons.count == 4 && buttons.allSatisfy { view.bounds.contains($0.frame) })
        #expect(buttons.first?.accessibilityLabel() == "Previous tab")
        #expect(buttons.last?.accessibilityLabel() == "Next tab")
        buttons.first?.performClick(nil)
        buttons.last?.performClick(nil)
        #expect(presses == [4, 6])
        view.setFrameSize(CGSize(width: 720, height: 30))
        view.update(Array(items.prefix(2)), selected: 0) { presses.append(10 + $0) }
        buttons = view.subviews.compactMap { $0 as? NSButton }
        #expect(buttons.count == 2 && buttons.last?.accessibilityLabel() == "Tab 2, Window 1")
        buttons.last?.performClick(nil)
        #expect(presses == [4, 6, 11])
    }

    @Test func clickingDraggingAndCancellingAMarkAreDistinctGestures() throws {
        for icons in [false, true] {
            var strip = state
            strip.icons = icons
            let layout = try #require(ScrollingIndicatorLayout(strip, in: display))
            let marks = layout.marks.map { layout.target(.select($0)) }
            #expect(layout.frame.height == (icons ? 44 : 32))
            #expect(marks.allSatisfy { layout.bounds.contains($0) })
            #expect(zip(marks, marks.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
            let start = CGPoint(x: marks[0].midX, y: marks[0].midY)
            let end = CGPoint(x: marks[3].midX, y: marks[3].midY)
            var press = IndicatorPress(layout: layout, index: 0, point: start)
            #expect(press.command(at: start, in: layout) == .select(0))
            #expect(press.command(at: CGPoint(x: start.x + 3, y: start.y), in: layout) == .select(0))
            #expect(press.command(at: end, in: layout) == .reorder(from: 0, to: 3))
            #expect(press.command(at: start, in: layout) == nil)
            #expect(press.command(at: CGPoint(x: end.x, y: -3), in: layout) == nil)
            #expect(press.command(at: .zero, in: nil) == nil)
            strip.members = [1, 2, 3, 4, 5]
            #expect(press.command(at: end, in: ScrollingIndicatorLayout(strip, in: display)) == nil)
            #expect(!strip.allows(.reorder(from: -1, to: 0)))
            #expect(!strip.allows(.reorder(from: 1, to: 5)))
            #expect(!strip.allows(.reorder(from: 2, to: 2)))
        }
    }

    @Test func iconsCanReorderAllVisibleColumnsButNeverShowPhantomPages() throws {
        var strip = ScrollingIndicatorState(first: 0, visible: 2, total: 2, focused: 1)
        #expect(ScrollingIndicatorLayout(strip, in: display) == nil)
        strip.icons = true
        let layout = try #require(ScrollingIndicatorLayout(strip, in: display))
        #expect(strip.allows(.reorder(from: 1, to: 0)) && strip.allows(.select(0)))
        #expect(!strip.overflows && !strip.allows(.step(-1)) && !strip.allows(.step(1)))
        #expect(layout.marks == 0..<2 && layout.target(.select(0)).width == 40)
        let long = ScrollingIndicatorState(first: 30, visible: 2, total: 50, focused: 31, icons: true)
        let small = try #require(ScrollingIndicatorLayout(long, in: CGRect(x: 0, y: 0, width: 340, height: 600)))
        #expect(small.marks.contains(31) && small.frame.width <= 324)
    }

    @MainActor @Test func tintPanelsCannotInterceptAPressOrBecomeKey() {
        _ = NSApplication.shared
        let panel = ScrollingDimmer.makePanel()
        #expect(panel.ignoresMouseEvents && !panel.isVisible)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.canBecomeKey && !panel.canBecomeMain && panel.level == .normal)
    }
}
