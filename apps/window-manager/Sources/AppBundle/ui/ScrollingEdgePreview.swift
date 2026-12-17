import AppKit
import Common

/// A snapshot represents only the nearest hidden column. The real window stays
/// parked until selected, even when another monitor touches this screen.
struct ScrollingPreviewCrop {
    static func source(image: CGSize, visible: CGSize, fullWidth: CGFloat, left: Bool) -> CGRect? {
        guard [image.width, image.height, visible.width, visible.height, fullWidth].allSatisfy({ $0.isFinite && $0 > 0 })
        else { return nil }
        // Keep the side adjoining the active column, without stretching text.
        let scale = max(max(fullWidth, visible.width) / image.width, visible.height / image.height)
        let width = min(image.width, visible.width / scale)
        let height = min(image.height, visible.height / scale)
        return CGRect(x: left ? image.width - width : 0, y: image.height - height, width: width, height: height)
    }
}

@MainActor
final class ScrollingEdgePreview: NSPanel {
    private let button = ScrollingEdgeButton(frame: .zero)
    private var capture: Task<Void, Never>?
    private var source: WindowPreviewSource?
    private weak var represented: MacWindow?
    private var select: (() -> Void)?
    private var stillCurrent: (() -> Bool)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        // Never obstruct a floating panel, a dialog or a window with a large
        // native minimum size that extends beyond the requested tile.
        level = .init(rawValue: NSWindow.Level.normal.rawValue - 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        button.target = self
        button.action = #selector(activateColumn)
        contentView = button
    }

    @objc private func activateColumn() {
        guard stillCurrent?() == true else { hidePreview(); return }
        select?()
    }

    func hidePreview() {
        capture?.cancel()
        capture = nil
        source = nil
        represented = nil
        select = nil
        stillCurrent = nil
        button.preview = nil
        button.icon = nil
        if isVisible { orderOut(nil) }
    }

    func update(_ edge: ScrollingGeometry.Edge, in workspace: Workspace, window: MacWindow,
                frame: CGRect, count: Int, select: @escaping () -> Void) {
        guard let native = window.macApp.nativeWindowId(of: window.windowId), native != 0,
              !frame.isEmpty, !frame.isNull, !frame.isInfinite else { hidePreview(); return }
        let target = WindowPreviewSource(native: native, pid: window.app.pid, bundle: window.app.rawAppBundleId ?? "")
        let isNew = represented !== window || target != source
        if isNew { hidePreview() }
        self.select = select
        stillCurrent = { [weak workspace, weak window] in
            guard let workspace, let window, DeskTree.active.workspaces[workspace.name] === workspace,
                  workspace.isVisible, !DeskActions.restoringNativeSpace, DeskActions.canRestore(window),
                  window.isHiddenInCorner, window.nodeWorkspace === workspace,
                  window.macApp.nativeWindowId(of: window.windowId) == native,
                  workspace.zoomedGroupScope == nil, workspace.centerFocusedWindow == nil,
                  workspace.toLiveFocus().windowOrNil?.isFullscreen != true,
                  let view = workspace.scrollingViewport,
                  view.geometry.edges.contains(where: { $0.index == edge.index && $0.isLeft == edge.isLeft }),
                  view.destination(.select(edge.index)) === window else { return false }
            return true
        }
        let app = window.app.name ?? "Window"
        let label = count > 1 ? "\(app) +\(count - 1)" : app
        if isNew || button.left != edge.isLeft || button.fullWidth != edge.fullWidth || button.caption != label {
            button.left = edge.isLeft
            button.fullWidth = edge.fullWidth
            button.icon = window.macApp.nsApp.icon
            button.caption = label
            button.setAccessibilityLabel("Focus \(label), column \(edge.index + 1)")
            button.toolTip = "Focus \(label)"
            button.needsDisplay = true
        }
        if self.frame != frame { setFrame(frame, display: false) }
        if !isVisible || !isOnActiveSpace { orderFrontRegardless() }
        guard isNew else { return }
        represented = window
        source = target
        // Coalesce key repeats. No refreshing timer, disk cache, title lookup,
        // automatic permission prompt or capture of the underlying desktop.
        capture = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(95))
            guard !Task.isCancelled, self?.stillCurrent?() == true else { return }
            let result = await target.capture(maxPixels: 1920)
            guard !Task.isCancelled, let self, self.source == target, self.stillCurrent?() == true else { return }
            guard case .image(let image) = result else {
                if case .needsAccess = result {
                    self.button.toolTip = "Focus \(label). Allow Screen Recording for Airframe to see previews."
                }
                return
            }
            self.button.preview = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            self.button.needsDisplay = true
            if AirframeEffects.shared.motionAllowed {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.12
                self.button.layer?.add(fade, forKey: "reveal")
            }
        }
    }
}

@MainActor
final class ScrollingEdgeButton: NSButton {
    var preview: NSImage?
    var icon: NSImage?
    var left = false
    var fullWidth: CGFloat = 0
    var caption = ""
    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        title = ""
        isBordered = false
        refusesFirstResponder = true
        focusRingType = .none
        setButtonType(.momentaryChange)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width >= 36, bounds.height >= 44 else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        shape.addClip()
        let ink = NSColor(srgbRed: 0.055, green: 0.082, blue: 0.116, alpha: 1)
        ink.setFill()
        bounds.fill()
        if let preview, let crop = ScrollingPreviewCrop.source(image: preview.size, visible: bounds.size,
                                                                fullWidth: fullWidth, left: left) {
            preview.draw(in: bounds, from: crop, operation: .sourceOver, fraction: cell?.isHighlighted == true ? 0.98 : 0.83)
        }
        let dark = ink.withAlphaComponent(0.42)
        NSGradient(starting: dark, ending: ink.withAlphaComponent(0.03))?.draw(in: bounds, angle: left ? 0 : 180)
        NSColor.white.withAlphaComponent(0.27).setStroke()
        shape.stroke()
        let text = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                                    .foregroundColor: NSColor.white])
        let showTitle = text.size().width + 98 <= bounds.width
        let showIcon = icon != nil && bounds.width > 84
        let width: CGFloat = (showTitle ? text.size().width + 12 : 0) + (showIcon ? 26 : 0) + 36
        let x = left ? min(16, (bounds.width - width) / 2) : max(bounds.width - 16 - width, (bounds.width - width) / 2)
        let pill = CGRect(x: x, y: bounds.midY - 18, width: width, height: 36)
        ink.withAlphaComponent(0.9).setFill()
        let path = NSBezierPath(roundedRect: pill, xRadius: 18, yRadius: 18)
        path.fill()
        path.stroke()
        let arrowX = left ? pill.minX + 16 : pill.maxX - 16
        let direction: CGFloat = left ? -1 : 1
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: arrowX - direction * 2, y: bounds.midY + 5))
        arrow.line(to: CGPoint(x: arrowX + direction * 3, y: bounds.midY))
        arrow.line(to: CGPoint(x: arrowX - direction * 2, y: bounds.midY - 5))
        arrow.lineWidth = 2
        arrow.lineJoinStyle = .round
        arrow.lineCapStyle = .round
        NSColor.white.setStroke()
        arrow.stroke()
        let iconX = left ? pill.minX + 28 : pill.maxX - 50
        if showIcon { icon?.draw(in: CGRect(x: iconX, y: bounds.midY - 11, width: 22, height: 22)) }
        if showTitle {
            let tx = left ? pill.maxX - 14 - text.size().width : pill.minX + 14
            text.draw(at: CGPoint(x: tx, y: bounds.midY - text.size().height / 2))
        }
    }
}
