import AppKit
import Carbon
import Common

/// Title-bar tracking requires a real window translation. For a captured
/// press Airframe controls the translation after the same threshold.
struct GroupDragMotion {
    let start: CGPoint
    let frame: CGRect
    private(set) var dragging = false
    private(set) var cancelled = false

    static func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.option, .command, .control, .shift]) == .option
    }

    mutating func cancel() { cancelled = true }

    func moved(_ point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) >= 4
    }

    func canCapture() -> Bool { frame.insetBy(dx: 7, dy: 7).contains(start) }

    enum Capture: Equatable {
        case click, move(CGPoint), discard
    }

    /// Use the original grab offset even when the pointer leaves the window.
    /// Once the threshold has been crossed, returning to the start is not a click.
    mutating func capture(at point: CGPoint, flags: NSEvent.ModifierFlags) -> Capture {
        guard !cancelled, Self.matches(flags) else { cancel(); return .discard }
        guard dragging || moved(point) else { return .click }
        dragging = true
        return .move(CGPoint(x: frame.minX + point.x - start.x, y: frame.minY + point.y - start.y))
    }

    mutating func observe(_ bounds: CGRect, pointer: CGPoint) -> Bool {
        guard abs(bounds.width - frame.width) <= 1, abs(bounds.height - frame.height) <= 1 else {
            cancel() // A centered resize can initially look like a short translation.
            return false
        }
        guard !dragging else { return true }
        let dx = bounds.minX - frame.minX, dy = bounds.minY - frame.minY
        if moved(pointer), hypot(dx, dy) >= 2, dx * (pointer.x - start.x) + dy * (pointer.y - start.y) > 0 {
            dragging = true
        }
        return true
    }
}

/// Keep the preview tied to the actual hovered node. If the destination
/// closes under a stationary pointer, never drop into its replacement.
@MainActor
struct GroupDragTarget {
    let origin: GroupDragOrigin
    private var hover: (point: Point, plan: GroupDrop?)?

    private let press: Point?
    init(_ origin: GroupDragOrigin, press: Point? = nil) {
        self.origin = origin
        self.press = press
    }

    mutating func preview(at point: Point) -> GroupDropPreview? {
        if hover?.point != point {
            hover = (point, GroupDrop(origin, at: point, from: press))
        }
        return hover?.plan?.preview
    }

    func release(at point: Point, motion: GroupDragMotion, flags: NSEvent.ModifierFlags) -> GroupDrop? {
        guard motion.dragging, !motion.cancelled, GroupDragMotion.matches(flags) else { return nil }
        // A fast release may arrive before the first tracker tick or just
        // across a slot boundary. Revalidate even cached plans on commit.
        if let hover, hover.point == point { return hover.plan }
        return GroupDrop(origin, at: point, from: press)
    }
}

@MainActor
final class GroupDrag {
    static let shared = GroupDrag()
    private init() {}

    private final class Session {
        var target: GroupDragTarget
        let window: MacWindow
        let native: CGWindowID
        var motion: GroupDragMotion
        let press: CGEvent?
        var latest: (pointer: CGPoint, origin: CGPoint)?
        var rendered: CGPoint?

        @MainActor init(_ origin: GroupDragOrigin, window: MacWindow, native: CGWindowID,
                        motion: GroupDragMotion, press: CGEvent?) {
            self.press = press
            self.target = GroupDragTarget(origin, press: motion.start.asMyPoint)
            self.window = window
            self.native = native
            self.motion = motion
        }

        @MainActor var valid: Bool {
            MacWindow.allWindowsMap[window.windowId] === window && window.macApp.nativeWindowId(of: window.windowId) == native
        }

        @MainActor var bounds: CGRect? {
            guard valid else { return nil }
            return GroupDrag.bounds(native, owner: window.app.pid)
        }
    }

    private var session: Session?
    private var keyMonitor: Any?
    private var tracker: Task<Void, Never>?
    private let overlay = GroupDropOverlay()

    private static func bounds(_ id: CGWindowID, owner: pid_t) -> CGRect? {
        guard let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == owner,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let value = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: value as CFDictionary)
    }

    var hasPendingPress: Bool { session?.press != nil }

    func capture(_ type: CGEventType, _ event: CGEvent) -> GroupDragInput.Delivery {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        if type == .leftMouseDown {
            if let stale = session, stale.press != nil { abandon(stale) }
            guard config.optionDragAnywhere, GroupDragMotion.matches(flags), !IsSecureEventInputEnabled(),
                  let press = event.copy(), let drag = makeSession(event, press: press) else { return .forward }
            begin(drag)
            return .consume
        }
        guard let drag = session, let press = drag.press else { return .forward }
        let pointer = event.location
        let decision = drag.motion.capture(at: pointer, flags: flags)
        if case .move(let origin) = decision { drag.latest = (pointer, origin) }
        guard type == .leftMouseUp else { return .consume }
        if !drag.motion.dragging {
            stop(drag)
            guard decision == .click, drag.valid, drag.target.origin.isCurrent, !IsSecureEventInputEnabled(),
                  GroupDragInput.receiver(event) == drag.native else { return .consume }
            return .shortClick(press, on: drag.window, frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        }
        // Never synthesize a click on a real drag, even if it ended before
        // the first frame tick or the destination was rejected.
        complete(drag, at: pointer.asMyPoint, flags: flags, frame: drag.bounds)
        return .consume
    }

    /// The original title-bar path also works if a tap couldn't be installed.
    func mouseDown(_ event: NSEvent) {
        guard !hasPendingPress else { return }
        if let stale = session { abandon(stale) }
        guard GroupDragMotion.matches(event.modifierFlags), let cg = event.cgEvent,
              let drag = makeSession(cg, press: nil) else { return }
        begin(drag)
    }

    private func makeSession(_ cg: CGEvent, press: CGEvent?) -> Session? {
        guard config.optionDragGroups, TrayMenuModel.shared.isEnabled, DesktopState.shared.ready,
              !WindowDeck.shared.isVisible, !DeskActions.restoringNativeSpace, DeskActions.canMoveLayout,
              currentlyManipulatedWithMouseWindowId == nil else { return nil }
        let point = cg.location.asMyPoint
        let workspace = point.monitorApproximation.visibleWorkspace
        let hit: Window?
        if let native = GroupDragInput.receiver(cg) {
            hit = workspace.allInhabitedLeafWindowsRecursive.first { node in
                guard let mac = node as? MacWindow else { return false }
                return mac.macApp.nativeWindowId(of: mac.windowId) == native
            }
        } else {
            guard press == nil else { return nil }
            hit = point.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
        }
        guard let window = hit as? MacWindow, window.macApp.transitionTarget(window.windowId) == nil,
              let origin = GroupDragOrigin(window),
              let native = window.macApp.nativeWindowId(of: window.windowId), DeskActions.canPosition(window),
              let frame = Self.bounds(native, owner: window.app.pid), frame.contains(cg.location) else { return nil }
        let motion = GroupDragMotion(start: cg.location, frame: frame)
        guard press == nil || motion.canCapture() else { return nil }
        return Session(origin, window: window, native: native, motion: motion, press: press)
    }

    private func begin(_ drag: Session) {
        session = drag
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] key in
            if (key.type == .keyDown && key.keyCode == kVK_Escape) ||
                (key.type == .flagsChanged && !GroupDragMotion.matches(key.modifierFlags)) {
                self?.cancel()
            }
        }
        // AppKit doesn't always forward mouseDragged or AXMoved while another
        // process tracks a title bar. Sample only during this Option press.
        tracker = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.session === drag {
                if !isLeftMouseButtonDown && !(drag.press != nil && CGEventSource.buttonState(.hidSystemState, button: .left)) {
                    // A global mouse-up is normally delivered on the next run
                    // loop turn. If lost (lock, Mission Control), never commit.
                    try? await Task.sleep(for: .milliseconds(90))
                    if self.session === drag { self.abandon(drag) }
                    break
                }
                if !drag.motion.cancelled, !GroupDragMotion.matches(NSEvent.modifierFlags) { self.cancel() }
                if drag.press != nil { self.render(drag) }
                else { self.track(drag, at: mouseLocation) }
                // Title-bar tracking needs immediate feedback. An Option-click
                // inside a document can wait for the next pair of frames.
                try? await Task.sleep(for: .milliseconds(drag.press != nil || drag.motion.dragging ? 16 : 32))
            }
        }
    }

    /// The gesture owns all move notifications until release, even after
    /// Escape. Otherwise a late AXMoved would still perform an ordinary swap.
    func ownsMove(_ window: Window) -> Bool { session?.window === window }

    func cancel() {
        session?.motion.cancel()
        overlay.dismiss()
    }

    /// Coalesce high-rate pointer events to at most one AX request per tick.
    /// All UI construction and movement happens outside the event tap.
    private func render(_ drag: Session) {
        guard !drag.motion.cancelled, let latest = drag.latest, drag.rendered != latest.origin else { return }
        guard config.optionDragAnywhere, drag.valid, drag.target.origin.isCurrent, DeskActions.canPosition(drag.window),
              !WindowDeck.shared.isVisible, !IsSecureEventInputEnabled() else { cancel(); return }
        if drag.rendered == nil {
            drag.window.macApp.cancelFrame(drag.window.windowId)
            currentlyManipulatedWithMouseWindowId = drag.window.windowId
            drag.window.nativeFocus()
        }
        drag.rendered = latest.origin
        drag.window.setAxFrame(latest.origin.asMyPoint, nil)
        track(drag, at: latest.pointer.asMyPoint)
    }

    private func track(_ drag: Session, at point: Point) {
        if !drag.motion.dragging {
            guard drag.motion.moved(point.asCGPoint), let frame = drag.bounds else { return }
            guard drag.motion.observe(frame, pointer: point.asCGPoint) else {
                stop(drag)
                return
            }
            guard drag.motion.dragging else { return }
            drag.window.macApp.cancelFrame(drag.window.windowId)
            currentlyManipulatedWithMouseWindowId = drag.window.windowId
        }
        guard !drag.motion.cancelled else { return }
        guard config.optionDragGroups, TrayMenuModel.shared.isEnabled, DeskActions.canMoveLayout else {
            cancel()
            return
        }
        if let preview = drag.target.preview(at: point) { overlay.show(preview) }
        else { overlay.dismiss() }
    }

    /// Return true only for an actual window drag. Native clicks and content
    /// drags follow the same mouse-up / focus path as before.
    func mouseUp(_ event: NSEvent) -> Bool {
        guard let drag = session else { return false }
        guard drag.press == nil else { return true }
        let point = event.cgEvent?.location.asMyPoint ?? mouseLocation
        let frame = drag.bounds
        if let frame { _ = drag.motion.observe(frame, pointer: point.asCGPoint) }
        guard drag.motion.dragging else { stop(drag); return false }
        complete(drag, at: point, flags: event.modifierFlags, frame: frame)
        return true
    }

    private func complete(_ drag: Session, at point: Point, flags: NSEvent.ModifierFlags, frame: CGRect?) {
        stop(drag)
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        let drop = drag.target.release(at: point, motion: drag.motion, flags: flags)
        invalidateLayout()
        if let frame, drag.target.origin.isCurrent {
            // Animate from where the user released the window, including
            // snap-back on cancellation. Never animate from a stale tile.
            drag.window.macApp.cancelFrame(drag.window.windowId)
            drag.window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: frame.minX, topLeftY: frame.minY,
                                                            width: frame.width, height: frame.height)
        }
        Task.startUnstructured { @MainActor in
            try await runLightSession(.groupDragEnded(drag.window.windowId), token) {
                guard let drop, frame != nil, self.session == nil, config.optionDragGroups,
                      drag.press == nil || config.optionDragAnywhere, drag.valid,
                      TrayMenuModel.shared.isEnabled, DeskActions.canPosition(drag.window) else { return }
                drop.commit()
            }
        }
    }

    private func abandon(_ drag: Session) {
        stop(drag)
        if drag.motion.dragging {
            drag.window.macApp.cancelFrame(drag.window.windowId)
            scheduleCancellableCompleteRefreshSession(.resetManipulatedWithMouse)
        }
    }

    private func stop(_ drag: Session) {
        session = nil
        if drag.press != nil { GroupDragInput.finishedPress() }
        tracker?.cancel()
        tracker = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        overlay.dismiss()
        if drag.motion.dragging, currentlyManipulatedWithMouseWindowId == drag.window.windowId {
            currentlyManipulatedWithMouseWindowId = nil
        }
    }
}
