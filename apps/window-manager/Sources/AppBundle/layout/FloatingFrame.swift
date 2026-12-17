import AppKit
import Common

extension Rect {
    func fittingFloatingFrame(in screen: Rect) -> Rect {
        let w = min(width, screen.width)
        let h = min(height, screen.height)
        return Rect(topLeftX: min(max(minX, screen.minX), screen.maxX - w),
                    topLeftY: min(max(minY, screen.minY), screen.maxY - h), width: w, height: h)
    }
}

extension Window {
    /// Queue the destination in the layout pass used by tiled windows. Repeated
    /// keystrokes build on the last requested endpoint, even during a transition.
    @MainActor
    func adjustFloatingFrame(in workspace: Workspace, _ io: CmdIo, change: (Rect) -> Rect) async -> BinaryExitCode {
        let tree = DeskTree.active
        guard isFloating, !isFullscreen, workspace.centerFocusedWindow !== self,
              let original = try? await originalFloatingFrame(.nonCancellable),
              tree === DeskTree.active, nodeWorkspace === workspace, isFloating, !isFullscreen,
              workspace.centerFocusedWindow !== self, lifeStatus.isInhabited else {
            return .fail(io.err("Choose a visible floating window outside fullscreen or Center Focus"))
        }
        if let mac = self as? MacWindow, !DeskActions.canPosition(mac) {
            return .fail(io.err("This window is on another macOS desktop"))
        }
        if lastFloatingFrame == nil { lastFloatingFrame = original }
        let intended = change(pendingFloatingFrame ?? original)
        let destination = intended.fittingFloatingFrame(in: workspace.workspaceMonitorInfo.visibleRect)
        pendingFloatingFrame = destination
        lastFloatingSize = destination.size
        return .succ
    }
}
