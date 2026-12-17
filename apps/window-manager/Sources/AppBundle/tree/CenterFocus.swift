import Common

/// Center Focus temporarily projects a single leaf over the existing split or Group Zoom.
/// The workspace tree remains the source of truth for keyboard navigation.
@MainActor
struct WorkspaceProjection {
    let zoom: GroupScope?
    let centered: Window?

    func suppresses(_ window: Window) -> Bool {
        if let centered { return window !== centered && window.isConventionalWindow }
        return zoom?.isSuppressed(window) == true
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
        return WorkspaceProjection(zoom: zoomedGroupScope, centered: centerFocusedWindow)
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
