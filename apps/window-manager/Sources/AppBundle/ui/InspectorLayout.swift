import AppKit
import Common

/// A snapshot for the open palette. Keep IDs for validation without retaining
/// live windows or AX objects across a drag, a refresh or a change of desk.
struct InspectorLayout: Equatable {
    struct Member: Equatable {
        let id: OpaqueWindowId
        let identity: ObjectIdentifier
        let parent: ObjectIdentifier
        let name: String
        let pid: pid_t
    }

    struct Group: Equatable {
        let identity: ObjectIdentifier
        let label: String
        let members: [Member]
        let pinned: Bool
        let weight: CGFloat
    }

    let workspace: ObjectIdentifier
    let split: ObjectIdentifier?
    let screen: Int
    let scrolling: Bool
    let focused: OpaqueWindowId?
    let readOnly: Bool
    let horizontal: Bool
    let singleStack: Bool
    let groups: [Group]

    @MainActor init(_ ws: Workspace) {
        workspace = ObjectIdentifier(ws)
        screen = ws.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        scrolling = ws.scrollingEnabled
        focused = globalFocus.windowOrNil?.windowId
        let scope = ws.groupScope
        split = scope.map { ObjectIdentifier($0.container) }
        readOnly = serverArgs.isReadOnly || ws.isGroupZoomed || ws.centerFocusedWindow != nil
            || globalFocus.windowOrNil?.isFullscreen == true
            || scope?.container.mostRecentLiveTilingWindow?.isFullscreen == true
        guard let scope else {
            groups = []
            singleStack = false
            horizontal = true
            return
        }
        let root = scope.container
        // Normalization can lift a final stack into the root. Keep its two
        // outside edges available to pull a member into a new column.
        singleStack = (root.isTabGroup || root.layout == .accordion || root.orientation == .v)
            && scope.branches.count > 1 && scope.branches.allSatisfy { $0 is Window }
        horizontal = singleStack || root.orientation == .h
        let pin = ws.scrollingViewport?.pin?.branch
        let nodes = singleStack ? [root] : scope.branches
        groups = nodes.map { node in
            let members = node.allInhabitedLeafWindowsRecursive.compactMap { window -> Member? in
                guard let parent = window.parent as? TilingContainer else { return nil }
                return Member(id: window.windowId, identity: ObjectIdentifier(window), parent: ObjectIdentifier(parent),
                              name: window.app.name ?? "Window", pid: window.app.pid)
            }
            let label: String
            if let stack = node as? TilingContainer {
                label = stack.isTabGroup ? "Tabs" : stack.layout == .accordion ? "Accordion"
                    : stack.orientation == .v ? "Stack" : "Row"
            } else {
                label = "Tile"
            }
            let weight = node !== root && root.layout == .tiles ? node.getWeight(root.orientation) : 1
            return Group(identity: ObjectIdentifier(node), label: label, members: members, pinned: node === pin, weight: max(1, weight))
        }
    }

    enum Target: Equatable {
        case gap(Int)
        case window(OpaqueWindowId, before: Bool)
    }

    @MainActor
    private func resolve(_ id: OpaqueWindowId, _ target: Target) -> (Window, GroupPlacement, String)? {
        let ws = globalFocus.workspace
        guard !readOnly, DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace,
              currentlyManipulatedWithMouseWindowId == nil, !GroupDrag.shared.hasPendingPress,
              ws.isVisible, DeskTree.active.workspaces[ws.name] === ws, InspectorLayout(ws) == self,
              let scope = ws.groupScope, scope.container.lifeStatus == .alive,
              let source = Window.get(byId: id), source.nodeWorkspace === ws, !source.isFullscreen,
              let from = scope.branchIndex(of: source), !groups[singleStack ? 0 : from].pinned,
              let parent = source.parent as? TilingContainer, parent.lifeStatus == .alive else { return nil }
        let root = scope.container
        let branches = scope.branches

        // Compute slots in live-child order. Hidden native tabs can occupy
        // intervening indices in the actual tree.
        func insert(_ container: TilingContainer, _ nodes: [TreeNode], _ slot: Int, _ caption: String)
            -> (Window, GroupPlacement, String)? {
            guard (0...nodes.count).contains(slot) else { return nil }
            let before = nodes.getOrNil(atIndex: slot - 1)
            let after = nodes.getOrNil(atIndex: slot)
            guard before !== source, after !== source else { return nil }
            return (source, .insert(into: container, between: before, and: after), caption)
        }

        switch target {
            case .gap(let slot):
                if singleStack {
                    guard slot == 0 || slot == 1 else { return nil }
                    return (source, .separate(root, branches, index: slot), slot == 0 ? "New column on the left" : "New column on the right")
                }
                guard root.layout == .tiles, !root.isTabGroup else { return nil }
                let unit = horizontal ? "column" : "row"
                return insert(root, branches, slot, parent === root ? "Move \(unit)" : "New \(unit)")
            case .window(let other, let before):
                guard other != id, let window = Window.get(byId: other), window.nodeWorkspace === ws, !window.isFullscreen,
                      let to = scope.branchIndex(of: window), !groups[singleStack ? 0 : to].pinned,
                      let receiver = window.parent as? TilingContainer, receiver.lifeStatus == .alive else { return nil }
                let offset = before ? 0 : 1
                if receiver === root && !singleStack {
                    guard root.layout == .tiles, !root.isTabGroup else { return nil }
                    // Restore the survivor's tab preference just like Option-drag.
                    let tab = source.tabInsertionIndex(into: window)
                    let axis = root.orientation.opposite
                    let caption = tab != nil ? "Join tabs" : axis == .v ? (before ? "Stack above" : "Stack below")
                        : (before ? "Split left" : "Split right")
                    return (source, .join(window, nil, tab ?? offset, axis: axis, tabs: tab != nil), caption)
                }
                let siblings = receiver.inhabitedChildren
                guard let index = siblings.firstIndex(of: window) else { return nil }
                let caption = parent === receiver ? "Reorder" : receiver.isTabGroup ? "Join tabs" : "Join group"
                return insert(receiver, siblings, index + offset, caption)
        }
    }

    @MainActor func preview(_ id: OpaqueWindowId, _ target: Target) -> InspectorPreview? {
        guard let (_, placement, caption) = resolve(id, target) else { return nil }
        // A remembered pair rejoins in its original order, whichever half
        // of the surviving tile the pointer happens to be over.
        let marker: Target
        if case .join(_, nil, let index, _, true) = placement, case .window(let other, _) = target {
            marker = .window(other, before: index == 0)
        } else {
            marker = target
        }
        return InspectorPreview(source: id, target: target, marker: marker, caption: caption)
    }

    @MainActor @discardableResult
    func commit(_ id: OpaqueWindowId, _ target: Target) -> Bool {
        guard let (source, placement, _) = resolve(id, target), DeskActions.canRestore(source) else { return false }
        if case .window(let other, _) = target {
            guard let window = Window.get(byId: other), DeskActions.canRestore(window) else { return false }
        }
        placement.apply(to: source, in: globalFocus.workspace)
        return true
    }

    /// The same refresh and native focus handoff used by the Inspector buttons.
    @MainActor func perform(_ id: OpaqueWindowId, drop: Target?) {
        Task.startUnstructured {
            guard let token = RunSessionGuard.isServerEnabled else { return }
            try await runLightSession(.menuBarButton, token) {
                guard TrayMenuModel.shared.isEnabled, !serverArgs.isReadOnly else { return }
                if let drop {
                    commit(id, drop)
                } else if InspectorLayout(globalFocus.workspace) == self,
                          let window = Window.get(byId: id), window.nodeWorkspace === globalFocus.workspace,
                          DeskActions.canMoveLayout, !DeskActions.restoringNativeSpace, DeskActions.canRestore(window),
                          case .cmd(let command) = parseCommand(["focus", "--window-id", id.description]) {
                    _ = await command.run(.defaultEnv, .emptyStdin)
                }
            }
        }
    }
}
