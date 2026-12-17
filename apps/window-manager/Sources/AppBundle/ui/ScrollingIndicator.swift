import AppKit
import Common

enum ScrollingIndicatorAction: Equatable, Sendable {
    case step(Int)
    case select(Int)
    case reorder(from: Int, to: Int)
}

struct ScrollingIndicatorState: Equatable, Sendable {
    let first: Int
    let visible: Int
    let total: Int
    let focused: Int
    // Even if the visible range stays unchanged, never apply a press to a new
    // strip occupying this display or to a different arrangement of columns.
    var owner: ObjectIdentifier?
    var members: [UInt64] = []
    var stacks: [[UInt64]] = []
    var icons = false

    var shouldShow: Bool { overflows || (icons && total > 1 && visible == total && first == 0 && (0..<total).contains(focused)) }

    var overflows: Bool {
        visible > 0 && total > visible && first >= 0 && first <= total - visible &&
            focused >= 0 && focused < total
    }

    var range: Range<Int> { first..<(first + visible) }
    var positions: String { visible == 1 ? "\(first + 1)" : "\(first + 1)–\(first + visible)" }

    func allows(_ action: ScrollingIndicatorAction) -> Bool {
        guard shouldShow else { return false }
        switch action {
            case .step(-1): return first > 0
            case .step(1): return first + visible < total
            case .step: return false
            case .select(let index): return (0..<total).contains(index)
            case .reorder(let from, let to):
                return from != to && (0..<total).contains(from) && (0..<total).contains(to)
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
    private var pitch: CGFloat { state.icons ? 40 : Self.spacing }

    init?(_ state: ScrollingIndicatorState, in visible: CGRect) {
        let height: CGFloat = state.icons ? 44 : Self.height
        guard state.shouldShow, !visible.isEmpty, !visible.isInfinite, !visible.isNull,
              visible.minX.isFinite, visible.minY.isFinite, visible.maxX.isFinite, visible.maxY.isFinite,
              visible.height >= height + 16 else { return nil }
        // Reserve a stable label width, so changing from 9 to 10 never
        // shifts an arrow out from under a pointer during repeated clicks.
        let digits = CGFloat(String(state.total).count)
        let controls = 122 + (digits - 1) * 22
        let pitch: CGFloat = state.icons ? 40 : Self.spacing
        let space = min(state.icons ? 660 : 360, visible.width - 16) - controls
        let count = min(Self.maxMarks, state.total, Int(space / pitch))
        guard count >= min(3, state.total) else { return nil }
        let center = state.first + state.visible / 2
        var start = min(state.total - count, max(0, center - count / 2))
        if state.range.contains(state.focused) {
            start = min(state.focused, max(start, state.focused - count + 1))
        }
        marks = start..<(start + count)
        let width = controls + CGFloat(count) * pitch
        frame = CGRect(x: (visible.midX - width / 2).rounded(), y: (visible.minY + 8).rounded(),
                       width: width, height: height)
        self.state = state
    }

    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var dividerX: CGFloat { 36 + CGFloat(marks.count) * pitch }
    var label: CGRect {
        CGRect(x: dividerX, y: 0, width: frame.width - dividerX - 30, height: frame.height)
    }

    func target(_ action: ScrollingIndicatorAction) -> CGRect {
        switch action {
            case .step(let direction):
                return CGRect(x: direction < 0 ? 2 : frame.width - 30, y: 2, width: 28, height: frame.height - 4)
            case .select(let index), .reorder(_, let index):
                return CGRect(x: 30 + CGFloat(index - marks.lowerBound) * pitch, y: 2,
                              width: pitch, height: frame.height - 4)
        }
    }
}

/// A short click focuses a column. Crossing the drag threshold can only
/// reorder, and releasing off the bar cancels without changing focus.
struct IndicatorPress {
    let layout: ScrollingIndicatorLayout
    let index: Int
    let point: CGPoint
    private(set) var moved = false

    mutating func command(at location: CGPoint, in current: ScrollingIndicatorLayout?) -> ScrollingIndicatorAction? {
        guard layout == current, layout.marks.contains(index) else { return nil }
        if abs(location.x - point.x) >= 4 || abs(location.y - point.y) >= 4 { moved = true }
        guard let to = layout.marks.first(where: { layout.target(.select($0)).contains(location) }) else { return nil }
        if !moved { return to == index ? .select(index) : nil }
        return to == index ? nil : .reorder(from: index, to: to)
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
                guard let window = viewport.columns[edge.index].mostRecentLiveTilingWindow as? MacWindow,
                      window.isHiddenInCorner, DeskActions.canRestore(window) else { continue }
                let rect = edge.frame.alignedForAccessibility.appKitFrame(primaryHeight: mainMonitorInfo.height)
                let clipped = rect.intersection(visible)
                guard clipped.width >= 44, clipped.height >= 44 else { continue }
                keeping.insert(edge.index)
                let preview = previews[edge.index] ?? ScrollingEdgePreview()
                previews[edge.index] = preview
                let count = max(1, state.stacks[edge.index].count)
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
            panel.contentView?.layer?.cornerRadius = layout.frame.height / 2
            if panel.frame != layout.frame { panel.setFrame(layout.frame, display: false) }
            panel.bar.update(layout, viewport: viewport)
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
final class ScrollingIndicatorBar: NSView {
    let input: ScrollingIndicatorInput
    private var buttons: [ColumnButton] = []
    var destination: Int? {
        didSet { if destination != oldValue { needsDisplay = true } }
    }

    init(input: ScrollingIndicatorInput) {
        self.input = input
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ layout: ScrollingIndicatorLayout, viewport: ScrollingViewport,
                iconFor: (Window) -> NSImage? = { ($0 as? MacWindow)?.macApp.nsApp.icon }) {
        let state = layout.state
        destination = nil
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
            button.cancelTracking()
            button.command = action
            button.isEnabled = state.allows(action)
            button.frame = layout.target(action)
            button.images = []
            let label: String
            switch action {
                case .step(let direction): label = direction < 0 ? "Scroll left one column" : "Scroll right one column"
                case .select(let index), .reorder(_, let index):
                    let suffix = index == state.focused ? ", focused" : state.range.contains(index) ? ", visible" : ""
                    let column = viewport.columns[index]
                    let windows = column.allInhabitedLeafWindowsRecursive
                    let apps = windows.compactMap { $0.app.name }
                    let summary = apps.isEmpty ? "" : " · " + apps.joined(separator: ", ")
                    label = "Column \(index + 1) of \(state.total)\(suffix)\(summary)"
                    if state.icons {
                        let recent = column.mostRecentLiveTilingWindow
                        let others = windows.filter { $0 !== recent }.prefix(1)
                        button.images = (Array(others) + [recent].compactMap { $0 }).compactMap(iconFor)
                    }
            }
            button.setAccessibilityLabel(label)
            if case .select = action { button.toolTip = label + ". Drag onto another column to move it." }
            else { button.toolTip = label }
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
        guard let layout = input.layout else { return }
        layout.draw(opaque: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        if let destination {
            let frame = layout.target(.select(destination)).insetBy(dx: 0.5, dy: 1.5)
            let path = NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7)
            NSColor.white.withAlphaComponent(0.20).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.88).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }
}

/// Real buttons supply press tracking, accessible actions and first-click
/// behavior without an event monitor or global mouse hook.
private final class ColumnButton: NSButton {
    var command: ScrollingIndicatorAction = .step(1)
    private weak var bar: ScrollingIndicatorBar?
    private var press: IndicatorPress?
    var images: [NSImage] = [] { didSet { needsDisplay = true } }

    func cancelTracking() {
        press = nil
        isHighlighted = false
        bar?.destination = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard case .select(let index) = command else { super.mouseDown(with: event); return }
        guard isEnabled, let bar, let layout = bar.input.layout else { return }
        press = IndicatorPress(layout: layout, index: index, point: bar.convert(event.locationInWindow, from: nil))
        isHighlighted = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let bar, press != nil else { return }
        let location = bar.convert(event.locationInWindow, from: nil)
        if case .reorder(_, let to) = press?.command(at: location, in: bar.input.layout) {
            bar.destination = to
        } else { bar.destination = nil }
    }

    override func mouseUp(with event: NSEvent) {
        guard let bar, var press else { return }
        cancelTracking()
        let location = bar.convert(event.locationInWindow, from: nil)
        if let action = press.command(at: location, in: bar.input.layout) { bar.input.perform(action) }
    }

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
        if case .select(let index) = command, let state = bar?.input.layout?.state, state.icons {
            let opacity: CGFloat = state.range.contains(index) ? 1 : 0.53
            if images.isEmpty {
                let number = NSAttributedString(string: String(index + 1), attributes: [
                    .foregroundColor: NSColor.white.withAlphaComponent(opacity),
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
                ])
                let size = number.size()
                number.draw(at: CGPoint(x: floor(bounds.midX - size.width / 2), y: floor(bounds.midY - size.height / 2)))
            }
            for (i, image) in images.enumerated() {
                let offset = images.count > 1 ? CGFloat(i == 0 ? -4 : 4) : 0
                let side: CGFloat = images.count > 1 ? 24 : 28
                let rect = CGRect(x: bounds.midX + offset - side / 2, y: bounds.midY + offset / 2 - side / 2,
                                  width: side, height: side)
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity,
                           respectFlipped: true, hints: nil)
            }
        }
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
        if state.icons, marks.contains(state.focused) {
            let frame = target(.select(state.focused)).insetBy(dx: 2, dy: 2)
            mint.withAlphaComponent(0.95).setStroke()
            let active = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
            active.lineWidth = 1.5
            active.stroke()
        }
        for i in marks where !state.icons {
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
