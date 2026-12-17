import AppKit
import Carbon
import Common
import HotKey

/// A linked desk must follow the actual macOS selection, even when the target
/// desktop is empty and there is no window to raise. Use Mission Control's
/// normal shortcut and observe each step before committing a new desk tree.
@MainActor
struct NativeSpaceSwitch {
    enum Direction: Int {
        case left = -1, right = 1

        var key: CGKeyCode { CGKeyCode(self == .left ? kVK_LeftArrow : kVK_RightArrow) }
        var shortcut: String { self == .left ? "Control–Left Arrow" : "Control–Right Arrow" }
        private var preference: String { self == .left ? "79" : "81" }

        // macOS omits unmodified defaults and can store just the enabled bit.
        func usesDefaultShortcut(_ shortcuts: [String: Any]) -> Bool {
            guard let item = shortcuts[preference] else { return true }
            guard let entry = item as? [String: Any], entry["enabled"] as? Bool == true else { return false }
            guard let value = entry["value"] else { return true }
            guard let data = value as? [String: Any], let keys = data["parameters"] as? [Int],
                  keys.count == 3, keys[1] == Int(key), let flags = UInt64(exactly: keys[2]) else { return false }
            return CGEventFlags(rawValue: flags).subtracting([.maskSecondaryFn, .maskNumericPad]) == .maskControl
        }

        func events() -> (CGEvent, CGEvent)? {
            guard let source = CGEventSource(stateID: .hidSystemState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return nil }
            // Match both hardware arrow bits. Leave out modifiers held for
            // the Airframe shortcut itself, such as Option in desk next.
            down.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
            up.flags = down.flags
            return (down, up)
        }
    }

    let inventory: @MainActor () -> NativeSpaceInventory?
    let post: @MainActor (Direction, NativeSpaceInventory.Display) async -> String?
    let wait: @MainActor (Duration) async throws -> Void
    var isAnimating: @MainActor (String) -> Bool = { _ in false }

    static var live: NativeSpaceSwitch {
        NativeSpaceSwitch(
            inventory: { isUnitTest ? nil : NativeSpaces.inventory() },
            post: { direction, display in
                guard !isUnitTest, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
                      TrayMenuModel.shared.isEnabled, AXIsProcessTrusted(), !IsSecureEventInputEnabled() else {
                    return "Mission Control is unavailable. Check Accessibility and close any secure input fields."
                }
                if NSScreen.screensHaveSeparateSpaces && NSScreen.screens.count > 1 {
                    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
                          screen.localizedName == display.name else {
                        return "Move the pointer to \(display.name) to switch its desktop."
                    }
                }
                let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
                let shortcuts = domain?["AppleSymbolicHotKeys"] as? [String: Any] ?? [:]
                let bindings = activeMode.flatMap { config.modes[$0] }?.bindings.values
                guard direction.usesDefaultShortcut(shortcuts),
                      bindings?.contains(where: { $0.keyCode.carbonKeyCode == UInt32(direction.key) && $0.modifiers == .control }) != true,
                      let (down, up) = direction.events() else {
                    return "Enable \(direction.shortcut) for Mission Control and leave it free in Airframe, or swipe between desktops."
                }
                down.post(tap: .cghidEventTap)
                // A zero-duration press can be coalesced by Mission Control.
                // Always release the arrow, including if this task is cancelled.
                try? await Task.sleep(for: .milliseconds(40))
                up.post(tap: .cghidEventTap)
                return nil
            },
            wait: { try await Task.sleep(for: $0) },
            isAnimating: NativeSpaces.isAnimating,
        )
    }

    func navigate(from route: DeskLinks, to target: UInt64) async -> String? {
        let display = route.display
        let changed = "The desktop selection or order changed. Check the current desk and try again."
        guard let start = display.spaces.firstIndex(where: { $0.id == display.current }),
              let end = display.spaces.firstIndex(where: { $0.id == target }), start != end,
              display.spaces[min(start, end)...max(start, end)].allSatisfy({ $0.type == 0 }) else {
            return "Use Mission Control to switch across a fullscreen Space."
        }

        func current(_ snapshot: NativeSpaceInventory) -> UInt64? {
            guard route.separate == snapshot.separateDisplays,
                  let match = snapshot.displays.first(where: { $0.id == display.id }),
                  match.spaces == display.spaces, match.isMain == display.isMain else { return nil }
            return match.current
        }

        let direction: Direction = start < end ? .right : .left
        // Bound the command even if macOS stops accepting shortcuts mid-route.
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(2300))
        for index in stride(from: start, to: end, by: direction.rawValue) {
            let source = display.spaces[index].id
            let destination = display.spaces[index + direction.rawValue].id
            guard !Task.isCancelled, let before = inventory(), let selected = current(before) else { return changed }
            if selected == target { return nil }
            guard selected == source, ContinuousClock.now < deadline else { return changed }
            guard !isAnimating(display.id) else { return "Wait for the current desktop transition to finish." }
            if let error = await post(direction, display) { return error }

            // Do not resend a key when confirmation is slow. Wait for the
            // selection to settle before sending another one or restoring AX.
            var confirmed = false
            for ms in [50, 80, 120, 160, 220, 320, 420] {
                do { try await wait(.milliseconds(ms)) } catch { return changed }
                guard !Task.isCancelled, ContinuousClock.now < deadline else { break }
                guard let snapshot = inventory() else { continue }
                guard let observed = current(snapshot) else { return changed }
                if observed == destination {
                    if isAnimating(display.id) { continue }
                    confirmed = true
                    break
                }
                if observed != source { return changed }
            }
            guard confirmed else {
                return "macOS did not confirm the desktop switch. Check \(direction.shortcut) in Mission Control."
            }
            do { try await wait(.milliseconds(destination == target ? 120 : 350)) } catch { return changed }
        }
        guard !Task.isCancelled, let last = inventory(), current(last) == target, !isAnimating(display.id) else { return changed }
        return nil
    }
}
