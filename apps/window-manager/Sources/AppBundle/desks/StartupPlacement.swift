import Common

extension Config {
    /// Interpret only one unconditional workspace command. Trial mode never evaluates the hook.
    var preferredStartupWorkspace: String? {
        if let startupWorkspace { return startupWorkspace }
        guard case .cmd(let command) = afterStartupCommand, let workspace = command as? WorkspaceCommand,
              !workspace.args.autoBackAndForth, !workspace.args.failIfNoop else { return nil }
        return workspace.args.target.val.workspaceNameOrNil()?.raw
    }

    /// Candidates have already been bound to this display by the ordinary assignment rules.
    @MainActor func firstWorkspace(_ candidates: [Workspace], monitors: [MonitorInfo]) -> Workspace? {
        let preferred = preferredStartupWorkspace
        enum Priority: Int { case preferred, assigned, fallback, ordinary, disconnected, placeholder }
        func priority(_ workspace: Workspace) -> Priority {
            if workspace.name == preferred { return .preferred }
            if let rules = workspaceToMonitorForceAssignment[workspace.name], !rules.isEmpty {
                guard let match = rules.firstIndex(where: { $0.resolveMonitorInfo(sortedMonitors: monitors) != nil }) else {
                    return .disconnected
                }
                return match == 0 ? .assigned : .fallback
            }
            // Asking for the initial focus can create an empty numbered workspace.
            return persistentWorkspaces.contains(workspace.name) || !workspace.isEffectivelyEmpty ? .ordinary : .placeholder
        }
        return candidates.map { (priority($0).rawValue, $0) }.min { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            if lhs.1 < rhs.1 { return true }
            if rhs.1 < lhs.1 { return false }
            return lhs.1.name < rhs.1.name
        }?.1
    }
}

extension DeskTree {
    /// Launch and a desk's first visit share the same selection. A config reload or desk resume
    /// keeps the user's visible workspaces and focus history.
    func prepareInitialWorkspaces() {
        gcMonitors()
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        let preferred = config.preferredStartupWorkspace.map { Workspace.get(byName: $0) }
        let displays = globalSortedMonitorInfos
        for display in displays {
            let container = display.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
            let candidates = container.children.compactMap { $0 as? Workspace }
            if let selected = config.firstWorkspace(candidates, monitors: displays) {
                _ = container.setVisibleWorkspace(selected)
            }
        }
        // Create placeholders on remaining displays only once the real choices are visible.
        var choices: [Point: String] = [:]
        for display in displays { choices[display.rect.topLeftCorner] = display.visibleWorkspace.name }
        initialWorkspaces = choices
        _ = (preferred ?? mainMonitorInfo.visibleWorkspace).focusWorkspace()
    }

    func workspaceForNewWindow(_ rect: Rect?) -> Workspace {
        guard initialWorkspaces != nil || isStartup else { return globalFocus.workspace }
        let display = rect?.center.monitorApproximation ?? mainMonitorInfo
        // A frontmost window matching a detection rule may change focus before its siblings arrive.
        // Snapshot names, since GC can remove an empty workspace when it loses visibility.
        if let name = initialWorkspaces?[display.rect.topLeftCorner] {
            let workspace = Workspace.get(byName: name)
            if workspace.workspaceMonitorInfo.rect.topLeftCorner == display.rect.topLeftCorner { return workspace }
        }
        return display.visibleWorkspace
    }

    func completeWindowInventory() throws -> Bool {
        try checkCancellation()
        guard self === Self.active, !DeskActions.suspended else { return false }
        initialWorkspaces = nil
        return true
    }
}
