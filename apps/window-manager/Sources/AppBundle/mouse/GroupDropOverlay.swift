import AppKit

/// A click-through overlay. Its size, contents and position only change when
/// crossing a slot boundary. No capture, snapshots or extra AX requests.
@MainActor
final class GroupDropOverlay {
    private var panel: NSPanel?
    private var preview: GroupDropPreview?

    func dismiss() {
        guard preview != nil else { return }
        preview = nil
        panel?.orderOut(nil)
    }

    func show(_ next: GroupDropPreview) {
        guard next != preview else { return }
        let bounds = next.group.union(next.slot).integral
        let frame = CGRect(x: bounds.minX, y: mainMonitorInfo.height - bounds.maxY,
                           width: bounds.width, height: bounds.height)
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame, display: false)
        panel.contentView = GroupDropView(next, in: bounds, tint: config.effects.outlineColor)
        if preview == nil {
            panel.orderFrontRegardless()
            if AirframeEffects.shared.isEnabled && config.effects.motion != .none &&
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.duration = 0.09
                fade.fromValue = 0.45
                fade.toValue = 1
                panel.contentView?.layer?.add(fade, forKey: "appear")
            }
        }
        preview = next
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.setAccessibilityElement(false)
        return panel
    }
}

final class GroupDropView: NSView {
    override var isFlipped: Bool { true }
    private let group: CGRect
    private let slot: CGRect
    private let tint: NSColor
    private let caption: String
    private let position: String

    init(_ preview: GroupDropPreview, in bounds: CGRect, tint: NSColor) {
        group = preview.group.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        slot = preview.slot.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        self.tint = tint
        caption = preview.layout == .accordion ? "Accordion" : preview.axis == .h ? "Horizontal tiles" : "Vertical tiles"
        position = "\(preview.index + 1) of \(preview.count)"
        super.init(frame: CGRect(origin: .zero, size: bounds.size))
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard min(slot.width, slot.height) > 4 else { return }
        let border = NSBezierPath(roundedRect: group.insetBy(dx: 2, dy: 2), xRadius: 13, yRadius: 13)
        tint.withAlphaComponent(0.08).setFill()
        border.fill()
        tint.withAlphaComponent(0.82).setStroke()
        border.lineWidth = 2
        border.stroke()

        let inset = min(9, min(slot.width, slot.height) / 6)
        let landing = NSBezierPath(roundedRect: slot.insetBy(dx: inset, dy: inset), xRadius: 10, yRadius: 10)
        tint.withAlphaComponent(0.26).setFill()
        landing.fill()
        NSColor.black.withAlphaComponent(0.28).setStroke()
        landing.lineWidth = 5
        landing.stroke()
        tint.setStroke()
        landing.lineWidth = 3
        landing.stroke()

        let title = NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let number = NSAttributedString(string: position, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let width = title.size().width + number.size().width + 67
        guard slot.width > width + 20, slot.height > 66 else { return }
        let pill = CGRect(x: slot.midX - width / 2, y: slot.midY - 21, width: width, height: 42).integral
        let path = NSBezierPath(roundedRect: pill, xRadius: 21, yRadius: 21)
        NSColor(srgbRed: 0.065, green: 0.085, blue: 0.11, alpha: 0.95).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        path.stroke()
        tint.setFill()
        NSBezierPath(ovalIn: CGRect(x: pill.minX + 16, y: pill.midY - 4, width: 8, height: 8)).fill()
        title.draw(at: CGPoint(x: pill.minX + 32, y: pill.midY - title.size().height / 2))
        NSColor.white.withAlphaComponent(0.28).setFill()
        CGRect(x: pill.minX + 42 + title.size().width, y: pill.midY - 8, width: 1, height: 16).fill()
        number.draw(at: CGPoint(x: pill.maxX - 15 - number.size().width, y: pill.midY - number.size().height / 2))
    }
}
