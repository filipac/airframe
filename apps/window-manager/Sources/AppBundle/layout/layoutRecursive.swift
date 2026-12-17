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

    @MainActor
    func layoutWorkspace(projection: WorkspaceProjection) async throws {
        let context = LayoutContext(self, zoom: projection.zoom)
        if isEffectivelyEmpty { return }
        if let centered = projection.centered {
            // Bypass every ancestor, including accordion padding, aspect caps and tile weight updates.
            let frame = centerFocusRect(for: workspaceMonitorInfo)
            try await centered.layoutRecursive(frame.topLeftCorner, width: frame.width, height: frame.height,
                                              virtual: frame, context)
            return
        }
        let rect = workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        // Preserve the one-point clearance for flush edges on stacked monitors.
        // An existing bottom gap already provides it. A redundant point here made
        // some AppKit windows stick at the fullscreen height during restoration.
        var point = rect.topLeftCorner
        var width = rect.width
        let height = rect.height - (rect.maxY >= workspaceMonitorInfo.visibleRect.maxY ? 1 : 0)
        var virtual = rect
        if context.zoom == nil, let ratio = config.singleWindowAspectRatio, shouldApplyAspectRatio(to: rootTilingContainer) {
            let constrainedWidth = height * ratio.width / ratio.height
            if constrainedWidth < width {
                let xOffset = (width - constrainedWidth) / 2
                point = Point(x: rect.topLeftX + xOffset, y: rect.topLeftY)
                virtual = Rect(topLeftX: rect.topLeftX + xOffset, topLeftY: rect.topLeftY, width: constrainedWidth, height: rect.height)
                width = constrainedWidth
            }
        }
        try await layoutRecursive(point, width: width, height: height, virtual: virtual, context)
        if context.generation == layoutGeneration && context.zoom == nil {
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
                let tiled = context.zoom?.activeBranch ?? workspace.rootTilingContainer
                try await tiled.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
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
    let zoom: GroupScope?
    let generation: UInt
    let resolvedGaps: ResolvedGaps
    let transition: FrameTransition?

    @MainActor
    init(_ workspace: Workspace, zoom: GroupScope?) {
        self.workspace = workspace
        self.zoom = zoom
        self.transition = AirframeEffects.shared.transition(for: workspace, zoom: zoom)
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
                        ? FrameTransition(kind: .reveal(horizontal: true, forward: true), settings: transition.settings)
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
        var point = point
        var virtualPoint = virtual.topLeftCorner

        let inhabitedChildren = inhabitedChildren

        let available = orientation == .h ? width : height
        let total = CGFloat(inhabitedChildren.sumOfDouble { $0.getWeight(orientation) })
        guard let delta = (available - total).div(inhabitedChildren.count) else { return }

        let lastIndex = inhabitedChildren.indices.last
        for (i, child) in inhabitedChildren.enumerated() {
            let weight = child.getWeight(orientation)
            // Project the original proportions during zoom and after moving a layout
            // to a different display. Only a normal layout commits the new dimensions.
            let scale = context.zoom != nil || context.workspace.scaleWeightsOnNextLayout
            let extent = scale && total > 0 ? weight * available / total : weight + delta
            if context.zoom == nil { child.setWeight(orientation, extent) }
            let rawGap = context.resolvedGaps.inner.get(orientation).toDouble()
            // Gaps. Consider 4 cases:
            // 1. Multiple children. Layout first child
            // 2. Multiple children. Layout last child
            // 3. Multiple children. Layout child in the middle
            // 4. Single child   let rawGap = gaps.inner.get(orientation).toDouble()
            let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0)
            try await child.layoutRecursive(
                i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
                width: orientation == .h ? extent - gap : width,
                height: orientation == .v ? extent - gap : height,
                virtual: Rect(
                    topLeftX: virtualPoint.x,
                    topLeftY: virtualPoint.y,
                    width: orientation == .h ? extent : width,
                    height: orientation == .v ? extent : height,
                ),
                context,
            )
            virtualPoint = virtualPoint.addingOffset(orientation, extent)
            point = point.addingOffset(orientation, extent)
        }
    }

    @MainActor
    fileprivate func layoutAccordion(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let inhabitedChildren = inhabitedChildren

        guard let mruIndex: Int = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return }
        for (index, child) in inhabitedChildren.enumerated() {
            let padding = CGFloat(config.accordionPadding)
            let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
                case 0 where inhabitedChildren.count == 1: (0, 0)
                case 0:                                (0, padding)
                case inhabitedChildren.indices.last:   (padding, 0)
                case mruIndex - 1:                     (0, 2 * padding)
                case mruIndex + 1:                     (2 * padding, 0)
                default:                               (padding, padding)
            }
            switch orientation {
                case .h:
                    try await child.layoutRecursive(
                        point + Point(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                    )
                case .v:
                    try await child.layoutRecursive(
                        point + Point(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                    )
            }
        }
    }
}
