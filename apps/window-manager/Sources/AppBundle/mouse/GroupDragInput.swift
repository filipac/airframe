import AppKit
import Common

/// Intercept before WindowServer interprets an Option-press on another
/// application as a request to hide every window of the active app.
@MainActor
enum GroupDragInput {
    enum Delivery {
        case forward
        case consume
        case click(CGEvent)
        case focus(Window)

        /// Replaying Option-down across apps would trigger the hide we just
        /// prevented. Activate the original tile without clicking its controls.
        @MainActor static func shortClick(_ press: CGEvent, on window: Window, frontmostPID: pid_t?) -> Delivery {
            window.app.pid == frontmostPID ? .click(press) : .focus(window)
        }
    }

    private static var tap: CFMachPort?
    private static var enabled: Bool {
        !isUnitTest && !serverArgs.isReadOnly && serverArgs.onlyPID == nil &&
            config.optionDragGroups && config.optionDragAnywhere && TrayMenuModel.shared.isEnabled
    }

    static func configure() {
        guard enabled else {
            // Finish swallowing a cancelled press before releasing the tap.
            if let tap, !GroupDrag.shared.hasPendingPress {
                CFMachPortInvalidate(tap)
                self.tap = nil
            }
            return
        }
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = 1 << CGEventType.leftMouseDown.rawValue |
            1 << CGEventType.leftMouseDragged.rawValue | 1 << CGEventType.leftMouseUp.rawValue
        guard let port = unsafe CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { proxy, type, event, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated {
                        GroupDrag.shared.cancel()
                        if let tap = GroupDragInput.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    }
                    return unsafe Unmanaged.passUnretained(event)
                }
                // The run-loop source below delivers callbacks on the main thread.
                let consume = MainActor.assumeIsolated {
                    switch GroupDrag.shared.capture(type, event) {
                        case .forward: return false
                        case .consume: return true
                        case .focus(let window):
                            Task { @MainActor in window.nativeFocus() }
                            return true
                        case .click(let press):
                            // Deliver immediately before the real up, after
                            // this tap, with click count and modifiers intact.
                            unsafe press.tapPostEvent(proxy)
                            return false
                    }
                }
                return consume ? nil : unsafe Unmanaged.passUnretained(event)
            }, userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    static func finishedPress() {
        if !enabled { configure() }
    }

    /// The early tap has no annotated window ID. Use AppKit's mouse-down
    /// hit test so click-through overlays are transparent but a popup blocks
    /// the tile underneath. AppKit expects the global bottom-left origin.
    static func receiver(
        _ event: CGEvent,
        hitTest: (CGPoint) -> Int = { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: 0) },
    ) -> CGWindowID? {
        let annotated = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
        if annotated != 0 { return CGWindowID(exactly: annotated) }
        let number = hitTest(event.unflippedLocation)
        return number > 0 ? CGWindowID(exactly: number) : nil
    }
}
