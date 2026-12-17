import AppKit
import QuartzCore

/// A small, stretchable image keeps the transparent center and feathered
/// edges independent of the size of the Ghostty window, including on 4K.
struct AgentTerminalBorderStyle: Equatable {
    let width: CGFloat
    let opacity: CGFloat
    let tint: NSColor
    let scale: CGFloat

    init(settings: AgentTerminalConfig, tint: NSColor, scale: CGFloat) {
        width = CGFloat(settings.borderWidth)
        opacity = CGFloat(settings.shadowOpacity) / 100
        self.tint = tint
        self.scale = scale
    }

    var enabled: Bool { width > 0 || opacity > 0 }
    var padding: CGFloat { opacity > 0 ? 48 : width }
    // Leave enough fixed pixels at each corner that stretching the middle
    // can't elongate the shadow or distort the terminal's corner radius.
    private var cap: CGFloat { padding + (opacity > 0 ? 40 : 10) }
    var side: CGFloat { 2 * cap + 4 }
    var center: CGRect { CGRect(x: cap / side, y: cap / side, width: 4 / side, height: 4 / side) }

    func apply(to layer: CALayer) {
        layer.contents = image()
        layer.contentsScale = scale
        layer.contentsCenter = center
    }

    func image() -> CGImage? {
        guard enabled, scale > 0 else { return nil }
        let pixels = Int((side * scale).rounded())
        guard let ctx = unsafe CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let hole = CGRect(x: padding, y: padding, width: side - padding * 2, height: side - padding * 2)
        let outer = hole.insetBy(dx: -width, dy: -width)
        let radius: CGFloat = 9
        let path = unsafe CGPath(roundedRect: outer, cornerWidth: radius + width, cornerHeight: radius + width, transform: nil)
        if opacity > 0 {
            ctx.saveGState()
            // Shadow distances are in device space, unaffected by the CTM.
            ctx.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: 24 * scale,
                          color: CGColor(gray: 0, alpha: opacity))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
        if width > 0 {
            ctx.setFillColor(tint.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
        ctx.setBlendMode(.clear)
        ctx.addPath(unsafe CGPath(roundedRect: hole, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        return ctx.makeImage()
    }
}

/// Convert the AX window to AppKit coordinates once and clip the decoration
/// at the display edge, without rescaling its contents or resizing Ghostty.
struct AgentTerminalBorderLayout: Equatable {
    let panel: CGRect
    let layer: CGRect

    init?(around terminal: CGRect, in screen: CGRect, primaryHeight: CGFloat, padding: CGFloat) {
        guard !terminal.isEmpty, screen.intersects(terminal), padding > 0 else { return nil }
        let expanded = terminal.insetBy(dx: -padding, dy: -padding)
        let visible = expanded.intersection(screen)
        panel = CGRect(x: visible.minX, y: primaryHeight - visible.maxY, width: visible.width, height: visible.height)
        layer = CGRect(x: expanded.minX - visible.minX, y: visible.maxY - expanded.maxY,
                       width: expanded.width, height: expanded.height)
    }
}

/// The dedicated Ghostty process owns the terminal. A click-through panel
/// paints only its outside edges and never becomes the key window.
@MainActor
final class AgentTerminalBorder {
    private var panel: NSPanel?
    private let layer = CALayer()
    private var style: AgentTerminalBorderStyle?

    func hide() { panel?.orderOut(nil) }

    func show(around frame: CGRect, in display: CGRect) {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY,
              config.agentTerminal.borderWidth > 0 || config.agentTerminal.shadowOpacity > 0 else { hide(); return }
        let panel = panel ?? makePanel()
        self.panel = panel
        // Render once at Retina resolution for both 1× and 2× displays.
        let next = AgentTerminalBorderStyle(settings: config.agentTerminal, tint: config.effects.outlineColor, scale: 2)
        guard let layout = AgentTerminalBorderLayout(around: frame, in: display, primaryHeight: primaryHeight,
                                                     padding: next.padding) else { hide(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame != layout.panel { panel.setFrame(layout.panel, display: false) }
        if style != next {
            style = next
            next.apply(to: layer)
        }
        layer.frame = layout.layer
        CATransaction.commit()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.setAccessibilityElement(false)
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.addSublayer(layer)
        panel.contentView = view
        return panel
    }
}
