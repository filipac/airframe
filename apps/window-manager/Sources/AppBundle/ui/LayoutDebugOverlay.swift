import AirframeProtocol
import AppKit
import Common

/// A value snapshot of the completed layout. Never retain tree nodes, create
/// missing containers, read window titles, or issue extra Accessibility calls.
struct LayoutDebugSnapshot: Equatable {
    struct Entry: Equatable {
        let id: String
        let name: String
        let depth: Int
        let isWindow: Bool
        let focused: Bool
        let detail: String
        // Display-local coordinates, measured from the top left of the usable area.
        var frame: CGRect?
    }

    let desk: String?
    let workspace: String
    let mode: String
    let entries: [Entry]

    @MainActor static func capture(_ workspace: Workspace, focused: Window?) -> Self {
        let display = workspace.workspaceMonitorInfo.visibleRect
        let area = CGRect(origin: display.topLeftCorner.asCGPoint, size: display.size)
        let centered = workspace.centerFocusedWindow
        let zoom = workspace.zoomedGroupScope
        let full = focused?.isFullscreen == true ? focused : nil
        let viewport = centered == nil && zoom == nil ? workspace.scrollingViewport : nil
        let mode = centered != nil ? "Center Focus" : full != nil ? "Fullscreen" : zoom != nil ? "Group Zoom"
            : workspace.scrollingEnabled ? "Scrolling" : "Tiling"

        func local(_ rect: Rect?) -> CGRect? {
            guard let rect else { return nil }
            let clipped = CGRect(origin: rect.topLeftCorner.asCGPoint, size: rect.size).intersection(area)
            guard !clipped.isEmpty else { return nil }
            return clipped.offsetBy(dx: -area.minX, dy: -area.minY)
        }

        var rows: [Entry] = []
        var number = 0
        @MainActor func append(_ node: TreeNode, depth: Int) -> CGRect? {
            if let window = node as? Window {
                guard window.lifeStatus.isInhabited else { return nil }
                let hidden = window.isHiddenInCorner || (full != nil && full !== window)
                    || (centered != nil && centered !== window) || zoom?.isSuppressed(window) == true
                    || viewport?.isSuppressed(window) == true
                let floating = window.isFloating
                let rect = window.lastAppliedLayoutPhysicalRect ?? (floating ? window.lastFloatingFrame : nil)
                let frame = hidden ? nil : local(rect)
                let detail: String
                if hidden {
                    if viewport?.isSuppressed(window) == true, let root = viewport?.root,
                       let branch = window.childBelow(root), let index = viewport?.columns.firstIndex(of: branch),
                       viewport?.geometry.range.contains(index) == false {
                        detail = "Offscreen"
                    } else if (window.parent as? TilingContainer)?.isTabGroup == true && centered == nil && zoom == nil {
                        detail = "Inactive tab"
                    } else {
                        detail = "Hidden"
                    }
                } else if viewport?.isPinned(window) == true {
                    detail = "Pinned"
                } else if floating {
                    detail = "Floating"
                } else {
                    detail = frame == nil ? "Unplaced" : ""
                }
                rows.append(Entry(id: "W\(window.windowId)", name: window.app.name ?? "Window", depth: depth,
                                  isWindow: true, focused: window === focused, detail: detail, frame: frame))
                return frame
            }
            guard let group = node as? TilingContainer, group.lifeStatus == .alive else { return nil }
            let index = rows.count
            number += 1
            let axis = group.orientation == .h ? "Horizontal" : "Vertical"
            let kind = group.isTabGroup ? "Tabs" : axis + (group.layout == .tiles ? " split" : " accordion")
            rows.append(Entry(id: "N\(number)", name: kind, depth: depth, isWindow: false,
                              focused: focused?.childBelow(group) != nil, detail: "", frame: nil))
            var union = CGRect.null
            for child in group.children {
                if let rect = append(child, depth: depth + 1) { union = union.union(rect) }
            }
            if rows.count == index + 1 {
                rows.removeLast()
                number -= 1
                return nil
            }
            // Ancestors bypassed by zoom or centering still have old frames.
            // Derive their extent from the leaves actually on this display.
            guard !union.isNull else { return nil }
            if centered == nil, full == nil, zoom == nil, let actual = local(group.lastAppliedLayoutPhysicalRect) {
                union = actual
            }
            rows[index].frame = union
            return union
        }
        for child in workspace.children where child is TilingContainer {
            _ = append(child, depth: 0)
        }
        for container in workspace.children where container is FloatingWindowsContainer {
            for window in container.children { _ = append(window, depth: 0) }
        }
        return Self(desk: DeskActions.state?.active, workspace: workspace.name, mode: mode, entries: rows)
    }
}

@MainActor
final class LayoutDebugOverlay: ObservableObject {
    static let shared = LayoutDebugOverlay()
    @Published var isEnabled = false {
        didSet {
            if isEnabled { update() } else { dismiss() }
        }
    }
    private var panel: NSPanel?
    private var last: LayoutDebugSnapshot?

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        last = nil
    }

    func update() {
        guard isEnabled, !isUnitTest, !serverArgs.isReadOnly, serverArgs.onlyPID == nil,
              LocalClient.fixtureID == nil, TrayMenuModel.shared.isEnabled, DesktopState.shared.ready,
              !DeskActions.suspended, !DeskActions.restoringNativeSpace else { dismiss(); return }
        let focus = globalFocus
        let workspace = focus.workspace
        guard workspace.isVisible else { dismiss(); return }
        let frame = workspace.workspaceMonitorInfo.visibleRect.appKitFrame(primaryHeight: mainMonitorInfo.height)
        let snapshot = LayoutDebugSnapshot.capture(workspace, focused: focus.windowOrNil)
        guard snapshot != last || frame != panel?.frame || panel?.isVisible != true else { return }
        let window = panel ?? Self.makePanel()
        panel = window
        last = snapshot
        if window.frame != frame { window.setFrame(frame, display: false) }
        window.contentView = LayoutDebugView(snapshot, size: frame.size)
        if !window.isVisible { window.orderFrontRegardless() }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .init(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        panel.animationBehavior = .none
        panel.setAccessibilityElement(false)
        return panel
    }
}
