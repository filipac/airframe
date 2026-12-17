import AppKit
import Common

/// A passive tint over each inactive tile. No events, image capture or
/// modifications to the application's own window attributes.
@MainActor
final class ScrollingDimmer {
    struct Target: Equatable {
        let window: OpaqueWindowId
        let native: UInt32
        let rect: CGRect
        let opacity: Int
    }

    private var panels: [UInt32: NSPanel] = [:]
    private var pending: Task<Void, Never>?
    private var desired: [Target] = []

    static func inactiveTiles(_ workspace: Workspace, focused: Window) -> [Window] {
        guard workspace.isVisible, workspace.scrollingEnabled, workspace.dimPercent > 0,
              !workspace.isGroupZoomed, workspace.centerFocusedWindow == nil,
              focused.nodeWorkspace === workspace, !focused.isFullscreen, !focused.isFloating,
              !focused.isHiddenInCorner else { return [] }
        return workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.filter {
            $0 !== focused && !$0.isHiddenInCorner && !$0.isFullscreen && $0.lastAppliedLayoutPhysicalRect != nil
        }
    }

    func reset() {
        pending?.cancel()
        pending = nil
        desired = []
        for panel in panels.values { panel.orderOut(nil) }
        panels.removeAll()
    }

    func update(_ workspace: Workspace, focused: MacWindow, animated: Bool) {
        guard workspace.dimPercent > 0, !isStartup, !DeskActions.restoringNativeSpace,
              !DeskActions.suspended, !isLeftMouseButtonDown else {
            if !desired.isEmpty { reset() }
            return
        }
        let display = workspace.workspaceMonitorInfo.visibleRect.appKitFrame(primaryHeight: mainMonitorInfo.height)
        let targets = Self.inactiveTiles(workspace, focused: focused).compactMap { leaf -> Target? in
            guard let window = leaf as? MacWindow, DeskActions.canPosition(window),
                  let native = window.macApp.nativeWindowId(of: window.windowId),
                  let rect = window.lastAppliedLayoutPhysicalRect else { return nil }
            let frame = rect.appKitFrame(primaryHeight: mainMonitorInfo.height).intersection(display)
            guard !frame.isEmpty, frame.width >= 24, frame.height >= 24 else { return nil }
            return Target(window: window.windowId, native: native, rect: frame, opacity: workspace.dimPercent)
        }
        guard desired != targets else { return }
        pending?.cancel()
        pending = nil
        // Discard the old shapes before the windows start moving. During
        // rapid navigation there is only one deferred task for the strip.
        let keep = Set(targets.filter { desired.contains($0) }.map(\.native))
        for id in panels.keys where !keep.contains(id) { panels.removeValue(forKey: id)?.orderOut(nil) }
        desired = targets
        guard !targets.isEmpty else { return }
        let duration = animated ? config.effects.durationMS : 0
        pending = Task { @MainActor [weak self, weak workspace, weak focused] in
            if duration > 0 { try? await Task.sleep(for: .milliseconds(duration)) }
            guard !Task.isCancelled, let self else { return }
            defer { self.pending = nil }
            guard let workspace, let focused, globalFocus.windowOrNil === focused, workspace.isVisible,
                  !DeskActions.suspended, !DeskActions.restoringNativeSpace, !isLeftMouseButtonDown,
                  TrayMenuModel.shared.isEnabled else { self.reset(); return }
            for target in targets {
                guard let mac = MacWindow.allWindowsMap[target.window], !mac.isHiddenInCorner,
                      mac.nodeWorkspace === workspace, mac.macApp.nativeWindowId(of: target.window) == target.native
                else { self.reset(); return }
                let panel = self.panels[target.native] ?? Self.makePanel()
                self.panels[target.native] = panel
                if panel.frame != target.rect { panel.setFrame(target.rect, display: false) }
                panel.alphaValue = CGFloat(target.opacity) / 100
                panel.order(.above, relativeTo: Int(target.native))
            }
        }
    }

    static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .normal
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        let tint = NSView()
        tint.setAccessibilityElement(false)
        tint.wantsLayer = true
        tint.layer?.cornerRadius = 13
        tint.layer?.backgroundColor = NSColor.black.cgColor
        panel.contentView = tint
        return panel
    }
}
