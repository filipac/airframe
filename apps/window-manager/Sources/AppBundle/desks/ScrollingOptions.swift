import Common
import Foundation

/// Overrides are scoped to one workspace object. Reloading a single default
/// leaves unrelated choices and a hand-resized strip alone.
struct ScrollingOptions: Equatable, Codable, Sendable {
    enum Center: String, Codable, Sendable { case never, overflow, always }
    var center: Center?
    var fixedWidths: Bool?
    var icons: Bool?
    var focusBorder: Bool?
    var dim: Int?
    var wrapOptionScroll: Bool?

    mutating func followNewDefaults(from old: Self, to new: Self) {
        if old.center != new.center { center = nil }
        if old.fixedWidths != new.fixedWidths { fixedWidths = nil }
        if old.icons != new.icons { icons = nil }
        if old.focusBorder != new.focusBorder { focusBorder = nil }
        if old.dim != new.dim { dim = nil }
        if old.wrapOptionScroll != new.wrapOptionScroll { wrapOptionScroll = nil }
    }

    /// The common third and two-thirds presets must fit a full display exactly.
    static func fraction(_ percent: Int) -> Double {
        switch percent {
            case 33: 1.0 / 3
            case 67: 2.0 / 3
            default: Double(percent) / 100
        }
    }

    static func shouldCenter(_ policy: Center, widths: [Double], active: Int) -> Bool {
        guard widths.indices.contains(active) else { return false }
        switch policy {
            case .always: return true
            case .never: return false
            case .overflow:
                guard active > 0 else { return false }
                return widths[active] + widths[active - 1] > 1.00001
        }
    }
}

extension Workspace {
    @MainActor var columnCenter: ScrollingOptions.Center {
        scrollingOverrides.center ?? config.desks.scrolling.center ?? .never
    }
    @MainActor var scrollingCentered: Bool {
        get { columnCenter == .always }
        set { scrollingOverrides.center = newValue ? .always : .never }
    }
    @MainActor var wrapOptionScroll: Bool {
        scrollingOverrides.wrapOptionScroll ?? config.desks.scrolling.wrapOptionScroll ?? true
    }
    @MainActor var fixedColumnWidths: Bool { scrollingOverrides.fixedWidths ?? config.desks.scrolling.fixedWidths ?? false }
    @MainActor var showColumnIcons: Bool { scrollingOverrides.icons ?? config.desks.scrolling.icons ?? false }
    @MainActor var showFocusBorder: Bool { scrollingOverrides.focusBorder ?? config.desks.scrolling.focusBorder ?? false }
    @MainActor var dimPercent: Int { min(75, max(0, scrollingOverrides.dim ?? config.desks.scrolling.dim ?? 0)) }

    @MainActor func resetScrollingOptions() {
        scrollingOverrides = .init()
        scrollingCenterOnce = nil
        pinFocusOverride = nil
    }
}

func parseScrollingOptions(_ raw: OrderedJson, at field: ConfigBacktrace, into desks: inout DesksConfig,
                           context c: inout ConfigParserContext) {
    guard let values = raw.asDictOrNil else {
        c.errors.append(.init(field, "Expected scrolling preferences"))
        return
    }
    for (key, value) in values {
        let path = field + .key(key)
        switch key {
            case "center":
                if let policy = value.asStringOrNil.flatMap(ScrollingOptions.Center.init(rawValue:)) {
                    desks.scrolling.center = policy
                } else { c.errors.append(.init(path, "Choose 'never', 'overflow' or 'always'")) }
            case "fixed-widths":
                desks.scrolling.fixedWidths = parseBool(value, path).getOrNil(appendErrorTo: &c.errors)
            case "icons":
                desks.scrolling.icons = parseBool(value, path).getOrNil(appendErrorTo: &c.errors)
            case "focus-border":
                desks.scrolling.focusBorder = parseBool(value, path).getOrNil(appendErrorTo: &c.errors)
            case "dim-inactive":
                if let n = value.asIntOrNil, (0...75).contains(n) { desks.scrolling.dim = n }
                else { c.errors.append(.init(path, "Use a percentage from 0 to 75")) }
            case "width-presets":
                guard let array = value.asArrayOrNil, (1...12).contains(array.count) else {
                    c.errors.append(.init(path, "Choose 1 to 12 widths in percent"))
                    continue
                }
                let steps = array.compactMap(\.asIntOrNil)
                guard steps.count == array.count, steps.allSatisfy({ (20...100).contains($0) }),
                      steps == Set(steps).sorted() else {
                    c.errors.append(.init(path, "Use increasing percentages from 20 to 100"))
                    continue
                }
                desks.widthPresets = steps
            default: c.errors.append(unknownKeyDiagnostic(path))
        }
    }
}
