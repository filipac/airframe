import AppKit
import Common

struct CenterFocusConfig: Equatable, Sendable {
    var percent = 60
    var smallPercent = 90
    var smallWidth = 1920

    /// Select by display width in logical points. Display identity wins over
    /// any scaled resolution or localized name on a MacBook panel.
    func frame(available: Rect, displayWidth: CGFloat, builtIn: Bool) -> Rect {
        let compact = builtIn || displayWidth <= CGFloat(smallWidth)
        let fraction = CGFloat(compact ? smallPercent : percent) / 100
        let width = max(1, floor(available.width * fraction))
        let height = max(1, floor(available.height * fraction))
        return Rect(topLeftX: available.minX + (available.width - width) / 2,
                    topLeftY: available.minY + (available.height - height) / 2,
                    width: width, height: height).alignedForAccessibility
    }
}

@MainActor
func centerFocusRect(for monitor: MonitorInfo) -> Rect {
    config.centerFocus.frame(available: monitor.visibleRectPaddedByOuterGaps, displayWidth: monitor.width,
                             builtIn: monitor.isBuiltIn)
}

func parseCenterFocus(_ raw: OrderedJson, _ c: inout ConfigParserContext) -> CenterFocusConfig {
    let path = ConfigBacktrace.rootKey("center-focus")
    var result = CenterFocusConfig()
    guard let settings = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object"))
        return result
    }
    for (name, value) in settings {
        let field = path + .key(name)
        switch name {
            case "percent", "small-percent":
                guard let amount = value.asIntOrNil, (20...100).contains(amount) else {
                    c.errors.append(.init(field, "Choose an integer from 20 to 100"))
                    continue
                }
                if name == "percent" { result.percent = amount } else { result.smallPercent = amount }
            case "small-width":
                if let points = value.asIntOrNil, (0...16384).contains(points) { result.smallWidth = points }
                else { c.errors.append(.init(field, "Use a width from 0 to 16384 points")) }
            default: c.errors.append(unknownKeyDiagnostic(field))
        }
    }
    return result
}

