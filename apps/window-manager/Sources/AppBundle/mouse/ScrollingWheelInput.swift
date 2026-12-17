import AirframeProtocol
import AppKit
import Common

/// The bottom indicator and the global shortcut both interpret the scrolling
/// delta supplied by AppKit. This keeps natural scrolling and MX remaps intact.
struct OptionScrollGesture {
    private var wheel = ScrollingIndicatorWheel()
    private var lastTime: TimeInterval?
    private var tracking = false
    private var suppressMomentum = false

    enum Delivery: Equatable {
        case pass
        case consume
        case step(Int)
    }

    mutating func receive(x: CGFloat, y: CGFloat, flags: NSEvent.ModifierFlags,
                          phase: NSEvent.Phase, momentum: NSEvent.Phase,
                          precise: Bool, time: TimeInterval) -> Delivery {
        if let lastTime, time - lastTime > 0.4 || time < lastTime {
            self = OptionScrollGesture()
        }
        let modifiers = flags.intersection([.option, .command, .control, .shift, .function])
        if !momentum.isEmpty {
            guard suppressMomentum else { return .pass }
            lastTime = time
            if momentum.contains(.ended) || momentum.contains(.cancelled) { self = OptionScrollGesture() }
            return .consume
        }
        if phase.contains(.began) || phase.contains(.mayBegin) {
            self = OptionScrollGesture()
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            guard tracking else { return .pass }
            lastTime = time
            tracking = false
            suppressMomentum = !phase.contains(.cancelled)
            return .consume
        }
        guard modifiers == .option, x.isFinite, y.isFinite, abs(x) > abs(y) else {
            // No cancellation of a vertical scroll or of another shortcut.
            if !phase.contains(.mayBegin) { self = OptionScrollGesture() }
            return .pass
        }
        lastTime = time
        tracking = true
        suppressMomentum = !phase.isEmpty
        guard case .step(let direction)? = wheel.receive(x: x, y: y, phase: phase, momentum: momentum,
                                                         precise: precise, time: time) else { return .consume }
        return .step(direction)
    }
}

extension ScrollingViewport {
    /// One horizontal tick moves focus once, including columns already visible.
    /// The fixed column occupies its physical edge of the cycle.
    func wrappedColumn(from window: Window?, step: Int) -> Window? {
        guard step == 1 || step == -1, columns.count + (pin == nil ? 0 : 1) > 1 else { return nil }
        let current = window.flatMap { $0.childBelow(root) == nil ? nil : $0 } ?? focusedWindow
        guard let current else { return nil }
        if pin != nil { return horizontalDestination(from: current, right: step > 0, wrap: true) }
        guard let i = columnIndex(of: current) else { return nil }
        return columns[(i + step + columns.count) % columns.count].mostRecentLiveTilingWindow
    }
}

/// A scroll-only tap exists only while a scrolling display can actually step.
/// Never run AX work, read titles, or enumerate windows inside an event callback.
@MainActor
enum ScrollingWheelInput {
    struct Target {
        let display: Int
        let bounds: CGRect
        let workspace: Workspace

        @MainActor init?(_ workspace: Workspace, _ view: ScrollingViewport) {
            guard view.columns.count > 1 || view.pin != nil,
                  workspace.toLiveFocus().windowOrNil?.isFullscreen != true else { return nil }
            let monitor = workspace.workspaceMonitorInfo
            display = monitor.monitorAppKitNsScreenScreensId
            bounds = CGRect(origin: monitor.visibleRect.topLeftCorner.asCGPoint, size: monitor.visibleRect.size)
            self.workspace = workspace
        }

        @MainActor func navigate(_ step: Int) -> Bool {
            guard config.desks.optionScroll, DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
                  currentlyManipulatedWithMouseWindowId == nil, !GroupDrag.shared.hasPendingPress,
                  DeskTree.active.workspaces[workspace.name] === workspace, workspace.isVisible,
                  workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId == display,
                  workspace.zoomedGroupScope == nil, workspace.centerFocusedWindow == nil,
                  workspace.toLiveFocus().windowOrNil?.isFullscreen != true,
                  let view = workspace.scrollingViewport,
                  let next = view.wrappedColumn(from: workspace.toLiveFocus().windowOrNil, step: step),
                  next.nodeWorkspace === workspace, DeskActions.canRestore(next) else { return false }
            return next.focusWindow()
        }
    }

    private static var targets: [Target] = []
    private static var tap: CFMachPort?
    private static var gesture = OptionScrollGesture()
    private static weak var current: Workspace?

    static func reset() {
        targets.removeAll()
        current = nil
        gesture = OptionScrollGesture()
        if let tap {
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
    }

    static func update(_ projections: [Workspace: WorkspaceProjection]) {
        guard config.desks.optionScroll, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
              LocalClient.fixtureID == nil, !isUnitTest, !DeskActions.restoringNativeSpace else { reset(); return }
        targets = projections.compactMap { workspace, projection in
            projection.scrolling.flatMap { Target(workspace, $0) }
        }
        guard !targets.isEmpty else { reset(); return }
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
        guard let port = unsafe CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, _ in
                let consume = MainActor.assumeIsolated {
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        ScrollingWheelInput.gesture = OptionScrollGesture()
                        if let tap = ScrollingWheelInput.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                        return false
                    }
                    return type == .scrollWheel && ScrollingWheelInput.capture(event)
                }
                return consume ? nil : unsafe Unmanaged.passUnretained(event)
            }, userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private static func capture(_ event: CGEvent) -> Bool {
        guard event.flags.contains(.maskAlternate) || current != nil else { return false }
        guard let target = targets.first(where: { $0.bounds.contains(event.location) }),
              config.desks.optionScroll, TrayMenuModel.shared.isEnabled,
              DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace, !WindowDeck.shared.isVisible,
              currentlyManipulatedWithMouseWindowId == nil, !GroupDrag.shared.hasPendingPress,
              NSEvent.pressedMouseButtons == 0, let wheel = NSEvent(cgEvent: event) else {
            current = nil
            gesture = OptionScrollGesture()
            return false
        }
        let pid = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID))
        if let pid, pid > 0, AgentTerminal.shared.owns(pid: pid) {
            current = nil
            gesture = OptionScrollGesture()
            return false
        }
        if current !== target.workspace {
            gesture = OptionScrollGesture()
            current = target.workspace
        }
        let result = gesture.receive(x: wheel.scrollingDeltaX, y: wheel.scrollingDeltaY, flags: wheel.modifierFlags,
                                     phase: wheel.phase, momentum: wheel.momentumPhase,
                                     precise: wheel.hasPreciseScrollingDeltas, time: wheel.timestamp)
        switch result {
            case .pass:
                if !event.flags.contains(.maskAlternate) { current = nil }
                return false
            case .consume: return true
            case .step(let step):
                let delta = config.desks.invertOptionScroll ? -step : step
                Task.startUnstructured { @MainActor in
                    guard let token = RunSessionGuard.isServerEnabled, !WindowDeck.shared.isVisible else { return }
                    try await runLightSession(.menuBarButton, token) { _ = target.navigate(delta) }
                }
                return true
        }
    }
}
