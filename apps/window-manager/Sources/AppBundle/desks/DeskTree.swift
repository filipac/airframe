import AppKit
import Common

/// A desk owns a full layout on every display. The AX application registry and the
/// hotkey controller are shared. Switching this reference never rebuilds a split.
@MainActor
final class DeskTree {
    static var active = DeskTree()
    var workspaces: [String: Workspace] = [:]
    var monitors: [Point: Monitor] = [:]
    var windows: [OpaqueWindowId: MacWindow] = [:]
    lazy var minimized = MacosMinimizedWindowsContainer()
    lazy var popups = MacosPopupWindowsContainer()
    var closed = FrozenWorld(monitors: [], windowIds: [])
    var focus: DeskFocus?
    // Cleared only after the first complete window inventory on this desk.
    var initialWorkspaces: [Point: String]?
    var windowList: [Window] {
        workspaces.values.flatMap(\.allLeafWindowsRecursive)
    }

    /// The caller must never suspend while a temporary desk is installed.
    func withTree<T>(_ body: () -> T) -> T {
        let saved = Self.active
        Self.active = self
        defer { Self.active = saved }
        return body()
    }

    func activate() {
        guard self !== Self.active else { return }
        Self.active.focus = DeskFocus.capture()
        Self.active = self
        gcMonitors()
        DeskFocus.restore(focus)
        if focus == nil {
            prepareInitialWorkspaces()
        } else {
            // A window can have closed or moved while the desk was inactive.
            Workspace.garbageCollectUnusedWorkspaces()
            Workspace.forceAssignWorkspaces()
            _ = setFocus(to: globalFocus)
        }
    }

    /// A transfer keeps the workspace name. Its configured monitor takes priority,
    /// followed by the same physical display if that monitor is still attached.
    func receive(_ window: Window, from source: DeskTree) {
        guard self !== source, let workspace = window.nodeWorkspace else { return }
        let name = workspace.name
        let monitor = workspace.workspaceMonitorInfo
        let wasFloating = window.isFloating
        let wasFocused = source === Self.active && globalFocus.windowOrNil === window
        let successor = source === Self.active ? window.nextFocusAfterRemovingFromGroup() : nil
        _ = window.unbindFromParent()
        window.isFullscreen = false
        if let native = window as? MacWindow {
            source.windows.removeValue(forKey: native.windowId)
            windows[native.windowId] = native
        }
        source.closed = FrozenWorld(monitors: [], windowIds: [])
        closed = FrozenWorld(monitors: [], windowIds: [])
        withTree {
            let existing = workspaces[name] != nil
            let destination = Workspace.get(byName: name)
            let displays = globalUnsortedMonitorInfos
            let current = displays.first { $0.rect.topLeftCorner == monitor.rect.topLeftCorner && $0.name == monitor.name }
            if !existing && destination.forceAssignedMonitorInfo == nil,
               let sameDisplay = current ?? displays.filter({ $0.name == monitor.name }).singleOrNil() {
                _ = sameDisplay.bindWorkspace(destination)
            }
            if wasFloating {
                window.bindAsFloatingWindow(to: destination)
            } else {
                window.bind(to: destination.tilingContainerForNewColumn(), adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            }
        }
        if wasFocused {
            if let successor { _ = successor.focusWindow() }
            else { _ = workspace.focusWorkspace() }
        }
    }
}
