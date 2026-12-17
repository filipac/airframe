import AirframeProtocol
import AppKit
import Common

@MainActor var currentlyManipulatedWithMouseWindowId: OpaqueWindowId? = nil
// An isolated fixture consists only of nonactivating, click-through windows.
// Never let unrelated activity on the user's desktop steer a test drag.
var isLeftMouseButtonDown: Bool { LocalClient.fixtureID == nil && NSEvent.pressedMouseButtons & 1 != 0 }

@MainActor
func isManipulatedWithMouse(_ window: Window) async throws -> Bool {
    try await (!window.isHiddenInCorner && // Don't allow to resize/move windows of hidden workspaces
        isLeftMouseButtonDown && window.nodeWorkspace?.centerFocusedWindow == nil && !window.isSuppressedByGroupZoom &&
        (currentlyManipulatedWithMouseWindowId == nil || window.windowId == currentlyManipulatedWithMouseWindowId))
        .andAsync { @Sendable @MainActor in try await getNativeFocusedWindow(.cancellable) == window }
}

/// Same motivation as in monitorFrameNormalized
var mouseLocation: Point { NSEvent.mouseLocation.asMyPoint.withYAxisFlipped }
