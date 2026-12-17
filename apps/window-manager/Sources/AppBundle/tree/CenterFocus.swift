import Common

/// Center Focus temporarily projects a single leaf over the existing split or Group Zoom.
/// The workspace tree remains the source of truth for keyboard navigation.
@MainActor
final class WorkspaceProjection {
    let zoom: GroupScope?
    let centered: Window?
    let scrolling: ScrollingViewport?

    let showsTabs: Bool
    private(set) var tabs: [WindowTabs] = []

    init(zoom: GroupScope?, centered: Window?, scrolling: ScrollingViewport?, enabled: Bool = true) {
        self.zoom = zoom
        self.centered = centered
        self.scrolling = scrolling
        self.showsTabs = enabled && zoom == nil && centered == nil
    }

    /// Record the real group rectangle during recursion. This also covers
    /// nested tiles, asymmetric gaps and the single-window aspect limit.
    func projectTabs(in group: TilingContainer, frame: Rect) -> WindowTabs? {
        guard showsTabs, group.isTabbed, let bar = WindowTabs(group, frame: frame) else { return nil }
        tabs.append(bar)
        return bar
    }

    func suppresses(_ window: Window) -> Bool {
        if let centered { return window !== centered && window.isConventionalWindow }
        if let zoom { return zoom.isSuppressed(window) }
        if let tab = tabs.first(where: { $0.group === window.parent }) { return tab.selected !== window }
        return scrolling?.isSuppressed(window) == true
    }
}

extension Workspace {
    @MainActor var centerFocusedWindow: Window? {
        guard let target = centerFocusTarget, target.nodeWorkspace === self,
              target.isConventionalWindow, target.lifeStatus.isInhabited else { return nil }
        return target
    }

    @MainActor func prepareProjection() async throws -> WorkspaceProjection {
        // A floating panel can take focus without a command. Capture its frame before revealing it.
        while let window = centerFocusedWindow, window.isFloating, window.preCenterFocusFrame == nil {
            let generation = layoutGeneration
            let original = try await window.originalFloatingFrame(.cancellable)
            guard generation == layoutGeneration else { break }
            if centerFocusedWindow === window, window.isFloating {
                if let original { window.preCenterFocusFrame = original }
                else { centerFocusTarget = nil }
            }
        }
        let zoom = zoomedGroupScope
        let centered = centerFocusedWindow
        // Zoom and Center Focus are temporary. Freeze the scroll anchor until
        // normal layout resumes and reveal whichever column then has focus.
        let scrolling = zoom == nil && centered == nil ? prepareScrollingViewport() : nil
        return WorkspaceProjection(zoom: zoom, centered: centered, scrolling: scrolling)
    }
}

extension Window {
    var isConventionalWindow: Bool {
        parent is TilingContainer || parent is FloatingWindowsContainer
    }

    @MainActor var isSuppressedByCenterFocus: Bool {
        guard let centered = nodeWorkspace?.centerFocusedWindow else { return false }
        return self !== centered && isConventionalWindow
    }

    @MainActor func originalFloatingFrame(_ cancellation: CancellationMode) async throws -> Rect? {
        let frame: Rect?
        if let saved = pendingFloatingFrame ?? preCenterFocusFrame ?? preFullscreenFrame ?? preParkFrame ??
            (self as? MacWindow)?.macApp.transitionTarget(windowId) {
            frame = saved
        } else {
            frame = try await getAxRect(cancellation)
        }
        guard let frame, frame.width > 0, frame.height > 0,
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite else { return nil }
        return frame
    }
}
