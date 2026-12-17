import AppKit
import Common

struct ResizeCommand: Command {
    let args: ResizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        if let window = target.windowOrNil, window.isFloating {
            return await window.adjustFloatingFrame(in: target.workspace, io) { frame in
                let horizontal = args.dimension.val == .width || args.dimension.val == .smart
                let old = horizontal ? frame.width : frame.height
                let size: CGFloat = switch args.units.val {
                    case .set(let units): CGFloat(units)
                    case .add(let units): old + CGFloat(units)
                    case .subtract(let units): old - CGFloat(units)
                }
                return Rect(topLeftX: frame.minX, topLeftY: frame.minY,
                            width: horizontal ? max(1, size) : frame.width,
                            height: horizontal ? frame.height : max(1, size))
            }
        }
        let candidates = target.windowOrNil?.parentsWithSelf
            .filter { ($0.parent as? TilingContainer)?.layout == .tiles }
            .filter {
                guard let parent = $0.parent as? TilingContainer else { return false }
                if parent.visibleTabs != nil { return false }
                return switch parent.lifeStatus {
                    case .alive: true
                    case .mustBeFlattened, .deadOrInvisible: false
                }
            }
            ?? []

        let orientation: Orientation?
        let parent: TilingContainer?
        let node: TreeNode?
        switch args.dimension.val {
            case .width:
                orientation = .h
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .height:
                orientation = .v
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .smart:
                node = candidates.first
                parent = node?.parent as? TilingContainer
                orientation = parent?.orientation
            case .smartOpposite:
                orientation = (candidates.first?.parent as? TilingContainer)?.orientation.opposite
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
        }
        if let window = target.windowOrNil,
           let viewport = target.workspace.scrollingViewport, let width = viewport.width(of: window),
           args.dimension.val == .width || orientation == .h || (args.dimension.val == .smart && orientation == nil) {
            let points: CGFloat = switch args.units.val {
                case .set(let units): CGFloat(units)
                case .add(let units): width + CGFloat(units)
                case .subtract(let units): width - CGFloat(units)
            }
            target.workspace.zoomedGroupContainer = nil
            viewport.setWidth(points, of: window)
            return .succ
        }
        guard let parent else {
            return .fail(io.err("No resizable split in the requested direction"))
        }
        guard let orientation else { return .fail }
        guard let node else { return .fail }
        let inhabitedSiblings = parent.inhabitedChildren.filter { $0 != node }
        guard !inhabitedSiblings.isEmpty else { return .fail }
        target.workspace.endZoomIfEditingOutsideGroup(parent)
        let projected = target.workspace.isGroupZoomed || target.workspace.scrollingEnabled
        let scale = projected ? parent.weightPerProjectedPoint : 1
        let diff: CGFloat = switch args.units.val {
            case .set(let unit): CGFloat(unit) * scale - node.getWeight(orientation)
            case .add(let unit): CGFloat(unit) * scale
            case .subtract(let unit): -CGFloat(unit) * scale
        }

        guard let childDiff = diff.div(inhabitedSiblings.count) else { return .fail }
        for sibling in inhabitedSiblings {
            sibling.setWeight(parent.orientation, sibling.getWeight(parent.orientation) - childDiff)
        }

        node.setWeight(orientation, node.getWeight(orientation) + diff)
        return .succ
    }
}
