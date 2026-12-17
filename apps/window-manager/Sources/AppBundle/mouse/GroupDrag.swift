import AppKit
import Carbon
import Common

/// Option also copies files, selects text and resizes from the center. Only
/// take ownership once the *window itself* has translated without resizing.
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

    init(_ origin: GroupDragOrigin) { self.origin = origin }

    mutating func preview(at point: Point) -> GroupDropPreview? {
        if hover?.point != point {
            hover = (point, GroupDrop(origin, at: point))
        }
        return hover?.plan?.preview
    }

    func release(at point: Point, motion: GroupDragMotion, flags: NSEvent.ModifierFlags) -> GroupDrop? {
        guard motion.dragging, !motion.cancelled, GroupDragMotion.matches(flags) else { return nil }
        // A fast release may arrive before the first tracker tick or just
        // across a slot boundary. Revalidate even cached plans on commit.
        if let hover, hover.point == point { return hover.plan }
        return GroupDrop(origin, at: point)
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

        @MainActor init(_ origin: GroupDragOrigin, window: MacWindow, native: CGWindowID, motion: GroupDragMotion) {
            self.target = GroupDragTarget(origin)
            self.window = window
            self.native = native
            self.motion = motion
        }

        @MainActor var bounds: CGRect? {
            guard MacWindow.allWindowsMap[window.windowId] === window,
                  window.macApp.nativeWindowId(of: window.windowId) == native else { return nil }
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

    func mouseDown(_ event: NSEvent) {
        if let session { stop(session) }
        guard config.optionDragGroups, GroupDragMotion.matches(event.modifierFlags),
              TrayMenuModel.shared.isEnabled, !WindowDeck.shared.isVisible,
              currentlyManipulatedWithMouseWindowId == nil, !DeskActions.restoringNativeSpace,
              let cg = event.cgEvent else { return }
        let point = cg.location.asMyPoint
        let workspace = point.monitorApproximation.visibleWorkspace
        let id = cg.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
        let hit: Window?
        if id > 0 {
            // A floating panel or another app may cover a tile. Never arm
            // the tile underneath a known, different native window.
            guard let native = UInt32(exactly: id) else { return }
            hit = workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.first { node in
                guard let mac = node as? MacWindow else { return false }
                return mac.macApp.nativeWindowId(of: mac.windowId) == native
            }
        } else {
            hit = point.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
        }
        guard let window = hit as? MacWindow, window.macApp.transitionTarget(window.windowId) == nil,
              let origin = GroupDragOrigin(window),
              let native = window.macApp.nativeWindowId(of: window.windowId), DeskActions.canPosition(window),
              let frame = Self.bounds(native, owner: window.app.pid), frame.contains(cg.location) else { return }
        let drag = Session(origin, window: window, native: native, motion: .init(start: cg.location, frame: frame))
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
                if !isLeftMouseButtonDown {
                    // A global mouse-up is normally delivered on the next run
                    // loop turn. If lost (lock, Mission Control), never commit.
                    try? await Task.sleep(for: .milliseconds(90))
                    if self.session === drag {
                        self.stop(drag)
                        scheduleCancellableCompleteRefreshSession(.resetManipulatedWithMouse)
                    }
                    break
                }
                if !drag.motion.cancelled, !GroupDragMotion.matches(NSEvent.modifierFlags) { self.cancel() }
                self.track(drag, at: mouseLocation)
                // Title-bar tracking needs immediate feedback. An Option-click
                // inside a document can wait for the next pair of frames.
                try? await Task.sleep(for: .milliseconds(drag.motion.dragging ? 16 : 32))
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
        let point = event.cgEvent?.location.asMyPoint ?? mouseLocation
        let frame = drag.bounds
        if let frame { _ = drag.motion.observe(frame, pointer: point.asCGPoint) }
        stop(drag)
        guard drag.motion.dragging else { return false }
        guard let token: RunSessionGuard = .isServerEnabled else { return true }
        let drop = drag.target.release(at: point, motion: drag.motion, flags: event.modifierFlags)
        invalidateLayout()
        if let frame, drag.target.origin.isCurrent {
            // Animate from where the user released the title bar, including
            // snap-back on cancellation. Never animate from a stale tile.
            drag.window.macApp.cancelFrame(drag.window.windowId)
            drag.window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: frame.minX, topLeftY: frame.minY,
                                                            width: frame.width, height: frame.height)
        }
        Task.startUnstructured { @MainActor in
            try await runLightSession(.groupDragEnded(drag.window.windowId), token) {
                guard let drop, frame != nil, self.session == nil, config.optionDragGroups,
                      TrayMenuModel.shared.isEnabled, DeskActions.canPosition(drag.window),
                      MacWindow.allWindowsMap[drag.window.windowId] === drag.window,
                      drag.window.macApp.nativeWindowId(of: drag.window.windowId) == drag.native else { return }
                drop.commit()
            }
        }
        return true
    }

    private func stop(_ drag: Session) {
        session = nil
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
