import AppKit
import Common

enum ScrollingIndicatorAction: Equatable, Sendable {
    case step(Int)
    case select(Int)
}

struct ScrollingIndicatorState: Equatable, Sendable {
    let first: Int
    let visible: Int
    let total: Int
    let focused: Int

    var overflows: Bool {
        visible > 0 && total > visible && first >= 0 && first <= total - visible &&
            focused >= 0 && focused < total
    }

    var range: Range<Int> { first..<(first + visible) }
    var positions: String { visible == 1 ? "\(first + 1)" : "\(first + 1)–\(first + visible)" }

    func allows(_ action: ScrollingIndicatorAction) -> Bool {
        guard overflows else { return false }
        switch action {
            case .step(-1): return first > 0
            case .step(1): return first + visible < total
            case .step: return false
            case .select(let index): return (0..<total).contains(index)
        }
    }
}

/// All geometry is in AppKit points. Keep the hit targets at a constant size,
/// moving the sample of columns along a long strip as the viewport changes.
struct ScrollingIndicatorLayout: Equatable, Sendable {
    static let height: CGFloat = 32
    static let spacing: CGFloat = 18
    static let maxMarks = 11
    let state: ScrollingIndicatorState
    let frame: CGRect
    let marks: Range<Int>

    init?(_ state: ScrollingIndicatorState, in visible: CGRect) {
        guard state.overflows, !visible.isEmpty, !visible.isInfinite, !visible.isNull,
              visible.minX.isFinite, visible.minY.isFinite, visible.maxX.isFinite, visible.maxY.isFinite,
              visible.height >= Self.height + 16 else { return nil }
        // Reserve a stable label width, so changing from 9 to 10 never
        // shifts an arrow out from under a pointer during repeated clicks.
        let digits = CGFloat(String(state.total).count)
        let controls = 122 + (digits - 1) * 22
        let space = min(360, visible.width - 16) - controls
        let count = min(Self.maxMarks, state.total, Int(space / Self.spacing))
        guard count >= min(3, state.total) else { return nil }
        let center = state.first + state.visible / 2
        var start = min(state.total - count, max(0, center - count / 2))
        if state.range.contains(state.focused) {
            start = min(state.focused, max(start, state.focused - count + 1))
        }
        marks = start..<(start + count)
        let width = controls + CGFloat(count) * Self.spacing
        frame = CGRect(x: (visible.midX - width / 2).rounded(), y: (visible.minY + 8).rounded(),
                       width: width, height: Self.height)
        self.state = state
    }

    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var dividerX: CGFloat { 36 + CGFloat(marks.count) * Self.spacing }
    var label: CGRect {
        CGRect(x: dividerX, y: 0, width: frame.width - dividerX - 30, height: Self.height)
    }

    func target(_ action: ScrollingIndicatorAction) -> CGRect {
        switch action {
            case .step(let direction):
                return CGRect(x: direction < 0 ? 2 : frame.width - 30, y: 2, width: 28, height: Self.height - 4)
            case .select(let index):
                return CGRect(x: 30 + CGFloat(index - marks.lowerBound) * Self.spacing, y: 2,
                              width: Self.spacing, height: Self.height - 4)
        }
    }
}

/// One pan per physical trackpad gesture. Horizontal mouse wheels can also
/// deliver unphased ticks, so allow a held wheel to repeat at a bounded rate.
struct ScrollingIndicatorWheel {
    private var distance: CGFloat = 0
    private var consumed = false
    private var lastEvent: TimeInterval?
    private var lastTick: TimeInterval?

    mutating func receive(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                          precise: Bool, time: TimeInterval) -> ScrollingIndicatorAction? {
        guard momentum.isEmpty else { return nil }
        let ended = phase.contains(.ended) || phase.contains(.cancelled)
        if ended || phase.contains(.began) || phase.contains(.mayBegin) ||
            (phase.isEmpty && time - (lastEvent ?? -.infinity) > 0.25) {
            distance = 0
            consumed = false
        }
        lastEvent = time
        guard !ended, !consumed, abs(x) > abs(y), x.isFinite else { return nil }
        if phase.isEmpty && time - (lastTick ?? -.infinity) < 0.18 { return nil }
        if distance.sign != x.sign { distance = 0 }
        distance += x
        guard !precise || abs(distance) >= 20 else { return nil }
        distance = 0
        consumed = !phase.isEmpty
        lastTick = time
        return .step(x < 0 ? 1 : -1)
    }
}

/// A fresh callback can carry a newer desk or revision even when every pixel
/// is unchanged. Replace it on every update without restarting a gesture.
@MainActor
final class ScrollingIndicatorInput {
    private(set) var layout: ScrollingIndicatorLayout?
    private var action: (@MainActor (ScrollingIndicatorAction) -> Void)?
    var wheel = ScrollingIndicatorWheel()

    func update(_ layout: ScrollingIndicatorLayout, action: @escaping @MainActor (ScrollingIndicatorAction) -> Void) -> Bool {
        self.action = action
        guard layout != self.layout else { return false }
        self.layout = layout
        return true
    }

    func perform(_ command: ScrollingIndicatorAction) {
        if layout?.state.allows(command) == true { action?(command) }
    }

    func hide() {
        action = nil
        layout = nil
        wheel = ScrollingIndicatorWheel()
    }
}

@MainActor
final class ScrollingIndicator {
    private let input = ScrollingIndicatorInput()
    private var panel: ScrollingIndicatorPanel?
    private var previews: [Int: ScrollingEdgePreview] = [:]

    func update(_ state: ScrollingIndicatorState, in visible: CGRect, viewport: ScrollingViewport, workspace: Workspace,
                action: @escaping @MainActor (ScrollingIndicatorAction) -> Void) {
        guard !isUnitTest, !serverArgs.isReadOnly, let layout = ScrollingIndicatorLayout(state, in: visible) else {
            hide()
            return
        }
        var keeping = Set<Int>()
        if !DeskActions.restoringNativeSpace {
            for edge in viewport.geometry.edges {
                guard let window = viewport.destination(.select(edge.index)) as? MacWindow,
                      window.isHiddenInCorner, DeskActions.canRestore(window) else { continue }
                let rect = edge.frame.alignedForAccessibility.appKitFrame(primaryHeight: mainMonitorInfo.height)
                let clipped = rect.intersection(visible)
                guard clipped.width >= 44, clipped.height >= 44 else { continue }
                keeping.insert(edge.index)
                let preview = previews[edge.index] ?? ScrollingEdgePreview()
                previews[edge.index] = preview
                let count = viewport.columns[edge.index].allInhabitedLeafWindowsRecursive.count
                preview.update(edge, in: workspace, window: window, frame: clipped, count: count) {
                    action(.select(edge.index))
                }
            }
        }
        for index in previews.keys where !keeping.contains(index) {
            previews.removeValue(forKey: index)?.hidePreview()
        }
        let changed = input.update(layout, action: action)
        let panel = panel ?? ScrollingIndicatorPanel(input: input)
        self.panel = panel
        if changed {
            if panel.frame != layout.frame { panel.setFrame(layout.frame, display: false) }
            panel.bar.update(layout)
        }
        if !panel.isVisible || !panel.isOnActiveSpace { panel.orderFrontRegardless() }
    }

    func hide() {
        for preview in previews.values { preview.hidePreview() }
        previews.removeAll()
        input.hide()
        if let panel, panel.isVisible { panel.orderOut(nil) }
    }
}

@MainActor
private final class ScrollingIndicatorPanel: NSPanel {
    let bar: ScrollingIndicatorBar
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(input: ScrollingIndicatorInput) {
        bar = ScrollingIndicatorBar(input: input)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        level = .init(rawValue: NSWindow.Level.floating.rawValue - 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        setAccessibilityLabel("Scrolling columns")
        let glass = NSVisualEffectView(frame: .zero)
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = ScrollingIndicatorLayout.height / 2
        glass.layer?.masksToBounds = true
        bar.autoresizingMask = [.width, .height]
        glass.addSubview(bar)
        contentView = glass
    }
}

@MainActor
private final class ScrollingIndicatorBar: NSView {
    let input: ScrollingIndicatorInput
    private var buttons: [ColumnButton] = []

    init(input: ScrollingIndicatorInput) {
        self.input = input
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ layout: ScrollingIndicatorLayout) {
        let state = layout.state
        frame = layout.bounds
        setAccessibilityLabel("Columns \(state.positions) of \(state.total)")
        let actions: [ScrollingIndicatorAction] = [.step(-1)] + layout.marks.map { .select($0) } + [.step(1)]
        while buttons.count > actions.count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < actions.count {
            let button = ColumnButton(self)
            button.target = self
            button.action = #selector(pressed(_:))
            buttons.append(button)
            addSubview(button)
        }
        for (button, action) in zip(buttons, actions) {
            button.command = action
            button.isEnabled = state.allows(action)
            button.frame = layout.target(action)
            let label: String
            switch action {
                case .step(let direction): label = direction < 0 ? "Scroll left one column" : "Scroll right one column"
                case .select(let index):
                    let suffix = index == state.focused ? ", focused" : state.range.contains(index) ? ", visible" : ""
                    label = "Column \(index + 1) of \(state.total)\(suffix)"
            }
            button.setAccessibilityLabel(label)
            button.toolTip = label
        }
        needsDisplay = true
    }

    @objc private func pressed(_ sender: ColumnButton) { input.perform(sender.command) }

    override func scrollWheel(with event: NSEvent) {
        guard let layout = input.layout,
              NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).contains(convert(event.locationInWindow, from: nil)),
              let command = input.wheel.receive(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                                phase: event.phase, momentum: event.momentumPhase,
                                                precise: event.hasPreciseScrollingDeltas, time: event.timestamp),
              layout.state.allows(command) else { return }
        input.perform(command)
    }

    override func draw(_ dirtyRect: NSRect) {
        input.layout?.draw(opaque: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }
}

/// Real buttons supply press tracking, accessible actions and first-click
/// behavior without an event monitor or global mouse hook.
private final class ColumnButton: NSButton {
    var command: ScrollingIndicatorAction = .step(1)
    private weak var bar: ScrollingIndicatorBar?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func scrollWheel(with event: NSEvent) { bar?.scrollWheel(with: event) }

    init(_ bar: ScrollingIndicatorBar) {
        self.bar = bar
        super.init(frame: .zero)
        title = ""
        isBordered = false
        refusesFirstResponder = true
        focusRingType = .none
        setButtonType(.momentaryChange)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard cell?.isHighlighted == true else { return }
        let side = min(bounds.width, bounds.height) - 2
        let highlight = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: highlight).fill()
    }
}

extension ScrollingIndicatorLayout {
    /// Also used for the offscreen fixture. The background visual-effect
    /// material and window shadow are supplied by AppKit on a real display.
    @MainActor func draw(opaque: Bool) {
        let y = bounds.midY
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: y, yRadius: y)
        NSColor(srgbRed: 0.055, green: 0.082, blue: 0.116, alpha: opaque ? 1 : 0.59).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.2).setStroke()
        shape.lineWidth = 1
        shape.stroke()
        for direction in [-1, 1] {
            let action = ScrollingIndicatorAction.step(direction)
            let x = target(action).midX
            let sign = CGFloat(direction)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x - 1.75 * sign, y: y + 3.75))
            path.line(to: CGPoint(x: x + 2 * sign, y: y))
            path.line(to: CGPoint(x: x - 1.75 * sign, y: y - 3.75))
            path.lineWidth = 1.65
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.withAlphaComponent(state.allows(action) ? 0.92 : 0.29).setStroke()
            path.stroke()
        }
        let mint = NSColor(srgbRed: 0.44, green: 0.96, blue: 0.83, alpha: 1)
        let range = state.range.clamped(to: marks)
        if let first = range.first, let last = range.last {
            let track = target(.select(first)).union(target(.select(last))).insetBy(dx: -0.5, dy: 5)
            mint.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: track, xRadius: 9, yRadius: 9).fill()
        }
        for i in marks {
            let focused = i == state.focused
            let visible = state.range.contains(i)
            let cut = i == marks.first && i != 0 || i == marks.last && i != state.total - 1
            let size: CGFloat = focused || visible ? 6 : cut ? 3 : 5
            let width = focused ? 11 : size
            let mark = CGRect(x: target(.select(i)).midX - width / 2, y: y - size / 2,
                              width: width, height: size)
            let color = visible ? mint.withAlphaComponent(focused ? 1 : 0.69) : NSColor.white.withAlphaComponent(0.45)
            color.setFill()
            NSBezierPath(roundedRect: mark, xRadius: size / 2, yRadius: size / 2).fill()
        }
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(rect: CGRect(x: dividerX, y: y - 6, width: 1, height: 12)).fill()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let text = NSMutableAttributedString(string: state.positions, attributes: [.font: font, .foregroundColor: NSColor.white])
        text.append(NSAttributedString(string: " / \(state.total)",
                                       attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.65)]))
        let size = text.size()
        text.draw(at: CGPoint(x: (label.midX - size.width / 2).rounded(), y: (y - size.height / 2).rounded()))
    }
}
