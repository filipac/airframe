import AirframeProtocol
import AppKit
import Common
import QuartzCore

/// AX coordinates use the top-left of the primary display as the origin on all monitors.
extension Rect {
    func appKitFrame(primaryHeight: CGFloat) -> CGRect {
        CGRect(x: minX, y: primaryHeight - maxY, width: width, height: height)
    }
}

extension EffectsConfig {
    var outlineColor: NSColor {
        let color = UInt32(focusColor.dropFirst(), radix: 16) ?? 0x61C9BB
        return NSColor(srgbRed: CGFloat(color >> 16) / 255, green: CGFloat(color >> 8 & 255) / 255,
                       blue: CGFloat(color & 255) / 255, alpha: 1)
    }
}

/// A bounded motion curve. Never overshoot another display or a parked window.
struct FrameTransition: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case expand, restore, reflow
        case reveal(horizontal: Bool, forward: Bool)
    }

    let kind: Kind
    let settings: EffectsConfig

    func origin(previous: CGRect?, target: CGRect, display: CGRect? = nil, fromDrag: Bool = false) -> CGRect? {
        guard !target.isEmpty, !target.isInfinite, !target.isNull,
              settings.enabled, settings.motion != .none else { return nil }
        switch kind {
            case .expand, .restore, .reflow:
                guard let previous, previous != target, !previous.isEmpty else { return nil }
                // Swapping adjacent tiles gives two disjoint frames on one display.
                // Never interpolate across a parking corner or a disconnected screen.
                if let display {
                    guard display.contains(CGPoint(x: target.midX, y: target.midY)) else { return nil }
                    // A tall window grabbed by its title bar can hang below the
                    // screen even when the pointer is over the intended tile.
                    if fromDrag, display.intersects(previous) { return previous }
                    if !display.contains(CGPoint(x: previous.midX, y: previous.midY)) {
                        // Cross-display moves enter from the nearest edge on the destination.
                        // Interpolating through the gap can drag the window across a third monitor.
                        let dx = previous.midX - target.midX
                        let dy = previous.midY - target.midY
                        let horizontal = abs(dx) >= abs(dy)
                        return FrameTransition(kind: .reveal(horizontal: horizontal, forward: (horizontal ? dx : dy) > 0),
                                               settings: settings).origin(previous: nil, target: target)
                    }
                } else if !previous.intersects(target) {
                    return nil
                }
                return previous
            case .reveal(let horizontal, let forward):
                // Start slightly inset on the incoming edge, never at the parking corner.
                let distance = min(54, (horizontal ? target.width : target.height) * 0.045)
                let dx = horizontal ? distance : 0
                let dy = horizontal ? 0 : distance
                return CGRect(x: target.minX + (forward ? dx : 0), y: target.minY + (forward ? dy : 0),
                              width: target.width - dx, height: target.height - dy)
        }
    }

    func fraction(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        switch settings.motion {
            case .spring:
                // Critically damped, normalized to make both endpoints exact.
                let x = 7.5 * t
                return (1 - (1 + x) * exp(-x)) / (1 - 8.5 * exp(-7.5))
            case .easeOut: return 1 - pow(1 - t, 3)
            case .none: return 1
        }
    }

    func frame(from a: CGRect, to b: CGRect, at t: Double) -> CGRect {
        if t >= 1 { return b }
        if t <= 0 { return a }
        let u = fraction(at: t)
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { (x + (y - x) * u).rounded() }
        return CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY),
                      width: mix(a.width, b.width), height: mix(a.height, b.height))
    }
}

@MainActor
final class AirframeEffects: ObservableObject {
    static let shared = AirframeEffects()
    @Published var isEnabled = true {
        didSet {
            if !isEnabled || config.effects.motion == .none {
                dismiss()
                dimmer.reset()
                for app in MacApp.allAppsMap.values { app.finishTransitions() }
            }
        }
    }

    private struct Projection {
        let branch: ObjectIdentifier?
        let index: Int?
        let centerID: OpaqueWindowId?
    }
    private var projections: [String: Projection] = [:]
    private var visibleWorkspaces: [Int: String] = [:]
    private var panel: NSPanel?
    private var persistent: EffectsConfig?
    private let dimmer = ScrollingDimmer()
    private let outline = CAShapeLayer()
    private var last: (id: OpaqueWindowId, rect: CGRect, monitor: Int, zoom: Bool, center: Bool)?
    private var dismissal: Task<Void, Never>?

    /// One transition per visible workspace. The frame writer skips unchanged
    /// leaves, including refreshes generated by the animation itself.
    func transition(for workspace: Workspace, zoom: GroupScope?) -> FrameTransition? {
        guard !isUnitTest, !serverArgs.isReadOnly, TrayMenuModel.shared.isEnabled, workspace.isVisible else { return nil }
        let now = Projection(branch: zoom.map { ObjectIdentifier($0.activeBranch) }, index: zoom?.activeIndex,
                             centerID: workspace.centerFocusedWindow?.windowId)
        let before = projections.updateValue(now, forKey: workspace.name)
        let display = workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        let previousName = visibleWorkspaces.updateValue(workspace.name, forKey: display)
        guard motionAllowed else { return nil }
        let kind: FrameTransition.Kind
        if previousName != workspace.name {
            kind = .reveal(horizontal: true, forward: previousName?.localizedStandardCompare(workspace.name) != .orderedDescending)
        } else if let before, now.centerID != before.centerID {
            if before.centerID == nil { kind = .expand }
            else if now.centerID == nil { kind = .restore }
            else { kind = .reveal(horizontal: true, forward: (now.index ?? 0) >= (before.index ?? 0)) }
        } else if let before, before.branch != now.branch {
            if let zoom, let index = before.index {
                kind = .reveal(horizontal: zoom.container.orientation == .h, forward: zoom.activeIndex > index)
            } else {
                kind = zoom == nil ? .restore : .expand
            }
        } else {
            kind = .reflow
        }
        // The menu toggles a runtime override independent of the saved preference.
        var settings = config.effects
        settings.enabled = isEnabled
        return FrameTransition(kind: kind, settings: settings)
    }

    var motionAllowed: Bool {
        guard !isUnitTest, isEnabled, config.effects.motion != .none, !isStartup,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !isLeftMouseButtonDown, currentlyManipulatedWithMouseWindowId == nil,
              !DeskActions.suspended, !DeskActions.restoringNativeSpace else { return false }
        if case .resetManipulatedWithMouse = refreshSessionEvent { return false }
        return true
    }

    func reset() {
        projections.removeAll()
        visibleWorkspaces.removeAll()
        last = nil
        dimmer.reset()
        dismiss()
    }

    func didLayout() {
        guard !isUnitTest, !serverArgs.isReadOnly, LocalClient.fixtureID == nil else { return }
        guard TrayMenuModel.shared.isEnabled else { reset(); return }
        let focus = globalFocus
        guard isEnabled, let window = focus.windowOrNil as? MacWindow,
              !window.isHiddenInCorner, !window.isFullscreen, !isLeftMouseButtonDown,
              let rect = window.lastAppliedLayoutPhysicalRect ?? window.lastFloatingFrame, rect.width > 8, rect.height > 8
        else {
            last = nil
            dimmer.reset()
            if panel?.isVisible == true { dismiss() }
            return
        }
        dimmer.update(focus.workspace, focused: window, animated: motionAllowed)
        let id = window.windowId
        let monitor = focus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        let zoom = focus.workspace.isGroupZoomed
        let frame = rect.appKitFrame(primaryHeight: mainMonitorInfo.height)
        let previous = last
        let center = focus.workspace.centerFocusedWindow != nil
        last = (id, frame, monitor, zoom, center)
        let keep = focus.workspace.showFocusBorder && focus.workspace.scrollingEnabled &&
            !window.isFloating && !center && !zoom
        if !keep, persistent != nil { dismiss() }
        // Record the incoming focus without flashing the outline over a native slide.
        guard !isStartup, !DeskActions.restoringNativeSpace else { dismiss(); return }
        guard previous?.id != id || previous?.zoom != zoom || previous?.center != center ||
              (keep && persistent != config.effects) || (previous?.rect != frame && (motionAllowed || keep)) else { return }
        let animated = motionAllowed
        let from = previous?.monitor == monitor && animated ? previous?.rect ?? frame : frame
        show(from: from, to: frame, animated: animated, settings: config.effects, keep: keep)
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
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView()
        view.setAccessibilityElement(false)
        view.wantsLayer = true
        panel.contentView = view
        view.layer?.addSublayer(outline)
        return panel
    }

    private func dismiss() {
        persistent = nil
        dismissal?.cancel()
        dismissal = nil
        outline.removeAllAnimations()
        panel?.orderOut(nil)
    }

    private func show(from: CGRect, to: CGRect, animated: Bool, settings: EffectsConfig, keep: Bool) {
        dismiss()
        let panel = panel ?? makePanel()
        self.panel = panel
        let bounds = from.union(to).insetBy(dx: -10, dy: -10)
        panel.setFrame(bounds, display: false)
        let tint = settings.outlineColor
        let width = CGFloat(settings.borderWidth)
        func path(_ rect: CGRect) -> CGPath {
            let frame = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY).insetBy(dx: width / 2, dy: width / 2)
            return unsafe CGPath(roundedRect: frame, cornerWidth: 13, cornerHeight: 13, transform: nil)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.frame = CGRect(origin: .zero, size: bounds.size)
        outline.contentsScale = panel.backingScaleFactor
        outline.path = path(to)
        outline.fillColor = nil
        outline.strokeColor = tint.cgColor
        outline.lineWidth = width
        outline.shadowColor = tint.cgColor
        outline.shadowOpacity = 0.65
        outline.shadowRadius = 4
        outline.shadowOffset = .zero
        outline.opacity = 1
        let duration = Double(settings.durationMS) / 1000
        if animated {
            let slide = CABasicAnimation(keyPath: "path")
            slide.fromValue = path(from)
            slide.toValue = path(to)
            slide.duration = duration
            slide.timingFunction = settings.motion == .spring
                ? CAMediaTimingFunction(controlPoints: 0.2, 0.21, 0.15, 1)
                : CAMediaTimingFunction(name: .easeOut)
            outline.add(slide, forKey: "move")
        }
        if animated && !keep {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.35, 1.0, 0.9, 0.0]
            fade.keyTimes = [0, 0.17, 0.56, 1]
            fade.duration = duration + 0.38
            fade.isRemovedOnCompletion = false
            fade.fillMode = .forwards
            outline.add(fade, forKey: "fade")
        }
        CATransaction.commit()
        panel.orderFrontRegardless()
        if keep { persistent = settings; return }
        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(animated ? settings.durationMS + 390 : 300))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }
}
