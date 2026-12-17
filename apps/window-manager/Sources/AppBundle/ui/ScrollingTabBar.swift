import AppKit
import Common

/// Keep targets readable on a small display. The outer chevrons move to the
/// preceding or following tab, so the selected item always stays in view.
struct ScrollingTabLayout {
    let range: Range<Int>
    let width: CGFloat
    let inset: CGFloat
    let count: Int

    init(width: CGFloat, count: Int, selected: Int) {
        let w = max(0, width - 6)
        let fits = count <= 2 || CGFloat(count) * 114 <= w
        inset = fits ? 3 : 29
        let available = max(0, width - inset * 2)
        let visible = fits ? count : max(1, min(count, Int(available / 104)))
        let start = min(max(0, count - visible), max(0, selected - visible / 2))
        range = start..<(start + visible)
        self.width = available / CGFloat(max(1, visible))
        self.count = count
    }

    func frame(_ index: Int) -> CGRect {
        let x = inset + width * CGFloat(index - range.lowerBound)
        return CGRect(x: x.rounded(), y: 3, width: max(1, (x + width).rounded() - x.rounded() - 1), height: 24)
    }
}

@MainActor
final class ScrollingTabBar: NSView {
    struct Item {
        let title: String
        let icon: NSImage?
    }
    private var buttons: [TabButton] = []
    private var select: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0.075, green: 0.09, blue: 0.135, alpha: 0.96).cgColor
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Window tabs")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ items: [Item], selected: Int, select: @escaping (Int) -> Void) {
        self.select = select
        let layout = ScrollingTabLayout(width: bounds.width, count: items.count, selected: selected)
        var used = 0
        func add(_ i: Int, _ frame: CGRect, _ arrow: String? = nil) {
            if used == buttons.count {
                let button = TabButton(frame: frame)
                button.target = self
                button.action = #selector(press)
                buttons.append(button)
                addSubview(button)
            }
            let button = buttons[used]
            used += 1
            if button.frame != frame { button.frame = frame }
            button.tag = i
            button.isEnabled = items.indices.contains(i)
            let label = items.indices.contains(i) ? items[i].title : ""
            let caption = arrow ?? label
            let active = arrow == nil && i == selected
            button.setAccessibilityLabel(arrow == nil ? "Tab \(i + 1), \(label)" : (i < selected ? "Previous tab" : "Next tab"))
            button.setAccessibilityValue(active ? "Selected" : "")
            button.toolTip = label
            button.configure(caption, icon: arrow == nil ? items[i].icon : nil, selected: active)
        }
        if layout.range.count < items.count {
            add(selected - 1, CGRect(x: 2, y: 3, width: 25, height: 24), "‹")
        }
        for i in layout.range { add(i, layout.frame(i)) }
        if layout.range.count < items.count {
            add(selected + 1, CGRect(x: bounds.width - 27, y: 3, width: 25, height: 24), "›")
        }
        while buttons.count > used { buttons.removeLast().removeFromSuperview() }
    }

    @objc private func press(_ sender: TabButton) {
        if sender.isEnabled { select?(sender.tag) }
    }
}

private final class TabButton: NSButton {
    private var caption = ""
    private var icon: NSImage?
    private var selected = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        title = ""
        isBordered = false
        refusesFirstResponder = true
        focusRingType = .none
        setButtonType(.momentaryChange)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    func configure(_ caption: String, icon: NSImage?, selected: Bool) {
        guard self.caption != caption || self.icon !== icon || self.selected != selected else { return }
        self.caption = caption
        self.icon = icon
        self.selected = selected
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected || isHighlighted {
            let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            let tint = NSColor(srgbRed: 0.48, green: 0.92, blue: 0.82, alpha: 1)
            (selected ? tint : .white.withAlphaComponent(0.14)).setFill()
            path.fill()
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let color = selected ? NSColor(srgbRed: 0.035, green: 0.155, blue: 0.16, alpha: 1)
            : NSColor.white.withAlphaComponent(isEnabled ? 0.93 : 0.3)
        let text = NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .medium),
            .foregroundColor: color, .paragraphStyle: style,
        ])
        let available = bounds.width - (bounds.width < 40 ? 6 : 18)
        let hasIcon = icon != nil && available >= 16
        let showText = !hasIcon || available >= 50
        let width = showText ? max(0, min(available - (hasIcon ? 22 : 0), ceil(text.size().width))) : 0
        var left = floor((bounds.width - width - (hasIcon ? (showText ? 22 : 16) : 0)) / 2)
        if hasIcon {
            icon?.draw(in: CGRect(x: left, y: 4, width: 16, height: 16), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            left += 22
        }
        if showText {
            text.draw(in: CGRect(x: left, y: floor((bounds.height - text.size().height) / 2), width: width,
                                 height: ceil(text.size().height)))
        }
    }
}

@MainActor
private final class ScrollingTabPanel: NSPanel {
    let bar = ScrollingTabBar(frame: .zero)
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .normal
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        contentView = bar
    }
}

@MainActor
enum ScrollingTabPanels {
    private static var visible: [ObjectIdentifier: ScrollingTabPanel] = [:]
    static func reset() {
        for panel in visible.values { panel.orderOut(nil) }
        visible.removeAll()
    }

    static func update(_ projections: [Workspace: WorkspaceProjection]) {
        guard !DeskActions.restoringNativeSpace else { reset(); return }
        var keep: Set<ObjectIdentifier> = []
        for (workspace, projection) in projections {
            guard let view = projection.scrolling, !view.tabs.isEmpty,
                  workspace.toLiveFocus().windowOrNil?.isFullscreen != true else { continue }
            let display = workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
            for tabs in view.tabs {
                let key = ObjectIdentifier(tabs.group)
                guard let selected = tabs.windows.firstIndex(of: tabs.selected) else { continue }
                let rect = tabs.bar.alignedForAccessibility.appKitFrame(primaryHeight: mainMonitorInfo.height)
                let panel = visible[key] ?? ScrollingTabPanel()
                visible[key] = panel
                keep.insert(key)
                if panel.frame != rect { panel.setFrame(rect, display: false) }
                let items = tabs.windows.enumerated().map { index, window -> ScrollingTabBar.Item in
                    let mac = window as? MacWindow
                    let name = window.app.name ?? "Window"
                    let cached = mac?.lastKnownTitle
                    let title = cached?.native == mac?.macApp.nativeWindowId(of: window.windowId) ? cached?.title ?? "" : ""
                    let label = title.isEmpty ? "\(name) \(index + 1)" : (name == title ? name : "\(name) · \(title)")
                    return .init(title: String(label.prefix(160)), icon: mac?.macApp.nsApp.icon)
                }
                panel.bar.update(items, selected: selected) { [weak workspace] i in
                    guard let workspace, tabs.windows.indices.contains(i) else { return }
                    Task.startUnstructured { @MainActor in
                        guard let token = RunSessionGuard.isServerEnabled else { return }
                        try await runLightSession(.menuBarButton, token) {
                            _ = tabs.select(tabs.windows[i], in: workspace, display: display)
                        }
                    }
                }
                if !panel.isVisible || !panel.isOnActiveSpace { panel.orderFrontRegardless() }
            }
        }
        for key in visible.keys where !keep.contains(key) { visible.removeValue(forKey: key)?.orderOut(nil) }
    }
}
