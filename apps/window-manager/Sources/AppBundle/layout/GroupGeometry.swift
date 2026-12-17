import AppKit
import Common

/// Physical hit targets, previews and the final AX layout use the same gap
/// and accordion rules. All coordinates here start at the top left.
extension Rect {
    func slice(_ axis: Orientation, offset: CGFloat, extent: CGFloat) -> Rect {
        let start = topLeftCorner.addingOffset(axis, offset)
        return Rect(topLeftX: start.x, topLeftY: start.y,
                    width: axis == .h ? extent : width, height: axis == .v ? extent : height)
    }

    func tile(_ axis: Orientation, index: Int, count: Int, offset: CGFloat, extent: CGFloat, gap: CGFloat) -> Rect {
        let leading = index == 0 ? 0 : gap / 2
        let trailing = index == count - 1 ? 0 : gap / 2
        return slice(axis, offset: offset + leading, extent: extent - leading - trailing)
    }

    func accordion(_ axis: Orientation, index: Int, count: Int, active: Int, padding: CGFloat) -> Rect {
        let (leading, trailing): (CGFloat, CGFloat) = switch index {
            case 0 where count == 1: (0, 0)
            case 0: (0, padding)
            case count - 1: (padding, 0)
            case active - 1: (0, 2 * padding)
            case active + 1: (2 * padding, 0)
            default: (padding, padding)
        }
        return slice(axis, offset: leading, extent: getDimension(axis) - leading - trailing)
    }
}
