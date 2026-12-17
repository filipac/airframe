import AppKit
import Carbon
import Common

/// Keep IPC with Ghostty off the manager's main actor. Only the Quick Terminal
/// identifier is eligible for geometry writes, never an ordinary Ghostty window.
actor AgentTerminalPanel {
    enum State: Equatable {
        case hidden
        case visible(CGRect)
    }

    private let app: AXUIElement
    private let pid: pid_t
    private var window: AXUIElement?
    private var nativeID: CGWindowID?

    init(pid: pid_t) {
        self.pid = pid
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.18)
        app = element
    }

    func state() -> State? {
        guard let windows = app.get(Ax.windowsAttr) else { return nil }
        guard let (native, panel) = windows.first(where: { $0.ax.get(Ax.identifierAttr) == AgentTerminalIdentity.identifier }) else {
            window = nil
            nativeID = nil
            return .hidden
        }
        guard let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, native) as? [[String: Any]])?.first,
              let owner = row[kCGWindowOwnerPID as String] as? NSNumber, owner.int32Value == pid else { return nil }
        guard row[kCGWindowIsOnscreen as String] as? Bool == true else {
            window = nil
            nativeID = nil
            return .hidden
        }
        AXUIElementSetMessagingTimeout(panel, 0.12)
        guard let point = panel.get(Ax.topLeftCornerAttr), let size = panel.get(Ax.sizeAttr) else { return nil }
        window = panel
        nativeID = native
        return .visible(CGRect(origin: point.asCGPoint, size: size))
    }

    /// During a mouse resize, follow the last verified panel without
    /// querying the AX window list or writing geometry back to Ghostty.
    func liveFrame() -> CGRect? {
        guard let nativeID,
              let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, nativeID) as? [[String: Any]])?.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let value = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: value as CFDictionary)
    }

    func apply(_ frame: CGRect, from current: CGRect?) {
        guard let window else { return }
        if current?.size != frame.size { window.set(Ax.sizeAttr, frame.size) }
        if current?.origin != frame.origin || current?.size != frame.size {
            window.set(Ax.topLeftCornerAttr, frame.origin.asMyPoint)
        }
    }

    func animate(_ frame: CGRect, from initial: CGRect, opening: Bool, durationMS: Int,
                 onFrame: @MainActor @Sendable (CGRect) -> Void) async {
        var current = initial
        let start = ProcessInfo.processInfo.systemUptime
        let duration = Double(durationMS) / 1000
        repeat {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let progress = duration > 0 && !Task.isCancelled ? min(1, elapsed / duration) : 1
            let next = AgentTerminalGeometry.zoom(frame, progress: opening ? progress : 1 - progress)
            apply(next, from: current)
            await onFrame(next)
            current = next
            if progress >= 1 { return }
            try? await Task.sleep(for: .milliseconds(12))
        } while true
    }

    /// Ghostty exposes View → Quick Terminal through the application's AX
    /// menu. Resolve it inside this process only. The View menu may also be
    /// localized or absent when the helper has no Dock icon.
    func reloadConfiguration() -> Bool {
        pressMenuItem(menuTitle: "Ghostty", itemTitle: "Reload Configuration")
    }

    private func pressQuickTerminal() -> Bool {
        pressMenuItem(menuTitle: "View", itemTitle: "Quick Terminal")
    }

    private func pressMenuItem(menuTitle: String, itemTitle: String) -> Bool {
        var value: AnyObject?
        guard unsafe AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let menuBar = value as! AXUIElement
        let children = Ax.ReadableAttrImpl<[AXUIElement]>(key: kAXChildrenAttribute, getter: { $0 as? [AXUIElement] })
        guard let view = menuBar.get(children)?.first(where: { $0.get(Ax.titleAttr) == menuTitle }),
              let menu = view.get(children)?.first,
              let item = menu.get(children)?.first(where: { $0.get(Ax.titleAttr) == itemTitle }),
              item.pid == pid, item.get(Ax.enabledAttr) != false else { return false }
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // A timeout may mean the request was delivered. Never send two toggles.
        return result == .success || result == .cannotComplete
    }

    /// The local F20 binding is confined to this private Ghostty launch.
    /// Ghostty ignores local bindings when inactive, so activate only the
    /// verified process. No event is posted to the system event stream.
    @MainActor static func requestToggle(
        _ process: NSRunningApplication,
        owner: AgentTerminalIdentity,
        panel: AgentTerminalPanel,
        opening: Bool,
    ) async -> Bool {
        guard !isUnitTest, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
              AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              AgentTerminalIdentity(process) == owner else { return false }
        // QuickTerminalController captures the frontmost app when it opens
        // in the background and unconditionally activates it on hide. Make
        // Ghostty active before opening so Airframe alone owns the handoff.
        if opening, !(await activate(process, owner: owner)) { return false }
        if await panel.pressQuickTerminal() { return true }
        guard await activate(process, owner: owner), !IsSecureEventInputEnabled(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_F20), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_F20), keyDown: false) else { return false }
        down.flags = []
        up.flags = []
        down.postToPid(owner.pid)
        up.postToPid(owner.pid)
        return true
    }

    @MainActor private static func activate(_ process: NSRunningApplication, owner: AgentTerminalIdentity) async -> Bool {
        guard AgentTerminalIdentity(process) == owner else { return false }
        if !process.isActive {
            process.activate()
            for _ in 0..<12 {
                if process.isActive { break }
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
            }
        }
        return process.isActive && AgentTerminalIdentity(process) == owner && !Task.isCancelled
    }
}
