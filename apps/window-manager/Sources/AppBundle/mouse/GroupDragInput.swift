import AppKit
import Common

/// Only intercept the left button in a managing session. The annotated
/// stream identifies the actual receiver even when a panel covers a tile.
@MainActor
enum GroupDragInput {
    enum Delivery {
        case forward
        case consume
        case click(CGEvent)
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
            tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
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

    /// Keep a native resize rim. Never substitute a tile by geometry alone
    /// when a popup, sheet, the Deck or a floating window is in front of it.
    static func receiver(_ event: CGEvent) -> CGWindowID? {
        for field in [CGEventField.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, .mouseEventWindowUnderMousePointer] {
            let id = event.getIntegerValueField(field)
            if id != 0 { return CGWindowID(exactly: id) }
        }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return nil }
        return frontWindow(rows, at: event.location)
    }

    static func frontWindow(_ rows: [[String: Any]], at point: CGPoint) -> CGWindowID? {
        for row in rows {
            guard (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let raw = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  frame.contains(point) else { continue }
            return row[kCGWindowNumber as String] as? CGWindowID
        }
        return nil
    }
}
