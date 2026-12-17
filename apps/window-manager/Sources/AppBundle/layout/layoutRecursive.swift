import AppKit
import Common

extension Workspace {
    @MainActor
    func layoutWorkspace() async throws {
        let generation = layoutGeneration
        let projection = try await prepareProjection()
        guard generation == layoutGeneration else { return }
        try await layoutWorkspace(projection: projection)
    }

    /// The base tile area before a lone window or accordion is aspect-constrained.
    /// Detaching a tile from that stack restores the full available width.
    @MainActor func tilingBounds(_ rect: Rect) -> Rect {
        // Keep one point of clearance for flush edges on stacked monitors.
        let height = rect.height - (rect.maxY >= workspaceMonitorInfo.visibleRect.maxY ? 1 : 0)
        return rect.slice(.v, offset: 0, extent: height)
    }

    @MainActor
    func layoutWorkspace(projection: WorkspaceProjection) async throws {
        let context = LayoutContext(self, projection: projection)
        if isEffectivelyEmpty { return }
        if let centered = projection.centered {
            // Bypass every ancestor, including accordion padding, aspect caps and tile weight updates.
            let frame = centerFocusRect(for: workspaceMonitorInfo)
            try await centered.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                              virtual: frame, context)
            return
        }
        let rect = workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        var point = rect.topLeftCorner
        var width = rect.width
        let height = tilingBounds(rect).height
        var virtual = rect
        if context.zoom == nil, context.scrolling == nil,
           let ratio = config.singleWindowAspectRatio, shouldApplyAspectRatio(to: rootTilingContainer) {
            let constrainedWidth = height * ratio.width / ratio.height
            if constrainedWidth < width {
                let xOffset = (width - constrainedWidth) / 2
                point = Point(x: rect.topLeftX + xOffset, y: rect.topLeftY)
                virtual = Rect(topLeftX: rect.topLeftX + xOffset, topLeftY: rect.topLeftY, width: constrainedWidth, height: rect.height)
                width = constrainedWidth
            }
        }
        try await layoutRecursive(point, width: width, height: height, virtual: virtual, context)
        if context.generation == layoutGeneration && context.zoom == nil && context.scrolling == nil {
            scaleWeightsOnNextLayout = false
        }
    }
}

@MainActor
private func shouldApplyAspectRatio(to root: TilingContainer) -> Bool {
    if root.hasSingleLeafWindowRecursive { return true }
    let accordion: TilingContainer
    if root.layout == .accordion {
        accordion = root
    } else if root.children.count == 1,
              let child = root.children.first as? TilingContainer,
              child.layout == .accordion
    {
        accordion = child
    } else {
        return false
    }
    return accordion.children.allSatisfy { $0 is Window }
        && config.applyAspectToAccordion.matches(accordion.orientation)
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .monitor(let it):
                try await it.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: it)
                    .layoutRecursive(point, width: width, height: height, virtual: virtual, context)
            case .workspacesContainer: die()
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                if let viewport = context.scrolling {
                    viewport.root.lastAppliedLayoutPhysicalRect = physicalRect
                    viewport.root.lastAppliedLayoutVirtualRect = virtual
                    if let pin = viewport.pin {
                        let frame = pin.frame
                        try await pin.branch.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                                             virtual: frame, context)
                    }
                    for index in viewport.geometry.range {
                        guard context.generation == layoutGeneration,
                              let frame = viewport.geometry.frame(at: index) else { return }
                        try await viewport.columns[index].layoutRecursive(
                            frame.topLeftCorner, width: frame.width, height: frame.height, virtual: frame, context
                        )
                    }
                } else {
                    let tiled = context.zoom?.activeBranch ?? workspace.rootTilingContainer
                    try await tiled.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                }
                // Creating an empty floating container during layout would change workspace MRU.
                if let floating = workspace.children.first(where: { $0 is FloatingWindowsContainer }), !floating.children.isEmpty {
                    try await floating.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                }
            case .floatingWindowsContainer(let container):
                let windows = container.children.filterIsInstance(of: Window.self)
                // todo make it parallel among different workspaces. Get rid of 'try await'
                let rects = try await windows.mapConcurrently { window -> Rect? in
                    if let planned = window.pendingFloatingFrame ?? window.preCenterFocusFrame ?? window.preFullscreenFrame ??
                        (window as? MacWindow)?.macApp.transitionTarget(window.windowId) { return planned }
                    return try await window.getAxRect(.cancellable)
                }
                guard context.generation == layoutGeneration else { return }
                for (window, windowRect) in zip(windows, rects) {
                    window.layoutFloatingWindow(context, windowRect)
                }
            case .window(let window):
                // Tab visibility is known only after the group has a real
                // frame. A tiny group falls back to laying out every leaf.
                if (window.parent as? TilingContainer)?.isTabbed == true, window.isHiddenInCorner {
                    window.unhideFromCorner()
                }
                if window.windowId != currentlyManipulatedWithMouseWindowId {
                    lastAppliedLayoutVirtualRect = virtual
                    if window === context.workspace.centerFocusedWindow {
                        if window.preCenterFocusFrame == nil {
                            window.preCenterFocusFrame = window.preFullscreenFrame ?? window.lastAppliedLayoutPhysicalRect
                        }
                        window.isFullscreen = false
                        window.preFullscreenFrame = nil
                        window.pendingFloatingFrame = nil
                        window.applyLayoutFrame(physicalRect, context)
                    } else if window.isFullscreen && window === context.workspace.rootTilingContainer.mostRecentWindowRecursive {
                        if window.preFullscreenFrame == nil {
                            window.preFullscreenFrame = window.preCenterFocusFrame ?? window.lastAppliedLayoutPhysicalRect
                        }
                        window.preCenterFocusFrame = nil
                        window.layoutFullscreen(context)
                    } else {
                        window.isFullscreen = false
                        window.applyLayoutFrame(physicalRect, context)
                        window.preCenterFocusFrame = nil
                        window.preFullscreenFrame = nil
                        window.lastFloatingFrame = nil
                        window.pendingFloatingFrame = nil
                    }
                }
            case .tilingContainer(let container):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                if let bar = context.projection.projectTabs(in: container, frame: physicalRect) {
                    let frame = bar.content
                    try await bar.selected.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                                           virtual: frame, context)
                    return
                }
                switch container.layout {
                    case .tiles:
                        try await container.layoutTiles(point, width: width, height: height, virtual: virtual, context)
                    case .accordion:
                        try await container.layoutAccordion(point, width: width, height: height, virtual: virtual, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return // Nothing to do for weirdos
        }
    }
}

private struct LayoutContext {
    let workspace: Workspace
    let projection: WorkspaceProjection
    @MainActor var zoom: GroupScope? { projection.zoom }
    @MainActor var scrolling: ScrollingViewport? { projection.scrolling }
    let generation: UInt
    let resolvedGaps: ResolvedGaps
    let transition: FrameTransition?

    @MainActor
    init(_ workspace: Workspace, projection: WorkspaceProjection) {
        self.workspace = workspace
        self.projection = projection
        self.transition = AirframeEffects.shared.transition(for: workspace, zoom: projection.zoom)
        self.generation = layoutGeneration
        self.resolvedGaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitorInfo)
    }
}

extension Window {
    @MainActor
    fileprivate func applyLayoutFrame(_ rect: Rect, _ context: LayoutContext) {
        let prior = lastAppliedLayoutPhysicalRect ?? lastFloatingFrame ?? preCenterFocusFrame ?? preFullscreenFrame
        let frame = self is MacWindow ? rect.alignedForAccessibility : rect
        lastAppliedLayoutPhysicalRect = frame
        let revealing = needsReveal
        needsReveal = false
        if let transition = context.transition, let mac = self as? MacWindow {
            guard DeskActions.canPosition(mac) else { return }
            let motion: FrameTransition
            switch transition.kind {
                case .reveal: motion = transition
                default:
                    motion = revealing || prior == nil
                        ? FrameTransition(kind: .reveal(horizontal: true, forward: context.scrolling?.movingForward ?? true),
                                          settings: transition.settings)
                        : transition
            }
            mac.macApp.transition(mac.windowId, from: prior, to: frame, using: motion,
                                  on: context.workspace.workspaceMonitorInfo.rect)
        } else {
            setAxFrame(frame.topLeftCorner, frame.size)
        }
    }

    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext, _ windowRect: Rect?) {
        guard let windowRect else { return }
        let workspace = context.workspace
        if isFullscreen && workspace.toLiveFocus().windowOrNil === self {
            if preFullscreenFrame == nil { preFullscreenFrame = windowRect }
            preCenterFocusFrame = nil
            pendingFloatingFrame = nil
            layoutFullscreen(context)
            return
        }
        isFullscreen = false
        var destination = windowRect
        let currentMonitor = windowRect.center.monitorApproximation
        let relocating = workspace != currentMonitor.visibleWorkspace
        if relocating {
            let from = currentMonitor.visibleRect
            let to = workspace.workspaceMonitorInfo.visibleRect
            let x = to.minX + (windowRect.minX - from.minX) * to.width / max(from.width, 1)
            let y = to.minY + (windowRect.minY - from.minY) * to.height / max(from.height, 1)
            destination = Rect(
                topLeftX: x.coerce(in: to.minX ... max(to.minX, to.maxX - windowRect.width)),
                topLeftY: y.coerce(in: to.minY ... max(to.minY, to.maxY - windowRect.height)),
                width: windowRect.width,
                height: windowRect.height
            )
        }
        if relocating || pendingFloatingFrame != nil || preCenterFocusFrame != nil || preFullscreenFrame != nil {
            if lastFloatingFrame == nil { lastFloatingFrame = windowRect }
            applyLayoutFrame(destination, context)
            lastFloatingFrame = lastAppliedLayoutPhysicalRect
        } else {
            // Merely observing floating geometry must not take ownership of it.
            lastFloatingFrame = destination
        }
        pendingFloatingFrame = nil
        preCenterFocusFrame = nil
        preFullscreenFrame = nil
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let monitorRect = noOuterGapsInFullscreen
            ? context.workspace.workspaceMonitorInfo.visibleRect
            : context.workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        applyLayoutFrame(monitorRect, context)
    }
}

extension TilingContainer {
    /// Convert edits in projected screen points to the units of the underlying tile split.
    @MainActor var weightPerProjectedPoint: CGFloat {
        guard let extent = lastAppliedLayoutPhysicalRect?.getDimension(orientation), extent > 0 else { return 1 }
        let total = CGFloat(inhabitedChildren.sumOfDouble { $0.getWeight(orientation) })
        return total > 0 ? total / extent : 1
    }

    @MainActor
    fileprivate func layoutTiles(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let bounds = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        var offset: CGFloat = 0
        let inhabitedChildren = inhabitedChildren

        let available = orientation == .h ? width : height
        let total = CGFloat(inhabitedChildren.sumOfDouble { $0.getWeight(orientation) })
        guard let delta = (available - total).div(inhabitedChildren.count) else { return }

        let gap = CGFloat(context.resolvedGaps.inner.get(orientation))
        for (i, child) in inhabitedChildren.enumerated() {
            let weight = child.getWeight(orientation)
            // Project the original proportions during zoom and after moving a layout
            // to a different display. Only a normal layout commits the new dimensions.
            let projected = context.zoom != nil || context.scrolling != nil
            let scale = projected || context.workspace.scaleWeightsOnNextLayout
            let extent = scale && total > 0 ? weight * available / total : weight + delta
            if !projected { child.setWeight(orientation, extent) }
            let frame = bounds.tile(orientation, index: i, count: inhabitedChildren.count,
                                    offset: offset, extent: extent, gap: gap)
            let slot = Rect(topLeftX: virtual.minX, topLeftY: virtual.minY, width: width, height: height)
                .slice(orientation, offset: offset, extent: extent)
            try await child.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                            virtual: slot, context)
            offset += extent
        }
    }

    @MainActor
    fileprivate func layoutAccordion(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let inhabitedChildren = inhabitedChildren

        guard let mruIndex: Int = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return }
        let bounds = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        for (index, child) in inhabitedChildren.enumerated() {
            let frame = bounds.accordion(orientation, index: index, count: inhabitedChildren.count,
                                         active: mruIndex, padding: CGFloat(config.accordionPadding))
            try await child.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                            virtual: virtual, context)
        }
    }
}
