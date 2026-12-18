import AppKit
import Common

/// A value-only view of the focused workspace. A menu can stay open across an AX refresh.
struct GroupOverview: Equatable {
    let workspace: String
    let display: String
    let screenIndex: Int
    let horizontal: Bool
    let isZoomed: Bool
    let centerTarget: CenterTarget?
    let centerPercent: Int?
    let hasCenterShortcut: Bool
    let activeIndex: Int?
    let groups: [Branch]

    struct CenterTarget: Equatable {
        let id: OpaqueWindowId
        let pid: pid_t
        let name: String
        let floating: Bool

        @MainActor init?(_ window: Window?, in workspace: Workspace) {
            guard let window, window.lifeStatus.isInhabited, window.nodeWorkspace === workspace,
                  window.isConventionalWindow else { return nil }
            id = window.windowId
            pid = window.app.pid
            name = window.app.name ?? "Window \(window.windowId)"
            floating = window.isFloating
        }
    }

    struct Branch: Equatable, Identifiable {
        let id: OpaqueWindowId
        let recent: OpaqueWindowId
        let pid: pid_t
        let name: String
        let windowCount: Int
        let layout: String
        let horizontal: Bool
        let weight: CGFloat
        let number: Int
        var label: String { "Group \(number) · \(name)" }
        var detail: String {
            windowCount == 1 ? "Single window" : "\(windowCount) windows · \(layout)"
        }
    }

    var activeGroup: Branch? {
        guard let activeIndex, groups.indices.contains(activeIndex) else { return nil }
        return groups[activeIndex]
    }
    var canNavigate: Bool { groups.count > 1 && activeGroup != nil }
    var canZoom: Bool { canNavigate && !isCentered }
    var isCentered: Bool { centerPercent != nil }
    var centerLabel: String { isCentered ? "Restore Layout" : "Center Focus" }
    var centerSymbol: String { isCentered ? "rectangle.split.2x1" : "rectangle.center.inset.filled" }
    func isSelected(_ group: Branch) -> Bool {
        activeGroup?.id == group.id && !(isCentered && centerTarget?.floating == true)
    }
    var traySuffix: String {
        if isCentered { return "◎" }
        if isZoomed, let group = activeGroup { return "↗\(group.number)/\(groups.count)" }
        return ""
    }

    @MainActor private static var centerShortcutBound: Bool {
        guard let activeMode, let binding = config.modes[activeMode]?.bindings["alt-shift-backslash"],
              case .cmd(let command as CenterFocusCommand) = binding.commands else { return false }
        return command.args.windowId == nil && command.args.toggle == .toggle
    }

    @MainActor init(_ workspace: Workspace) {
        self.workspace = workspace.name
        let monitor = workspace.workspaceMonitorInfo
        display = monitor.name
        screenIndex = monitor.monitorAppKitNsScreenScreensId - 1
        isZoomed = workspace.isGroupZoomed
        let centered = workspace.centerFocusedWindow
        centerTarget = CenterTarget(centered ?? globalFocus.windowOrNil, in: workspace)
        hasCenterShortcut = Self.centerShortcutBound
        if centered != nil, centerTarget != nil {
            let available = max(1, monitor.visibleRectPaddedByOuterGaps.width)
            centerPercent = Int((100 * centerFocusRect(for: monitor).width / available).rounded())
        } else {
            centerPercent = nil
        }
        guard let scope = workspace.groupScope else {
            horizontal = true
            activeIndex = nil
            groups = []
            return
        }
        horizontal = scope.container.orientation == .h
        let entries = scope.branches.enumerated().compactMap { index, branch -> Branch? in
            let windows = branch.allInhabitedLeafWindowsRecursive
            guard let first = windows.first, let recent = scope.recentWindow(at: index) else { return nil }
            let apps = Set(windows.compactMap(\.app.name).filter { !$0.isEmpty }).sorted()
            let name = apps.isEmpty ? "Window \(recent.windowId)" : apps.joined(separator: ", ")
            let layout: String
            if let container = branch as? TilingContainer {
                let direction = container.orientation == .h ? "Horizontal" : "Vertical"
                layout = container.isTabGroup ? "Tabs" : direction + (container.layout == .accordion ? " accordion" : " tiles")
            } else {
                layout = "Single window"
            }
            let weight = scope.container.layout == .tiles ? branch.getWeight(scope.container.orientation) : 1
            return Branch(id: first.windowId, recent: recent.windowId, pid: recent.app.pid, name: name,
                          windowCount: windows.count, layout: layout,
                          horizontal: (branch as? TilingContainer)?.orientation == .h, weight: max(1, weight), number: index + 1)
        }
        groups = entries
        activeIndex = entries.firstIndex { $0.number == scope.activeIndex + 1 }
    }
}

extension GroupOverview {
    /// Keep a stale menu item from acting on a different group or workspace.
    @MainActor func select(_ group: Branch, zoom: Bool = false) {
        guard !zoom || canZoom else { return }
        run(zoom ? ["group-zoom", "on"] : ["focus"], target: group.recent)
    }

    @MainActor func toggleCenterFocus() {
        guard let centerTarget else { return }
        run(["center-focus", isCentered ? "off" : "on"], target: centerTarget.id, centering: true)
    }

    @MainActor func toggleZoom() {
        guard canZoom else { return }
        if isZoomed {
            run(["group-zoom", "off"])
        } else if let group = activeGroup {
            select(group, zoom: true)
        }
    }

    @MainActor func step(forward: Bool) {
        guard canNavigate else { return }
        run(["focus-group", forward ? "next" : "prev"])
    }

    @MainActor private func run(_ arguments: [String], target: OpaqueWindowId? = nil, centering: Bool = false) {
        Task.startUnstructured {
            guard let token = RunSessionGuard.isServerEnabled else { return }
            try await runLightSession(.menuBarButton, token) {
                let focus = globalFocus
                guard focus.workspace.name == workspace else { return }
                var args = arguments
                if let target {
                    guard let window = Window.get(byId: target), window.nodeWorkspace === focus.workspace,
                          window.lifeStatus.isInhabited else { return }
                    if centering {
                        let centered = focus.workspace.centerFocusedWindow
                        guard (centered != nil) == isCentered, (centered ?? focus.windowOrNil) === window,
                              window.isConventionalWindow else { return }
                    } else if !(window.parent is TilingContainer) {
                        return
                    }
                    args += ["--window-id", target.description]
                }
                if case .cmd(let command) = parseCommand(args) {
                    _ = await command.run(.defaultEnv, .emptyStdin)
                }
            }
        }
    }
}
